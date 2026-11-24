import ArgumentParser
import Foundation
import ListenerCore
import ListenerMac
import Synchronization

struct TranscribeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "transcribe",
        abstract: "Transcribe a video link or a recording on this Mac and save it under Recordings.",
        discussion: """
            A link is fetched with yt-dlp (brew install yt-dlp); a file can be mp4, mov, m4a, mp3 or wav.
            The speech is recognised on this Mac. Audio downloaded from a link, and any copy made of a
            recording's audio, is deleted as soon as it has been transcribed; a file of yours is only read.
            """
    )

    @OptionGroup var options: GlobalOptions

    @Argument(help: "A link to a video, or the path of an audio or video file.")
    var recording: String

    @Flag(name: .customLong("no-summary"), help: "Save the transcript without asking Claude for a summary.")
    var noSummary = false

    func run() async throws {
        let settings = try options.loadSettings().settings
        let source: ImportSource
        do {
            source = try ImportSource(recording)
        } catch {
            throw ValidationError(ErrorText.describe(error))
        }
        // The Keychain is only read when a summary will be written.
        let model = noSummary || !settings.summary.enabled ? nil : SessionFactory.languageModel(StandardSecrets.chain())
        if model == nil, !noSummary, settings.summary.enabled {
            Console.error("No Anthropic API key, so the transcript is saved without a summary.")
        }

        let progress = ProgressLine()
        let work = Task {
            try await RecordingImporter.onThisMac().run(source, settings: settings, summaryModel: model) {
                progress.show($0)
            }
        }
        // Control-C cancels the import, which deletes its audio before the command exits.
        let interrupts = InterruptSignal()
        let cancelling = Task {
            for await _ in interrupts.events {
                work.cancel()
            }
        }
        defer { cancelling.cancel() }
        let imported: RecordingImporter.Imported
        do {
            imported = try await work.value
        } catch {
            progress.end()
            if work.isCancelled {
                Console.error("Cancelled. Nothing was saved, and the import's audio has been deleted.")
                throw ExitCode(130)
            }
            Console.error(ErrorText.describe(error))
            throw ExitCode.failure
        }
        progress.end()

        if let problem = imported.summaryProblem {
            Console.error("The summary failed: \(problem)")
        }
        let timings = imported.timings
        var steps: [String] = []
        if let download = timings.download {
            steps.append("download \(Self.seconds(download))")
        }
        steps.append("getting ready \(Self.seconds(timings.preparation))")
        steps.append("transcription \(Self.seconds(timings.transcription))")
        if let summary = timings.summary {
            steps.append("summary \(Self.seconds(summary))")
        }
        Console.write(
            """
            \(imported.title)
            \(DisplayFormat.clock(imported.duration)) of audio in \(imported.turnCount) turns
            Took: \(steps.joined(separator: ", "))
            Saved: \(imported.directory.path)

            """)
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.1f s", value)
    }
}

/// Where an import has got to, on one line that is rewritten on a terminal and printed
/// once per step, and every tenth of the way, anywhere else.
private final class ProgressLine: Sendable {
    private let last = Mutex("")
    private let live = Console.style.liveLine

    func show(_ update: ImportUpdate) {
        guard let text = Self.text(for: update, coarse: !live) else {
            return
        }
        let changed = last.withLock { last in
            defer { last = text }
            return last != text
        }
        if changed {
            Console.write(live ? "\r\u{1B}[2K\(text)" : "\(text)\n")
        }
    }

    func end() {
        if live, !last.withLock({ $0 }).isEmpty {
            Console.write("\r\u{1B}[2K")
        }
    }

    private static func text(for update: ImportUpdate, coarse: Bool) -> String? {
        switch update {
        case .title(let title):
            return "Found \"\(title)\""
        case .saved:
            return nil
        case .stage(let stage):
            guard let fraction = stage.fraction else {
                return "\(stage.label)…"
            }
            let percent = Int((fraction * 100).rounded(.down))
            return "\(stage.label)… \(coarse ? percent / 10 * 10 : percent)%"
        }
    }
}
