import Foundation

/// Tidies a dictation at each pause, before the speaker has pressed stop, so that the
/// text is often ready, or well on its way, the moment they do.
///
/// The words heard at the stop decide what is typed. Text tidied ahead is used only if
/// it was made from those same words for the same place, and otherwise the words are
/// tidied as if nothing had been done ahead. Either way what Claude was paid for the
/// attempts that came to nothing is counted in the result.
public actor TidyAhead {
    public struct Tidied: Sendable, Equatable {
        public var result: DictationTidier.Result
        public var outcome: Outcome
    }

    /// What became of the text tidied ahead.
    public enum Outcome: Sendable, Equatable, CustomStringConvertible {
        /// It was typed. It had been started this long before it was asked for.
        case used(lead: Duration)
        /// Nothing had been started: the speaker stopped without a pause first.
        case notStarted
        /// Its words are not the words heard at the stop.
        case differentWords
        /// The cursor is somewhere else now.
        case differentTarget
        /// Claude failed or was too slow, so the words were tidied again.
        case failed

        public var description: String {
            switch self {
            case .used(let lead): "tidied \(Int(lead.inSeconds * 1000)) ms ahead"
            case .notStarted: "not tidied ahead"
            case .differentWords: "tidied again, the words changed"
            case .differentTarget: "tidied again, the cursor moved"
            case .failed: "tidied again, the first try failed"
            }
        }
    }

    private struct Attempt {
        var words: String
        var target: DictationTarget
        var startedAt: ContinuousClock.Instant
        var task: Task<DictationTidier.Result, Never>

        func matches(_ words: String, _ target: DictationTarget) -> Bool {
            self.target.isSamePlace(as: target) && TidyAhead.sameWords(self.words, words)
        }
    }

    private let tidier: DictationTidier
    private var attempt: Attempt?
    private var abandoned: [Task<DictationTidier.Result, Never>] = []
    private var isOver = false

    public init(tidier: DictationTidier) {
        self.tidier = tidier
    }

    /// The speaker has paused having said `heard`, with the cursor at `target`. Starts
    /// tidying it, unless the same words are already being tidied for the same place.
    public func paused(heard: String, target: DictationTarget) {
        let words = PressEnter.split(heard).text
        guard !isOver, attempt?.matches(words, target) != true else {
            return
        }
        abandon()
        guard !words.allSatisfy(\.isWhitespace) else {
            return
        }
        attempt = Attempt(
            words: words, target: target, startedAt: .now,
            task: Task { [tidier] in await tidier.tidy(words, for: target) })
    }

    /// The speaker carried on, so what was heard at the pause is no longer all of it.
    public func resumed() {
        if !isOver {
            abandon()
        }
    }

    /// The text to type for the words heard at the stop, without their "press enter".
    /// `heardAt` is when those words came back, which the time a tidy is allowed runs from.
    public func tidied(
        _ words: String, for target: DictationTarget, heardAt: ContinuousClock.Instant = .now
    ) async -> Tidied {
        isOver = true
        var outcome = Outcome.notStarted
        var early: DictationTidier.Result?
        if let attempt {
            if !Self.sameWords(attempt.words, words) {
                outcome = .differentWords
            } else if !attempt.target.isSamePlace(as: target) {
                outcome = .differentTarget
            } else {
                let result = await attempt.task.value
                if result.problem == nil {
                    (early, outcome) = (result, .used(lead: heardAt - attempt.startedAt))
                } else {
                    outcome = .failed
                }
            }
        }
        var typed: DictationTidier.Result
        if let early {
            typed = early
            attempt = nil
        } else {
            abandon()
            // An early try that failed after the stop has used some of the time a tidy gets.
            let timeLeft = DictationTidier.timeLimit(for: words) - (ContinuousClock.now - heardAt)
            typed = await tidier.tidy(words, for: target, within: timeLeft)
        }
        for task in abandoned {
            guard let spent = await task.value.usage else {
                continue
            }
            var total = typed.usage ?? TokenUsage()
            total += spent
            typed.usage = total
        }
        abandoned = []
        return Tidied(result: typed, outcome: outcome)
    }

    /// The dictation was thrown away.
    public func cancel() {
        isOver = true
        abandon()
    }

    private func abandon() {
        if let attempt {
            attempt.task.cancel()
            abandoned.append(attempt.task)
        }
        attempt = nil
    }

    private static let sentenceMarks = CharacterSet(charactersIn: ".,!?;:\"'")

    /// Whether two transcripts are the same words. The recognizer can hear the same
    /// speech with a comma or a capital more or less when given a moment's more silence.
    /// Neither version is more often right, and Claude settles both anyway.
    static func sameWords(_ one: String, _ other: String) -> Bool {
        let words = bareWords(one)
        return !words.isEmpty && words == bareWords(other)
    }

    private static func bareWords(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: sentenceMarks) }
            .filter { !$0.isEmpty }
    }
}
