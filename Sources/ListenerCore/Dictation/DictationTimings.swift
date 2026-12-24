/// How long a dictation took, for the app's log and `listener dictate`. Counts and times
/// only, never words.
public struct DictationTimings: Sendable, Equatable, CustomStringConvertible {
    /// From the press that started it to the microphone's first sound. Nil if there was none.
    public var microphone: Duration?
    /// Seconds between the last word and the stop. Nil if there were no words.
    public var secondsAfterLastWord: Double?
    /// From the stop until the recognizer had settled the words.
    public var settled: Duration
    /// From the stop until the text was ready to type.
    public var typed: Duration
    public var outcome: TidyAhead.Outcome

    public init(
        microphone: Duration?, secondsAfterLastWord: Double?, settled: Duration, typed: Duration,
        outcome: TidyAhead.Outcome
    ) {
        self.microphone = microphone
        self.secondsAfterLastWord = secondsAfterLastWord
        self.settled = settled
        self.typed = typed
        self.outcome = outcome
    }

    public var description: String {
        var parts = ["settled \(settled.wholeMs) ms, typed \(typed.wholeMs) ms after stop", outcome.description]
        if let secondsAfterLastWord {
            parts.append("stopped \(Duration.seconds(secondsAfterLastWord).wholeMs) ms after the last word")
        }
        if let microphone {
            parts.append("microphone open in \(microphone.wholeMs) ms")
        }
        return parts.joined(separator: ", ")
    }
}

extension Duration {
    fileprivate var wholeMs: Int { Int((inSeconds * 1000).rounded()) }
}
