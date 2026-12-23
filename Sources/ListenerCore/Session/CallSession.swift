import Foundation

/// What a session is built from. The app passes live capture and real providers;
/// replay and tests pass WAV sources and fakes.
public struct SessionComponents: Sendable {
    public var sources: [Speaker: any AudioCaptureSource]
    public var speech: any SpeechToTextProvider
    /// Nil disables answers and the summary, e.g. when no API key is configured.
    public var languageModel: (any LanguageModelProvider)?
    /// Used for answers asked with the screen, and never otherwise. Nil where there is no
    /// screen to see, as in a replay.
    public var screen: (any ScreenCamera)?

    public init(
        sources: [Speaker: any AudioCaptureSource],
        speech: any SpeechToTextProvider,
        languageModel: (any LanguageModelProvider)?,
        screen: (any ScreenCamera)? = nil
    ) {
        self.sources = sources
        self.speech = speech
        self.languageModel = languageModel
        self.screen = screen
    }
}

/// One call, from Start to Stop: captures both channels, streams them to
/// speech-to-text, keeps the transcript, answers on request, tracks latency and cost,
/// saves everything, and writes the summary at the end.
///
/// The UI talks to it through four calls and one event stream:
/// - `start()` when the user presses Start (capture never starts on its own),
/// - `requestAnswer(_:)` or `requestScreenAnswer(_:)` on a hotkey, `cancelAnswer(id:)` on Escape,
/// - `stop()` when the user presses Stop,
/// - `events` delivers everything to render, in order.
///
/// A session runs once. Calling `start()` again, or `stop()` twice, does nothing more;
/// hotkeys outside a running call are ignored.
public actor CallSession {
    /// The `answerFailed` message for an answer the user cancelled or replaced.
    public static let cancelledMessage = "Cancelled"
    /// How long Stop waits for speech-to-text to deliver its last finals.
    static let finalsTimeout = Duration.seconds(3)
    /// Cost events are at most this frequent; speech cost changes every 100 ms.
    static let costInterval = Duration.milliseconds(500)
    /// Claude keeps a cached prompt for five minutes after its last use. A tier's is
    /// refreshed once it has gone this long unused, checked this often.
    static let cacheRefreshAfter = Duration.seconds(240)
    static let cacheCheckInterval = Duration.seconds(15)
    /// The tiers whose speed matters most; a recap can wait the extra moment.
    static let warmTiers: [AnswerTier] = [.quick, .deep]
    /// An idle connection is closed by the network or the API after a minute or two, and
    /// the next answer then pays for a new one. A small request this often keeps it open.
    static let keepAliveInterval = Duration.seconds(45)
    /// A picture of the screen takes a fraction of a second. A question is being waited
    /// for, so a picture that takes longer than this is given up on and the answer goes
    /// without it.
    static let pictureTimeout = Duration.milliseconds(1500)
    /// A plan or a solution is about what is on the screen and takes far longer to write
    /// than any picture to take, so it waits longer for one.
    static let taskPictureTimeout = Duration.seconds(5)
    /// The most pages kept for one plan. Each is a full picture of the screen, sent again
    /// with the plan and with its solution, so more would only make both slower to start.
    public static let maximumKeptPages = 6

    public nonisolated let events: AsyncStream<SessionEvent>
    private let continuation: AsyncStream<SessionEvent>.Continuation
    private let settings: Settings
    private let components: SessionComponents
    private let call: CallContext

    /// `call` is the call type and its documents, fixed for the whole call so that its
    /// place in the prompt stays cached.
    public init(settings: Settings, components: SessionComponents, call: CallContext = .none) {
        (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self, bufferingPolicy: .unbounded)
        self.settings = settings
        self.components = components
        self.call = call
        detector = TurnDetector(settings: settings.turns)
        costTracker = CostTracker(prices: settings.prices, speechProvider: settings.speech.provider)
    }

    public var isRunning: Bool { phase == .running }
    public private(set) var transcript = TranscriptSnapshot()
    /// Every answer that has ended, oldest first.
    public private(set) var answers: [AnswerRecord] = []
    /// Where this session is saved; nil before start or if the directory could not be made.
    public private(set) var directory: URL?
    public var cost: CostSummary { costTracker.summary }
    /// Session time of the speech answers are measured from right now, for tests.
    var endOfSpeech: Double? { timeline.endOfSpeech()?.end }
    /// The recent speech the voice activity detector heard, for tests.
    var speechSegments: [SpeechTimeline.Segment] { timeline.segments }

    private enum Phase {
        case idle, starting, running, stopping, stopped
    }

    private var phase = Phase.idle
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []

    private var origin = ContinuousClock.now
    private var startedAt = Date()
    private var endedAt: Date?
    private var channels: [ChannelInfo] = []
    private var startedSources: [any AudioCaptureSource] = []
    private var captures: [AsyncStream<AudioChunk>.Continuation] = []
    private var channelTasks: [Task<Void, Never>] = []
    private var speechChannels: [SpeechChannel] = []
    private var acceptingSpeech = true

    private var detector: TurnDetector
    private var timeline = SpeechTimeline()
    private var store: SessionStore?
    private var storageWarned = false
    private var summaryFile: String?
    private var summaryDue = false
    private var summaryFailed = false
    /// What open-turns.json holds now.
    private var savedOpenTurns: [Turn] = []
    private var recordWriter: Task<Void, Never>?
    /// session.json is written this often during a call, so a crash leaves its count and cost.
    static let recordInterval = Duration.seconds(30)

    private var costTracker: CostTracker
    private var lastCostEvent: ContinuousClock.Instant?
    private var costFlush: Task<Void, Never>?

    /// When each tier's system prompt last went to the model, for keeping it cached.
    private var promptSentAt: [AnswerTier: ContinuousClock.Instant] = [:]
    private var cacheWarmer: Task<Void, Never>?
    private var connectionKeeper: Task<Void, Never>?

    private var visible: Generation?
    private var draft: Generation?
    /// The solution to the task on the screen while it is being written, or its plan once
    /// another answer has taken the card. Both take a while, so other answers come and go
    /// without stopping them.
    private var background: Generation?
    /// The plan and the solution for the task on the screen. They go with every later
    /// screen answer until a new plan is asked for.
    private var plan: AnswerRecord?
    private var solution: AnswerRecord?
    /// Pages of a task kept for its plan, oldest first: what one screen can't show. They
    /// wait here until a plan is asked for.
    private var keptPages: [PromptImage] = []
    /// The pages the task's plan took with it, which its solutions are written from too,
    /// and once it is written the screen it was made from. A plan that fails or is stopped
    /// puts them back.
    private var planPages: [PromptImage] = []
    /// Counts the plans asked for, so a page still being pictured when one starts is
    /// not left waiting for the task after it.
    private var plansAsked = 0
    private var nextAnswerID = 1
    private var nextGenerationKey = 1
    /// Answers already ended whose speech had not ended or had no final yet.
    private var answersAwaitingSpeech: [PendingAnswer] = []

    private struct PendingAnswer {
        /// Index into `answers`.
        var index: Int
        var shownAt: Double?
        var speech: AnswerSpeech
    }

    /// Starts capture and recognition on every source. Throws if a source cannot
    /// start (permission denied, no device); nothing keeps running in that case.
    public func start() async throws {
        guard phase == .idle else {
            return
        }
        phase = .starting
        defer {
            for waiter in startWaiters {
                waiter.resume()
            }
            startWaiters = []
        }
        origin = .now
        startedAt = Date()
        openStore()

        var chunkStreams: [(Speaker, AsyncStream<AudioChunk>)] = []
        do {
            for speaker in Speaker.allCases {
                guard let source = components.sources[speaker] else {
                    continue
                }
                let (chunks, capture) = AsyncStream.makeStream(of: AudioChunk.self)
                captures.append(capture)
                chunkStreams.append((speaker, chunks))
                channels.append(try await source.start { capture.yield($0) })
                startedSources.append(source)
            }
        } catch {
            abandonStart()
            throw error
        }

        phase = .running
        emit(.started(channels: channels))
        for (speaker, chunks) in chunkStreams {
            let speech = SpeechChannel(speaker: speaker, provider: components.speech) { [weak self] output in
                await self?.received(output, from: speaker)
            }
            speechChannels.append(speech)
            channelTasks.append(Task { await runChannel(speaker, chunks: chunks, speech: speech) })
        }
        if let model = components.languageModel {
            checkModels(model)
            keepConnectionOpen(model)
            keepPromptsCached(model)
        }
        writeRecord()
        recordWriter = Task {
            while !Task.isCancelled && phase == .running {
                try? await Task.sleep(for: Self.recordInterval)
                if phase == .running {
                    writeRecord()
                }
            }
        }
    }

    /// A rejected key or a mistyped model would otherwise only show at the first hotkey.
    private func checkModels(_ model: any LanguageModelProvider) {
        var models = AnswerTier.allCases.map { settings.answers.settings(for: $0).model }
        models.append(settings.answers.deepScreen.model)
        if settings.summary.enabled {
            models.append(settings.summary.model.model)
        }
        Task {
            if let problem = await model.check(models: models) {
                emit(.warning(problem))
            }
        }
    }

    private func keepConnectionOpen(_ model: any LanguageModelProvider) {
        connectionKeeper = Task {
            while !Task.isCancelled && phase == .running {
                try? await Task.sleep(for: Self.keepAliveInterval)
                await model.warmUp()
            }
        }
    }

    /// With documents, the system prompt is long enough that reading it from the cache
    /// saves time on every answer. It is written at Start and refreshed through quiet
    /// stretches, so the first answer, and one after a long silence, are as quick as the rest.
    private func keepPromptsCached(_ model: any LanguageModelProvider) {
        guard !call.documents.isEmpty else {
            return
        }
        cacheWarmer = Task {
            while !Task.isCancelled && phase == .running {
                for tier in Self.warmTiers where Self.needsCaching(sentAt: promptSentAt[tier], now: .now) {
                    warmCache(for: tier, with: model)
                }
                try? await Task.sleep(for: Self.cacheCheckInterval)
            }
        }
    }

    static func needsCaching(sentAt: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Bool {
        sentAt.map { now - $0 >= cacheRefreshAfter } ?? true
    }

    private func warmCache(for tier: AnswerTier, with model: any LanguageModelProvider) {
        promptSentAt[tier] = .now
        let request = PromptBuilder(answers: settings.answers, call: call).cacheWarmUpRequest(tier: tier)
        Task {
            // A warm-up that fails only means the next answer writes the cache itself.
            if let usage = try? await model.prewarm(request) {
                costTracker.addModelUsage(usage, model: request.settings.model)
                costChanged()
            }
        }
    }

    private func openStore() {
        let root = SessionStore.root(for: settings.storage)
        _ = try? SessionStore.deleteExpired(in: root, retentionDays: settings.storage.retentionDays, now: startedAt)
        do {
            let store = try SessionStore(root: root, startedAt: startedAt, saveAudio: settings.storage.saveAudio)
            self.store = store
            directory = store.directory
            if call != .none {
                save { try $0.write(call) }
            }
        } catch {
            emit(.warning("This call will not be saved: \(error.localizedDescription)"))
        }
    }

    private func abandonStart() {
        for source in startedSources {
            source.stop()
        }
        for capture in captures {
            capture.finish()
        }
        startedSources = []
        captures = []
        channels = []
        if let store {
            try? store.close()
            try? FileManager.default.removeItem(at: store.directory)
        }
        store = nil
        directory = nil
        phase = .idle
    }

    /// The audio path of one channel, off the actor: framing, voice activity and
    /// silence skipping run here, and only the results hop over.
    private nonisolated func runChannel(_ speaker: Speaker, chunks: AsyncStream<AudioChunk>, speech: SpeechChannel)
        async
    {
        var processor = ChannelProcessor(turns: settings.turns, skipSilence: settings.speech.skipSilence)
        for await chunk in chunks {
            for report in processor.process(chunk) {
                await forward(report, from: speaker, to: speech)
            }
        }
        for report in processor.finish() {
            await forward(report, from: speaker, to: speech)
        }
        speech.finish()
    }

    private nonisolated func forward(_ report: FrameReport, from speaker: Speaker, to speech: SpeechChannel) async {
        // The frame's timing must reach the turn detector before any result about it can.
        await processed(report, from: speaker)
        for frame in report.toSpeech {
            speech.send(frame)
        }
    }

    private func processed(_ report: FrameReport, from speaker: Speaker) {
        guard phase == .running || phase == .stopping else {
            return
        }
        let frame = report.frame
        apply(
            detector.audioProgress(
                speaker, frame: frame.start..<frame.end, capturedAt: sessionTime(frame.chunk.capturedAt),
                activity: report.activity))
        for activity in report.activity {
            switch activity {
            case .speechStarted(let start):
                timeline.speechStarted(speaker, at: detector.sessionTime(speaker, channelTime: start))
                emit(.channelActivity(speaker, isSpeaking: true))
            case .speechEnded(let end):
                emit(.channelActivity(speaker, isSpeaking: false))
                if let speech = timeline.speechEnded(speaker, at: detector.sessionTime(speaker, channelTime: end)) {
                    speechChanged(speech)
                }
            }
        }
        if report.speechSeconds > 0 {
            costTracker.addSpeech(seconds: report.speechSeconds, speaker: speaker)
            costChanged()
        }
        if settings.storage.saveAudio && !frame.chunk.samples.isEmpty {
            save { try $0.appendAudio(frame.chunk.samples, for: speaker) }
        }
        if report.silenceAlarm {
            emit(.warning(silenceWarning(for: speaker)))
        }
    }

    private func received(_ output: SpeechChannel.Output, from speaker: Speaker) {
        guard acceptingSpeech, phase == .running || phase == .stopping else {
            return
        }
        switch output {
        case .warning(let message):
            emit(.warning(message))
        case .event(let event):
            if event.kind == .final && !event.text.allSatisfy(\.isWhitespace) {
                let arrived = sessionTime(.now)
                let end = event.audioEnd.map { detector.sessionTime(speaker, channelTime: $0) }
                for id in timeline.finalArrived(speaker, audioEnd: end, at: arrived) {
                    timeline.segment(id).map(speechChanged)
                }
            }
            apply(detector.speechEvent(event, speaker: speaker))
        }
    }

    private func apply(_ update: TurnDetector.Update) {
        if update.changed {
            transcript = detector.snapshot
            emit(.transcript(transcript))
            if let draft, draft.revision != detector.revision {
                dropDraft()
            }
        }
        for turn in update.closed {
            save { try $0.append(turn) }
            if turn.speaker == .them {
                startDraft()
            }
        }
        if update.changed || !update.closed.isEmpty {
            let open = detector.openTurns
            if open != savedOpenTurns {
                savedOpenTurns = open
                save { try $0.writeOpenTurns(open) }
            }
        }
    }

    /// A microphone never delivers exact zeros, but system audio does whenever nothing
    /// is playing, for example before the other side joins.
    private func silenceWarning(for speaker: Speaker) -> String {
        let silence = "\(speaker.rawValue) has been digital silence for \(Int(ChannelProcessor.silenceAlarmSeconds)) s"
        switch speaker {
        case .me:
            return "\(silence): check Microphone permission (System Settings > Privacy & Security > Microphone)."
        case .them:
            let name = settings.capture.systemAudioBackend == "sck" ? "Screen Recording" : "System Audio Recording"
            return "\(silence). If the call's audio is already playing, check \(name) permission "
                + "(System Settings > Privacy & Security > Screen & System Audio Recording)."
        }
    }

    /// Asks for a suggested answer from the transcript so far, including interim
    /// text. A new request cancels one still streaming, unless that is a plan. `pressedAt`
    /// is when the hotkey went down, the start of the hotkey latency clock.
    public func requestAnswer(_ tier: AnswerTier, pressedAt: ContinuousClock.Instant = .now) async {
        guard let hotkey = answerTime(pressedAt) else {
            return
        }
        clearCard()
        let speech = timeline.answerSpeech()

        if tier == .quick, let drafted = draft, drafted.error == nil, drafted.revision == detector.revision,
            detector.snapshot.interim.isEmpty
        {
            draft = nil
            show(drafted, hotkey: hotkey, speech: speech)
            return
        }
        let builder = PromptBuilder(answers: settings.answers, call: call)
        let transcript = detector.snapshot
        let earlier = answers
        let generation = startGeneration(tier: tier, isDraft: false) { _ in
            builder.answerRequest(tier: tier, transcript: transcript, now: hotkey, earlierAnswers: earlier)
        }
        show(generation, hotkey: hotkey, speech: speech)
    }

    /// Asks for an answer about what is on the screen, with a picture of it taken now. A
    /// plan starts a new task, and once it is written the solution follows on its own. The
    /// solution is written in the background: it neither takes the place of the answer
    /// on the card nor stops when another answer is asked for. Nor does a plan stop then.
    ///
    /// A question or a solution whose picture cannot be taken goes without it. A plan
    /// fails instead: written without seeing the task it would be a guess, kept as the
    /// call's plan with a solution built on it.
    public func requestScreenAnswer(_ ask: ScreenAsk, pressedAt: ContinuousClock.Instant = .now) async {
        guard let hotkey = answerTime(pressedAt) else {
            return
        }
        startScreenAnswer(ask, at: hotkey, picture: nil)
    }

    /// Keeps a picture of the screen as it is now for the next plan, for a task that
    /// runs over more than one screen: a longer page, its data, a second file. Nothing is
    /// sent until the plan is asked for.
    public func keepPage() async {
        guard phase == .running else {
            return
        }
        guard keptPages.count < Self.maximumKeptPages else {
            emit(.warning("This page was not kept: \(Self.maximumKeptPages) are kept already, the most a plan takes."))
            return
        }
        let plans = plansAsked
        guard let page = await takePicture(orWarn: "This page was not kept"), phase == .running else {
            return
        }
        // A plan asked for meanwhile pictured this same screen itself.
        if plans == plansAsked {
            setKeptPages(keptPages + [page])
        }
    }

    /// Drops the pages kept for the next plan.
    public func forgetKeptPages() async {
        setKeptPages([])
    }

    private func setKeptPages(_ pages: [PromptImage]) {
        guard pages != keptPages else {
            return
        }
        keptPages = pages
        emit(.pagesKept(pages.count))
    }

    /// Stops an answer still being written: the one with this ID, or the one on the card.
    public func cancelAnswer(id: Int? = nil) async {
        if let id, background?.answerID == id {
            finishBackground(error: Self.cancelledMessage)
        } else if id == nil || visible?.answerID == id {
            finishVisible(error: Self.cancelledMessage)
        }
    }

    /// Session time of the press, or nil when no answer can be given now.
    private func answerTime(_ pressedAt: ContinuousClock.Instant) -> Double? {
        guard phase == .running else {
            return nil
        }
        guard components.languageModel != nil else {
            emit(.warning("No language model is configured, so answers are off."))
            return nil
        }
        return sessionTime(pressedAt)
    }

    /// `picture` is one already taken, as when the solution follows its plan; otherwise
    /// the screen is pictured now.
    private func startScreenAnswer(_ ask: ScreenAsk, at hotkey: Double, picture: PromptImage?) {
        switch ask {
        case .plan:
            // A new task: what was planned and solved before no longer applies.
            plan = nil
            solution = nil
            finishBackground(error: Self.cancelledMessage)
            // A plan stopped here hands its pages back first, so this one takes them.
            finishVisible(error: Self.cancelledMessage)
            plansAsked += 1
            planPages = keptPages
            setKeptPages([])
        case .solution:
            guard visible?.screen != .plan, background?.screen != .plan else {
                emit(.warning("The solution follows as soon as its plan is written."))
                return
            }
            finishBackground(error: Self.cancelledMessage)
        case .question:
            clearCard()
        }
        let builder = PromptBuilder(answers: settings.answers, call: call)
        let transcript = detector.snapshot
        let earlier = answers
        let plan = plan
        let solution = solution
        // A question stays quick: what the pages showed reaches it through the plan and solution.
        let pages = ask == .question ? [] : planPages
        var generation = startGeneration(tier: ask.tier, isDraft: false, screen: ask, picture: picture) {
            builder.screenRequest(
                ScreenRequest(ask: ask, picture: $0, pages: pages, plan: plan, solution: solution),
                transcript: transcript, now: hotkey, earlierAnswers: earlier)
        }
        generation.keptPages = pages.count
        show(generation, hotkey: hotkey, speech: timeline.answerSpeech(), inBackground: ask == .solution)
    }

    /// Makes room on the card for the next answer. A plan still being written carries on in
    /// the background, for its solution to follow; any other answer is stopped.
    private func clearCard() {
        if visible?.screen == .plan {
            background = visible
            visible = nil
        } else {
            finishVisible(error: Self.cancelledMessage)
        }
    }

    /// One model call: a visible answer, a draft made ahead that may become one, or a plan
    /// or solution written in the background.
    private struct Generation {
        let key: Int
        let tier: AnswerTier
        let model: String
        let isDraft: Bool
        /// What an answer asked with the screen is for.
        let screen: ScreenAsk?
        /// The picture that went with it, kept so that a plan's solution works from the same one.
        var picture: PromptImage?
        /// How many pages kept for the plan went with it.
        var keptPages = 0
        /// The transcript revision the request was built from.
        let revision: Int
        var task: Task<Void, Never>?
        var answerID: Int?
        var hotkeyAt: Double?
        var speech: AnswerSpeech?
        /// When the API accepted the request (its response headers came back).
        var acceptedAt: Double?
        /// When the picture of the screen was ready to send; nil when none went.
        var pictureAt: Double?
        var firstTokenAt: Double?
        var doneAt: Double?
        var text = ""
        /// What reading the prompt cost, known before the rest.
        var promptUsage: TokenUsage?
        var usage: TokenUsage?
        var cost = 0.0
        var stopReason: String?
        var error: String?
    }

    /// `request` builds the model request once the picture of the screen, if the answer
    /// was asked with it, is in hand: `picture` when given, or one taken now.
    private func startGeneration(
        tier: AnswerTier, isDraft: Bool, screen: ScreenAsk? = nil, picture: PromptImage? = nil,
        request: @escaping @Sendable (PromptImage?) -> ModelRequest
    ) -> Generation {
        let key = nextGenerationKey
        nextGenerationKey += 1
        let modelSettings = screen.map(settings.answers.settings(for:)) ?? settings.answers.settings(for: tier)
        // A plan or a solution has settings of its own, so it does not refresh the tier's cached prompt.
        if screen == nil || screen == .question {
            promptSentAt[tier] = .now
        }
        var generation = Generation(
            key: key, tier: tier, model: modelSettings.model, isDraft: isDraft, screen: screen,
            revision: detector.revision)
        guard let model = components.languageModel else {
            return generation
        }
        generation.task = Task {
            var picture = picture
            if screen == .plan, picture == nil {
                do {
                    picture = try await takePicture(within: Self.taskPictureTimeout)
                } catch {
                    generationEnded(key, error: NoPicture("The plan needs a picture of your screen: \(error)"))
                    return
                }
            } else if let screen, picture == nil {
                picture = await takePicture(
                    within: screen == .question ? Self.pictureTimeout : Self.taskPictureTimeout,
                    orWarn: "This answer went without a picture of your screen")
            }
            if let picture {
                let now = sessionTime(.now)
                update(key) {
                    $0.picture = picture
                    $0.pictureAt = now
                }
            }
            // Stopped while the picture was taken: there is nobody to send it for.
            if Task.isCancelled {
                return
            }
            do {
                for try await event in model.stream(request(picture)) {
                    modelEvent(event, key: key)
                }
                generationEnded(key, error: nil)
            } catch {
                generationEnded(key, error: error)
            }
        }
        return generation
    }

    /// Why there is no picture of the screen, worded to follow a colon.
    private struct NoPicture: Error, CustomStringConvertible {
        var description: String

        init(_ description: String) {
            self.description = description
        }
    }

    /// The screen as it is now. Fails with a `NoPicture` when there is no camera, or the
    /// picture fails or takes longer than `timeout`.
    private func takePicture(within timeout: Duration) async throws -> PromptImage {
        guard let camera = components.screen else {
            throw NoPicture("there is no screen to see here.")
        }
        let slot = PictureSlot()
        let inTime = await finishes(within: timeout) {
            do {
                await slot.set(.success(try await camera.picture()))
            } catch {
                await slot.set(.failure(error))
            }
        }
        switch await slot.result {
        case .success(let picture) where inTime:
            return picture
        case .failure(let error):
            throw NoPicture(String(describing: error))
        default:
            throw NoPicture("it took too long.")
        }
    }

    /// The screen as it is now, or nil with a warning that opens with `consequence` and
    /// says why there is no picture.
    private func takePicture(within timeout: Duration = CallSession.pictureTimeout, orWarn consequence: String) async
        -> PromptImage?
    {
        do {
            return try await takePicture(within: timeout)
        } catch {
            if !Task.isCancelled {
                emit(.warning("\(consequence): \(error)"))
            }
            return nil
        }
    }

    /// Gives a generation its answer and tells the UI. One shown in the background keeps
    /// going whatever is asked for next.
    private func show(_ generation: Generation, hotkey: Double, speech: AnswerSpeech?, inBackground: Bool = false) {
        var generation = generation
        let id = nextAnswerID
        nextAnswerID += 1
        generation.answerID = id
        generation.hotkeyAt = hotkey
        generation.speech = speech
        if inBackground {
            background = generation
        } else {
            visible = generation
        }
        emit(.answerStarted(id: id, tier: generation.tier, model: generation.model, screen: generation.screen))
        if !generation.text.isEmpty {
            emit(.answerText(id: id, delta: generation.text))
        }
        if generation.doneAt != nil {
            finishVisible(error: generation.error)
        }
    }

    private func modelEvent(_ event: ModelEvent, key: Int) {
        switch event {
        case .accepted:
            let now = sessionTime(.now)
            update(key) { $0.acceptedAt = now }
        case .started(let usage):
            update(key) { $0.promptUsage = usage }
        case .text(let delta):
            guard !delta.isEmpty else {
                return
            }
            let now = sessionTime(.now)
            let generation = update(key) {
                $0.firstTokenAt = $0.firstTokenAt ?? now
                $0.text += delta
            }
            if let id = generation?.answerID {
                emit(.answerText(id: id, delta: delta))
            }
        case .finished(let usage, let stopReason):
            guard let model = generation(key)?.model else {
                return
            }
            let cost = costTracker.addModelUsage(usage, model: model)
            costChanged()
            generationEnded(key, error: nil) {
                $0.usage = usage
                $0.cost = cost
                $0.stopReason = stopReason
            }
        }
    }

    /// The generation is done: `.finished` arrived, or the stream ended or failed.
    /// Whichever comes first counts.
    private func generationEnded(_ key: Int, error: (any Error)?, _ change: (inout Generation) -> Void = { _ in }) {
        guard generation(key)?.doneAt == nil else {
            return
        }
        let now = sessionTime(.now)
        let ended = update(key) {
            change(&$0)
            $0.doneAt = now
            $0.error = error.map { String(describing: $0) }
        }
        if let ended, ended.answerID != nil {
            if background?.key == key {
                finishBackground(error: ended.error)
            } else {
                finishVisible(error: ended.error)
            }
        }
    }

    private func generation(_ key: Int) -> Generation? {
        [visible, draft, background].compactMap { $0 }.first { $0.key == key }
    }

    /// Changes the visible answer, the draft or the one in the background, whichever has
    /// this key.
    @discardableResult
    private func update(_ key: Int, _ change: (inout Generation) -> Void) -> Generation? {
        if visible?.key == key {
            change(&visible!)
            return visible
        }
        if draft?.key == key {
            change(&draft!)
            return draft
        }
        if background?.key == key {
            change(&background!)
            return background
        }
        return nil
    }

    /// Ends the visible answer: records it, saves it, and tells the UI. With an error
    /// (including a cancellation) it is reported as failed.
    private func finishVisible(error: String?) {
        guard let generation = visible, generation.answerID != nil else {
            return
        }
        visible = nil
        record(generation, error: error)
    }

    /// Ends the plan or solution being written in the background, the same way.
    private func finishBackground(error: String?) {
        guard let generation = background else {
            return
        }
        background = nil
        record(generation, error: error)
    }

    private func record(_ generation: Generation, error: String?) {
        var generation = generation
        guard let id = generation.answerID else {
            return
        }
        if generation.doneAt == nil {
            generation.task?.cancel()
            generation.doneAt = sessionTime(.now)
            generation.error = error
        }
        countUnfinished(&generation)
        // A failure can come after some text (a refusal, say), which must not be kept as
        // if it were an answer. A cancelled answer keeps what the user already saw.
        let kept = generation.error == nil || generation.error == Self.cancelledMessage
        let record = AnswerRecord(
            id: id, tier: generation.tier, model: generation.model, askedAt: generation.hotkeyAt ?? 0,
            text: kept ? generation.text : "", latency: latency(of: generation), usage: generation.usage,
            cost: generation.cost, error: generation.error, fromDraft: generation.isDraft,
            sawScreen: generation.pictureAt == nil ? nil : true, screenAsk: generation.screen,
            keptPages: generation.keptPages == 0 ? nil : generation.keptPages)
        answers.append(record)
        if let speech = generation.speech, !speech.isComplete(hotkey: record.askedAt) {
            answersAwaitingSpeech.append(
                PendingAnswer(index: answers.count - 1, shownAt: shownAt(generation), speech: speech))
        }
        save { try $0.append(record) }
        if let error = generation.error {
            emit(.answerFailed(id: id, message: error))
            if generation.screen == .plan, phase == .running {
                // No plan was written from its pages, so they wait for the next one.
                setKeptPages(planPages + keptPages)
                planPages = []
            }
        } else {
            emit(.answerFinished(record))
            if generation.stopReason == "max_tokens" {
                emit(.warning("Answer \(id) was cut short at the \(generation.tier.rawValue) answer's token limit."))
            }
            keep(record, from: generation)
        }
    }

    /// A finished plan or solution stays with the task. The solution follows its plan
    /// on its own, from the same picture, so the two are about the same thing.
    private func keep(_ record: AnswerRecord, from generation: Generation) {
        switch generation.screen {
        case .plan:
            plan = record
            if phase == .running {
                startScreenAnswer(.solution, at: sessionTime(.now), picture: generation.picture)
            }
            // A solution asked for again pictures the screen as it is by then, which may no
            // longer show the task.
            if let picture = generation.picture {
                planPages.append(picture)
            }
        case .solution:
            solution = record
        case .question, nil:
            break
        }
    }

    /// Counts a generation that ended before the API said what it cost: the prompt it read,
    /// and about what it had written. One that failed before writing anything is not charged.
    private func countUnfinished(_ generation: inout Generation) {
        guard generation.usage == nil, var usage = generation.promptUsage else {
            return
        }
        let wasStopped = generation.error == nil || generation.error == Self.cancelledMessage
        guard wasStopped || !generation.text.isEmpty else {
            return
        }
        usage.outputTokens = max(usage.outputTokens, TokenEstimate.tokens(in: generation.text))
        generation.usage = usage
        generation.cost = costTracker.addModelUsage(usage, model: generation.model)
        costChanged()
    }

    private func latency(of generation: Generation) -> AnswerLatency {
        var latency = AnswerLatency()
        guard let hotkey = generation.hotkeyAt else {
            return latency
        }
        let shownAt = shownAt(generation)
        latency.hotkeyToPicture = generation.pictureAt.map { milliseconds($0 - hotkey) }
        latency.hotkeyToAccepted = generation.acceptedAt.map { milliseconds($0 - hotkey) }
        latency.hotkeyToFirstToken = shownAt.map { milliseconds($0 - hotkey) }
        latency.hotkeyToDone = generation.doneAt.map { milliseconds(max($0, hotkey) - hotkey) }
        if let speech = generation.speech {
            measure(&latency, from: speech, hotkey: hotkey, shownAt: shownAt)
        }
        return latency
    }

    /// When the user saw the first token. A draft may have produced text before the
    /// hotkey; it was shown at the hotkey.
    private func shownAt(_ generation: Generation) -> Double? {
        guard let hotkey = generation.hotkeyAt else {
            return nil
        }
        return generation.firstTokenAt.map { max($0, hotkey) }
    }

    private func measure(
        _ latency: inout AnswerLatency, from answerSpeech: AnswerSpeech, hotkey: Double, shownAt: Double?
    ) {
        guard let speech = answerSpeech.measured(hotkey: hotkey), let end = speech.end else {
            return
        }
        latency.endOfSpeechToHotkey = milliseconds(hotkey - end)
        latency.endOfSpeechToFirstToken = shownAt.map { milliseconds($0 - end) }
        latency.finalToHotkey = speech.finalAt.map { milliseconds(hotkey - $0) }
    }

    /// Speech ended, or its final arrived, which can be after the hotkey: the answers
    /// measured from it catch up.
    private func speechChanged(_ segment: SpeechTimeline.Segment) {
        visible?.speech?.update(segment)
        background?.speech?.update(segment)
        for position in answersAwaitingSpeech.indices {
            guard answersAwaitingSpeech[position].speech.update(segment) else {
                continue
            }
            let pending = answersAwaitingSpeech[position]
            var record = answers[pending.index]
            measure(&record.latency, from: pending.speech, hotkey: record.askedAt, shownAt: pending.shownAt)
            if record != answers[pending.index] {
                answers[pending.index] = record
                save { try $0.append(record) }
            }
        }
        answersAwaitingSpeech.removeAll { $0.speech.isComplete(hotkey: answers[$0.index].askedAt) }
    }

    /// Drafts a quick answer when Them finishes a turn, so the hotkey can show it at once.
    private func startDraft() {
        guard settings.answers.draftAhead, phase == .running, components.languageModel != nil else {
            return
        }
        dropDraft()
        let request = PromptBuilder(answers: settings.answers, call: call)
            .answerRequest(
                tier: .quick, transcript: detector.snapshot, now: sessionTime(.now), earlierAnswers: answers)
        draft = startGeneration(tier: .quick, isDraft: true) { _ in request }
    }

    private func dropDraft() {
        guard var dropped = draft else {
            return
        }
        draft = nil
        dropped.task?.cancel()
        countUnfinished(&dropped)
    }

    /// Stops capture, lets speech-to-text deliver its last finals and saves the session,
    /// which is then stopped: a new call can start. Writes the summary if enabled, then
    /// finishes `events` and returns.
    public func stop() async {
        if phase == .starting {
            await withCheckedContinuation { startWaiters.append($0) }
        }
        switch phase {
        case .stopping:
            await withCheckedContinuation { stopWaiters.append($0) }
            return
        case .stopped:
            return
        case .idle:
            phase = .stopped
            emit(.stopped(directory: nil))
            continuation.finish()
            return
        case .starting, .running:
            break
        }

        phase = .stopping
        dropDraft()
        finishVisible(error: Self.cancelledMessage)
        finishBackground(error: Self.cancelledMessage)
        for source in startedSources {
            source.stop()
        }
        for capture in captures {
            capture.finish()
        }
        for task in channelTasks {
            await task.value
        }
        let speech = speechChannels
        let delivered = await finishes(within: Self.finalsTimeout) {
            for channel in speech {
                await channel.waitUntilDone()
            }
        }
        if !delivered {
            for channel in speech {
                channel.cancel()
            }
            emit(.warning("Speech-to-text hadn't finished 3 s after Stop, so the last words may be missing."))
        }
        acceptingSpeech = false
        apply(detector.finish())

        cacheWarmer?.cancel()
        cacheWarmer = nil
        connectionKeeper?.cancel()
        connectionKeeper = nil
        recordWriter?.cancel()
        recordWriter = nil
        costFlush?.cancel()
        costFlush = nil
        emitCost()
        endedAt = Date()
        let model =
            settings.summary.enabled && store != nil && !detector.snapshot.turns.isEmpty
            ? components.languageModel : nil
        summaryDue = model != nil
        writeRecord()
        save { try $0.close() }

        phase = .stopped
        emit(.stopped(directory: store?.directory.path))
        for waiter in stopWaiters {
            waiter.resume()
        }
        stopWaiters = []
        if let model {
            await summarise(with: model)
        }
        continuation.finish()
    }

    private func summarise(with model: any LanguageModelProvider) async {
        emit(.summaryStarted)
        var file: String?
        do {
            let summary = try await SessionSummarizer.generate(
                turns: detector.snapshot.turns, settings: settings, call: call, model: model, startedAt: startedAt,
                duration: endedAt?.timeIntervalSince(startedAt))
            if let usage = summary.usage {
                costTracker.addModelUsage(usage, model: summary.model)
                emitCost()
            }
            if let store {
                file = try store.writeSummary(summary.markdown).path
                summaryFile = SessionStore.summaryFile
                summaryDue = false
                writeRecord()
            }
            if summary.cutShort {
                emit(.warning("The summary reached its token limit, so its end is missing."))
            }
        } catch {
            summaryFailed = true
            writeRecord()
            emit(.warning("The summary failed: \(ErrorText.describe(error))"))
        }
        emit(.summaryFinished(markdownFile: file))
    }

    private func writeRecord() {
        let record = SessionRecord(
            startedAt: startedAt, endedAt: endedAt, channels: channels,
            speechProvider: components.speech.displayName, settings: settings,
            turnCount: detector.snapshot.turns.count, answers: answers, cost: costTracker.summary,
            summaryFile: summaryFile, summaryDue: summaryDue, summaryFailed: summaryFailed,
            call: call)
        save { try $0.write(record) }
    }

    /// Runs a write against the store. The first failure is reported; the call goes on.
    private func save(_ write: (SessionStore) throws -> Void) {
        guard let store else {
            return
        }
        do {
            try write(store)
        } catch {
            if !storageWarned {
                storageWarned = true
                emit(.warning("Part of this call could not be saved: \(error.localizedDescription)"))
            }
        }
    }

    private func costChanged() {
        guard costFlush == nil else {
            return
        }
        let wait = lastCostEvent.map { $0 + Self.costInterval - .now } ?? .zero
        if wait <= .zero {
            emitCost()
            return
        }
        costFlush = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else {
                return
            }
            costFlush = nil
            emitCost()
        }
    }

    private func emitCost() {
        lastCostEvent = .now
        emit(.cost(costTracker.summary))
    }

    private func emit(_ event: SessionEvent) {
        continuation.yield(event)
    }

    private func sessionTime(_ instant: ContinuousClock.Instant) -> Double {
        (instant - origin).inSeconds
    }

    /// Tenths of a millisecond are plenty, and keep session.json readable.
    private func milliseconds(_ seconds: Double) -> Double {
        (seconds * 10_000).rounded() / 10
    }
}

/// Waits for `operation`, but no longer than `timeout`. Returns whether it finished in
/// time; an operation that overruns keeps running, and the caller decides what to cancel.
func finishes(within timeout: Duration, _ operation: @escaping @Sendable () async -> Void) async -> Bool {
    await withCheckedContinuation { continuation in
        let outcome = FirstOutcome(continuation)
        let timer = Task {
            // Cancelled means the operation won; resolving here could beat its result.
            guard (try? await Task.sleep(for: timeout)) != nil else {
                return
            }
            await outcome.resolve(false)
        }
        Task {
            await operation()
            timer.cancel()
            await outcome.resolve(true)
        }
    }
}

private actor PictureSlot {
    private(set) var result: Result<PromptImage, any Error>?

    func set(_ result: Result<PromptImage, any Error>) {
        self.result = result
    }
}

private actor FirstOutcome {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func resolve(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
