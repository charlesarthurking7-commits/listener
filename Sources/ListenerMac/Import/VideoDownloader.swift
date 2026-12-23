import Foundation
import ListenerCore
import Synchronization

struct VideoDownloadFailure: Error, CustomStringConvertible {
    let description: String
}

/// Runs yt-dlp for a link's audio. The tool is started directly with its arguments as a
/// list, never through a shell, so nothing in a link is ever interpreted.
enum VideoDownloader {
    /// Where Homebrew installs. An app opened from Finder does not get the shell's PATH,
    /// and yt-dlp looks on its own PATH for the JavaScript runtime YouTube needs.
    private static let homebrewFolders = ["/opt/homebrew/bin", "/usr/local/bin"]

    static func findTool() -> URL? {
        searchFolders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(VideoDownload.tool) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static var searchFolders: [String] {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").map(String.init) + homebrewFolders
    }

    /// Downloads into `folder` and returns the file with the video's title. Cancelling
    /// the task stops yt-dlp, and this only returns once it has exited, so nothing is
    /// still writing to `folder` when the caller deletes it.
    static func download(
        _ link: URL, into folder: URL, onTitle: @escaping @Sendable (String) -> Void,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> DownloadedAudio {
        guard let tool = findTool() else {
            throw VideoDownloadFailure(description: VideoDownload.missingTool)
        }
        let process = Process()
        process.executableURL = tool
        process.arguments = VideoDownload.arguments(link: link, folder: folder)
        process.currentDirectoryURL = folder
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchFolders.joined(separator: ":")
        environment[SecretName.anthropicAPIKey.rawValue] = nil
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let exited = DispatchGroup()
        exited.enter()
        process.terminationHandler = { _ in exited.leave() }
        try process.run()

        return try await withTaskCancellationHandler {
            var title: String?
            var file: URL?
            // Both pipes are read to their end, so yt-dlp never blocks on a full one.
            async let errorLines = lines(from: errors.fileHandleForReading).reduce(into: [String]()) { $0.append($1) }
            for await line in lines(from: output.fileHandleForReading) {
                switch VideoDownload.parse(line) {
                case .title(let name):
                    title = name
                    onTitle(name)
                case .progress(let fraction):
                    onProgress(fraction)
                case .file(let saved):
                    file = saved
                case nil:
                    break
                }
            }
            let errorOutput = await errorLines.joined(separator: "\n")
            await withCheckedContinuation { continuation in
                exited.notify(queue: .global()) { continuation.resume() }
            }
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                let reason = VideoDownload.failure(errorOutput: errorOutput, exitCode: process.terminationStatus)
                let hint = await version(of: tool).flatMap {
                    VideoDownload.updateHint(errorOutput: errorOutput, version: $0)
                }
                throw VideoDownloadFailure(description: [reason, hint].compactMap(\.self).joined(separator: " "))
            }
            guard let file, FileManager.default.fileExists(atPath: file.path) else {
                throw VideoDownloadFailure(description: "yt-dlp finished without saving the video's audio.")
            }
            return DownloadedAudio(file: file, title: title ?? link.absoluteString)
        } onCancel: {
            stop(process)
        }
    }

    private static func version(of tool: URL) async -> String? {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["--ignore-config", "--version"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        guard (try? process.run()) != nil else {
            return nil
        }
        return await lines(from: output.fileHandleForReading).first { _ in true }
    }

    /// The lines written to a pipe, each as soon as it is there. `FileHandle.bytes`
    /// holds lines back until its buffer fills, so a download's progress would all
    /// arrive at the end.
    private static func lines(from pipe: FileHandle) -> AsyncStream<String> {
        AsyncStream { continuation in
            let unfinished = Mutex(Data())
            pipe.readabilityHandler = { pipe in
                let data = pipe.availableData
                let lines = unfinished.withLock { unfinished in
                    unfinished.append(data)
                    var lines: [String] = []
                    while let newline = unfinished.firstIndex(of: UInt8(ascii: "\n")) {
                        lines.append(String(decoding: unfinished[..<newline], as: UTF8.self))
                        unfinished.removeSubrange(...newline)
                    }
                    // No data means the pipe has closed: what is left is the last line.
                    if data.isEmpty, !unfinished.isEmpty {
                        lines.append(String(decoding: unfinished, as: UTF8.self))
                    }
                    return lines
                }
                for line in lines {
                    continuation.yield(line)
                }
                if data.isEmpty {
                    pipe.readabilityHandler = nil
                    continuation.finish()
                }
            }
        }
    }

    /// Asks yt-dlp to stop the way Control-C does, so it stops anything it started too,
    /// and ends it outright if it has not gone a few seconds later.
    private static func stop(_ process: Process) {
        guard process.isRunning else {
            return
        }
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
