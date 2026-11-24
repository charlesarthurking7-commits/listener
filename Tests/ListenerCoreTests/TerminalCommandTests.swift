import Testing

@testable import ListenerCore

struct TerminalCommandTests {
    @Test func typedLinesAreCommandsByLetterOrWord() {
        #expect(TerminalCommand(typed: "") == .answer(.quick))
        #expect(TerminalCommand(typed: " D ") == .answer(.deep))
        #expect(TerminalCommand(typed: "recap") == .answer(.recap))
        #expect(TerminalCommand(typed: "p") == .screen(.plan))
        #expect(TerminalCommand(typed: "k") == .keepPage)
        #expect(TerminalCommand(typed: "keep") == .keepPage)
        #expect(TerminalCommand(typed: "c") == .screen(.solution))
        #expect(TerminalCommand(typed: "s") == .screen(.question))
        #expect(TerminalCommand(typed: "q") == .stop)
        #expect(TerminalCommand(typed: "what") == nil)
    }

    @Test func aReplayAsksOneThingAtEveryTimeOrOneEach() throws {
        #expect(try TerminalCommand.schedule("deep", count: 3) == [.answer(.deep), .answer(.deep), .answer(.deep)])
        #expect(
            try TerminalCommand.schedule("keep, keep,plan,screen", count: 4) == [
                .keepPage, .keepPage, .screen(.plan), .screen(.question),
            ])
        #expect(try TerminalCommand.schedule("plan", count: 0).isEmpty)
    }

    @Test func aReplayRefusesWhatItCannotAskFor() {
        #expect(throws: TerminalCommand.ParseError.self) { try TerminalCommand.schedule("keep,plan", count: 3) }
        #expect(throws: TerminalCommand.ParseError.self) { try TerminalCommand.schedule("keep,later", count: 2) }
        // Stopping is typed during a live call, never scheduled, and an empty word is a slip.
        #expect(throws: TerminalCommand.ParseError.self) { try TerminalCommand.schedule("stop", count: 1) }
        #expect(throws: TerminalCommand.ParseError.self) { try TerminalCommand.schedule("keep,,plan", count: 3) }
    }
}
