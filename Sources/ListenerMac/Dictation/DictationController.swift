import AppKit
import ListenerCore
import Observation

/// Dictation into any app: fn twice starts it, fn once more stops it, and Escape throws
/// it away. The words go through on-device speech recognition from the Mac's own
/// microphone, are tidied by Claude for the app in front, and are pasted at the cursor,
/// followed by Return when they end with "press enter".
/// Names and terms the user then corrects are learned for next time. Calls have the
/// microphone to themselves, so dictation is off during one.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case listening
        /// Settling the speech, tidying it and pasting it.
        case working
        /// A short note shown instead of typing, e.g. that nothing was heard.
        case note(String)
        /// A word just learned from a correction, which the capsule offers to undo.
        case learned(String)
    }

    /// Past this, dictation stops by itself and types what it has.
    static let maxLength: Duration = .seconds(600)
    static let noteDuration: Duration = .seconds(3)
    /// Long enough to read the word and reach Undo.
    static let learnedDuration: Duration = .seconds(6)
    /// Reading the cursor's surroundings takes an app a few milliseconds. One that takes
    /// this long is struggling, and is not asked again at every pause.
    static let slowTargetRead: Duration = .milliseconds(50)

    private(set) var phase = Phase.idle
    /// How loud the microphone is, from 0 to 1, while listening.
    private(set) var level = 0.0
    /// The last text dictation typed, in memory only, for pasting again from the menu.
    @ObservationIgnored private var lastPaste: TextInserter.Paste?

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let isCallRunning: () -> Bool
    @ObservationIgnored private var monitor: FnKeyMonitor?
    @ObservationIgnored private var settings: Settings
    @ObservationIgnored private var recorder: DictationRecorder?
    @ObservationIgnored private var ahead: TidyAhead?
    @ObservationIgnored private var isTargetSlowToRead = false
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lengthLimit: Task<Void, Never>?
    @ObservationIgnored private var noteTimer: Task<Void, Never>?
    /// Bumped by every start and cancel, so work for an earlier dictation stops short.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var speech: (key: String, provider: any SpeechToTextProvider)?
    /// Loaded at launch and kept, so dictation never waits for its model.
    @ObservationIgnored private let parakeet = ParakeetSpeechProvider()
    @ObservationIgnored private var model: (any LanguageModelProvider)?
    @ObservationIgnored private let watcher = CorrectionWatcher()
    @ObservationIgnored private let sounds = DictationSounds()
    /// Read again at each start, so words removed from the file by hand stay forgotten.
    @ObservationIgnored private var dictionary = LearnedDictionary()
    /// What the capsule offers to undo, and whether its word was in the dictionary before.
    @ObservationIgnored private var lastLearned: (correction: CorrectionFinder.Correction, wasKnown: Bool)?
    /// When this dictation began listening, for the words-per-minute stats.
    @ObservationIgnored private var listeningSince = ContinuousClock.now

    init(environment: AppEnvironment, isCallRunning: @escaping () -> Bool) {
        self.environment = environment
        self.isCallRunning = isCallRunning
        settings = environment.launchSettings.settings
        guard settings.dictation.enabled else {
            return
        }
        let monitor = FnKeyMonitor { [weak self] signal in
            self?.handle(signal)
        }
        monitor.onStart = { [weak self] in
            self?.onWatchingFn?()
        }
        monitor.start()
        self.monitor = monitor
        if settings.dictation.recognizer == "parakeet" {
            Task.detached(priority: .utility) { [parakeet] in
                do {
                    try await parakeet.prepare()
                } catch {
                    Log.dictation.error("Parakeet could not load: \(ErrorText.describe(error), privacy: .public)")
                }
            }
        }
    }

    /// dictation.enabled was on at launch.
    var isEnabled: Bool { monitor != nil }
    /// fn is being watched, so dictation can start from the keyboard.
    var isWatchingFn: Bool { monitor?.isRunning ?? false }
    /// Called when fn starts being watched after launch, once permission is granted.
    @ObservationIgnored var onWatchingFn: (() -> Void)?
    var isActive: Bool { phase == .listening || phase == .working }

    /// The menu's Start and Stop.
    func toggle() {
        if phase == .listening {
            stop()
        } else {
            start()
        }
    }

    func handle(_ signal: FnKeyMonitor.Signal) {
        switch signal {
        case .tap(.double) where !isActive:
            start()
        case .tap(.single) where phase == .listening, .tap(.hold) where phase == .listening:
            monitor?.actedOnTap()
            stop()
        case .escape where isActive, .tap(.doubleWithdrawn) where phase == .listening:
            cancel()
        default:
            break
        }
    }

    func start() {
        guard !isActive else {
            return
        }
        if isCallRunning() {
            show("Dictation is off during calls.")
            return
        }
        settings = (try? environment.loadSettings().settings) ?? settings
        watcher.stop()
        dictionary = loadDictionary()
        let speech: any SpeechToTextProvider
        do {
            speech = try speechProvider()
        } catch {
            show(ErrorText.describe(error))
            return
        }
        generation += 1
        let generation = generation
        noteTimer?.cancel()
        phase = .listening
        listeningSince = .now
        level = 0
        play(.start)

        let recorder = DictationRecorder(
            source: LiveAudioSources.dictationMicrophone(settings: settings.dictation), speech: speech)
        self.recorder = recorder
        let model = settings.dictation.tidy ? languageModel() : nil
        let ahead = TidyAhead(
            tidier: DictationTidier(
                model: model, settings: settings.dictation, aboutMe: settings.answers.context,
                learned: dictionary.promptTerms))
        self.ahead = ahead
        let onLevel: @Sendable (Double) -> Void = { [weak self] dbfs in
            Task { @MainActor in
                self?.hear(dbfs, generation: generation)
            }
        }
        isTargetSlowToRead = false
        let onPause: @Sendable (String) async -> Void = { [weak self] heard in
            if let target = await self?.targetAtPause(generation: generation) {
                await ahead.paused(heard: heard, target: target)
            }
        }
        let tidiesAhead = model != nil && settings.dictation.tidyAhead
        starting = Task {
            do {
                let info = try await recorder.start(
                    onLevel: onLevel, onPause: tidiesAhead ? onPause : nil, onSpeech: { await ahead.resumed() })
                Log.dictation.info("Dictating from \(info.device, privacy: .private)")
            } catch {
                guard generation == self.generation else {
                    return
                }
                // A stop pressed meanwhile has nothing to type; this says why.
                self.generation += 1
                Log.dictation.error("Dictation did not start: \(ErrorText.describe(error), privacy: .public)")
                show("Dictation could not start: \(ErrorText.describe(error))")
            }
        }
        DictationTargets.prepare()
        if let model {
            Task { await model.warmUp() }
        }
        lengthLimit = Task {
            try? await Task.sleep(for: Self.maxLength)
            if !Task.isCancelled, generation == self.generation {
                stop()
            }
        }
    }

    func stop() {
        guard phase == .listening, let recorder, let ahead else {
            return
        }
        let (generation, settings) = (generation, settings)
        let (startedAt, stoppedAt) = (listeningSince, ContinuousClock.now)
        phase = .working
        level = 0
        lengthLimit?.cancel()
        // Off the main actor, so the words settle while the cursor's surroundings are read.
        let settling = Task.detached(priority: .userInitiated) { [starting] in
            await recorder.stopListening()
            await starting?.value
            let heard = await recorder.finish()
            let settledAt = ContinuousClock.now
            return (heard, settledAt, await recorder.firstSoundAt, await recorder.secondsAfterLastWord)
        }
        play(.stop)
        // The connection opened at the start may have closed during a long dictation.
        if settings.dictation.tidy, let model {
            Task { await model.warmUp() }
        }
        // Read now, where the text will be pasted, not where the cursor was at the start.
        let destination = DictationTargets.current()
        let readMs = Int((ContinuousClock.now - stoppedAt).inSeconds * 1000)
        Log.dictation.debug("Read the cursor's surroundings in \(readMs) ms")
        TextInserter.saveClipboard()
        let onCorrections: ([CorrectionFinder.Correction]) -> Void = { [weak self] in self?.learn($0) }
        work = Task {
            let (heard, settledAt, firstSoundAt, secondsAfterLastWord) = await settling.value
            guard generation == self.generation else {
                return
            }
            if let problem = heard.problem {
                Log.dictation.error("Speech recognition stopped early: \(problem, privacy: .public)")
            }
            let (words, pressesEnter) = PressEnter.split(heard.text)
            let tidied = await ahead.tidied(words, for: destination.target, heardAt: settledAt)
            let result = tidied.result
            let typedAt = ContinuousClock.now
            guard generation == self.generation else {
                return
            }
            if let problem = result.problem {
                // The next dictation reads the key again, in case it was the problem.
                model = nil
                Log.dictation.error("Typed the words as heard: \(problem, privacy: .public)")
            }
            let timings = DictationTimings(
                microphone: firstSoundAt.map { $0 - startedAt }, secondsAfterLastWord: secondsAfterLastWord,
                settled: settledAt - stoppedAt, typed: typedAt - stoppedAt, outcome: tidied.outcome)
            log(words: words, pressesEnter: pressesEnter, timings: timings, cost: cost(of: result))
            guard !result.text.isEmpty else {
                if pressesEnter {
                    TextInserter.pressReturn(in: destination.app)
                    finish(generation)
                } else {
                    show(heard.problem == nil ? "No words were heard." : "Speech recognition failed.")
                }
                return
            }
            let paste = TextInserter.Paste(
                result.text, formattingLists: settings.dictation.formattedLists, font: destination.font)
            lastPaste = paste
            let outcome = TextInserter.insert(paste, sendingIn: pressesEnter ? destination.app : nil)
            recordStats(paste.text, spoken: stoppedAt - startedAt, in: destination.target, cost: cost(of: result))
            switch outcome {
            case .pasted:
                finish(generation)
                if settings.dictation.learnWords, let field = destination.field, let cursor = destination.cursor {
                    watcher.watch(field, at: cursor, typed: paste.text, onCorrections: onCorrections)
                }
            case .copied:
                show("Copied. Allow Listener in Accessibility to have it pasted for you.")
            }
        }
    }

    /// Where the cursor is at a pause, for tidying ahead. The stop checks it is still
    /// there. Nil when the dictation is over or the app in front is slow to say.
    private func targetAtPause(generation: Int) -> DictationTarget? {
        guard generation == self.generation, !isTargetSlowToRead else {
            return nil
        }
        let began = ContinuousClock.now
        let target = DictationTargets.current().target
        isTargetSlowToRead = ContinuousClock.now - began > Self.slowTargetRead
        return target
    }

    /// Escape: nothing is typed.
    func cancel() {
        guard isActive else {
            return
        }
        let stage = phase == .listening ? "listening" : "tidying"
        Log.dictation.info("Dictation cancelled while \(stage, privacy: .public)")
        generation += 1
        lengthLimit?.cancel()
        work?.cancel()
        if let recorder {
            let (starting, ahead) = (starting, ahead)
            Task {
                await recorder.stopListening()
                await starting?.value
                await recorder.cancel()
                await ahead?.cancel()
            }
        }
        recorder = nil
        phase = .idle
        level = 0
    }

    var hasLastDictation: Bool { lastPaste != nil }

    /// Takes back what the capsule just said was learned.
    func undoLearned() {
        guard case .learned = phase, let lastLearned else {
            return
        }
        dictionary = loadDictionary()
        dictionary.unlearn(lastLearned.correction, wasKnown: lastLearned.wasKnown)
        saveDictionary()
        noteTimer?.cancel()
        phase = .idle
    }

    /// Opens dictionary.txt, creating it if dictation has learned nothing yet.
    func openDictionary() {
        let file = environment.paths.dictionaryFile
        if !FileManager.default.fileExists(atPath: file.path) {
            saveDictionary()
        }
        NSWorkspace.shared.open(file)
    }

    private func learn(_ corrections: [CorrectionFinder.Correction]) {
        let known = loadDictionary()
        dictionary = known
        let new = corrections.filter { dictionary.learn($0) }
        guard let last = new.last else {
            return
        }
        saveDictionary()
        Log.dictation.info("Learned \(new.count) word(s) from a correction")
        guard !isActive else {
            return
        }
        noteTimer?.cancel()
        phase = .learned(last.term)
        lastLearned = (last, known.contains(last.term))
        noteTimer = Task {
            try? await Task.sleep(for: Self.learnedDuration)
            if !Task.isCancelled, phase == .learned(last.term) {
                phase = .idle
            }
        }
    }

    /// Adds the dictation to the counts the main window shows, with the app it went into.
    /// Its words are not kept.
    private func recordStats(_ text: String, spoken: Duration, in target: DictationTarget, cost: Double) {
        let file = environment.paths.dictationStatsFile
        guard var stats = DictationStats.load(from: file) else {
            Log.dictation.error("dictation-stats.json can't be read, so this dictation isn't counted")
            return
        }
        stats.record(
            words: DictationStats.wordCount(text), seconds: spoken.inSeconds, appID: target.bundleID,
            appName: target.appName, cost: cost, at: Date())
        do {
            try stats.save(to: file)
        } catch {
            Log.dictation.error("Could not save the dictation stats: \(ErrorText.describe(error), privacy: .public)")
        }
    }

    private func loadDictionary() -> LearnedDictionary {
        let text = (try? String(contentsOf: environment.paths.dictionaryFile, encoding: .utf8)) ?? ""
        return LearnedDictionary(text: text)
    }

    private func saveDictionary() {
        let file = environment.paths.dictionaryFile
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try dictionary.text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            Log.dictation.error("Could not save the dictionary: \(ErrorText.describe(error), privacy: .public)")
        }
    }

    /// Copies the last dictation again, e.g. when it went to the wrong place.
    func copyLastText() {
        if let lastPaste {
            TextInserter.put(lastPaste, on: NSPasteboard.general)
        }
    }

    private func finish(_ generation: Int) {
        guard generation == self.generation else {
            return
        }
        recorder = nil
        phase = .idle
    }

    private func hear(_ dbfs: Double, generation: Int) {
        guard generation == self.generation, phase == .listening else {
            return
        }
        // Quiet room noise sits near -60 dBFS and close speech near -20.
        level = min(max((dbfs + 55) / 40, 0), 1)
    }

    private func show(_ note: String) {
        Log.dictation.info("Dictation note: \(note, privacy: .public)")
        recorder = nil
        phase = .note(note)
        level = 0
        noteTimer?.cancel()
        noteTimer = Task {
            try? await Task.sleep(for: Self.noteDuration)
            if !Task.isCancelled, phase == .note(note) {
                phase = .idle
            }
        }
    }

    private func play(_ sound: DictationSounds.Sound) {
        if settings.dictation.sounds {
            sounds.play(sound)
        }
    }

    /// One provider per language and recognizer, so models load once and stay loaded.
    private func speechProvider() throws -> any SpeechToTextProvider {
        let key = settings.speech.languageCode + " " + settings.dictation.recognizer
        if let speech, speech.key == key {
            return speech.provider
        }
        let provider = try DictationSpeech.provider(settings: settings, parakeet: parakeet)
        speech = (key, provider)
        return provider
    }

    private func languageModel() -> (any LanguageModelProvider)? {
        if model == nil {
            model = environment.makeLanguageModel()
        }
        return model
    }

    /// What Claude's tidying cost, in dollars, with the tries that came to nothing.
    private func cost(of typed: DictationTidier.Result) -> Double {
        typed.usage.flatMap { settings.prices.models[settings.dictation.model.model]?.cost(of: $0) } ?? 0
    }

    /// Counts and timings only, kept in the log so that speed can be compared over weeks.
    private func log(words: String, pressesEnter: Bool, timings: DictationTimings, cost: Double) {
        let count = DictationTidier.wordCount(words)
        let dollars = String(format: "%.5f", cost)
        let thenReturn = pressesEnter ? " and pressed Return" : ""
        Log.dictation.notice(
            "Dictated \(count) words\(thenReturn, privacy: .public): \(timings.description, privacy: .public), $\(dollars, privacy: .public)"
        )
    }
}
