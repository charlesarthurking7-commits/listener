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
            anywhere: this is for checking what dictation hears, how it tidies it and how long that takes.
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

    @Option(
        help: ArgumentHelp(
            "Dictate every line of the calls in this folder, such as Fixtures, and report how fast and how accurate it was.",
            valueName: "folder"))
    var benchmark: String?

    func validate() throws {
        if [file, text, benchmark].compactMap(\.self).count > 1 {
            throw ValidationError("Give only one of --file, --text and --benchmark.")
        }
        guard speed > 0, speed <= 20 else {
            throw ValidationError("--speed must be more than 0 and at most 20.")
        }
    }

    private var target: DictationTarget {
        DictationTarget(appName: app, windowTitle: window, textBeforeCursor: before, textAfterCursor: after)
    }

    func run() async throws {
        let settings = try options.loadSettings().settings
        let model = settings.dictation.tidy ? SessionFactory.languageModel(StandardSecrets.chain()) : nil
        if let benchmark {
            try await run(benchmark: url(benchmark), settings: settings, model: model)
        } else if let text {
            let started = ContinuousClock.now
            let tidied = await tidyAhead(settings, model).tidied(PressEnter.split(text).text, for: target)
            let took = DisplayFormat.latency(milliseconds: (ContinuousClock.now - started).inSeconds * 1000)
            show(Dictated(heard: text, tidied: tidied), details: "tidied in \(took)", settings: settings)
        } else {
            let speech = try await speechProvider(settings)
            let source: any AudioCaptureSource
            var length: Duration?
            if let file {
                let replay = try ReplaySource(url: url(file), speaker: .me, speed: speed)
                source = replay
                length = .seconds(replay.audio.duration / speed)
            } else {
                source = LiveAudioSources.dictationMicrophone(settings: settings.dictation)
            }
            let (dictated, timings) = try await dictate(
                from: source, for: length, speech: speech, settings: settings, model: model)
            show(dictated, details: timings.description, settings: settings)
        }
    }

    private struct Dictated {
        var heard: String
        var tidied: TidyAhead.Tidied

        func cost(_ settings: Settings) -> Double? {
            tidied.result.usage.flatMap { settings.prices.models[settings.dictation.model.model]?.cost(of: $0) }
        }
    }

    private func show(_ dictated: Dictated, details: String, settings: Settings) {
        let result = dictated.tidied.result
        Console.write("Heard:\n\(dictated.heard)\n\n")
        Console.write("Typed:\n\(before ?? "")\(result.text)\(after ?? "")\n\n")
        if PressEnter.split(dictated.heard).pressesEnter {
            Console.write("Then presses Return.\n\n")
        }
        if let problem = result.problem {
            Console.error("Typed what was heard: \(problem)")
        }
        if settings.dictation.formattedLists, let html = DictationFormatting.html(for: result.text) {
            Console.write("Formatted:\n\(html)\n\n")
        }
        var details = [details]
        if let usage = result.usage, let cost = dictated.cost(settings) {
            details.append("\(usage.promptTokens) tokens in, \(usage.outputTokens) out")
            details.append(DisplayFormat.preciseCost(cost))
        }
        Console.error(details.joined(separator: ", "))
    }

    private func run(benchmark folder: URL, settings: Settings, model: (any LanguageModelProvider)?) async throws {
        let clips = try DictationBenchmark.clips(in: folder)
        let speech = try await speechProvider(settings)
        var runs: [DictationBenchmark.Run] = []
        for (index, clip) in clips.enumerated() {
            let source = try ReplaySource(audio: clip.audio, speaker: .me, name: "line \(index + 1) of \(clips.count)")
            let (dictated, timings) = try await dictate(
                from: source, for: .seconds(clip.audio.duration), speech: speech, settings: settings, model: model)
            let run = DictationBenchmark.Run(
                clip: clip, heard: dictated.heard, typed: dictated.tidied.result.text, timings: timings,
                cost: dictated.cost(settings) ?? 0)
            Console.error("\(timings)\n\(dictated.tidied.result.problem ?? dictated.tidied.result.text)")
            runs.append(run)
        }
        Console.write(DictationBenchmark.report(runs) + "\n")
    }

    private func url(_ path: String) -> URL {
        URL(fileURLWithPath: ListenerPaths.current.expandingTilde(path))
    }

    private func tidyAhead(_ settings: Settings, _ model: (any LanguageModelProvider)?) -> TidyAhead {
        TidyAhead(
            tidier: DictationTidier(model: model, settings: settings.dictation, aboutMe: settings.answers.context))
    }

    private func speechProvider(_ settings: Settings) async throws -> any SpeechToTextProvider {
        let parakeet = ParakeetSpeechProvider()
        if settings.dictation.recognizer == "parakeet" {
            Console.error("Loading Parakeet Ultra…")
            try await parakeet.prepare()
        }
        return try DictationSpeech.provider(settings: settings, parakeet: parakeet)
    }

    /// Dictates for `length`, or until Return is pressed, timed from the stop as in the app.
    private func dictate(
        from source: any AudioCaptureSource, for length: Duration?, speech: any SpeechToTextProvider,
        settings: Settings, model: (any LanguageModelProvider)?
    ) async throws -> (Dictated, DictationTimings) {
        let ahead = tidyAhead(settings, model)
        let onPause: @Sendable (String) async -> Void = { [target] in await ahead.paused(heard: $0, target: target) }
        if let model {
            Task { await model.warmUp() }
        }
        let recorder = DictationRecorder(source: source, speech: speech)
        let started = ContinuousClock.now
        let info = try await recorder.start(
            onLevel: { _ in }, onPause: model != nil && settings.dictation.tidyAhead ? onPause : nil,
            onSpeech: { await ahead.resumed() })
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
        let settled = ContinuousClock.now
        if let problem = heard.problem {
            Console.error("Speech recognition stopped early: \(problem)")
        }
        let tidied = await ahead.tidied(PressEnter.split(heard.text).text, for: target, heardAt: settled)
        let timings = DictationTimings(
            microphone: await recorder.firstSoundAt.map { $0 - started },
            secondsAfterLastWord: await recorder.secondsAfterLastWord, settled: settled - stopped,
            typed: ContinuousClock.now - stopped, outcome: tidied.outcome)
        return (Dictated(heard: heard.text, tidied: tidied), timings)
    }
}
