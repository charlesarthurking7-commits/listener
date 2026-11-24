/// What a line typed during `listener live` asks for. `listener replay --ask` uses the
/// same words for what it asks at each of its times.
public enum TerminalCommand: Sendable, Equatable {
    case answer(AnswerTier)
    case screen(ScreenAsk)
    /// Keeps the screen as it is for the next plan.
    case keepPage
    case stop

    /// Nil when the line is not a command. Enter alone is a quick answer.
    public init?(typed line: String) {
        switch line.trimmingCharacters(in: .whitespaces).lowercased() {
        case "", "quick": self = .answer(.quick)
        case "d", "deep": self = .answer(.deep)
        case "r", "recap": self = .answer(.recap)
        case "p", "plan": self = .screen(.plan)
        case "k", "keep": self = .keepPage
        case "c", "code", "solution": self = .screen(.solution)
        case "s", "screen": self = .screen(.question)
        case "q", "quit", "stop": self = .stop
        default: return nil
        }
    }

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// What a replay asks for at each of `count` times: "k,k,p" gives one each, and a
    /// single word asks the same at every time.
    public static func schedule(_ text: String, count: Int) throws -> [TerminalCommand] {
        let words = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let commands = try words.map { word in
            guard let command = TerminalCommand(typed: word), command != .stop, !word.allSatisfy(\.isWhitespace) else {
                throw ParseError(
                    description: "\"\(word)\" is not something to ask for. Use quick, deep, recap, plan, keep, "
                        + "solution or screen.")
            }
            return command
        }
        if commands.count == 1 {
            return Array(repeating: commands[0], count: count)
        }
        guard commands.count == count else {
            throw ParseError(description: "\(commands.count) things to ask for, but \(count) times to ask at.")
        }
        return commands
    }
}
