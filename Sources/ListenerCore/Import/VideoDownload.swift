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
        guard var reason = lastError(in: errorOutput) else {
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

    /// What to add to a failure that an old yt-dlp could explain: the site refused the
    /// download, offered no format it could use, or broke it in a way it wants reported.
    /// A video that is private or gone gets no hint, since updating would not help.
    public static func updateHint(errorOutput: String, version: String, now: Date = Date()) -> String? {
        let signs = ["HTTP Error 403", "Requested format is not available", "Confirm you are on the latest version"]
        guard let error = lastError(in: errorOutput), signs.contains(where: error.contains),
            let age = age(ofVersion: version, now: now), age >= 21
        else {
            return nil
        }
        return "Your yt-dlp is \(age / 7) weeks old, which may be why. Update it with: brew upgrade yt-dlp"
    }

    /// Days since a version came out: yt-dlp's versions are dates, such as "2026.10.26".
    private static func age(ofVersion version: String, now: Date) -> Int? {
        let numbers = version.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").map { Int($0) }
        guard numbers.count >= 3, let year = numbers[0], let month = numbers[1], let day = numbers[2] else {
            return nil
        }
        let calendar = Calendar(identifier: .gregorian)
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
            .flatMap { calendar.dateComponents([.day], from: $0, to: now).day }
    }

    private static func lastError(in errorOutput: String) -> String? {
        errorOutput.split(whereSeparator: \.isNewline).last { $0.hasPrefix("ERROR:") }
            .map { String($0.dropFirst("ERROR:".count)) }
    }
}
