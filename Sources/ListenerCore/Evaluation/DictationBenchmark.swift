import Foundation

/// The same dictations every time, to compare builds, Macs and settings by: how soon the
/// text comes after the stop, and how many of its words are wrong.
public enum DictationBenchmark {
    /// One line of a scripted call, with the quiet a speaker leaves before the stop.
    public struct Clip: Sendable, Equatable {
        public var audio: WAVAudio
        public var words: String
        public var quiet: Double
    }

    public struct Run: Sendable {
        public var quiet: Double
        public var timings: DictationTimings
        public var heard: WordErrorRate
        public var typed: WordErrorRate
        public var cost: Double

        public init(clip: Clip, heard: String, typed: String, timings: DictationTimings, cost: Double) {
            quiet = clip.quiet
            self.timings = timings
            self.heard = WordErrorRate(reference: clip.words, hypothesis: heard)
            self.typed = WordErrorRate(reference: clip.words, hypothesis: typed)
            self.cost = cost
        }
    }

    /// Quick and slow to the stop: people take 0.25 to 1.4 s. The clips take turns at them.
    static let quiets = [0.25, 0.45, 0.8, 1.4]
    /// Kept from before each line, so its first word is not clipped.
    private static let leadIn = 0.2

    /// The lines of every call in `folder`: folders of me.wav, them.wav and script.json,
    /// like those in Fixtures.
    public static func clips(in folder: URL) throws -> [Clip] {
        let calls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("script.json").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var clips: [Clip] = []
        for call in calls {
            let script = try ConversationScript.load(from: call.appendingPathComponent("script.json"))
            let recordings = try [
                Speaker.me: WAVReader.read(url: call.appendingPathComponent("me.wav")),
                .them: WAVReader.read(url: call.appendingPathComponent("them.wav")),
            ]
            for line in script.lines {
                guard let recording = recordings[line.speaker] else {
                    continue
                }
                let quiet = quiets[clips.count % quiets.count]
                clips.append(Clip(audio: cut(line, from: recording, quiet: quiet), words: line.text, quiet: quiet))
            }
        }
        return clips
    }

    private static func cut(_ line: ConversationScript.Line, from recording: WAVAudio, quiet: Double) -> WAVAudio {
        let rate = Double(recording.sampleRate)
        let start = max(0, Int((line.start - leadIn) * rate)) * recording.channelCount
        let end = min(recording.frameCount, Int(line.end * rate)) * recording.channelCount
        let silence = [Int16](repeating: 0, count: Int(quiet * rate) * recording.channelCount)
        return WAVAudio(
            sampleRate: recording.sampleRate, channelCount: recording.channelCount,
            samples: Array(recording.samples[min(start, end)..<end]) + silence)
    }

    /// The median times for each length of quiet, then the words that were wrong.
    public static func report(_ runs: [Run]) -> String {
        guard !runs.isEmpty else {
            return "Nothing was dictated."
        }
        func median(_ durations: [Duration]) -> String {
            DisplayFormat.latency(milliseconds: percentile(durations.map { $0.inSeconds * 1000 }.sorted(), 0.5))
        }
        func row(_ cells: [String]) -> String {
            cells.map { $0.padding(toLength: 14, withPad: " ", startingAt: 0) }.joined()
        }
        var lines = [row(["Quiet", "Settled", "Typed", "Ahead"])]
        for (quiet, runs) in Dictionary(grouping: runs, by: \.quiet).sorted(by: { $0.key < $1.key }) {
            let ahead = runs.filter {
                if case .used = $0.timings.outcome { true } else { false }
            }
            lines.append(
                row([
                    String(format: "%.2f s", quiet), median(runs.map(\.timings.settled)),
                    median(runs.map(\.timings.typed)), "\(ahead.count) of \(runs.count)",
                ]))
        }
        let words = runs.reduce(0) { $0 + $1.heard.referenceWords }
        let (heard, typed) = runs.reduce((0, 0)) { ($0.0 + $1.heard.errors, $0.1 + $1.typed.errors) }
        let cost = DisplayFormat.preciseCost(runs.reduce(0) { $0 + $1.cost })
        lines.append("")
        lines.append("Words wrong of \(words): \(heard) as heard, \(typed) as typed. Tidying cost \(cost).")
        return lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
    }
}
