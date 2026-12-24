import Foundation
import Testing

@testable import ListenerCore

struct MonthSpendingTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    private var now: Date { date(10, 27, hour: 12) }

    @Test func addsUpCallsRecordingsAndDictationForTheMonth() {
        let calls = [
            session(11, 1, claude: 4), session(10, 31, claude: 0.5, speech: 0.2), session(10, 1, claude: 0.25),
            session(10, 2, claude: nil), session(9, 30, claude: 8),
        ]
        let recordings = [session(10, 20, claude: 0.07), session(10, 21, claude: 0.06), session(9, 12, claude: 1)]
        var stats = DictationStats()
        stats.record(words: 30, seconds: 12, cost: 0.004, at: date(10, 5), calendar: calendar)
        stats.record(words: 12, seconds: 6, cost: 0.003, at: date(10, 5), calendar: calendar)
        stats.record(words: 20, seconds: 9, cost: 0.005, at: date(10, 27), calendar: calendar)
        stats.record(words: 50, seconds: 20, cost: 0.5, at: date(9, 30), calendar: calendar)

        let spending = MonthSpending(
            calls: calls, recordings: recordings, dictation: stats, now: now, calendar: calendar)

        #expect(spending.calls.count == 3)
        #expect(near(spending.calls.claude, 0.75))
        #expect(near(spending.calls.speech, 0.2))
        #expect(near(spending.calls.total, 0.95))
        #expect(spending.recordings.count == 2)
        #expect(near(spending.recordings.total, 0.13))
        #expect(spending.dictation.count == 3)
        #expect(near(spending.dictation.claude, 0.012))
        #expect(near(spending.total, 0.95 + 0.13 + 0.012))
        #expect(spending.dictationCountedFrom == nil)
    }

    @Test func aStartPressedByMistakeIsNotCountedButItsCostIs() {
        var mistake = session(10, 3, claude: 0.02)
        mistake.turnCount = 0

        let spending = MonthSpending(
            calls: [mistake, session(10, 4, claude: 0.1)], recordings: [], dictation: DictationStats(), now: now,
            calendar: calendar)

        #expect(spending.calls.count == 1)
        #expect(near(spending.calls.total, 0.12))
    }

    @Test func saysWhenDictationsEarlierInTheMonthWereNotCosted() {
        var stats = DictationStats()
        // Before dictation's cost was counted, then after.
        stats.record(words: 30, seconds: 12, at: date(10, 5), calendar: calendar)
        stats.record(words: 30, seconds: 12, at: date(10, 6), calendar: calendar)
        stats.record(words: 20, seconds: 9, cost: 0.004, at: date(10, 24), calendar: calendar)
        stats.record(words: 20, seconds: 9, cost: 0.004, at: date(10, 27), calendar: calendar)

        let october = MonthSpending(calls: [], recordings: [], dictation: stats, now: now, calendar: calendar)
        #expect(october.dictation.count == 4)
        #expect(near(october.dictation.claude, 0.008))
        #expect(october.dictationCountedFrom == calendar.startOfDay(for: date(10, 24)))

        // The month after has no such gap.
        stats.record(words: 20, seconds: 9, cost: 0.004, at: date(11, 2), calendar: calendar)
        let november = MonthSpending(
            calls: [], recordings: [], dictation: stats, now: date(11, 3), calendar: calendar)
        #expect(november.dictation.count == 1)
        #expect(november.dictationCountedFrom == nil)
    }

    @Test func dictationCostsSurviveSavingAndOlderFilesReadAsNothingSpent() throws {
        var stats = DictationStats()
        stats.record(words: 30, seconds: 12, cost: 0.004, at: date(10, 5), calendar: calendar)
        let saved = try JSONDecoder().decode(DictationStats.self, from: JSONEncoder().encode(stats))
        #expect(saved == stats)
        #expect(near(saved.total.cost, 0.004))

        let older = #"{"days": {"2026-10-05": {"dictations": 2, "words": 40, "seconds": 15}}}"#
        let read = try JSONDecoder().decode(DictationStats.self, from: Data(older.utf8))
        #expect(read.total.cost == 0)
        #expect(read.firstCostedDay(calendar: calendar) == nil)
    }

    private func date(_ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: 30))!
    }

    private func session(_ month: Int, _ day: Int, claude: Double?, speech: Double = 0) -> SavedCall {
        SavedCall(
            directory: URL(fileURLWithPath: "/sessions/\(month)-\(day)"), startedAt: date(month, day, hour: 0),
            duration: 60, turnCount: 1, cost: claude.map { CostSummary(speechCost: speech, modelCost: $0) },
            callType: nil, title: nil, hasSummary: false, writingSummary: false, myOpenActionItems: 0, answerCount: 0)
    }
}
