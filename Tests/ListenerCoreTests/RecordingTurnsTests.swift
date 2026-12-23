import Testing

@testable import ListenerCore

struct RecordingTurnsTests {
    @Test func piecesJoinIntoWordsAndPunctuationStaysWithItsWord() {
        let turns = RecordingTurns.turns(from: [
            TimedToken(text: " Wel", start: 0.5, end: 0.7),
            TimedToken(text: "come", start: 0.7, end: 0.9),
            TimedToken(text: " back", start: 1.0, end: 1.3),
            TimedToken(text: ",", start: 1.3, end: 1.35),
            TimedToken(text: " every", start: 1.5, end: 1.8),
            TimedToken(text: "one", start: 1.8, end: 2.0),
            TimedToken(text: ".", start: 2.0, end: 2.05),
        ])

        #expect(turns == [Turn(id: 1, speaker: .them, text: "Welcome back, everyone.", start: 0.5, end: 2.0)])
    }

    @Test func aSpaceOnItsOwnStartsTheNextWord() {
        // As the recognizer writes "is £240": the space before the pound sign is a piece.
        let turns = RecordingTurns.turns(from: [
            TimedToken(text: " is", start: 7.4, end: 7.6),
            TimedToken(text: " ", start: 7.6, end: 7.7),
            TimedToken(text: "£", start: 7.7, end: 7.8),
            TimedToken(text: "2", start: 7.8, end: 8.0),
            TimedToken(text: "4", start: 8.0, end: 8.2),
            TimedToken(text: "0", start: 8.2, end: 8.4),
        ])

        #expect(turns.map(\.text) == ["is £240"])
    }

    @Test func aFullStopHeardLateDoesNotHideThePauseBeforeIt() {
        // The word ends at 9.3 and the next starts at 12.1, but the full stop between
        // them only arrives at 11.9.
        let turns = RecordingTurns.turns(from: [
            TimedToken(text: " thousand", start: 8.8, end: 9.3),
            TimedToken(text: ".", start: 11.9, end: 12.0),
            TimedToken(text: " Second", start: 12.1, end: 12.7),
        ])

        #expect(turns.map(\.text) == ["thousand.", "Second"])
        #expect(turns[0].end == 9.3)
    }

    @Test func aWordHeardTwiceWhereStretchesJoinIsKeptOnce() {
        // The second "money" starts before the first has ended: one word, heard twice.
        let turns = RecordingTurns.turns(from: [
            TimedToken(text: " conditional", start: 320.88, end: 321.36),
            TimedToken(text: " m", start: 321.36, end: 321.44),
            TimedToken(text: "oney", start: 321.44, end: 321.84),
            TimedToken(text: " m", start: 321.68, end: 321.76),
            TimedToken(text: "oney", start: 321.76, end: 321.92),
            TimedToken(text: ",", start: 321.92, end: 322.08),
            TimedToken(text: " Softbank", start: 322.08, end: 322.88),
        ])

        #expect(turns.map(\.text) == ["conditional money, Softbank"])
    }

    @Test func aTextIsOnlyRebuiltWhenAWordWasHeardTwice() {
        let once = [
            TimedToken(text: " more", start: 14.2, end: 14.5), TimedToken(text: " money", start: 14.6, end: 15.0),
        ]
        #expect(RecordingTurns.textWithoutSeamCopies(of: once) == nil)
        let twice =
            once + [
                TimedToken(text: " money", start: 14.8, end: 15.1), TimedToken(text: ".", start: 15.1, end: 15.2),
            ]
        #expect(RecordingTurns.textWithoutSeamCopies(of: twice) == "more money.")
    }

    @Test func aWordSaidTwiceIsKeptTwice() {
        let turns = RecordingTurns.turns(from: [
            TimedToken(text: " very,", start: 10, end: 10.3),
            TimedToken(text: " very", start: 10.38, end: 10.7),
            TimedToken(text: " many", start: 10.7, end: 11.0),
            TimedToken(text: " many", start: 11.0, end: 11.3),
        ])

        #expect(turns.map(\.text) == ["very, very many many"])
    }

    @Test func aLongPauseStartsANewTurn() {
        let turns = RecordingTurns.turns(from: words("so that is the plan", from: 2) + words("moving on", from: 6.5))

        #expect(turns.map(\.text) == ["so that is the plan", "moving on"])
        #expect(turns.map(\.id) == [1, 2])
        #expect(turns[1].start == 6.5)
        #expect(turns.allSatisfy { $0.speaker == .them })
    }

    @Test func aShortPauseOnlyDoesAfterASentence() {
        // 0.8 s after "plan." and again after "well", which ends no sentence.
        let tokens =
            words("That is the plan.", from: 0) + words("Next, well", from: 2.2) + words("the budget.", from: 3.7)

        #expect(RecordingTurns.turns(from: tokens).map(\.text) == ["That is the plan.", "Next, well the budget."])
    }

    @Test func unbrokenSpeechIsCutIntoParagraphsAtSentenceEnds() {
        // A sentence every four seconds with half a second between them: a turn ends with
        // its sentence once it has run 20 seconds.
        var tokens: [TimedToken] = []
        for sentence in 0..<12 {
            tokens += words("This is sentence number \(sentence).", from: Double(sentence) * 4, wordSeconds: 0.7)
        }

        let turns = RecordingTurns.turns(from: tokens)

        #expect(turns.count == 2)
        #expect(turns.allSatisfy { $0.text.hasSuffix(".") })
        #expect(turns[0].text.hasPrefix("This is sentence number 0."))
        #expect(turns[0].text.hasSuffix("number 5."))
        #expect(turns[1].start == 24)
    }

    @Test func speechWithNoSentenceEndsIsCutAtAMinute() {
        let tokens = (0..<150).map { TimedToken(text: " word", start: Double($0), end: Double($0) + 0.9) }

        let turns = RecordingTurns.turns(from: tokens)

        #expect(turns.count == 3)
        #expect(turns.allSatisfy { $0.end - $0.start <= 61 })
        #expect(turns.map { $0.text.split(separator: " ").count }.reduce(0, +) == 150)
    }

    @Test func nothingHeardMakesNoTurns() {
        #expect(RecordingTurns.turns(from: []).isEmpty)
        #expect(RecordingTurns.turns(from: [TimedToken(text: " ", start: 0, end: 1)]).isEmpty)
    }

    /// One token per word, said back to back from `start`.
    private func words(_ text: String, from start: Double, wordSeconds: Double = 0.3) -> [TimedToken] {
        text.split(separator: " ").enumerated().map { index, word in
            let begins = start + Double(index) * wordSeconds
            return TimedToken(text: " \(word)", start: begins, end: begins + wordSeconds)
        }
    }
}
