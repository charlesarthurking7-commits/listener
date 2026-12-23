/// One dictation from start to stop: audio from a source into a speech stream, and the
/// stream's finals joined into what was heard.
///
/// Capture starts first and its audio is held until the recognizer is ready, so the
/// first word is not lost while the model loads.
///
/// With a recognizer that can say what it has heard so far, the recorder also reports
/// the words at each pause, so they can be tidied before the speaker presses stop. When
/// nothing but quiet follows the last pause, its words are all there is to hear and the
/// stop has nothing to wait for.
public actor DictationRecorder {
    public struct Heard: Sendable, Equatable {
        public var text: String
        /// Why recognition stopped early, if it did. `text` holds what it heard until then.
        public var problem: String?
    }

    /// Quiet this long after speech is a pause. Short, because a pause that turns out
    /// to be a breath costs only a transcription on the Mac.
    static let pauseMs = 100
    /// Past this the words so far are no longer transcribed at each pause: it would take
    /// most of a second each time, and few pauses last that long.
    static let longestHeardEarly = 120.0
    /// As few frames of sound as this after a pause are a key, fn itself most of all, and
    /// never a word.
    static let longestClick = 3

    private let source: any AudioCaptureSource
    private let speech: any SpeechToTextProvider
    private var stream: (any SpeechStream)?
    private var audio: AsyncStream<AudioChunk>.Continuation?
    private var sending: Task<Void, any Error>?
    private var receiving: Task<Void, Never>?
    private var finals: [String] = []
    private var problem: String?

    private var voice = VoiceActivityDetector(hangoverMs: pauseMs)
    private var onPause: (@Sendable (String) async -> Void)?
    private var onSpeech: (@Sendable () async -> Void)?
    /// Words have been said that no pause has reported yet.
    private var hasUnheardWords = false
    /// The transcription a pause has started, and `voice.soundFrames` when it was.
    private var hearing: (task: Task<Void, Never>, soundFrames: Int)?
    /// The words the last pause reported, and `voice.soundFrames` when they were asked for.
    private var heardAtPause: (words: String, soundFrames: Int)?
    private var isOver = false

    /// When the microphone delivered its first sound, for timing how soon it opens.
    public private(set) var firstSoundAt: ContinuousClock.Instant?
    private var lastWordEnd: Double?
    /// Seconds of audio after the last word.
    public var secondsAfterLastWord: Double? {
        (voice.isSpeaking ? voice.lastLoudAt : lastWordEnd).map { voice.position - $0 }
    }

    public init(source: any AudioCaptureSource, speech: any SpeechToTextProvider) {
        self.source = source
        self.speech = speech
    }

    /// Starts capturing and recognizing. `onLevel` gets each chunk's level in dBFS, from
    /// the source's thread.
    ///
    /// `onPause` gets the words so far each time the speaker pauses, and `onSpeech` hears
    /// each time they start speaking, so what a pause reported is known to be out of
    /// date. Neither is called with a recognizer that only knows what it heard at the end.
    public func start(
        onLevel: @escaping @Sendable (Double) -> Void,
        onPause: (@Sendable (String) async -> Void)? = nil,
        onSpeech: (@Sendable () async -> Void)? = nil
    ) async throws -> ChannelInfo {
        let (chunks, audio) = AsyncStream<AudioChunk>.makeStream()
        self.audio = audio
        let info = try await source.start { chunk in
            onLevel(LevelMeter.rmsDBFS(chunk.samples))
            audio.yield(chunk)
        }
        // A source can't be stopped until it has started.
        if isOver {
            source.stop()
        }
        let stream: any SpeechStream
        do {
            stream = try await speech.openStream(for: .me)
        } catch {
            source.stop()
            audio.finish()
            throw error
        }
        self.stream = stream
        self.onPause = onPause
        self.onSpeech = onSpeech
        let early = onPause == nil ? nil : stream as? any EarlySpeechStream
        receiving = Task { await self.receive(stream.events) }
        sending = Task {
            for await chunk in chunks {
                try await stream.send(chunk)
                await self.listen(to: chunk, early: early)
            }
        }
        return info
    }

    /// Stops the microphone, so nothing said from now on is heard, even while the
    /// recognizer is still opening and `finish()` has to wait for it.
    public func stopListening() {
        isOver = true
        source.stop()
        audio?.finish()
    }

    /// Stops capturing and waits for the recognizer to settle what it has heard.
    public func finish() async -> Heard {
        stopListening()
        do {
            try await sending?.value
        } catch {
            note(error)
        }
        // A pause's transcription under way will be done before one started now.
        if let hearing, hasBeenQuiet(since: hearing.soundFrames) {
            await hearing.task.value
        }
        if problem == nil, let heardAtPause, hasBeenQuiet(since: heardAtPause.soundFrames) {
            discardStream()
            return Heard(text: heardAtPause.words)
        }
        await stream?.finish()
        await receiving?.value
        var text = finals.joined(separator: " ")
        if text.isEmpty, let heardAtPause {
            text = heardAtPause.words
        }
        return Heard(text: text, problem: problem)
    }

    private func hasBeenQuiet(since soundFrames: Int) -> Bool {
        voice.soundFrames - soundFrames <= Self.longestClick
    }

    /// Stops at once and throws away what was heard.
    public func cancel() {
        stopListening()
        onPause = nil
        sending?.cancel()
        discardStream()
    }

    /// Closes the stream without waiting for words nobody will read.
    private func discardStream() {
        receiving?.cancel()
        if let stream {
            Task { await stream.finish() }
        }
    }

    private func listen(to chunk: AudioChunk, early: (any EarlySpeechStream)?) async {
        if firstSoundAt == nil, chunk.samples.contains(where: { $0 != 0 }) {
            firstSoundAt = chunk.capturedAt - SampleClock.duration(ofSamples: chunk.samples.count)
        }
        for change in voice.process(chunk.samples) {
            switch change {
            case .speechStarted:
                if early != nil {
                    await onSpeech?()
                }
            case .speechEnded(let end):
                lastWordEnd = end
                hasUnheardWords = true
            }
        }
        if let early {
            hearPause(with: early)
        }
    }

    private func hearPause(with stream: any EarlySpeechStream) {
        let quietMs = Int(((voice.position - voice.lastLoudAt) * 1000).rounded())
        let isPaused = !voice.isSpeaking && quietMs >= Self.pauseMs
        guard hasUnheardWords, isPaused, hearing == nil, !isOver, voice.position < Self.longestHeardEarly else {
            return
        }
        let (position, soundFrames) = (voice.position, voice.soundFrames)
        hearing = (Task { await self.hearSoFar(stream, until: position, soundFrames) }, soundFrames)
    }

    /// Transcribes the audio so far and reports it, unless a sound came in the meantime:
    /// then these are not all the words, and the next quiet moment tries again.
    private func hearSoFar(_ stream: any EarlySpeechStream, until position: Double, _ soundFrames: Int) async {
        defer { hearing = nil }
        guard let words = try? await stream.heardSoFar() else {
            // Asked again once more has been said, not at every chunk of this pause.
            hasUnheardWords = false
            return
        }
        // Once the dictation is over, a click can't turn out to be the start of a word.
        guard voice.lastLoudAt <= position || (isOver && hasBeenQuiet(since: soundFrames)) else {
            return
        }
        hasUnheardWords = false
        if !words.isEmpty {
            heardAtPause = (words, soundFrames)
        }
        await onPause?(words)
        // Speech that began while the pause was being reported was announced too soon.
        if voice.isSpeaking {
            await onSpeech?()
        }
    }

    private func receive(_ events: AsyncThrowingStream<SpeechEvent, any Error>) async {
        do {
            for try await event in events where event.kind == .final {
                finals.append(event.text)
            }
        } catch {
            note(error)
        }
    }

    private func note(_ error: any Error) {
        if problem == nil {
            problem = ErrorText.describe(error)
        }
    }
}
