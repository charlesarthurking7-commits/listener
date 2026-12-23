import ListenerCore
import SwiftUI

/// How Listener is used: how much you dictate, how fast, on which days and into which
/// apps, and what the last 30 days of calls came to.
struct InsightsView: View {
    let model: InsightsModel

    var body: some View {
        Page {
            if model.stats.total.dictations == 0 {
                Placeholder(
                    title: "Nothing dictated yet",
                    detail:
                        "Press fn twice in any app and speak. How much you dictate, how fast, on which days and into which apps shows here after your first dictation."
                )
                .padding(.top, 8)
                .padding(.bottom, 48)
            } else {
                Totals(stats: model.stats)
                    .padding(.top, 4)
                    .padding(.bottom, 44)
            }
            VStack(alignment: .leading, spacing: 40) {
                if model.stats.total.dictations > 0 {
                    Entry(title: "Each day", detail: "Words dictated.") {
                        DailyWords(stats: model.stats)
                    }
                    Entry(title: "Speed", detail: "Words a minute.") {
                        SpeedGauge(wordsPerMinute: model.stats.total.wordsPerMinute)
                    }
                    Entry(title: "Apps", detail: "By words.") {
                        TopApps(model: model)
                    }
                }
                Entry(title: "Calls", detail: "In the last \(InsightsModel.callDays) days.") {
                    RecentCalls(totals: model.recentCalls)
                }
            }
        }
    }
}

private struct Totals: View {
    let stats: DictationStats

    var body: some View {
        let total = stats.total
        let streak = stats.streak()
        ReadoutRow {
            Readout(
                label: "Words dictated", value: total.words.formatted(),
                detail: "\(stats.thisWeek().words.formatted()) this week", tint: Theme.accentText, isLarge: true
            )
            .help("In \(total.dictations.formatted()) dictations")
            Readout(
                label: "Time saved", value: DisplayFormat.span(total.timeSaved()),
                detail: "over typing at \(Int(DictationStats.typingWPM)) wpm", isLarge: true
            )
            .help(
                "Typing it would have taken \(DisplayFormat.span(Double(total.words) / DictationStats.typingWPM * 60)), saying it took \(DisplayFormat.span(total.seconds))"
            )
            Readout(
                label: "Streak", value: "\(streak.current) \(streak.current == 1 ? "day" : "days")",
                detail: "longest \(streak.longest)", isLarge: true
            )
            .help("Working days you've dictated on in a row. A weekend without dictation doesn't break it.")
        }
    }
}

/// The apps dictated into, longest first.
private struct TopApps: View {
    let model: InsightsModel

    var body: some View {
        let (apps, others, otherWords) = model.topApps(6)
        let counted = apps.reduce(otherWords) { $0 + $1.words }
        if counted == 0 {
            Text("The apps you dictate into show here from your next dictation.")
                .foregroundStyle(Theme.secondaryText)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(apps) { app in
                    AppRow(icon: app.icon, name: app.name, words: app.words, share: Double(app.words) / Double(counted))
                }
                if others > 0 {
                    AppRow(
                        icon: nil, name: others == 1 ? "1 other app" : "\(others) other apps", words: otherWords,
                        share: Double(otherWords) / Double(counted))
                }
            }
        }
    }
}

private struct AppRow: View {
    let icon: NSImage?
    let name: String
    let words: Int
    let share: Double

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                } else {
                    Color.clear
                }
            }
            .frame(width: 18, height: 18)
            Text(name)
                .lineLimit(1)
                .frame(width: 128, alignment: .leading)
            Meter(fraction: share, tint: Theme.accent)
            Text(words.formatted())
                .font(.clock)
                .frame(width: 52, alignment: .trailing)
            Text(share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%")
                .font(.clock)
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 34, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RecentCalls: View {
    let totals: InsightsModel.CallTotals

    var body: some View {
        if totals.calls == 0 {
            Text("None yet.")
                .foregroundStyle(Theme.secondaryText)
        } else {
            ReadoutRow {
                Readout(label: "Calls", value: totals.calls.formatted())
                Readout(label: "On calls", value: DisplayFormat.span(totals.seconds))
                Readout(label: "Answers", value: totals.answers.formatted())
                Readout(
                    label: "Yours to do", value: totals.openToDos.formatted(),
                    tint: totals.openToDos > 0 ? Theme.accentText : Theme.text)
            }
        }
    }
}
