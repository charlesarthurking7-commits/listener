import Foundation
import Testing

@testable import ListenerCore

struct DictationBenchmarkTests {
    @Test func everyFixtureLineIsAClipThatEndsQuiet() throws {
        let fixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
        let clips = try DictationBenchmark.clips(in: fixtures)
        #expect(clips.count > 30)
        #expect(clips.prefix(5).map(\.quiet) == [0.25, 0.45, 0.8, 1.4, 0.25])
        for clip in clips {
            var voice = VoiceActivityDetector()
            _ = voice.process(clip.audio.samples)
            #expect(!clip.words.isEmpty)
            #expect(voice.lastLoudAt > 0.2)
            // The line, its lead-in and its quiet, with no more than a breath besides.
            #expect((clip.quiet...clip.quiet + 0.3).contains(voice.position - voice.lastLoudAt))
        }
    }

    @Test func reportsTheMedianTimesAndTheWordsThatWereWrong() {
        func run(_ quiet: Double, settled: Int, typed: Int, outcome: TidyAhead.Outcome, says: String)
            -> DictationBenchmark.Run
        {
            let audio = WAVAudio(sampleRate: AudioChunk.sampleRate, channelCount: 1, samples: [])
            return DictationBenchmark.Run(
                clip: .init(audio: audio, words: "Send it to Isla.", quiet: quiet), heard: "send it to eyler",
                typed: says,
                timings: DictationTimings(
                    microphone: nil, secondsAfterLastWord: quiet, settled: .milliseconds(settled),
                    typed: .milliseconds(typed), outcome: outcome),
                cost: 0.001)
        }
        let report = DictationBenchmark.report([
            run(0.8, settled: 10, typed: 100, outcome: .used(lead: .zero), says: "Send it to Isla."),
            run(0.25, settled: 80, typed: 700, outcome: .notStarted, says: "Send it to Isla."),
            run(0.25, settled: 90, typed: 1300, outcome: .used(lead: .zero), says: "Send it to Eyler."),
        ])
        #expect(
            report == """
                Quiet         Settled       Typed         Ahead
                0.25 s        85 ms         1.00 s        1 of 2
                0.80 s        10 ms         100 ms        1 of 1

                Words wrong of 12: 3 as heard, 1 as typed. Tidying cost $0.0030.
                """)
    }
}
