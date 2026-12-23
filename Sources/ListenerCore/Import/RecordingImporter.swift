import Foundation

/// What an import needs from the Mac it runs on: fetching a link's audio, reading a
/// file's, and recognising the speech in it.
public protocol RecordingTools: Sendable {
    /// The recognizer's name, as saved with the recording.
    var recognizerName: String { get }

    /// Downloads the audio of the video behind `link` into `folder`. `onTitle` gets the
    /// video's title as soon as it is known, and `onProgress` how far the download is,
    /// from 0 to 1.
    func download(
        _ link: URL, into folder: URL, onTitle: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedAudio

    /// A file the recognizer can read: `file` itself, or its audio written into `folder`.
    func readableAudio(for file: URL, in folder: URL) async throws -> URL

    /// Loads the recognizer, downloading its model the first time.
    func prepareRecognizer() async throws

    /// The words in `audio` with their times. `onProgress` runs from 0 to 1.
    func transcribe(_ audio: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws
        -> RecordingTranscript
}

public struct DownloadedAudio: Sendable, Equatable {
    public var file: URL
    public var title: String

    public init(file: URL, title: String) {
        self.file = file
        self.title = title
    }
}

/// Where an import has got to.
public enum ImportStage: Sendable, Equatable {
    /// Another import, in the app or the command line, has to end first.
    case waitingForAnotherImport
    /// Nil until the download says how large it is.
    case downloading(Double?)
    /// Reading the file, and loading the recognizer the first time.
    case preparing
    case transcribing(Double)
    /// The transcript is saved and its summary is being written.
    case summarising

    /// What is happening, for a progress line.
    public var label: String {
        switch self {
        case .waitingForAnotherImport: "Waiting for another import"
        case .downloading: "Downloading"
        case .preparing: "Getting the audio ready"
        case .transcribing: "Transcribing"
        case .summarising: "Writing the summary"
        }
    }

    /// How far a step that can tell has got, from 0 to 1.
    public var fraction: Double? {
        switch self {
        case .downloading(let fraction): fraction
        case .transcribing(let fraction): fraction
        case .waitingForAnotherImport, .preparing, .summarising: nil
        }
    }
}

public enum ImportUpdate: Sendable, Equatable {
    case stage(ImportStage)
    /// A link's own title, once known.
    case title(String)
    /// The transcript is saved in this folder. Its audio is already deleted.
    case saved(URL)
}

/// Turns a link or a file into a saved recording: fetches the audio, transcribes it on
/// the Mac, saves the transcript the way a call's is saved but among the recordings,
/// and has its summary written.
///
/// Audio only ever exists inside the scratch folder's scope. It is deleted before the
/// transcript is saved, whether the import worked, failed or was cancelled, and a file
/// picked from disk is only read.
public struct RecordingImporter: Sendable {
    /// Seconds each step took. Nil for a step that did not run.
    public struct Timings: Sendable, Equatable {
        public var download: Double?
        /// Reading the file and loading the recognizer.
        public var preparation = 0.0
        public var transcription = 0.0
        public var summary: Double?
    }

    public struct Imported: Sendable, Equatable {
        /// The saved recording's folder.
        public var directory: URL
        public var title: String
        /// The recording's length in seconds.
        public var duration: Double
        public var turnCount: Int
        /// Why a summary that was wanted is missing. The next launch tries it once more.
        public var summaryProblem: String?
        public var timings: Timings
    }

    public var tools: any RecordingTools
    public var scratch: ImportScratch
    public var paths: ListenerPaths

    public init(tools: any RecordingTools, scratch: ImportScratch = ImportScratch(), paths: ListenerPaths = .current) {
        self.tools = tools
        self.scratch = scratch
        self.paths = paths
    }

    /// Runs one import to the end. Without `summaryModel`, or with summaries turned off,
    /// the recording is saved without one.
    public func run(
        _ source: ImportSource, settings: Settings, summaryModel: (any LanguageModelProvider)?,
        report: @escaping @Sendable (ImportUpdate) -> Void = { _ in }
    ) async throws -> Imported {
        let waiting = { report(.stage(.waitingForAnotherImport)) }
        let heard = try await scratch.withFolder(onWait: waiting) { folder in
            try await hear(source, in: folder, report: report)
        }
        // A recognizer that was nearly done when it was cancelled still returns its transcript.
        try Task.checkCancellation()
        let turns = RecordingTurns.turns(from: heard.transcript.tokens)
        guard !turns.isEmpty else {
            throw ImportError.noSpeech
        }

        let model = settings.summary.enabled ? summaryModel : nil
        let recording = SessionRecord.Recording(
            source: source.origin, title: heard.title, duration: heard.transcript.duration)
        let directory = try save(turns, of: recording, settings: settings, summaryDue: model != nil)
        report(.saved(directory))

        var imported = Imported(
            directory: directory, title: heard.title, duration: recording.duration, turnCount: turns.count,
            timings: heard.timings)
        if let model {
            report(.stage(.summarising))
            let started = ContinuousClock.now
            do {
                try await SessionSummarizer.summarize(directory: directory, settings: settings, model: model)
                imported.timings.summary = (ContinuousClock.now - started).inSeconds
            } catch {
                // A cancelled request can fail with an error of its own.
                try Task.checkCancellation()
                imported.summaryProblem = ErrorText.describe(error)
            }
        }
        return imported
    }

    private struct Heard {
        var transcript: RecordingTranscript
        var title: String
        var timings: Timings
    }

    /// Everything that needs the audio on disk.
    private func hear(
        _ source: ImportSource, in folder: URL, report: @escaping @Sendable (ImportUpdate) -> Void
    ) async throws -> Heard {
        var timings = Timings()
        var title = source.name
        let audio: URL
        switch source {
        case .file(let file):
            audio = file
        case .link(let link):
            report(.stage(.downloading(nil)))
            let started = ContinuousClock.now
            let download = try await tools.download(
                link, into: folder, onTitle: { report(.title($0)) },
                onProgress: { report(.stage(.downloading($0))) })
            timings.download = (ContinuousClock.now - started).inSeconds
            audio = download.file
            title = download.title
        }

        report(.stage(.preparing))
        let prepared = ContinuousClock.now
        let readable = try await tools.readableAudio(for: audio, in: folder)
        try await tools.prepareRecognizer()
        let started = ContinuousClock.now
        timings.preparation = (started - prepared).inSeconds
        report(.stage(.transcribing(0)))
        let transcript = try await tools.transcribe(readable) { report(.stage(.transcribing($0))) }
        timings.transcription = (ContinuousClock.now - started).inSeconds
        return Heard(transcript: transcript, title: title, timings: timings)
    }

    /// Saves the transcript as a session in the recordings folder: the files a call
    /// leaves, without audio whatever `storage.saveAudio` says. It starts now and is as
    /// long as the recording.
    private func save(
        _ turns: [Turn], of recording: SessionRecord.Recording, settings: Settings, summaryDue: Bool
    ) throws -> URL {
        // session.json keeps dates to the second. Starting on one, the length reads back exactly.
        let startedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let root = SessionStore.recordingsRoot(for: settings.storage, paths: paths)
        let store = try SessionStore(root: root, startedAt: startedAt)
        for turn in turns {
            try store.append(turn)
        }
        try store.write(
            SessionRecord(
                startedAt: startedAt, endedAt: startedAt.addingTimeInterval(recording.duration), channels: [],
                speechProvider: tools.recognizerName, settings: settings, turnCount: turns.count,
                cost: CostSummary(speechSeconds: [Speaker.them.rawValue: recording.duration]),
                summaryDue: summaryDue, recording: recording))
        try store.close()
        return store.directory
    }
}
