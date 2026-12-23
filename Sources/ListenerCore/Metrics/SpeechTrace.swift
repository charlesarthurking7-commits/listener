/// How much each side said through a call, for drawing: the call cut into equal slices,
/// each holding what was said in it against the call's busiest slices, from 0 to 1.
public struct SpeechTrace: Sendable, Equatable {
    public let me: [Double]
    public let them: [Double]

    /// Only a turn's start and end are kept, so its words are spread over it by their
    /// letters: a long word takes longer to say than a short one.
    public init(turns: [Turn], length: Double, slices: Int) {
        guard slices > 0, length > 0 else {
            me = []
            them = []
            return
        }
        let silence = Array(repeating: 0.0, count: slices)
        var said: [Speaker: [Double]] = [.me: silence, .them: silence]
        for turn in turns {
            let words = turn.text.split(whereSeparator: \.isWhitespace).map(\.count)
            let letters = Double(max(words.reduce(0, +), 1))
            var before = 0.0
            for word in words.map(Double.init) {
                let time = turn.start + (before + word / 2) / letters * (turn.end - turn.start)
                let slice = min(max(Int(time / length * Double(slices)), 0), slices - 1)
                said[turn.speaker]?[slice] += word
                before += word
            }
        }
        let busiest = Self.busiest(said.values.flatMap { $0 })
        me = said[.me, default: silence].map { min($0 / busiest, 1) }
        them = said[.them, default: silence].map { min($0 / busiest, 1) }
    }

    /// The level that counts as full height. It leaves the top twentieth out, so one burst
    /// of fast talking doesn't flatten the rest of the call.
    private static func busiest(_ slices: [Double]) -> Double {
        let spoken = slices.filter { $0 > 0 }.sorted()
        guard !spoken.isEmpty else {
            return 1
        }
        return spoken[spoken.count - 1 - spoken.count / 20]
    }
}
