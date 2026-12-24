import Foundation
import Synchronization
import Testing

@testable import ListenerCore

/// Speech-to-text whose first stream per speaker breaks on the first audio it gets.
final class FlakySpeech: SpeechToTextProvider, Sendable {
    let scripted: ScriptedSpeechToText
    private let broken = Mutex<Set<Speaker>>([])

    init(script: ConversationScript) {
        scripted = ScriptedSpeechToText(script: script)
    }

    var displayName: String { "Flaky" }

    func openStream(for speaker: Speaker) async throws -> any SpeechStream {
        if broken.withLock({ $0.insert(speaker).inserted }) {
            return BrokenStream()
        }
        return try await scripted.openStream(for: speaker)
    }
}

actor BrokenStream: SpeechStream {
    struct Failure: Error {}

    nonisolated let events: AsyncThrowingStream<SpeechEvent, any Error>
    private let continuation: AsyncThrowingStream<SpeechEvent, any Error>.Continuation

    init() {
        (events, continuation) = AsyncThrowingStream.makeStream(of: SpeechEvent.self)
    }

    func send(_ chunk: AudioChunk) async throws {
        throw Failure()
    }

    func finish() async {
        continuation.finish()
    }
}

/// Scripted speech-to-text that holds the finals of `holding` back until the test
/// releases them.
final class HeldFinalsSpeech: SpeechToTextProvider, Sendable {
    let script: ConversationScript
    let holding: Set<Speaker>
    private let streams = Mutex<[HeldFinalsStream]>([])

    init(script: ConversationScript, holding: Set<Speaker> = [.me, .them]) {
        self.script = script
        self.holding = holding
    }

    var displayName: String { "Held finals" }

    func openStream(for speaker: Speaker) async throws -> any SpeechStream {
        let lines = script.lines.filter { $0.speaker == speaker }
        let stream = HeldFinalsStream(
            ScriptRecognizer(lines: lines, finalDelay: 0.3), released: !holding.contains(speaker))
        streams.withLock { $0.append(stream) }
        return stream
    }

    func releaseFinals() async {
        for stream in streams.withLock({ $0 }) {
            await stream.release()
        }
    }
}

actor HeldFinalsStream: SpeechStream {
    nonisolated let events: AsyncThrowingStream<SpeechEvent, any Error>
    private let continuation: AsyncThrowingStream<SpeechEvent, any Error>.Continuation
    private var recognizer: ScriptRecognizer
    private var held: [SpeechEvent] = []
    private var released: Bool
    private var samples = 0

    init(_ recognizer: ScriptRecognizer, released: Bool) {
        (events, continuation) = AsyncThrowingStream.makeStream(of: SpeechEvent.self)
        self.recognizer = recognizer
        self.released = released
    }

    func send(_ chunk: AudioChunk) async throws {
        samples += chunk.samples.count
        deliver(recognizer.advance(to: Double(samples) / 16_000))
    }

    func release() {
        released = true
        deliver(held)
        held = []
    }

    func finish() async {
        released = true
        deliver(held + recognizer.finish(at: Double(samples) / 16_000))
        continuation.finish()
    }

    private func deliver(_ events: [SpeechEvent]) {
        for event in events {
            if event.kind == .final && !released {
                held.append(event)
            } else {
                continuation.yield(event)
            }
        }
    }
}

/// Streams a few words, then fails the way a refusal does.
struct RefusingModel: LanguageModelProvider {
    struct Refusal: Error, CustomStringConvertible {
        var description: String { "refused" }
    }

    var text = "Sure, the account "

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.started(TokenUsage(inputTokens: 1_200)))
            continuation.yield(.text(text))
            continuation.finish(throwing: Refusal())
        }
    }

    func warmUp() async {}
}

/// Reads each prompt and then never writes a word.
final class SilentModel: LanguageModelProvider, Sendable {
    private let reads = Mutex(0)

    /// The prompts the session has been told were read.
    var readCount: Int { reads.withLock { $0 } }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let events = Mutex([ModelEvent.started(TokenUsage(inputTokens: 1_200))])
        return AsyncThrowingStream {
            if let event = events.withLock({ $0.popLast() }) {
                return event
            }
            // Asked for more, so the session has taken in what came before.
            self.reads.withLock { $0 += 1 }
            try await Task.sleep(for: .seconds(3600))
            return nil
        }
    }

    func warmUp() async {}
}

final class CallSessionTests {
    private let root: URL

    init() throws {
        root = try temporaryDirectory("session")
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private struct Setup {
        var session: CallSession
        var sources: [Speaker: ReplaySource]
        var recorder: EventRecorder
        var recording: Task<Void, Never>

        /// Plays the whole call, then stops it.
        func run() async throws {
            try await session.start()
            await waitForReplay(sources)
            await stop()
        }

        /// Stops the session and waits until the recorder has every event.
        func stop() async {
            await session.stop()
            await recording.value
        }
    }

    /// Given `sources`, the session captures from them instead of replaying the script,
    /// which still drives the scripted speech-to-text.
    private func setUp(
        script: ConversationScript = tradeScript, seconds: Double = 11, pacing: ReplaySource.Pacing = .unpaced,
        sources: [Speaker: any AudioCaptureSource]? = nil, speech: (any SpeechToTextProvider)? = nil,
        model: (any LanguageModelProvider)? = tradeModel(), call: CallContext = .none,
        screen: (any ScreenCamera)? = nil, configure: (inout Settings) -> Void = { _ in }
    ) throws -> Setup {
        var settings = sessionSettings(directory: root)
        configure(&settings)
        let replay = sources == nil ? try scriptSources(script, seconds: seconds, pacing: pacing) : [:]
        let session = CallSession(
            settings: settings,
            components: SessionComponents(
                sources: sources ?? replay, speech: speech ?? ScriptedSpeechToText(script: script),
                languageModel: model, screen: screen),
            call: call)
        let recorder = EventRecorder()
        return Setup(session: session, sources: replay, recorder: recorder, recording: recorder.record(session))
    }

    /// Them asks one question, played at 8x with drafts ahead on.
    private func draftSetUp(model: ScriptedLanguageModel, screen: (any ScreenCamera)? = nil) throws -> Setup {
        let script = ConversationScript(
            title: "draft", lines: [.init(speaker: .them, start: 0.5, end: 1.5, text: "Are the fills in?")])
        return try setUp(script: script, seconds: 4, pacing: .realTime(speed: 8), model: model, screen: screen) {
            $0.answers.draftAhead = true
        }
    }

    @Test func aSourceThatCannotStartStopsTheOthersAndLeavesNothingBehind() async throws {
        let me = FakeSource(.me)
        let them = FakeSource(.them, fails: true)
        let setup = try setUp(sources: [.me: me, .them: them], model: nil)

        await #expect(throws: FakeSource.Failure()) {
            try await setup.session.start()
        }
        #expect(me.stops == 1 && them.stops == 0)
        #expect(await !setup.session.isRunning)
        #expect(await setup.session.directory == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

        await setup.stop()
        #expect(setup.recorder.all == [.stopped(directory: nil)])
    }

    @Test func startingTwiceAndStoppingTwiceAreHarmless() async throws {
        let me = FakeSource(.me)
        let setup = try setUp(sources: [.me: me], model: nil)
        let session = setup.session

        try await session.start()
        try await session.start()
        #expect(me.starts == 1)
        async let first: Void = session.stop()
        async let second: Void = session.stop()
        _ = await (first, second)
        await setup.stop()
        #expect(me.stops == 1)
        #expect(setup.recorder.stoppedDirectories.count == 1)
        try await session.start()
        #expect(me.starts == 1)
    }

    @Test func stopDuringStartWaitsForStartThenStops() async throws {
        let me = FakeSource(.me, startDelay: .milliseconds(200))
        let setup = try setUp(sources: [.me: me], model: nil)
        let session = setup.session

        let starting = Task { try await session.start() }
        try await Task.sleep(for: .milliseconds(50))
        await session.stop()
        try await starting.value
        await setup.recording.value
        #expect(me.stops == 1)
        #expect(await !session.isRunning)
        #expect(
            setup.recorder.all.first
                == .started(channels: [
                    ChannelInfo(speaker: .me, backend: "fake", device: "none", nativeFormat: "16 kHz")
                ]))
        #expect(setup.recorder.stoppedDirectories.count == 1)
    }

    @Test func theCallIsSavedBeforeItsSummaryIsWritten() async throws {
        // A summary takes a minute or more. The next call must not wait for it, and the
        // record says one is still due in case the app quits before it is written.
        let setup = try setUp(model: tradeModel(firstTokenDelay: .milliseconds(500)))
        try await setup.session.start()
        await waitForReplay(setup.sources)
        let stopping = Task { await setup.session.stop() }

        #expect(await eventually { setup.recorder.stoppedDirectories.count == 1 })
        #expect(!setup.recorder.all.contains { if case .summaryFinished = $0 { true } else { false } })
        let directory = URL(fileURLWithPath: try #require(setup.recorder.stoppedDirectories.first ?? nil))
        #expect(try SessionStore.readRecord(in: directory).summaryDue == true)

        await stopping.value
        await setup.recording.value
        let events = setup.recorder.all
        let stopped = try #require(events.firstIndex { if case .stopped = $0 { true } else { false } })
        #expect(events.firstIndex(of: .summaryStarted).map { $0 > stopped } == true)
        let record = try SessionStore.readRecord(in: directory)
        #expect(record.summaryDue == nil && record.summaryFile == "summary.md")
    }

    @Test func aFailedSummaryIsNotShownAsBeingWritten() async throws {
        let model = ScriptedLanguageModel(firstTokenDelay: .milliseconds(500), tokenInterval: .zero) { _ in
            throw URLError(.timedOut)
        }
        let setup = try setUp(model: model)
        try await setup.session.start()
        await waitForReplay(setup.sources)
        let stopping = Task { await setup.session.stop() }

        #expect(await eventually { setup.recorder.all.contains(.summaryStarted) })
        let directory = URL(fileURLWithPath: try #require(setup.recorder.stoppedDirectories.first ?? nil))
        let root = directory.deletingLastPathComponent()
        #expect(CallLibrary.calls(in: root).map(\.writingSummary) == [true])

        await stopping.value
        await setup.recording.value
        #expect(setup.recorder.all.contains(.summaryFinished(markdownFile: nil)))
        #expect(CallLibrary.calls(in: root).map(\.writingSummary) == [false])
        #expect(SessionSummarizer.due(in: root).count == 1)
    }

    @Test func hotkeysOutsideACallAreIgnored() async throws {
        let model = tradeModel()
        let setup = try setUp(model: model)
        await setup.session.requestAnswer(.quick)
        await setup.session.cancelAnswer()
        try await setup.run()
        await setup.session.requestAnswer(.deep)
        await setup.session.cancelAnswer()
        // Only the summary asked the model anything.
        #expect(model.requests.count == 1)
        #expect(!setup.recorder.all.contains { if case .answerStarted = $0 { return true } else { return false } })
    }

    @Test func aChannelOfDigitalSilenceGetsOnePermissionWarning() async throws {
        let silentMe = ConversationScript(
            title: "monologue", lines: [.init(speaker: .them, start: 1, end: 3, text: "Hello?")])
        let setup = try setUp(script: silentMe, seconds: 31, model: nil)
        try await setup.run()
        let warnings = setup.recorder.warnings
        #expect(warnings.count == 1)
        #expect(warnings.first?.hasPrefix("Me has been digital silence for 30 s: check Microphone permission") == true)
    }

    /// System audio is exact zeros whenever nothing plays, as before the other side
    /// joins, so only a silence while the call plays points at the permission.
    @Test func aSilentThemChannelOnlyBlamesThePermissionIfTheCallIsPlaying() async throws {
        let silentThem = ConversationScript(
            title: "waiting", lines: [.init(speaker: .me, start: 1, end: 3, text: "Are you there?")])
        let setup = try setUp(script: silentThem, seconds: 31, model: nil)
        try await setup.run()
        #expect(
            setup.recorder.warnings == [
                "Them has been digital silence for 30 s. If the call's audio is already playing, check System "
                    + "Audio Recording permission (System Settings > Privacy & Security > Screen & System Audio "
                    + "Recording)."
            ])
    }

    /// The detector only reports speech once it has heard 150 ms of it, so a pause just
    /// under the silence threshold looks, for that long, like one just over it.
    @Test func aPauseJustShortOfTheSilenceKeepsOneTurn() async throws {
        let script = ConversationScript(
            title: "pause",
            lines: [
                .init(speaker: .them, start: 1.0, end: 2.0, text: "Which accounts"),
                .init(speaker: .them, start: 2.65, end: 3.5, text: "were affected?"),
            ])
        let setup = try setUp(script: script, seconds: 5, model: nil)
        try await setup.run()
        #expect(await setup.session.transcript.turns.map(\.text) == ["Which accounts were affected?"])
    }

    /// The user types notes while Them answers. The keys on Me are not speech, so Them's
    /// short pauses do not split the answer, and an "Okay." the recogniser makes up from
    /// the keys is dropped rather than kept as something the user said.
    @Test(arguments: [(6.0, -40.0), (8, -35), (10, -30)])
    func typingWhileThemAnswersIsNotSpeech(keysPerSecond: Double, levelDBFS: Double) async throws {
        let script = ConversationScript(
            title: "typing",
            lines: [
                .init(speaker: .them, start: 1.0, end: 3.0, text: "We saw the fills arrive late,"),
                .init(speaker: .them, start: 3.5, end: 5.5, text: "some by thirty seconds."),
                .init(speaker: .me, start: 5.6, end: 5.9, text: "Okay."),
                .init(speaker: .them, start: 6.0, end: 8.0, text: "Can you tell us why?"),
            ])
        let typing = Synth.keystrokes(seconds: 10, perSecond: keysPerSecond, levelDBFS: levelDBFS)
        let sources = [
            Speaker.me: try ReplaySource(
                audio: WAVAudio(sampleRate: 16_000, channelCount: 1, samples: typing), speaker: .me, pacing: .unpaced),
            .them: try ReplaySource(
                audio: scriptAudio(script, speaker: .them, seconds: 10), speaker: .them, pacing: .unpaced),
        ]
        let session = try setUp(script: script, sources: sources, model: nil).session
        try await session.start()
        await waitForReplay(sources)
        await session.stop()

        let turns = await session.transcript.turns
        #expect(turns.map(\.speaker) == [.them])
        #expect(turns.map(\.text) == ["We saw the fills arrive late, some by thirty seconds. Can you tell us why?"])
    }

    @Test func speechToTextErrorsDoNotEndTheCall() async throws {
        let setup = try setUp(speech: FlakySpeech(script: tradeScript))
        try await setup.run()
        #expect(setup.recorder.lastTranscript?.turns.map(\.text) == tradeScript.lines.map(\.text))
        let warnings = setup.recorder.warnings
        for speaker in Speaker.allCases {
            #expect(warnings.contains { $0.hasPrefix("Speech-to-text for \(speaker.rawValue) dropped") })
            #expect(warnings.contains("Speech-to-text for \(speaker.rawValue) is back."))
        }
    }

    @Test func aNewRequestOrEscapeCancelsTheAnswerInFlight() async throws {
        let model = tradeModel(firstTokenDelay: .milliseconds(20), tokenInterval: .milliseconds(30))
        let setup = try setUp(pacing: .realTime(speed: 1), model: model)
        let session = setup.session
        try await session.start()

        await session.requestAnswer(.quick)
        #expect(await eventually { !setup.recorder.answerText(id: 1).isEmpty })
        await session.requestAnswer(.deep)
        #expect(await eventually { await session.answers.count == 2 })
        await session.requestAnswer(.quick)
        await session.cancelAnswer()
        await setup.stop()

        let answers = await session.answers
        #expect(answers.map(\.id) == [1, 2, 3])
        #expect(answers.map(\.error) == [CallSession.cancelledMessage, nil, CallSession.cancelledMessage])
        #expect(answers[0].text == setup.recorder.answerText(id: 1))
        #expect(answers[1].text == tradeAnswer && answers[1].model == AnswerSettings().deep.model)
        #expect(setup.recorder.failedAnswers.map(\.id) == [1, 3])
        #expect(setup.recorder.all.contains(.answerStarted(id: 2, tier: .deep, model: AnswerSettings().deep.model)))
        // Every request that did not run to its end was stopped. The third answer was
        // cancelled at once, so its request may never have been sent.
        #expect(
            await eventually {
                model.cancelledCount >= 1 && model.cancelledCount + model.finishedCount == model.requests.count
            })
        #expect(try SessionStore.readAnswers(in: try #require(await session.directory)) == answers)
    }

    @Test func anAnswerCutShortStillCostsWhatItReadAndWrote() async throws {
        let model = tradeModel(firstTokenDelay: .zero, tokenInterval: .milliseconds(30))
        let setup = try setUp(sources: [.me: FakeSource(.me)], model: model)
        let session = setup.session
        try await session.start()

        // One is stopped with Escape, the next by the end of the call.
        await session.requestAnswer(.quick)
        #expect(await eventually { !setup.recorder.answerText(id: 1).isEmpty })
        await session.cancelAnswer()
        await session.requestAnswer(.quick)
        #expect(await eventually { !setup.recorder.answerText(id: 2).isEmpty })
        await setup.stop()

        let answers = await session.answers
        #expect(answers.map(\.error) == [CallSession.cancelledMessage, CallSession.cancelledMessage])
        for answer in answers {
            #expect(answer.usage == TokenUsage(inputTokens: 1_200, outputTokens: TokenEstimate.tokens(in: answer.text)))
            #expect(answer.cost > 0)
        }
        let directory = try #require(await session.directory)
        #expect(near(try SessionStore.readRecord(in: directory).cost.modelCost, answers[0].cost + answers[1].cost))
    }

    @Test func aDraftNobodyAskedForStillCostsWhatItRead() async throws {
        let model = SilentModel()
        let script = ConversationScript(
            title: "draft", lines: [.init(speaker: .them, start: 0.5, end: 1.5, text: "Are the fills in?")])
        let setup = try setUp(script: script, seconds: 4, model: model) {
            $0.answers.draftAhead = true
            $0.summary.enabled = false
        }
        try await setup.session.start()
        #expect(await eventually { model.readCount == 1 })
        await setup.stop()

        let usage = await setup.session.cost.modelUsage
        #expect(usage == [AnswerSettings().quick.model: TokenUsage(inputTokens: 1_200)])
    }

    @Test(arguments: ["Sure, the account ", ""])
    func aFailedAnswerIsPaidForOnlyIfItWroteSomething(text: String) async throws {
        let setup = try setUp(sources: [.me: FakeSource(.me)], model: RefusingModel(text: text))
        try await setup.session.start()
        await setup.session.requestAnswer(.quick)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()

        let answer = try #require(await setup.session.answers.first)
        #expect(answer.usage?.inputTokens == (text.isEmpty ? nil : 1_200))
        #expect((answer.cost > 0) == !text.isEmpty)
        #expect(await setup.session.cost.modelCost == answer.cost)
    }

    @Test func aFailedAnswerKeepsNoText() async throws {
        let setup = try setUp(pacing: .realTime(speed: 1), model: RefusingModel())
        try await setup.session.start()
        await setup.session.requestAnswer(.quick)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()

        #expect(setup.recorder.answerText(id: 1) == "Sure, the account ")
        #expect(setup.recorder.failedAnswers.map(\.message) == ["refused"])
        let answer = try #require(await setup.session.answers.first)
        #expect(answer.text.isEmpty && answer.error == "refused")
        #expect(answer.latency.hotkeyToFirstToken != nil)
    }

    @Test func aDraftMadeWhenThemFinishesIsShownAtOnce() async throws {
        let model = tradeModel(firstTokenDelay: .zero, tokenInterval: .zero)
        let setup = try draftSetUp(model: model)
        try await setup.session.start()
        await waitForReplay(setup.sources)
        // The session has taken in the draft's last event once its usage is costed.
        #expect(await eventually { await setup.session.cost.modelUsage[AnswerSettings().quick.model] != nil })

        await setup.session.requestAnswer(.quick)
        await setup.stop()

        #expect(model.requests.count == 2)
        #expect(model.requests[0].userText.contains("Them: Are the fills in?"))
        let answer = try #require(setup.recorder.finishedAnswers.first)
        #expect(answer.fromDraft && answer.text == tradeAnswer)
        #expect(setup.recorder.answerText(id: 1) == tradeAnswer)
        #expect((answer.latency.hotkeyToAccepted ?? 0) < 0)
        #expect(answer.latency.hotkeyToFirstToken == 0 && answer.latency.hotkeyToDone == 0)
        #expect(answer.latency.endOfSpeechToFirstToken == answer.latency.endOfSpeechToHotkey)
        #expect(answer.cost > 0)
    }

    @Test func aDraftStillStreamingIsShownAndCarriesOn() async throws {
        let model = tradeModel(firstTokenDelay: .milliseconds(100), tokenInterval: .milliseconds(20))
        let setup = try draftSetUp(model: model)
        try await setup.session.start()
        #expect(await eventually { model.requests.count == 1 })

        await setup.session.requestAnswer(.quick)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()

        let answer = try #require(setup.recorder.finishedAnswers.first)
        #expect(answer.fromDraft && answer.text == tradeAnswer)
        #expect(setup.recorder.answerText(id: 1) == tradeAnswer)
        // The draft's response can begin just after the hotkey, but always before its words.
        #expect((answer.latency.hotkeyToAccepted ?? .infinity) <= (answer.latency.hotkeyToFirstToken ?? 0))
        #expect((answer.latency.hotkeyToFirstToken ?? -1) >= 0)
        #expect((answer.latency.hotkeyToDone ?? 0) > 0)
        #expect(model.requests.count == 2)
    }

    @Test func aDraftIsDroppedOnceSomethingNewIsSaid() async throws {
        let script = ConversationScript(
            title: "draft",
            lines: [
                .init(speaker: .them, start: 0.5, end: 1.5, text: "Are the fills in?"),
                .init(speaker: .me, start: 3.0, end: 3.5, text: "Let me look."),
            ])
        // Me's line is held back until the draft is out: under load Them's turn can
        // otherwise close after it, and a draft that already has it is rightly kept.
        let speech = HeldFinalsSpeech(script: script, holding: [.me])
        let model = tradeModel(firstTokenDelay: .zero, tokenInterval: .zero)
        let setup = try setUp(
            script: script, seconds: 5, pacing: .realTime(speed: 8), speech: speech, model: model
        ) {
            $0.answers.draftAhead = true
        }
        try await setup.session.start()
        #expect(await eventually { model.requests.count == 1 })
        await waitForReplay(setup.sources)
        await speech.releaseFinals()
        #expect(await eventually { await setup.session.transcript.turns.count == 2 })

        await setup.session.requestAnswer(.quick)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()

        let answer = try #require(setup.recorder.finishedAnswers.first)
        #expect(!answer.fromDraft)
        #expect(model.requests.count == 3)
        // The draft may show Me's line as still being said, but not as a turn.
        #expect(!model.requests[0].userText.contains("] Me: Let me look."))
        #expect(model.requests[1].userText.contains("Me: Let me look."))
    }

    @Test func aCrashMidCallStillLeavesTheTurnBeingSpokenOnDisk() async throws {
        // Them is still talking when the app dies: their first sentence is final, the
        // turn it starts is still open.
        let script = ConversationScript(
            title: "open",
            lines: [
                .init(speaker: .them, start: 1, end: 2, text: "We reran the batch."),
                .init(speaker: .them, start: 2.3, end: 4.9, text: "Can you check it finished?"),
            ])
        let setup = try setUp(script: script, seconds: 5)
        try await setup.session.start()
        await waitForReplay(setup.sources)
        let directory = try #require(await setup.session.directory)
        #expect(await eventually { (try? SessionStore.readTurns(in: directory))?.first?.text == "We reran the batch." })
        let transcript = directory.appendingPathComponent(SessionStore.transcriptFile)
        #expect(try String(contentsOf: transcript, encoding: .utf8).isEmpty)

        await setup.stop()
        #expect(
            try SessionStore.readTurns(in: directory).map(\.text) == ["We reran the batch. Can you check it finished?"])
        #expect(
            !FileManager.default.fileExists(atPath: directory.appendingPathComponent(SessionStore.openTurnsFile).path))
    }

    @Test func speechThatHasNotFinishedByStopIsReported() async throws {
        // A recogniser far behind (a loaded Mac) is cut off at Stop; its last words may be lost.
        final class Stuck: SpeechToTextProvider, SpeechStream, @unchecked Sendable {
            let displayName = "stuck"
            let (events, continuation) = AsyncThrowingStream.makeStream(of: SpeechEvent.self)
            func openStream(for speaker: Speaker) async throws -> any SpeechStream { self }
            func send(_ chunk: AudioChunk) async throws {}
            func finish() async {}
        }
        let setup = try setUp(sources: [.me: FakeSource(.me)], speech: Stuck(), model: nil)
        try await setup.session.start()
        await setup.stop()
        #expect(setup.recorder.warnings.contains { $0.hasPrefix("Speech-to-text hadn't finished") })
    }

    @Test func aRejectedKeyIsReportedAtStartNotAtTheFirstHotkey() async throws {
        struct RejectedKey: LanguageModelProvider {
            func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
                AsyncThrowingStream { $0.finish(throwing: CancellationError()) }
            }

            func warmUp() async {}

            func check(models: [String]) async -> String? {
                "The Anthropic API key was rejected."
            }
        }
        let setup = try setUp(sources: [.me: FakeSource(.me)], model: RejectedKey())
        try await setup.session.start()
        #expect(await eventually { setup.recorder.warnings == ["The Anthropic API key was rejected."] })
        await setup.stop()
    }

    @Test func aCallWithDocumentsCachesItsPromptsAtStart() async throws {
        let model = tradeModel(firstTokenDelay: .zero, tokenInterval: .zero)
        let call = CallContext(
            callType: "Work call", documents: [CallContext.Document(name: "runbook.pdf", text: "Restart the bridge.")])
        let setup = try setUp(sources: [.me: FakeSource(.me)], model: model, call: call)
        try await setup.session.start()
        #expect(await eventually { await setup.session.cost.modelUsage.count == 2 })
        await setup.stop()

        let warmUps = model.requests.filter { $0.userText.contains("only loads the prompt cache") }
        let warmedModels = [AnswerSettings().quick.model, AnswerSettings().deep.model]
        #expect(warmUps.map(\.settings.model).sorted() == warmedModels.sorted())
        #expect(warmUps.allSatisfy { $0.cacheSystem && $0.system.contains("<document name=\"runbook.pdf\">") })
    }

    @Test func aCallWithoutDocumentsSendsNoWarmUps() async throws {
        let model = tradeModel(firstTokenDelay: .zero, tokenInterval: .zero)
        let setup = try setUp(model: model)
        try await setup.run()
        #expect(!model.requests.contains { $0.userText.contains("only loads the prompt cache") })
    }

    @Test func aCachedPromptIsRefreshedBeforeItExpires() {
        let now = ContinuousClock.now
        #expect(CallSession.needsCaching(sentAt: nil, now: now))
        #expect(!CallSession.needsCaching(sentAt: now - .seconds(200), now: now))
        #expect(CallSession.needsCaching(sentAt: now - CallSession.cacheRefreshAfter, now: now))
    }

    @Test func aRecapNeverUsesTheDraft() async throws {
        let model = tradeModel(firstTokenDelay: .zero, tokenInterval: .zero)
        let setup = try draftSetUp(model: model)
        try await setup.session.start()
        await waitForReplay(setup.sources)
        #expect(await eventually { model.requests.count == 1 })

        await setup.session.requestAnswer(.recap)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()

        let answer = try #require(setup.recorder.finishedAnswers.first)
        #expect(answer.tier == .recap && !answer.fromDraft && answer.model == AnswerSettings().recap.model)
        #expect(model.requests[1].userText.hasSuffix("Recap the call so far."))
    }

    @Test func aFinalThatArrivesAfterTheHotkeyIsRecordedLate() async throws {
        let script = ConversationScript(
            title: "slow", lines: [.init(speaker: .them, start: 0.5, end: 1.0, text: "Quick question?")])
        let speech = HeldFinalsSpeech(script: script)
        let model = tradeModel()
        let setup = try setUp(script: script, seconds: 3, pacing: .realTime(speed: 4), speech: speech, model: model)
        let session = setup.session
        let started = ContinuousClock.now
        try await session.start()
        #expect(await eventually { await session.endOfSpeech != nil })
        await session.requestAnswer(.quick)
        #expect(await eventually { await session.answers.count == 1 })
        await speech.releaseFinals()
        #expect(await eventually { await session.transcript.turns.count == 1 })
        await setup.stop()

        let shown = try #require(setup.recorder.finishedAnswers.first)
        #expect(shown.latency.finalToHotkey == nil)
        let speechToHotkey = try #require(shown.latency.endOfSpeechToHotkey)
        #expect(speechToHotkey >= 0 && speechToHotkey < started.duration(to: .now).inSeconds * 1_000)

        let saved = try SessionStore.readRecord(in: try #require(await session.directory))
        let late = try #require(saved.answers.first?.latency.finalToHotkey)
        #expect(late < 0)
        // Asked from the interim text, since there was no final yet.
        let request = try #require(model.requests.first)
        #expect(request.userText.contains("Them: Quick question?"))
    }

    @Test func waitingWithADeadlineReportsWhichCameFirst() async {
        #expect(await finishes(within: .seconds(5)) {})
        let slow = await finishes(within: .milliseconds(20)) {
            try? await Task.sleep(for: .seconds(1))
        }
        #expect(!slow)
    }

    @Test func skippingSilenceSendsOnlySpeechAndItsMargins() async throws {
        let script = ConversationScript(
            title: "one line", lines: [.init(speaker: .them, start: 2.0, end: 3.0, text: "Just this.")])
        let setup = try setUp(script: script, seconds: 10, model: nil) { $0.speech.skipSilence = true }
        try await setup.run()
        let seconds = await setup.session.cost.speechSeconds
        #expect((seconds["Them"] ?? 0) > 2.2 && (seconds["Them"] ?? 0) < 2.6)
        #expect((seconds["Me"] ?? 0) == 0)
    }

    /// The lid closed for an hour during a call. Speech-to-text gets a short pause, enough
    /// to finalise what was said before, not an hour of silence to get through first, and
    /// what is said after the wake is still placed an hour into the call.
    @Test func anHourAsleepIsAShortPauseAndKeepsTheCallsTimes() async throws {
        // The scripted recogniser goes by the audio it is sent: two seconds before the
        // sleep, the pause, then the audio after the wake.
        let script = ConversationScript(
            title: "lid closed",
            lines: [
                .init(speaker: .them, start: 0.5, end: 1.8, text: "Before the lid closed."),
                .init(speaker: .them, start: 4.5, end: 5.5, text: "After it opened again."),
            ])
        let them = FeedSource(speaker: .them)
        let session = try setUp(script: script, sources: [.them: them], model: nil).session
        try await session.start()

        them.deliver(Synth.track(seconds: 2, bursts: [0.5...1.8], frequency: 200, amplitude: 0.2), endingAt: 2)
        them.tick(at: 3602)
        #expect(await eventually { await session.transcript.turns.count == 1 })
        them.deliver(Synth.track(seconds: 2, bursts: [0.5...1.5], frequency: 200, amplitude: 0.2), endingAt: 3604)
        #expect(await eventually { await session.transcript.turns.count == 2 })
        await session.stop()

        let turns = await session.transcript.turns
        try #require(turns.map(\.text) == script.lines.map(\.text))
        #expect(abs(turns[0].start - 0.5) < 0.05 && abs(turns[0].end - 1.8) < 0.05)
        #expect(abs(turns[1].start - 3602.5) < 0.05 && abs(turns[1].end - 3603.5) < 0.05)
        #expect(try #require(await session.cost.speechSeconds["Them"]) <= 6.1)
    }

    @Test func withoutALanguageModelThereAreNoAnswersOrSummary() async throws {
        let setup = try setUp(model: nil)
        try await setup.session.start()
        await setup.session.requestAnswer(.quick)
        await waitForReplay(setup.sources)
        await setup.stop()
        #expect(setup.recorder.warnings == ["No language model is configured, so answers are off."])
        #expect(!setup.recorder.all.contains(.summaryStarted))
        let directory = try #require(await setup.session.directory)
        #expect(try SessionStore.readTurns(in: directory).count == 5)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("summary.md").path))
    }

    @Test func savesBothChannelsWhenAsked() async throws {
        let setup = try setUp(model: nil) { $0.storage.saveAudio = true }
        try await setup.run()
        let directory = try #require(await setup.session.directory)
        for name in ["me.wav", "them.wav"] {
            let audio = try WAVReader.read(url: directory.appendingPathComponent(name))
            #expect(audio.sampleRate == 16_000 && audio.samples.count == 176_000, "\(name)")
        }
    }

    private func pictures(in request: ModelRequest) -> [PromptImage] {
        request.user.compactMap(\.image)
    }

    /// The requests that asked for an answer, in the order they went out.
    private func answerRequests(_ model: ScriptedLanguageModel) -> [ModelRequest] {
        model.requests.filter(\.isUrgent)
    }

    @Test func onlyAnAnswerAskedWithTheScreenTakesAPicture() async throws {
        let model = tradeModel()
        let camera = ScriptedScreenCamera()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: camera)
        let session = setup.session
        try await session.start()

        await session.requestAnswer(.quick)
        #expect(await eventually { await session.answers.count == 1 })
        #expect(camera.pictureCount == 0)
        await session.requestScreenAnswer(.question)
        #expect(await eventually { await session.answers.count == 2 })
        await session.requestAnswer(.recap)
        #expect(await eventually { await session.answers.count == 3 })
        await setup.stop()

        #expect(camera.pictureCount == 1)
        let requests = answerRequests(model)
        #expect(requests.map { pictures(in: $0) } == [[], [ScriptedScreenCamera.picture], []])
        #expect(requests[1].system == requests[0].system)

        let answers = await session.answers
        #expect(answers.map(\.sawScreen) == [nil, true, nil])
        #expect(answers.map(\.screenAsk) == [nil, .question, nil])
        #expect(answers[0].latency.hotkeyToPicture == nil)
        let pictured = try #require(answers[1].latency.hotkeyToPicture)
        #expect(pictured >= 0 && pictured <= answers[1].latency.hotkeyToFirstToken ?? 0)
        #expect(
            setup.recorder.all.contains(
                .answerStarted(id: 2, tier: .quick, model: AnswerSettings().quick.model, screen: .question)))
        #expect(setup.recorder.warnings.isEmpty)
        #expect(try SessionStore.readAnswers(in: try #require(await session.directory)) == answers)
    }

    @Test func aPictureThatFailsOrTakesTooLongLeavesTheAnswerToTheTranscript() async throws {
        for camera in [
            ScriptedScreenCamera(failing: "Screen Recording access is denied."),
            ScriptedScreenCamera(delay: CallSession.pictureTimeout + .seconds(30)),
        ] {
            let model = tradeModel()
            let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: camera)
            try await setup.session.start()
            await setup.session.requestScreenAnswer(.question)
            #expect(await eventually { await setup.session.answers.count == 1 })
            await setup.stop()

            let answer = try #require(await setup.session.answers.first)
            #expect(answer.text == tradeAnswer && answer.error == nil)
            #expect(answer.sawScreen == nil && answer.screenAsk == .question)
            let request = try #require(answerRequests(model).first)
            #expect(pictures(in: request).isEmpty)
            #expect(request.userText.contains(PromptBuilder.noScreenNote))
            #expect(setup.recorder.warnings.count == 1)
            #expect(setup.recorder.warnings[0].hasPrefix("This answer went without a picture of your screen: "))
        }
    }

    @Test func withoutACameraAScreenAnswerSaysSoAndStillAnswers() async throws {
        let setup = try setUp(pacing: .realTime(speed: 1))
        try await setup.session.start()
        await setup.session.requestScreenAnswer(.question)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()
        #expect(await setup.session.answers.first?.text == tradeAnswer)
        #expect(
            setup.recorder.warnings == [
                "This answer went without a picture of your screen: there is no screen to see here."
            ])
    }

    @Test func aScreenAnswerNeverComesFromADraft() async throws {
        let model = ScriptedLanguageModel(firstTokenDelay: .milliseconds(5), tokenInterval: .zero) { _ in tradeAnswer }
        let camera = ScriptedScreenCamera()
        let setup = try draftSetUp(model: model, screen: camera)
        try await setup.session.start()
        #expect(await eventually { model.finishedCount >= 1 })
        await waitForReplay(setup.sources)
        await setup.session.requestScreenAnswer(.question)
        #expect(await eventually { await setup.session.answers.count == 1 })
        await setup.stop()

        let answer = try #require(await setup.session.answers.first)
        #expect(!answer.fromDraft && answer.sawScreen == true)
        #expect(camera.pictureCount == 1)
    }

    /// Answers by what was asked for: a plan, the solution, or anything else.
    private func taskModel(solutionDelay: Duration = .milliseconds(20)) -> ScriptedLanguageModel {
        ScriptedLanguageModel(firstTokenDelay: .milliseconds(10), tokenInterval: .milliseconds(2)) { request in
            let ask = request.user.last?.text ?? ""
            if ask.contains("Give me the plan") {
                return "1. Join the files."
            }
            if ask.contains("Write the solution") {
                return "```python\ndf = join()\n```"
            }
            return tradeAnswer
        }
    }

    @Test func aPlanIsFollowedByItsSolutionFromTheSamePictureAndBothStayWithTheTask() async throws {
        let model = taskModel()
        let camera = ScriptedScreenCamera()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: camera)
        let session = setup.session
        try await session.start()

        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 2 })
        // One press, one picture: the solution works from the plan's.
        #expect(camera.pictureCount == 1)
        await session.requestScreenAnswer(.question)
        #expect(await eventually { await session.answers.count == 3 })
        await setup.stop()

        let answers = await session.answers
        #expect(answers.map(\.screenAsk) == [.plan, .solution, .question])
        #expect(answers.map(\.text) == ["1. Join the files.", "```python\ndf = join()\n```", tradeAnswer])
        #expect(answers.allSatisfy { $0.sawScreen == true && $0.error == nil })
        #expect(answers[1].model == AnswerSettings().deepScreen.model)

        let requests = answerRequests(model)
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { pictures(in: $0) == [ScriptedScreenCamera.picture] })
        #expect(!requests[0].userText.contains("My plan for the task"))
        #expect(requests[1].userText.contains("My plan for the task on my screen:\n1. Join the files.\n"))
        #expect(requests[2].userText.contains("My plan for the task on my screen:\n1. Join the files.\n"))
        #expect(requests[2].userText.contains("The solution I was given for it:\n```\ndf = join()\n```\n"))
        #expect(
            setup.recorder.all.contains(
                .answerStarted(id: 2, tier: .deep, model: AnswerSettings().deepScreen.model, screen: .solution)))
    }

    @Test func theSolutionIsWrittenInTheBackgroundWhileOtherAnswersComeAndGo() async throws {
        let slowSolution = ScriptedLanguageModel(firstTokenDelay: .milliseconds(10), tokenInterval: .milliseconds(2)) {
            request in
            (request.user.last?.text ?? "").contains("Write the solution")
                ? Array(repeating: "line", count: 150).joined(separator: " ") : tradeAnswer
        }
        let setup = try setUp(pacing: .realTime(speed: 1), model: slowSolution, screen: ScriptedScreenCamera())
        let session = setup.session
        try await session.start()

        await session.requestScreenAnswer(.solution)
        #expect(await eventually { !setup.recorder.answerText(id: 1).isEmpty })
        // Two more answers while it is being written: neither stops it.
        await session.requestScreenAnswer(.question)
        #expect(await eventually { await session.answers.contains { $0.id == 2 } })
        await session.requestAnswer(.quick)
        #expect(await eventually { await session.answers.count == 3 })
        await setup.stop()

        let answers = await session.answers
        #expect(answers.allSatisfy { $0.error == nil })
        let solution = try #require(answers.first { $0.id == 1 })
        #expect(solution.screenAsk == .solution && solution.text.split(separator: " ").count == 150)
        // It was still going when the others finished.
        #expect(answers.map(\.id) == [2, 3, 1])
        #expect(
            try SessionStore.readAnswers(in: try #require(await session.directory)).map(\.id).sorted() == [1, 2, 3])
    }

    @Test func aNewPlanStopsTheSolutionBeingWrittenAndForgetsTheTaskBefore() async throws {
        let model = ScriptedLanguageModel(firstTokenDelay: .milliseconds(10), tokenInterval: .milliseconds(10)) {
            request in
            let ask = request.user.last?.text ?? ""
            if ask.contains("Give me the plan") {
                return "1. Plan."
            }
            return ask.contains("Write the solution")
                ? Array(repeating: "line", count: 400).joined(separator: " ") : tradeAnswer
        }
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: ScriptedScreenCamera())
        let session = setup.session
        try await session.start()

        await session.requestScreenAnswer(.plan)
        #expect(await eventually { !setup.recorder.answerText(id: 2).isEmpty })
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { !setup.recorder.answerText(id: 4).isEmpty })
        await session.requestScreenAnswer(.question)
        #expect(await eventually { await session.answers.contains { $0.id == 5 } })
        await session.cancelAnswer(id: 4)
        await setup.stop()

        let answers = await session.answers.sorted { $0.id < $1.id }
        #expect(answers.map(\.screenAsk) == [.plan, .solution, .plan, .solution, .question])
        #expect(
            answers.map(\.error) == [nil, CallSession.cancelledMessage, nil, CallSession.cancelledMessage, nil])
        // The question knows the second plan, and no solution: the first task's was dropped and
        // the second's was never finished.
        let question = try #require(answerRequests(model).last)
        #expect(question.userText.contains("My plan for the task on my screen:\n1. Plan.\n"))
        #expect(!question.userText.contains("The solution I was given for it"))
    }

    /// A screen that changes: its pictures are numbered, so the order they are sent in shows.
    private final class PagedCamera: ScreenCamera {
        private let taken = Mutex(0)
        private let failing: Set<Int>

        /// `failing` are the numbers of the pictures that cannot be taken.
        init(failing: Set<Int> = []) {
            self.failing = failing
        }

        static func page(_ number: Int) -> PromptImage {
            PromptImage(data: Data("page \(number)".utf8), mediaType: "image/jpeg")
        }

        func picture() async throws -> PromptImage {
            let number = taken.withLock { count in
                count += 1
                return count
            }
            if failing.contains(number) {
                throw ScriptedScreenCamera.Failure(description: "Screen Recording access is denied.")
            }
            return Self.page(number)
        }
    }

    private func pagesKept(_ recorder: EventRecorder) -> [Int] {
        recorder.all.compactMap { event in
            if case .pagesKept(let count) = event {
                return count
            }
            return nil
        }
    }

    @Test func pagesKeptForAPlanGoWithItAndItsSolutionsButNotWithQuestions() async throws {
        let model = taskModel()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera())
        let session = setup.session
        try await session.start()

        await session.keepPage()
        await session.keepPage()
        // Keeping a page sends nothing.
        #expect(answerRequests(model).isEmpty)
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 2 })
        await session.requestScreenAnswer(.question)
        #expect(await eventually { await session.answers.count == 3 })
        await session.requestScreenAnswer(.solution)
        #expect(await eventually { await session.answers.count == 4 })
        await setup.stop()

        let page = PagedCamera.page
        // The plan and its solution share the plan's picture of the screen. A solution asked
        // for again pictures the screen as it is by then, and keeps the plan's as a page:
        // the task may no longer be on the screen.
        #expect(
            answerRequests(model).map { pictures(in: $0) } == [
                [page(1), page(2), page(3)], [page(1), page(2), page(3)], [page(4)],
                [page(1), page(2), page(3), page(5)],
            ])
        let answers = await session.answers.sorted { $0.id < $1.id }
        #expect(answers.map(\.screenAsk) == [.plan, .solution, .question, .solution])
        #expect(answers.map(\.keptPages) == [2, 2, nil, 3])
        #expect(answers.allSatisfy { $0.error == nil })
        #expect(pagesKept(setup.recorder) == [1, 2, 0])
        #expect(setup.recorder.warnings.isEmpty)
        let saved = try SessionStore.readAnswers(in: try #require(await session.directory))
        #expect(saved.sorted { $0.id < $1.id } == answers)
    }

    @Test func aPlanThatIsStoppedHandsItsPagesToTheNextOne() async throws {
        let model = ScriptedLanguageModel(firstTokenDelay: .milliseconds(10), tokenInterval: .milliseconds(10)) { _ in
            Array(repeating: "step", count: 400).joined(separator: " ")
        }
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera())
        let session = setup.session
        try await session.start()

        await session.keepPage()
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { !setup.recorder.answerText(id: 1).isEmpty })
        await session.cancelAnswer()
        #expect(await eventually { pagesKept(setup.recorder) == [1, 0, 1] })
        // A page kept since joins the one handed back, after it.
        await session.keepPage()
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { !setup.recorder.answerText(id: 2).isEmpty })
        #expect(await eventually { pagesKept(setup.recorder) == [1, 0, 1, 2, 0] })
        await setup.stop()
        // Stop ends the second plan too, and by then there is no next one to hand them to.
        #expect(pagesKept(setup.recorder) == [1, 0, 1, 2, 0])

        let page = PagedCamera.page
        #expect(
            answerRequests(model).map { pictures(in: $0) } == [
                [page(1), page(2)], [page(1), page(3), page(4)],
            ])
    }

    @Test func aPlanCarriesOnWhileOtherAnswersComeAndGo() async throws {
        let model = ScriptedLanguageModel(firstTokenDelay: .milliseconds(10), tokenInterval: .milliseconds(2)) {
            request in
            (request.user.last?.text ?? "").contains("Give me the plan")
                ? Array(repeating: "step", count: 200).joined(separator: " ") : tradeAnswer
        }
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera())
        let session = setup.session
        try await session.start()

        await session.keepPage()
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { !setup.recorder.answerText(id: 1).isEmpty })
        // Two answers are asked for while the plan is being written.
        await session.requestAnswer(.quick)
        #expect(await eventually { await session.answers.count == 1 })
        await session.requestScreenAnswer(.question)
        #expect(await eventually { await session.answers.count == 4 })
        await setup.stop()

        let answers = await session.answers
        #expect(answers.map(\.id) == [2, 3, 1, 4])
        #expect(answers.map(\.screenAsk) == [nil, .question, .plan, .solution])
        #expect(answers.allSatisfy { $0.error == nil })
        #expect(answers[2].text.split(separator: " ").count == 200)
        // Its page stayed with it, and went on to the solution.
        #expect(pagesKept(setup.recorder) == [1, 0])
        #expect(answers.map(\.keptPages) == [nil, nil, 1, 1])
    }

    @Test func aPlanBehindTheCardCanStillBeStoppedOrReplaced() async throws {
        let model = ScriptedLanguageModel(firstTokenDelay: .milliseconds(10), tokenInterval: .milliseconds(10)) {
            request in
            (request.user.last?.text ?? "").contains("Give me the plan")
                ? Array(repeating: "step", count: 400).joined(separator: " ") : tradeAnswer
        }
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera())
        let session = setup.session
        try await session.start()

        await session.keepPage()
        await session.requestScreenAnswer(.plan)
        await session.requestAnswer(.quick)
        #expect(await eventually { await session.answers.map(\.id) == [2] })
        await session.cancelAnswer(id: 1)
        #expect(await session.answers.map(\.id) == [2, 1])

        // The next plan takes the page the stopped one handed back, and so does the one after.
        await session.requestScreenAnswer(.plan)
        await session.requestAnswer(.quick)
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { !setup.recorder.answerText(id: 5).isEmpty })
        await setup.stop()

        let plans = await session.answers.filter { $0.screenAsk == .plan }
        #expect(plans.map(\.id) == [1, 3, 5])
        #expect(plans.allSatisfy { $0.error == CallSession.cancelledMessage && $0.keptPages == 1 })
        #expect(await session.answers.allSatisfy { $0.screenAsk != .solution })
    }

    @Test func aSolutionAskedForWhileItsPlanIsBeingWrittenIsTheOneThatFollows() async throws {
        let model = taskModel()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: ScriptedScreenCamera())
        let session = setup.session
        try await session.start()

        await session.requestScreenAnswer(.plan)
        await session.requestScreenAnswer(.solution)
        #expect(await eventually { await session.answers.count == 2 })
        await setup.stop()

        // One solution, and it keeps to the plan.
        #expect(await session.answers.map(\.screenAsk) == [.plan, .solution])
        #expect(await session.answers.allSatisfy { $0.error == nil })
        #expect(answerRequests(model).last?.userText.contains("My plan for the task on my screen:") == true)
        #expect(setup.recorder.warnings == ["The solution follows as soon as its plan is written."])
    }

    @Test func aSolutionAskedForAgainStillSeesTheTaskItsPlanWasMadeFrom() async throws {
        let model = taskModel()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera())
        let session = setup.session
        try await session.start()

        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 2 })
        await session.requestScreenAnswer(.solution)
        #expect(await eventually { await session.answers.count == 3 })
        // A new task starts from its own screen alone.
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 5 })
        await setup.stop()

        let page = PagedCamera.page
        #expect(
            answerRequests(model).map { pictures(in: $0) } == [
                [page(1)], [page(1)], [page(1), page(2)], [page(3)], [page(3)],
            ])
    }

    @Test func aPlanIsNotWrittenWithoutAPictureOfTheScreen() async throws {
        let model = taskModel()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera(failing: [2]))
        let session = setup.session
        try await session.start()

        await session.keepPage()
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 1 })
        // Nothing was asked of the model, no solution followed, and the page waits for the next plan.
        #expect(answerRequests(model).isEmpty)
        #expect(await eventually { pagesKept(setup.recorder) == [1, 0, 1] })
        let failed = try #require(await session.answers.first)
        #expect(failed.screenAsk == .plan && failed.text.isEmpty && failed.sawScreen == nil)
        #expect(failed.error == "The plan needs a picture of your screen: Screen Recording access is denied.")

        // The Plan key asks again, where a plan that had been kept would only be shown again.
        var state = CallViewState()
        for event in setup.recorder.all {
            state.apply(event, now: Date())
        }
        let showsAPlan = state.showPlan()
        #expect(!showsAPlan)

        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 3 })
        await setup.stop()

        let page = PagedCamera.page
        #expect(answerRequests(model).map { pictures(in: $0) } == [[page(1), page(3)], [page(1), page(3)]])
        #expect(await session.answers.map(\.screenAsk) == [.plan, .plan, .solution])
        #expect(setup.recorder.warnings.isEmpty)
    }

    @Test func aPlanWaitsLongerForItsPictureThanAQuestionDoes() async throws {
        let model = taskModel()
        let camera = ScriptedScreenCamera(delay: CallSession.pictureTimeout + .milliseconds(300))
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: camera)
        let session = setup.session
        try await session.start()

        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 2 })
        await setup.stop()

        #expect(await session.answers.map(\.sawScreen) == [true, true])
        #expect(answerRequests(model).allSatisfy { pictures(in: $0) == [ScriptedScreenCamera.picture] })
        #expect(setup.recorder.warnings.isEmpty)
    }

    @Test func forgottenPagesDoNotGoWithThePlanAndOnlySoManyAreKept() async throws {
        let model = taskModel()
        let setup = try setUp(pacing: .realTime(speed: 1), model: model, screen: PagedCamera())
        let session = setup.session
        try await session.start()

        for _ in 0...CallSession.maximumKeptPages {
            await session.keepPage()
        }
        let most = CallSession.maximumKeptPages
        await session.forgetKeptPages()
        await session.forgetKeptPages()
        await session.requestScreenAnswer(.plan)
        #expect(await eventually { await session.answers.count == 2 })
        await setup.stop()

        #expect(pagesKept(setup.recorder) == Array(1...most) + [0])
        #expect(
            setup.recorder.warnings == ["This page was not kept: \(most) are kept already, the most a plan takes."])
        #expect(answerRequests(model).count == 2)
        #expect(answerRequests(model).allSatisfy { pictures(in: $0) == [PagedCamera.page(most + 1)] })
        #expect(await session.answers.allSatisfy { $0.keptPages == nil })
    }

    @Test func aPageIsNotKeptWithoutAScreenToSee() async throws {
        let setup = try setUp(pacing: .realTime(speed: 1))
        try await setup.session.start()
        await setup.session.keepPage()
        await setup.stop()
        #expect(pagesKept(setup.recorder).isEmpty)
        #expect(setup.recorder.warnings == ["This page was not kept: there is no screen to see here."])
    }
}
