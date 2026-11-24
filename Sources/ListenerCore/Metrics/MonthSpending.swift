import Foundation

/// What Listener has cost in one calendar month, by what the money went on. The sidebar
/// shows the total, and a click shows the parts.
public struct MonthSpending: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        /// How many calls, recordings or dictations.
        public var count = 0
        /// Paid to Claude: answers, summaries and tidying.
        public var claude = 0.0
        /// Paid to a speech-to-text service. Recognising speech on the Mac costs nothing.
        public var speech = 0.0

        public var total: Double { claude + speech }
    }

    public var calls = Part()
    public var recordings = Part()
    public var dictation = Part()
    /// Dictation's cost has only been counted since this day, which is in the month and
    /// has dictations before it: those are not in the figure.
    public var dictationCountedFrom: Date?

    public var total: Double { calls.total + recordings.total + dictation.total }

    public init(
        calls: [SavedCall], recordings: [SavedCall], dictation stats: DictationStats, now: Date = Date(),
        calendar: Calendar = .current
    ) {
        func part(of sessions: [SavedCall]) -> Part {
            sessions.filter { calendar.isDate($0.startedAt, equalTo: now, toGranularity: .month) }
                .reduce(into: Part()) { part, session in
                    // A Start pressed by mistake is not a call, but anything it cost was still spent.
                    part.count += session.isEmpty ? 0 : 1
                    part.claude += session.cost?.modelCost ?? 0
                    part.speech += session.cost?.speechCost ?? 0
                }
        }
        self.calls = part(of: calls)
        self.recordings = part(of: recordings)

        let month = stats.thisMonth(now: now, calendar: calendar)
        dictation = Part(count: month.dictations, claude: month.cost)
        if let first = stats.firstCostedDay(calendar: calendar),
            calendar.isDate(first, equalTo: now, toGranularity: .month),
            let monthStart = calendar.dateInterval(of: .month, for: now)?.start,
            stats.days.contains(where: { key, day in
                guard let date = DictationStats.date(fromKey: key, calendar: calendar) else {
                    return false
                }
                return date >= monthStart && date < first && day.dictations > 0
            })
        {
            dictationCountedFrom = first
        }
    }
}
