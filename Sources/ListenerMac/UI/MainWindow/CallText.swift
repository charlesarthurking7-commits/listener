import ListenerCore
import SwiftUI

/// How a call is named and timed in the list and on its page.
enum CallText {
    /// The summary's title, or the call type and when, for a call without one.
    static func title(_ call: SavedCall) -> String {
        if let title = call.title, !title.isEmpty {
            return title
        }
        return "\(call.callType ?? "Call") on \(day(call.startedAt))"
    }

    /// The list's margin: the time for calls today and yesterday, whose day is in the
    /// heading, the weekday this week, and the date before that.
    static func margin(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        if Calendar.current.isDateInToday(date) || Calendar.current.isDateInYesterday(date) {
            formatter.dateFormat = "HH:mm"
        } else if Calendar.current.isDate(date, equalTo: Date(), toGranularity: .weekOfYear) {
            formatter.dateFormat = "EEE"
        } else {
            formatter.dateFormat = "d MMM"
        }
        return formatter.string(from: date)
    }

    /// The days a group of calls covers, e.g. "Wed 28 Oct" or "22 to 23 Oct".
    static func days(_ dates: [Date]) -> String {
        let calendar = Calendar.current
        guard let first = dates.min(), let last = dates.max() else {
            return ""
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        if calendar.isDate(first, inSameDayAs: last) {
            formatter.dateFormat = "EEE d MMM"
            return formatter.string(from: first)
        }
        formatter.dateFormat = "d MMM"
        let end = formatter.string(from: last)
        formatter.dateFormat = calendar.isDate(first, equalTo: last, toGranularity: .month) ? "d" : "d MMM"
        return "\(formatter.string(from: first)) to \(end)"
    }

    /// "19 min", or "under a minute".
    static func minutes(_ seconds: Double) -> String {
        seconds < 60 ? "under a minute" : "\(Int((seconds / 60).rounded())) min"
    }

    /// "Monday 27 October", or with the year when it is not this year's.
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat =
            Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "EEEE d MMMM" : "EEEE d MMMM yyyy"
        return formatter.string(from: date)
    }

    /// "Today 08:33", "Yesterday 16:10" or "Monday 20 October, 10:00".
    static func when(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: date)
        if Calendar.current.isDateInToday(date) {
            return "Today \(time)"
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday \(time)"
        }
        return "\(day(date)), \(time)"
    }
}

/// A search hit's line, with the words that matched picked out.
enum SnippetText {
    static func attributed(_ snippet: CallSearchIndex.Snippet) -> AttributedString {
        let text = snippet.text
        // Starts a little before the first match, so the match is on the first line.
        var start = text.startIndex
        if let first = snippet.matches.first?.lowerBound,
            text.distance(from: text.startIndex, to: first) > 40
        {
            start = text.index(first, offsetBy: -30)
            while start > text.startIndex, !text[text.index(before: start)].isWhitespace {
                start = text.index(before: start)
            }
        }
        var result = AttributedString(start > text.startIndex ? "\u{2026}" : "")
        result.append(AttributedString("\(snippet.speaker.spokenName): "))
        var cursor = start
        for match in snippet.matches where match.lowerBound >= cursor {
            result.append(AttributedString(text[cursor..<match.lowerBound]))
            var word = AttributedString(text[match])
            word.foregroundColor = Theme.text
            word.backgroundColor = Theme.found
            result.append(word)
            cursor = match.upperBound
        }
        result.append(AttributedString(text[cursor...]))
        return result
    }
}
