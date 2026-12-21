import ArgumentParser
import Foundation
import ListenerCore
import ListenerMac

struct DictateCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "dictate",
        abstract: "Dictate the way fn fn does in the app, and print what it would type.",
        discussion: """
            With no file or text, records from the microphone until you press Return. Nothing is pasted \
            anywhere: this is for checking what dictation hears and how it tidies it.
            """
    )

    @OptionGroup var options: GlobalOptions

    @Option(help: "A 16 kHz WAV file to dictate from instead of the microphone.")
    var file: String?

    @Option(help: "Tidy this text as if it had been heard, without speech recognition.")
    var text: String?

    @Option(help: "The app the text is going into, e.g. \"Microsoft Outlook\".")
    var app: String?

    @Option(help: "The title of the window it is going into.")
    var window: String?

    @Option(help: "Text before the cursor, as the app would show it.")
    var before: String?

    @Option(help: "Text after the cursor.")
    var after: String?

    @Option(help: "Playback speed for --file. 1 is real time.")
    var speed = 1.0

    func validate() throws {
        if file != nil && text != nil {
            throw ValidationError("Give --file or --text, not both.")
        }
    }

    func run() async throws {
        let settings = try options.loadSettings().settings
        let model = settings.dictation.tidy ? SessionFactory.languageModel(StandardSecrets.chain()) : nil
        let ahead = TidyAhead(
            tidier: DictationTidier(model: model, settings: settings.dictation, aboutMe: settings.answers.context))
        let target = DictationTarget(
            appName: app, windowTitle: window, textBeforeCursor: before, textAfterCursor: after)
        let heard: String
        // The stop is the moment to time from, as it is when dictating in the app.
        var stopped: ContinuousClock.Instant?
        if let text {
            heard = text
        } else {
            let onPause: @Sendable (String) async -> Void = { await ahead.paused(heard: $0, target: target) }
            if let model {
                Task { await model.warmUp() }
            }
            (heard, stopped) = try await record(
                settings, onPause: model != nil && settings.dictation.tidyAhead ? onPause : nil,
                onSpeech: { await ahead.resumed() })
        }
        Console.write("Heard:\n\(heard)\n\n")
        let (words, pressesEnter) = PressEnter.split(heard)

        let started = ContinuousClock.now
        let tidied = await ahead.tidied(words, for: target)
        let result = tidied.result
        let finished = ContinuousClock.now
        Console.write("Typed:\n\(before ?? "")\(result.text)\(after ?? "")\n\n")
        if pressesEnter {
            Console.write("Then presses Return.\n\n")
        }
        if let problem = result.problem {
            Console.error("Typed what was heard: \(problem)")
        }
        if settings.dictation.formattedLists, let html = DictationFormatting.html(for: result.text) {
            Console.write("Formatted:\n\(html)\n\n")
        }
        func since(_ instant: ContinuousClock.Instant) -> String {
            DisplayFormat.latency(milliseconds: (finished - instant).inSeconds * 1000)
        }
        var details: [String]
        if let stopped {
            details = ["typed \(since(stopped)) after stopping", tidied.outcome.description]
        } else {
            details = ["tidied in \(since(started))"]
        }
        if let usage = result.usage, let price = settings.prices.models[settings.dictation.model.model] {
            details.append("\(usage.promptTokens) tokens in, \(usage.outputTokens) out")
            details.append(DisplayFormat.preciseCost(price.cost(of: usage)))
        }
        Console.error(details.joined(separator: ", "))
    }

    /// What was heard, and when the recording was stopped.
    private func record(
        _ settings: Settings, onPause: (@Sendable (String) async -> Void)?,
        onSpeech: @escaping @Sendable () async -> Void
    ) async throws -> (String, ContinuousClock.Instant) {
        let source: any AudioCaptureSource
        var length: Duration?
        if let file {
            let replay = try ReplaySource(
                url: URL(fileURLWithPath: ListenerPaths.current.expandingTilde(file)), speaker: .me, speed: speed)
            source = replay
            length = .seconds(Double(replay.audio.frameCount) / Double(replay.audio.sampleRate) / speed)
        } else {
            source = LiveAudioSources.dictationMicrophone(settings: settings.dictation)
        }
        let parakeet = ParakeetSpeechProvider()
        if settings.dictation.recognizer == "parakeet" {
            Console.error("Loading Parakeet Ultra…")
            try await parakeet.prepare()
        }
        let speech = try DictationSpeech.provider(settings: settings, parakeet: parakeet)
        let recorder = DictationRecorder(source: source, speech: speech)
        let info = try await recorder.start(onLevel: { _ in }, onPause: onPause, onSpeech: onSpeech)
        if let length {
            Console.error("Dictating \(info.device)…")
            try await Task.sleep(for: length)
        } else {
            Console.error("Listening on \(info.device). Press Return to stop.")
            for await _ in Console.typedLines() {
                break
            }
        }
        let stopped = ContinuousClock.now
        let heard = await recorder.finish()
        let settled = (ContinuousClock.now - stopped).inSeconds * 1000
        Console.error("Speech settled \(DisplayFormat.latency(milliseconds: settled)) after stopping")
        if let problem = heard.problem {
            Console.error("Speech recognition stopped early: \(problem)")
        }
        return (heard.text, stopped)
    }
}
