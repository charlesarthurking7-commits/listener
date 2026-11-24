import Foundation

/// How Listener asks yt-dlp for a video's audio and reads what it prints back. Running
/// the tool is up to the Mac side.
public enum VideoDownload {
    public static let tool = "yt-dlp"
    public static let missingTool =
        "Links need yt-dlp, which is not installed. Install it with: brew install yt-dlp"

    public enum Output: Sendable, Equatable {
        case title(String)
        /// From 0 to 1.
        case progress(Double)
        /// The file the download ended up in.
        case file(URL)
    }

    /// The arguments for one video's audio, saved as `audio` with its own extension in
    /// `folder`. An m4a or mp3 is asked for first, then a whole mp4, since those are what
    /// AVFoundation reads without ffmpeg. The link comes after "--", so nothing in it
    /// can be read as an option, and the user's own yt-dlp config is left out: it could
    /// send the file somewhere other than the folder that gets deleted.
    public static func arguments(link: URL, folder: URL) -> [String] {
        [
            "--ignore-config", "--no-playlist",
            "--format", "bestaudio[ext=m4a]/bestaudio[ext=mp3]/best[ext=mp4]/bestaudio/best",
            "--output", folder.appendingPathComponent("audio.%(ext)s").path,
            "--no-simulate",
            "--print", "before_dl:title %(title)s",
            "--print", "after_move:file %(filepath)s",
            "--progress", "--newline",
            "--progress-template",
            "download:progress %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
            "--", link.absoluteString,
        ]
    }

    /// One line of yt-dlp's standard output, as asked for by `arguments`.
    public static func parse(_ line: String) -> Output? {
        guard let space = line.firstIndex(of: " ") else {
            return nil
        }
        let rest = String(line[line.index(after: space)...])
        switch line[..<space] {
        case "title":
            return rest.isEmpty ? nil : .title(rest)
        case "file":
            return rest.isEmpty ? nil : .file(URL(fileURLWithPath: rest))
        case "progress":
            // Bytes so far, then the total, then an estimate for when the total is unknown.
            let numbers = rest.split(separator: " ").map { Double($0) }
            guard numbers.count == 3, let done = numbers[0], let total = numbers[1] ?? numbers[2], total > 0 else {
                return nil
            }
            return .progress(min(done / total, 1))
        default:
            return nil
        }
    }

    /// Why a download failed, from what yt-dlp wrote to standard error: its last error
    /// without the extractor's tag, the advice on yt-dlp's own options, or the request
    /// to report a bug.
    public static func failure(errorOutput: String, exitCode: Int32) -> String {
        let errors = errorOutput.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("ERROR:") }
        guard var reason = errors.last.map({ String($0.dropFirst("ERROR:".count)) }) else {
            return "yt-dlp could not fetch the video (it stopped with code \(exitCode))."
        }
        // "[youtube] dQw4w9WgXcQ: Private video": the site's tag, then the video's ID.
        if let tag = reason.firstMatch(of: #/^\s*\[[^\]]+\] /#) {
            reason = String(reason[tag.range.upperBound...].replacing(#/^[^:\s]+: /#, with: ""))
        }
        for cut in [" Use --", "; please report", " (caused by", " Please report"] {
            if let range = reason.range(of: cut) {
                reason = String(reason[..<range.lowerBound])
            }
        }
        reason = reason.trimmingCharacters(in: .whitespaces)
        return "yt-dlp could not fetch the video: \(reason)\(reason.hasSuffix(".") ? "" : ".")"
    }
}
