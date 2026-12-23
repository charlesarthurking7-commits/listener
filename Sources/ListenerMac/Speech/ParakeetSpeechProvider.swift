import FluidAudio
import Foundation
import ListenerCore
import Synchronization

/// Parakeet Ultra, a post-trained NVIDIA Parakeet TDT 0.6B v3, on the Mac's Neural
/// Engine through FluidAudio. Free and on the Mac like Apple's recognizer, and on the
/// fixture channels read as dictations it made 30 word errors in 496 against Apple's 43.
///
/// It transcribes a stretch of audio at once rather than streaming, about 150 times
/// faster than real time, so a stream holds the dictation and transcribes it whole when
/// it finishes: a few hundred milliseconds even for a minute of speech. Asked what it
/// has heard so far, it transcribes what it holds in the same way.
///
/// The model (about 600 MB) downloads once from Hugging Face and loads in the
/// background. A stream asked for before it is ready fails at once, so dictation can
/// use another recognizer rather than wait.
public final class ParakeetSpeechProvider: SpeechToTextProvider {
    public let displayName = "Parakeet Ultra (on-device)"
    private let model: ParakeetModel

    public init(paths: ListenerPaths = .current) {
        model = ParakeetModel.shared(for: paths)
    }

    /// Downloads the model if needed and loads it, so the first dictation can use it.
    public func prepare() async throws {
        _ = try await model.recognizers()
    }

    public func openStream(for speaker: ListenerCore.Speaker) async throws -> any SpeechStream {
        guard let recognizers = await model.loadedRecognizers() else {
            throw ParakeetError.notReady
        }
        return ParakeetStream(manager: recognizers.dictation, earlyManager: recognizers.early)
    }
}

/// Parakeet on a whole recording, for imports. It reads the file from disk a stretch at
/// a time, so an hour of audio is never all in memory, and gives each piece of a word
/// its time. It uses the model dictation has loaded, never a copy of its own.
public struct ParakeetFileTranscriber: Sendable {
    public static let displayName = "Parakeet Ultra (on-device)"
    /// FluidAudio reports progress for audio longer than 15 s. A stream asked for and
    /// then never finished would be handed to the next recording, already ended.
    private static let progressFromSeconds = 16.0

    private let model: ParakeetModel

    public init(paths: ListenerPaths = .current) {
        model = ParakeetModel.shared(for: paths)
    }

    public func prepare() async throws {
        _ = try await model.recognizers()
    }

    /// The words in a mono audio file, with their times. `onProgress` runs from 0 to 1.
    public func transcribe(_ audio: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws
        -> RecordingTranscript
    {
        let manager = try await model.recognizers().files
        var watching: Task<Void, any Error>?
        if try RecordingAudio.seconds(of: audio) > Self.progressFromSeconds {
            let progress = await manager.transcriptionProgressStream
            watching = Task {
                for try await fraction in progress {
                    onProgress(fraction)
                }
            }
        }
        defer { watching?.cancel() }

        var state = try TdtDecoderState(decoderLayers: AsrModelVersion.ultra.decoderLayers)
        let result = try await manager.transcribe(audio, decoderState: &state, language: .english)
        var tokens = result.timedTokens
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if tokens.isEmpty, !text.isEmpty {
            tokens = [TimedToken(text: " \(text)", start: 0, end: result.duration)]
        }
        return RecordingTranscript(tokens: tokens, duration: result.duration)
    }

    /// FluidAudio turns a long file into a raw copy in the temporary folder and reads
    /// that. It deletes the copy itself, unless the conversion fails or the app dies
    /// first: these are the copies made since `date`, for an import to delete with its
    /// own folder.
    public static func convertedCopies(since date: Date) -> [URL] {
        let folder = FileManager.default.temporaryDirectory
        let files =
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]))
            ?? []
        return files.filter { file in
            guard file.lastPathComponent.hasPrefix("fluidaudio-streaming-"), file.pathExtension == "raw" else {
                return false
            }
            let created = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantFuture
            return created >= date
        }
    }
}

public enum ParakeetError: Error, CustomStringConvertible {
    case notReady

    public var description: String {
        switch self {
        case .notReady: "The Parakeet model is still loading."
        }
    }
}

/// Loads the model once for the whole app, however many ask. It is about 600 MB in
/// memory, so dictation and imports share it: each has a recognizer of its own on the
/// same loaded model, and a long recording never keeps a dictation waiting. Nor does a
/// dictation's last pause keep its stop waiting.
private actor ParakeetModel {
    struct Recognizers: Sendable {
        let dictation: AsrManager
        /// For what a dictation has heard so far, while `dictation` waits for the stop.
        let early: AsrManager
        let files: AsrManager
    }

    private static let models = Mutex<[URL: ParakeetModel]>([:])

    /// The one model for the copy on disk in Listener's folder.
    static func shared(for paths: ListenerPaths) -> ParakeetModel {
        let directory = paths.supportDirectory.appendingPathComponent("Models/FluidAudio/parakeet-ultra")
        return models.withLock { models in
            if let model = models[directory] {
                return model
            }
            let model = ParakeetModel(directory: directory)
            models[directory] = model
            return model
        }
    }

    private let directory: URL
    private var loading: Task<Recognizers, any Error>?
    private var loaded: Recognizers?

    private init(directory: URL) {
        self.directory = directory
    }

    func recognizers() async throws -> Recognizers {
        if let loaded {
            return loaded
        }
        let task = loading ?? Task { [directory] in try await Self.load(from: directory) }
        loading = task
        do {
            let recognizers = try await task.value
            loaded = recognizers
            return recognizers
        } catch {
            // The next attempt starts afresh, for example once the Mac is back online.
            loading = nil
            throw error
        }
    }

    /// The recognizers if the model has loaded. Otherwise starts loading it and returns nil.
    func loadedRecognizers() -> Recognizers? {
        if loaded == nil, loading == nil {
            Task { _ = try? await recognizers() }
        }
        return loaded
    }

    private static func load(from directory: URL) async throws -> Recognizers {
        let started = ContinuousClock.now
        let models = try await AsrModels.downloadAndLoad(to: directory, version: .ultra)
        let dictation = AsrManager(config: .default)
        try await dictation.loadModels(models)
        let seconds = (ContinuousClock.now - started).inSeconds
        Log.speech.notice("Parakeet Ultra ready after \(seconds, format: .fixed(precision: 1)) s")
        return Recognizers(
            dictation: dictation, early: AsrManager(config: .default, models: models),
            files: AsrManager(config: .default, models: models))
    }
}

extension ASRResult {
    fileprivate var timedTokens: [TimedToken] {
        (tokenTimings ?? []).map { TimedToken(text: $0.token, start: $0.startTime, end: $0.endTime) }
    }
}

/// Holds a dictation's audio and transcribes it whole when the stream finishes.
private final class ParakeetStream: EarlySpeechStream, Sendable {
    let events: AsyncThrowingStream<SpeechEvent, any Error>
    private let output: AsyncThrowingStream<SpeechEvent, any Error>.Continuation
    private let manager: AsrManager
    private let earlyManager: AsrManager
    private let samples = Mutex<[Float]>([])

    init(manager: AsrManager, earlyManager: AsrManager) {
        (events, output) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
        self.manager = manager
        self.earlyManager = earlyManager
        // With nobody left to read it, finishing has nothing to transcribe.
        output.onTermination = { [weak self] _ in
            self?.samples.withLock { $0 = [] }
        }
    }

    func send(_ chunk: AudioChunk) async throws {
        samples.withLock { samples in
            samples.append(contentsOf: chunk.samples.lazy.map { Float($0) / 32768 })
        }
    }

    func heardSoFar() async throws -> String {
        try await transcribe(with: earlyManager)?.text ?? ""
    }

    func finish() async {
        do {
            if let heard = try await transcribe(with: manager), !heard.text.isEmpty {
                output.yield(SpeechEvent(kind: .final, text: heard.text, audioStart: 0, audioEnd: heard.duration))
            }
            output.finish()
        } catch {
            output.finish(throwing: error)
        }
    }

    /// The audio held so far as text, or nil when there is none yet.
    private func transcribe(with manager: AsrManager) async throws -> (text: String, duration: Double)? {
        var audio = samples.withLock { $0 }
        guard !audio.isEmpty else {
            return nil
        }
        // Parakeet refuses less than 0.3 s; silence makes up a short "Yes." to a second.
        if audio.count < AudioChunk.sampleRate {
            audio += [Float](repeating: 0, count: AudioChunk.sampleRate - audio.count)
        }
        var state = try TdtDecoderState(decoderLayers: AsrModelVersion.ultra.decoderLayers)
        let result = try await manager.transcribe(audio, decoderState: &state, language: .english)
        let text = RecordingTurns.textWithoutSeamCopies(of: result.timedTokens) ?? result.text
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), result.duration)
    }
}
