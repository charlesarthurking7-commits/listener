import Foundation
import Testing

@testable import ListenerCore

struct VideoDownloadTests {
    @Test func asksForOneVideosAudioInTheFolder() {
        let link = URL(string: "https://www.youtube.com/watch?v=abc123&list=PL1")!
        let arguments = VideoDownload.arguments(link: link, folder: URL(fileURLWithPath: "/scratch/job"))

        #expect(arguments.contains("--no-playlist"))
        #expect(arguments.contains("--ignore-config"))
        #expect(value(after: "--format", in: arguments)?.hasPrefix("bestaudio[ext=m4a]/") == true)
        #expect(value(after: "--output", in: arguments) == "/scratch/job/audio.%(ext)s")
        // The link is last, after "--", so it can never be taken for an option.
        #expect(arguments.suffix(2) == ["--", "https://www.youtube.com/watch?v=abc123&list=PL1"])
    }

    @Test func readsTheTitleProgressAndFile() {
        #expect(VideoDownload.parse("title Me at the zoo") == .title("Me at the zoo"))
        #expect(VideoDownload.parse("progress 130048 309288 NA") == .progress(130048.0 / 309288.0))
        #expect(VideoDownload.parse("progress 500 NA 2000") == .progress(0.25))
        #expect(VideoDownload.parse("progress 2100 NA 2000") == .progress(1))
        #expect(
            VideoDownload.parse("file /scratch/job/audio.m4a") == .file(URL(fileURLWithPath: "/scratch/job/audio.m4a")))
    }

    @Test(arguments: ["progress 500 NA NA", "progress NA NA NA", "[download] Destination: audio.m4a", "", "title"])
    func ignoresLinesItDidNotAskFor(line: String) {
        #expect(VideoDownload.parse(line) == nil)
    }

    @Test func givesTheReasonAVideoCouldNotBeFetched() {
        let privateVideo = """
            WARNING: [youtube] Falling back to generic n function search
            ERROR: [youtube] abc123: Private video. Sign in if you've been granted access to this video. \
            Use --cookies-from-browser or --cookies for the authentication. See  https://github.com/yt-dlp
            """
        #expect(
            VideoDownload.failure(errorOutput: privateVideo, exitCode: 1)
                == "yt-dlp could not fetch the video: Private video. Sign in if you've been granted access to this video."
        )
        #expect(
            VideoDownload.failure(
                errorOutput: "ERROR: [youtube] abc123: Video unavailable. This video is not available", exitCode: 1)
                == "yt-dlp could not fetch the video: Video unavailable. This video is not available.")
        #expect(
            VideoDownload.failure(
                errorOutput:
                    "ERROR: [generic] Unable to download webpage: HTTP Error 404: Not Found (caused by <HTTPError 404>)",
                exitCode: 1)
                == "yt-dlp could not fetch the video: Unable to download webpage: HTTP Error 404: Not Found.")
        #expect(
            VideoDownload.failure(errorOutput: "ERROR: Unsupported URL: https://example.com/", exitCode: 1)
                == "yt-dlp could not fetch the video: Unsupported URL: https://example.com/.")
        #expect(
            VideoDownload.failure(errorOutput: "WARNING: something minor\n", exitCode: 2)
                == "yt-dlp could not fetch the video (it stopped with code 2).")
    }

    @Test(arguments: [
        "ERROR: unable to download video data: HTTP Error 403: Forbidden",
        "ERROR: [youtube] abc123: Requested format is not available. Use --list-formats for a list",
        "ERROR: [youtube] abc123: Unable to extract title; please report this issue on  https://github.com/yt-dlp "
            + "Confirm you are on the latest version using  yt-dlp -U",
    ])
    func suggestsUpdatingAnOldTool(error: String) {
        #expect(
            hint(error, version: "2026.10.26\n")
                == "Your yt-dlp is 7 weeks old, which may be why. Update it with: brew upgrade yt-dlp")
        // A nightly build's version has the time after the date.
        #expect(hint(error, version: "2026.10.26.232934") != nil)
        #expect(hint(error, version: "2026.12.12") == nil)
        #expect(hint(error, version: "unknown") == nil)
    }

    @Test(arguments: [
        "ERROR: [youtube] abc123: Private video. Sign in if you've been granted access to this video",
        "ERROR: [generic] gone: Unable to download webpage: HTTP Error 404: Not Found",
        "WARNING: [youtube] HTTP Error 403: Forbidden. Retrying\nERROR: [youtube] abc123: Video unavailable",
        "",
    ])
    func doesNotSuggestUpdatingWhenItWouldNotHelp(errorOutput: String) {
        #expect(hint(errorOutput, version: "2026.10.26") == nil)
    }

    /// The hint on 16 December 2026.
    private func hint(_ errorOutput: String, version: String) -> String? {
        let noon = DateComponents(year: 2026, month: 12, day: 16, hour: 12)
        let today = Calendar(identifier: .gregorian).date(from: noon)!
        return VideoDownload.updateHint(errorOutput: errorOutput, version: version, now: today)
    }

    private func value(after option: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: option).map { arguments[$0 + 1] }
    }
}
