import Foundation
import ListenerCore

/// An import's tools on the Mac: yt-dlp for a link, AVFoundation to read a recording's
/// audio, and Parakeet to hear it.
public struct MacRecordingTools: RecordingTools {
    private let transcriber: ParakeetFileTranscriber

    public init(paths: ListenerPaths = .current) {
        transcriber = ParakeetFileTranscriber(paths: paths)
    }

    public var recognizerName: String { ParakeetFileTranscriber.displayName }

    public func download(
        _ link: URL, into folder: URL, onTitle: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedAudio {
        try await VideoDownloader.download(link, into: folder, onTitle: onTitle, onProgress: onProgress)
    }

    public func readableAudio(for file: URL, in folder: URL) async throws -> URL {
        try await RecordingAudio.readable(file, in: folder)
    }

    public func prepareRecognizer() async throws {
        try await transcriber.prepare()
    }

    public func transcribe(_ audio: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws
        -> RecordingTranscript
    {
        try await transcriber.transcribe(audio, onProgress: onProgress)
    }
}

extension ImportScratch {
    /// The temporary folder imports use on this Mac, with the copies FluidAudio makes
    /// outside it counted as an import's own.
    public static var onThisMac: ImportScratch {
        ImportScratch(strays: ParakeetFileTranscriber.convertedCopies)
    }
}

extension RecordingImporter {
    public static func onThisMac(paths: ListenerPaths = .current) -> RecordingImporter {
        RecordingImporter(tools: MacRecordingTools(paths: paths), scratch: .onThisMac, paths: paths)
    }
}
