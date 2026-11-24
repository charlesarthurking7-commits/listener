import ArgumentParser
import Foundation
import ListenerCore
import ListenerMac
import Synchronization

struct ReplayCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "replay",
        abstract: "Run two recordings through the full pipeline, as if they were a live call.",
        discussion: """
            The recordings play at real time (or --speed times faster) into the same
            speech-to-text, transcript, answer and saving code a live call uses. With
            --script the transcript comes from the script instead of the configured
            speech-to-text, so the run is fast and repeatable. --ask-at asks for answers
            at those points in the recording and prints a latency table at the end. With
            --screens those can be answers about the screen, from pictures in its place.
            """
    )

    @OptionGroup var options: GlobalOptions
    @OptionGroup var callType: CallTypeOptions

    @Argument(help: "Recording of your side (\"Me\"), a 16 kHz 16-bit WAV file.")
    var me: String

    @Argument(help: "Recording of the other side (\"Them\"), a 16 kHz 16-bit WAV file.")
    var them: String

    @Option(help: "Conversation script (JSON) to use instead of speech-to-text.")
    var script: String?

    @Option(help: "Playback speed. 1 is real time.")
    var speed: Double = 1

    @Option(name: .customLong("ask-at"), help: "Ask for answers at these times in the recording, e.g. 12.5,30,1:05.")
    var askAt: String?

    @Option(help: "What --ask-at asks for: quick, deep or recap.")
    var tier: AnswerTier = .quick

    @Option(
        help: """
            What each --ask-at time asks for, in place of --tier: quick, deep, recap, plan, keep (a page for \
            the plan), solution or screen. One for every time, or one each, e.g. keep,keep,plan.
            """)
    var ask: String?

    @Option(
        help: """
            Pictures to stand in for your screen, PNG or JPEG, e.g. readme.png,data.png. Each answer about \
            the screen and each kept page takes the next one; the last stays up.
            """)
    var screens: String?

    func validate() throws {
        guard speed > 0, speed <= 20 else {
            throw ValidationError("--speed must be more than 0 and at most 20.")
        }
        let times: [Double]
        do {
            times = try askAt.map(AskSchedule.parse) ?? []
        } catch {
            throw ValidationError("--ask-at: \(error)")
        }
        do {
            _ = try commands(count: times.count)
        } catch {
            throw ValidationError("--ask: \(error)")
        }
        for path in [me, them] + [script].compactMap(\.self) + screenPaths
        where !FileManager.default.fileExists(atPath: expand(path)) {
            throw ValidationError("\(path) does not exist.")
        }
    }

    /// What each --ask-at time asks for.
    private func commands(count: Int) throws -> [TerminalCommand] {
        guard let ask else {
            return Array(repeating: .answer(tier), count: count)
        }
        return try TerminalCommand.schedule(ask, count: count)
    }

    private var screenPaths: [String] {
        (screens ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func run() async throws {
        var settings = try options.loadSettings().settings
        let conversation = try script.map { try ConversationScript.load(from: URL(fileURLWithPath: expand($0))) }
        if conversation != nil {
            settings.speech.provider = "fake"
            // The scripted recogniser keeps time by counting the samples it is sent.
            settings.speech.skipSilence = false
        }
        let askTimes = try askAt.map(AskSchedule.parse) ?? []
        // Reading the Keychain can bring up a prompt, so a replay that asks Claude
        // nothing leaves it alone.
        let usesClaude = !askTimes.isEmpty || settings.summary.enabled
        let (notices, noticeContinuation) = AsyncStream.makeStream(of: TerminalInput.self)
        var replay = try SessionFactory.replay(
            settings: settings,
            secrets: usesClaude ? StandardSecrets.chain() : ChainedSecretStore([]),
            callbacks: .terminal(noticeContinuation),
            me: URL(fileURLWithPath: expand(me)),
            them: URL(fileURLWithPath: expand(them)),
            script: conversation,
            speed: speed
        )
        if !screenPaths.isEmpty {
            replay.components.screen = try FileScreenCamera(files: screenPaths.map { URL(fileURLWithPath: expand($0)) })
        }
        if replay.components.languageModel == nil && !askTimes.isEmpty {
            Console.error("No Anthropic API key, so --ask-at answers will fail. Run: listener secrets set anthropic")
        }

        let session = CallSession(settings: settings, components: replay.components, call: try callType.load())
        Console.write("Replaying at \(speed)x speed. Ctrl-C stops early and saves.\n\n")
        try await session.start()

        let asks = Array(zip(askTimes, try commands(count: askTimes.count)))
        let inputs = [schedule(asks, from: .now), endOfAudio(replay.sources), notices]
        await TerminalSession(session: session, style: Console.style, acceptsTyping: false).run(extraInputs: inputs)
        if !askTimes.isEmpty {
            Console.write("\n" + LatencyReport.render(await session.answers))
        }
    }

    /// Asks at each time in the recording, scaled by the playback speed.
    private func schedule(
        _ asks: [(Double, TerminalCommand)], from start: ContinuousClock.Instant
    ) -> AsyncStream<TerminalInput> {
        let speed = speed
        return AsyncStream { continuation in
            let task = Task {
                for (time, command) in asks {
                    try await Task.sleep(until: start + .seconds(time / speed), clock: .continuous)
                    continuation.yield(.command(command))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func endOfAudio(_ sources: [ReplaySource]) -> AsyncStream<TerminalInput> {
        AsyncStream { continuation in
            let task = Task {
                for source in sources {
                    await source.waitUntilFinished()
                }
                continuation.yield(.audioEnded)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func expand(_ path: String) -> String {
        ListenerPaths.current.expandingTilde(path)
    }
}

extension AnswerTier: ExpressibleByArgument {}

/// Pictures from files in place of the screen, for a replay: each one asked for is the
/// next file, and the last stays up.
final class FileScreenCamera: ScreenCamera {
    private let pictures: [PromptImage]
    private let taken = Mutex(0)

    init(files: [URL]) throws {
        pictures = try files.map { file in
            let mediaType: String
            switch file.pathExtension.lowercased() {
            case "png": mediaType = "image/png"
            case "jpg", "jpeg": mediaType = "image/jpeg"
            default: throw ValidationError("\(file.lastPathComponent) is not a PNG or JPEG picture.")
            }
            return PromptImage(data: try Data(contentsOf: file), mediaType: mediaType)
        }
    }

    func picture() async throws -> PromptImage {
        let index = taken.withLock { count in
            defer { count += 1 }
            return count
        }
        return pictures[min(index, pictures.count - 1)]
    }
}
