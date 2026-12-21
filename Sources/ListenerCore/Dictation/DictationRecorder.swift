/// One dictation from start to stop: audio from a source into a speech stream, and the
/// stream's finals joined into what was heard.
///
/// Capture starts first and its audio is held until the recognizer is ready, so the
/// first word is not lost while the model loads.
///
/// With a recognizer that can say what it has heard so far, the recorder also reports
/// the words at each pause, so they can be tidied before the speaker presses stop.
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
    private var isHearingSoFar = false
    private var isOver = false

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
                if let early {
                    await self.listenForPause(in: chunk, of: early)
                }
            }
        }
        return info
    }

    /// Stops capturing and waits for the recognizer to settle what it has heard.
    public func finish() async -> Heard {
        isOver = true
        source.stop()
        audio?.finish()
        do {
            try await sending?.value
        } catch {
            note(error)
        }
        await stream?.finish()
        await receiving?.value
        return Heard(text: finals.joined(separator: " "), problem: problem)
    }

    /// Stops at once and throws away what was heard.
    public func cancel() {
        isOver = true
        onPause = nil
        source.stop()
        audio?.finish()
        sending?.cancel()
        if let stream {
            Task { await stream.finish() }
        }
    }

    private func listenForPause(in chunk: AudioChunk, of stream: any EarlySpeechStream) async {
        for change in voice.process(chunk.samples) {
            switch change {
            case .speechStarted: await onSpeech?()
            case .speechEnded: hasUnheardWords = true
            }
        }
        let quietMs = Int(((voice.position - voice.lastLoudAt) * 1000).rounded())
        let isPaused = !voice.isSpeaking && quietMs >= Self.pauseMs
        guard hasUnheardWords, isPaused, !isHearingSoFar, !isOver, voice.position < Self.longestHeardEarly else {
            return
        }
        isHearingSoFar = true
        Task { await self.hearSoFar(stream) }
    }

    /// Transcribes the audio so far and reports it, unless a sound came in the meantime:
    /// then these are not all the words, and the next quiet moment tries again.
    private func hearSoFar(_ stream: any EarlySpeechStream) async {
        defer { isHearingSoFar = false }
        let began = voice.position
        guard let words = try? await stream.heardSoFar() else {
            // Asked again once more has been said, not at every chunk of this pause.
            hasUnheardWords = false
            return
        }
        guard voice.lastLoudAt <= began else {
            return
        }
        hasUnheardWords = false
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
