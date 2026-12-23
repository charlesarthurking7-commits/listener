import Foundation

/// A home folder full of made-up calls, recordings, call types, words and dictation, so
/// the app's screens can be pictured as someone who uses it every day would see them.
/// The people and companies are invented.
public struct SampleHome {
    public let paths: ListenerPaths
    private let now: Date
    private let settings = Settings()

    public init(paths: ListenerPaths, now: Date = Date()) {
        self.paths = paths
        self.now = now
    }

    public func write() throws {
        for call in Self.calls {
            try save(call, in: SessionStore.root(for: settings.storage, paths: paths))
        }
        for recording in Self.recordings {
            try save(recording, in: SessionStore.recordingsRoot(for: settings.storage, paths: paths))
        }
        try writeCallTypes()
        try Self.settingsFile.write(to: paths.settingsFile, atomically: true, encoding: .utf8)
        try LearnedDictionary(entries: Self.words).text.write(
            to: paths.dictionaryFile, atomically: true, encoding: .utf8)
        try dictationStats().save(to: paths.dictationStatsFile)
    }

    /// The folder a call in progress has: words, but no end yet.
    public func startCall() throws -> URL {
        let start = now.addingTimeInterval(-SampleCall.length)
        let store = try SessionStore(root: SessionStore.root(for: settings.storage, paths: paths), startedAt: start)
        for turn in SampleCall.turns {
            try store.append(turn)
        }
        try store.write(
            SessionRecord(
                startedAt: start, channels: [], speechProvider: "Apple", settings: settings,
                call: CallContext(callType: CallTypeLibrary.defaultType)))
        try store.close()
        return store.directory
    }

    private static let settingsFile = """
        {
          "answers": {
            "context": "I look after customers at a trading platform. Most calls are about orders and incidents."
          }
        }
        """

    // MARK: Calls

    private struct Call {
        var daysAgo: Int
        /// Hour and minute.
        var at: (Int, Int)
        var minutes: Double
        var type = CallTypeLibrary.defaultType
        var title: String?
        var openItems = 0
        var doneItems = 0
        var answers = 0
        var cost = 0.08
        var summaryDue = false
        var recording: SessionRecord.Recording?
        /// The call with a full transcript, answers and notes.
        var isFeatured = false
    }

    private static let calls = [
        Call(
            daysAgo: 0, at: (9, 32), minutes: SampleCall.length / 60, type: "Client call", answers: 5, cost: 0.21,
            isFeatured: true),
        Call(daysAgo: 0, at: (8, 45), minutes: 14.2, title: "Stand-up: queue alerts and the release", cost: 0.05),
        Call(
            daysAgo: 1, at: (15, 5), minutes: 48.6, type: "Client call",
            title: """
                Fenwick Labs: quarterly review of integration reliability, incident follow-ups, the migration \
                timetable and who signs off each stage
                """, openItems: 2, doneItems: 1, answers: 7, cost: 0.38),
        Call(daysAgo: 1, at: (11, 30), minutes: 21.4, answers: 1, cost: 0.03),
        Call(daysAgo: 2, at: (16, 0), minutes: 3.1, summaryDue: true),
        Call(
            daysAgo: 3, at: (10, 0), minutes: 52.8, type: "Sales call", title: "Marlbeck Foods: first demo",
            openItems: 1, doneItems: 2, answers: 12, cost: 0.64),
        Call(
            daysAgo: 6, at: (14, 15), minutes: 33.0, type: "Client call",
            title: "Harrow & Pike: moving payments to the new gateway", doneItems: 4, answers: 3, cost: 0.17),
        Call(daysAgo: 8, at: (13, 0), minutes: 27.5, title: "Data centre renewal terms", openItems: 1, answers: 2),
        Call(daysAgo: 12, at: (9, 30), minutes: 41.0, title: "Planning: what ships in January", answers: 4),
        Call(daysAgo: 19, at: (17, 20), minutes: 18.3, type: "Client call", title: "Kestrelmoor Markets: onboarding"),
    ]

    private static let recordings = [
        Call(
            daysAgo: 0, at: (12, 10), minutes: 58.4, doneItems: 0, cost: 0.06,
            recording: .init(
                source: "https://videos.example.com/watch?v=queues", title: "Backpressure: keeping queues short",
                duration: 3504)),
        Call(
            daysAgo: 4, at: (18, 40), minutes: 31.7, cost: 0.04,
            recording: .init(source: "Board update.m4a", title: "Board update", duration: 1902)),
        Call(
            daysAgo: 9, at: (20, 5), minutes: 74.2, cost: 0.07,
            recording: .init(
                source: "https://videos.example.com/watch?v=latency", title: "What a millisecond is worth",
                duration: 4452)),
    ]

    private func save(_ call: Call, in root: URL) throws {
        let start = date(call.daysAgo, call.at)
        let store = try SessionStore(root: root, startedAt: start)
        let turns = turns(of: call)
        for turn in turns {
            try store.append(turn)
        }
        let answers = call.isFeatured ? SampleCall.answers : (0..<call.answers).map { SampleCall.answer(id: $0 + 1) }
        for answer in answers {
            try store.append(answer)
        }
        try store.write(
            SessionRecord(
                startedAt: start, endedAt: start.addingTimeInterval(call.minutes * 60), channels: [],
                speechProvider: "Apple", settings: settings,
                turnCount: call.isFeatured ? turns.count : Int(call.minutes * 6), answers: answers,
                cost: CostSummary(modelCost: call.cost), summaryDue: call.summaryDue,
                call: CallContext(callType: call.type), recording: call.recording))
        if let summary = summary(of: call, start: start) {
            try store.writeSummary(summary)
        }
        try store.close()
    }

    /// The featured call's words, or a few of them spread over a shorter or longer call.
    private func turns(of call: Call) -> [Turn] {
        let source = SampleCall.turns
        guard !call.isFeatured, let last = source.last else {
            return source
        }
        let stretch = call.minutes * 60 / last.end
        return source.map { turn in
            let speaker = call.recording == nil ? turn.speaker : .them
            let start = turn.start * stretch
            return Turn(
                id: turn.id, speaker: speaker, text: turn.text, start: start,
                end: start + (turn.end - turn.start) * min(stretch, 3))
        }
    }

    private func summary(of call: Call, start: Date) -> String? {
        let dateLine = start.formatted(
            Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.wide).day().month(.wide).year())
        if call.isFeatured {
            return SampleAnswers.summary(dateLine: dateLine)
        }
        guard let title = call.title ?? call.recording?.title else {
            return nil
        }
        let open = Self.actionItems.prefix(call.openItems).map { "- [ ] **Me**: \($0)" }
        let done = Self.actionItems.suffix(call.doneItems).map { "- [x] **Me**: \($0)" }
        let items = open + done
        return """
            # \(title)
            *\(dateLine)*

            ## Summary
            - Most of the time went on what has changed since the last call and what is still in the way.
            - The slow step is the hand-over between the two systems, which someone checks by hand twice a day.
            - Everyone wants one number for how late things are, agreed before the next call.
            \(items.isEmpty ? "" : "\n## Action items\n" + items.joined(separator: "\n"))
            """
    }

    private static let actionItems = [
        "send the timetable with the new dates (due Friday)",
        "ask finance who signs off the second stage",
        "share the runbook for the hand-over",
        "book the follow-up for the second week of January",
    ]

    private func date(_ daysAgo: Int, _ at: (Int, Int)) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: at.0, minute: at.1, second: 0, of: day) ?? day
    }

    // MARK: Call types

    private func writeCallTypes() throws {
        let library = CallTypeLibrary(paths: paths)
        try library.createIfMissing()
        for (name, instructions) in Self.callTypes {
            let folder = library.folder(for: name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try instructions.write(
                to: folder.appendingPathComponent(CallTypeLibrary.instructionsFile), atomically: true, encoding: .utf8)
        }
        let client = library.folder(for: "Client call")
        let files = [
            (CallTypeLibrary.briefFile, 8), ("Service levels, 2026.md", 90), ("Incident reports, autumn.md", 140),
            ("Glossary.md", 24),
        ]
        for (name, repeats) in files {
            try String(repeating: Self.paragraph, count: repeats)
                .write(to: client.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let sales = library.folder(for: "Sales call")
        for (name, repeats) in [(CallTypeLibrary.storiesFile, 14), ("Price list.md", 18)] {
            try String(repeating: Self.paragraph, count: repeats)
                .write(to: sales.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    private static let callTypes = [
        (
            "Client call",
            """
            Speak for us, not for me: "we've scaled it out", not "I think it's fixed".
            Never promise a refund, a date or a number that isn't in the brief. Say who will confirm it.
            Keep answers to two or three sentences. Plain words, no product names unless they use them first.
            """
        ),
        (
            "Sales call",
            "Answer with a customer's story where one fits, the result first. Never offer a discount."
        ),
        ("Supplier call", "Short and friendly. Ask for the price in writing before agreeing to anything."),
    ]

    private static let paragraph = """
        Follower orders are placed within one second of the lead order for 99.9% of trades each month. \
        Orders later than that are counted per account and reported in the monthly review.


        """

    // MARK: Dictation

    private static let words = [
        LearnedDictionary.Entry(term: "Kestrelmoor", heardAs: ["Kestrel more", "Castle Moor"]),
        LearnedDictionary.Entry(term: "Fenwick Labs", heardAs: ["Fennick labs"]),
        LearnedDictionary.Entry(term: "kubectl"),
        LearnedDictionary.Entry(term: "Postgres", heardAs: ["post grass"]),
        LearnedDictionary.Entry(term: "Siobhan", heardAs: ["Shivon", "Chevonne"]),
        LearnedDictionary.Entry(term: "idempotent"),
        LearnedDictionary.Entry(term: "Harrow & Pike", heardAs: ["Harrow and pike"]),
        LearnedDictionary.Entry(term: "Grafana", heardAs: ["graph Anna"]),
        LearnedDictionary.Entry(term: "SLO", heardAs: ["slow"]),
        LearnedDictionary.Entry(term: "Aoife", heardAs: ["Eva", "Ifa"]),
    ]

    private static let apps = [
        ("com.apple.mail", "Mail", 34), ("com.apple.Notes", "Notes", 22), ("com.apple.Safari", "Safari", 18),
        ("com.apple.MobileSMS", "Messages", 12), ("com.apple.dt.Xcode", "Xcode", 8),
        ("com.apple.TextEdit", "TextEdit", 4), ("com.apple.Terminal", "Terminal", 2),
    ]

    /// Five months of weekdays with the odd day off, and a run up to today.
    private func dictationStats() -> DictationStats {
        var stats = DictationStats()
        let calendar = Calendar.current
        for daysAgo in 0..<150 {
            guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) else {
                continue
            }
            // A fixed spread that looks uneven, so every run draws the same picture.
            let spread = (daysAgo * 7919 + 13) % 101
            if daysAgo > 8, calendar.isDateInWeekend(day) || spread < 14 {
                continue
            }
            for (index, app) in Self.apps.enumerated() where (spread + index * 17) % 5 != 0 {
                let words = max(6, app.2 * (spread + 40) / 9)
                stats.record(
                    words: words, seconds: Double(words) / 2.55, appID: app.0, appName: app.1, cost: 0.0021, at: day)
            }
        }
        return stats
    }
}
