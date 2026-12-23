import Testing

@testable import ListenerCore

struct SpeechTraceTests {
    private func turn(_ speaker: Speaker, _ text: String, _ start: Double, _ end: Double) -> Turn {
        Turn(id: Int(start * 10), speaker: speaker, text: text, start: start, end: end)
    }

    @Test func eachSideIsInTheSlicesItSpokeIn() {
        let trace = SpeechTrace(
            turns: [turn(.them, "can you hear me", 0, 2), turn(.me, "yes I can hear", 6, 8)], length: 10, slices: 5)
        #expect(trace.them.map { $0 > 0 } == [true, false, false, false, false])
        #expect(trace.me.map { $0 > 0 } == [false, false, false, true, false])
    }

    @Test func fastTalkingIsTallerThanSlow() {
        let words = "one two three four five six"
        let trace = SpeechTrace(turns: [turn(.me, words, 0, 1), turn(.me, words, 5, 10)], length: 10, slices: 10)
        #expect(trace.me[0] == 1)
        #expect(trace.me[5...].allSatisfy { $0 < 0.5 })
    }

    @Test func oneBurstDoesNotFlattenTheRest() {
        let steady = (0..<40).map { turn(.them, "steady talk", Double($0), Double($0) + 1) }
        let burst = turn(.me, String(repeating: "burst ", count: 60), 40, 41)
        let trace = SpeechTrace(turns: steady + [burst], length: 41, slices: 41)
        #expect(trace.me[40] == 1)
        #expect(trace.them[..<40].allSatisfy { $0 == 1 })
    }

    @Test func aTurnPastTheEndStaysOnThePicture() {
        let trace = SpeechTrace(turns: [turn(.me, "goodbye", 11, 12)], length: 10, slices: 4)
        #expect(trace.me == [0, 0, 0, 1])
    }

    @Test func nothingSaidIsFlat() {
        #expect(SpeechTrace(turns: [], length: 60, slices: 3).me == [0, 0, 0])
        #expect(SpeechTrace(turns: [], length: 0, slices: 3).me.isEmpty)
    }
}
