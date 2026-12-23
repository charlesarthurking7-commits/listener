import ListenerCore
import SwiftUI

/// Where to go, on the window's own frame, with the month's cost at its foot.
struct Sidebar: View {
    let model: MainWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The window buttons sit here.
            Color.clear
                .frame(height: 60)
                .background(WindowDragArea())
            ForEach(MainWindowModel.Section.allCases) { section in
                NavRow(
                    section: section, count: model.count(for: section),
                    isLive: section == .calls && model.call.isInCall, isOn: model.section == section
                ) {
                    model.section = section
                }
            }
            Spacer(minLength: 16)
            AppNotices(model: model.call)
            if !model.call.isInCall, Readiness.needsAttention(model.call.readiness) {
                SetupRow {
                    model.section = .calls
                    model.calls.showSetup()
                }
            }
            MonthFigure(spending: model.monthSpending)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
    }
}

private struct NavRow: View {
    let section: MainWindowModel.Section
    let count: Int?
    /// The recording light in place of the count.
    let isLive: Bool
    let isOn: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13))
                    .frame(width: 18)
                Text(section.title)
                    .font(isOn ? .rowStrong : .row)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isLive {
                    Circle()
                        .fill(Theme.recording)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel("Listening now")
                } else if let count {
                    Text("\(count)")
                        .font(.clock)
                }
            }
            .foregroundStyle(isOn ? Theme.text : Theme.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 30)
        }
        .buttonStyle(RowButtonStyle(isOn: isOn))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The way back to the setup checklist while something in it is missing.
private struct SetupRow: View {
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Theme.warning)
                    .frame(width: 7, height: 7)
                Text("Setup needs a look")
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
        }
        .buttonStyle(RowButtonStyle())
        .help("Shows what Listener still needs before a call")
    }
}

/// Notes about the app, such as a hotkey another app has taken or a summary that is ready.
private struct AppNotices: View {
    let model: CallModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let notices = model.appNotices.items
        VStack(spacing: 8) {
            ForEach(notices) { notice in
                NoticeRow(notice: notice, perform: model.perform) { model.dismissAppNotice(notice) }
                    .padding(.leading, 10)
                    .padding(.trailing, 4)
                    .padding(.vertical, 8)
                    .background(Theme.sheet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .transition(.opacity)
            }
        }
        .padding(.bottom, notices.isEmpty ? 0 : 10)
        .animation(reduceMotion ? nil : Theme.settle, value: notices.map(\.id))
    }
}

/// Everything Listener has cost this month, as one figure. A click shows what it went on.
private struct MonthFigure: View {
    let spending: MonthSpending
    @State private var showsBreakdown = false

    var body: some View {
        Button {
            showsBreakdown = true
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(MonthText.name)
                Spacer(minLength: 8)
                Text(DisplayFormat.cost(spending.total))
                    .monospacedDigit()
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 30)
        }
        .buttonStyle(RowButtonStyle())
        .help("What Listener has cost since the 1st. Click to see what it went on.")
        .accessibilityLabel("\(DisplayFormat.cost(spending.total)) this month")
        .accessibilityHint("Shows what it went on")
        .popover(isPresented: $showsBreakdown, arrowEdge: .trailing) {
            SpendingBreakdown(spending: spending)
        }
    }
}

/// The month's cost by what it went on, with what each paid for.
private struct SpendingBreakdown: View {
    let spending: MonthSpending

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(MonthText.name)
                    .font(.heading)
                Spacer(minLength: 12)
                Text(DisplayFormat.cost(spending.total))
                    .font(.readout)
            }
            Hairline()
            row("Calls", spending.calls, detail: callsDetail)
            row(
                "Recordings", spending.recordings,
                detail: "Summaries by Claude. Transcribing is done on this Mac, free.")
            row("Dictation", spending.dictation, detail: dictationDetail)
        }
        .foregroundStyle(Theme.text)
        .padding(18)
        .frame(width: 310)
    }

    private func row(_ title: String, _ part: MonthSpending.Part, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.rowStrong)
                Text("\(part.count)")
                    .font(.clock)
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 12)
                Text(DisplayFormat.cost(part.total))
                    .monospacedDigit()
            }
            Text(detail)
                .font(.detail)
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.row)
        .accessibilityElement(children: .combine)
    }

    private var callsDetail: String {
        let calls = spending.calls
        guard calls.speech > 0 else {
            return "Answers and summaries by Claude. Speech is recognised on this Mac, free."
        }
        return "Answers and summaries by Claude \(DisplayFormat.cost(calls.claude)), "
            + "speech to text \(DisplayFormat.cost(calls.speech))."
    }

    private var dictationDetail: String {
        let detail = "Tidying by Claude. Speech is recognised on this Mac, free."
        guard let since = spending.dictationCountedFrom else {
            return detail
        }
        return "\(detail) Counted from \(MonthText.day(since)): earlier dictations are not in this."
    }
}

private enum MonthText {
    /// This month, e.g. "December".
    static var name: String { format(Date(), "MMMM") }

    /// "14 December"
    static func day(_ date: Date) -> String { format(date, "d MMMM") }

    private static func format(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
