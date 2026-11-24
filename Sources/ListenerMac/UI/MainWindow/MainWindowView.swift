import ListenerCore
import SwiftUI

/// The sidebar and the section it picks.
struct MainWindowView: View {
    let model: MainWindowModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
            Group {
                switch model.section {
                case .calls:
                    CallsView(model: model.calls)
                case .recordings:
                    CallsView(model: model.recordings)
                case .callTypes:
                    CallTypesView(model: model.callTypes)
                case .dictionary:
                    DictionaryView(model: model.dictionary)
                case .insights:
                    InsightsView(model: model.insights)
                case .settings:
                    SettingsView(model: model.settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Theme.text)
        }
        .background(Theme.canvas)
        .tint(Theme.accent)
        .font(.geist(13))
    }
}

struct VerticalHairline: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: 1 / displayScale)
            .accessibilityHidden(true)
    }
}

/// The bar across the top of a column: as tall as the title bar, so the window buttons,
/// the section's title and its controls share one line, over a hairline. Dragging it
/// moves the window.
struct SectionBar<Content: View>: View {
    /// A page's own inset, so its bar lines up with what is under it. A list column's
    /// is narrower.
    var inset: CGFloat = Theme.pageInset
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8, content: content)
                .padding(.horizontal, inset)
                .frame(height: Theme.headerHeight)
                .frame(maxWidth: .infinity)
                .background(WindowDragArea())
            Hairline()
        }
    }
}

/// A section's bar with its title, a line on what it holds beside it, and its controls
/// on the right.
struct PageHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    var inset: CGFloat = Theme.pageInset
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        SectionBar(inset: inset) {
            Text(title)
                .heading(15)
                .lineLimit(1)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.geist(12.5))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 12)
            accessory()
        }
    }
}

extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, inset: CGFloat = Theme.pageInset) {
        self.init(title: title, subtitle: subtitle, inset: inset) { EmptyView() }
    }
}

/// The app's name, the call button and the sections, on the icon's ink in light and dark
/// mode alike.
private struct Sidebar: View {
    let model: MainWindowModel
    /// The window's own light or dark, for what opens out of the sidebar: the sidebar
    /// itself is always laid out dark.
    @Environment(\.colorScheme) private var windowScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The window buttons sit here.
            Color.clear
                .frame(height: Theme.headerHeight)
                .background(WindowDragArea())
            HStack(spacing: 9) {
                AppMark(size: 15, tile: false)
                Text("Listener")
                    .heading(15)
            }
            .padding(.horizontal, 12)
            VStack(alignment: .leading, spacing: 6) {
                CallButton(model: model.call)
                if model.call.isInCall {
                    AnswerButtons(call: model.call, fills: true)
                        .padding(.top, 2)
                } else {
                    CallTypePicker(model: model)
                }
            }
            .padding(.top, 18)
            VStack(spacing: 2) {
                ForEach(MainWindowModel.Section.allCases) { section in
                    NavRow(
                        title: section.title, symbol: section.symbol, count: model.count(for: section),
                        isOn: model.section == section
                    ) {
                        model.section = section
                    }
                }
            }
            .padding(.top, 18)
            Spacer(minLength: 16)
            AppNotices(model: model.call)
            Hairline()
                .padding(.horizontal, 10)
            MonthFigure(spending: model.monthSpending, popoverScheme: windowScheme)
                .padding(.horizontal, 10)
                .padding(.top, 14)
            CallStatusLine(model: model)
                .padding(.horizontal, 10)
                .padding(.top, 8)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 16)
        .frame(width: 220)
        .foregroundStyle(Theme.text)
        .background(Theme.sidebar)
        .environment(\.colorScheme, .dark)
    }
}

/// A place to go in a sidebar: the window's sections, or the pages of Settings.
struct NavRow: View {
    let title: String
    let symbol: String
    var count: Int?
    let isOn: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(isOn ? Theme.text : Theme.tertiaryText)
                    .frame(width: 18)
                Text(title)
                    .font(.geist(13, isOn ? .medium : .regular))
                    .foregroundStyle(isOn || hovering ? Theme.text : Theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let count {
                    Text("\(count)")
                        .font(.geistMono(11))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .rowBackground(isOn: isOn, hovering: hovering, radius: 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Starts a call from the main window, or shows and stops the one that is running, in
/// the same place.
private struct CallButton: View {
    let model: CallModel

    var body: some View {
        Button(action: model.toggleListening) {
            HStack(spacing: 9) {
                if model.phase == .listening {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.recording)
                        .frame(width: 9, height: 9)
                    Text("Stop call")
                    Spacer(minLength: 4)
                    if let since = model.listeningSince {
                        TimelineView(.periodic(from: since, by: 1)) { context in
                            Text(DisplayFormat.clock(context.date.timeIntervalSince(since)))
                                .font(.geistMono(12, .medium))
                                .foregroundStyle(Theme.recordingText)
                        }
                    }
                } else {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(model.phase == .starting ? "Starting…" : model.phase == .stopping ? "Saving…" : "Start call")
                        .fixedSize()
                    Spacer(minLength: 4)
                    if let hotkey = model.activeHotkeys[.toggleListening] {
                        // A shortcut with many keys is left to the tooltip.
                        ViewThatFits(in: .horizontal) {
                            Text(hotkey.displayString)
                                .font(.geist(11.5, .medium))
                                .foregroundStyle(Theme.onAccent.opacity(0.75))
                                .fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                        .accessibilityLabel(hotkey.spokenName)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CallButtonStyle(listening: model.phase == .listening))
        .disabled(model.phase == .starting || model.phase == .stopping)
        .help(help)
    }

    private var help: String {
        if model.phase == .listening {
            return "Stop listening and save the call"
        }
        guard let hotkey = model.activeHotkeys[.toggleListening] else {
            return "Start listening"
        }
        return "Start listening (\(hotkey.displayString))"
    }
}

private struct CallButtonStyle: ButtonStyle {
    let listening: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.geist(13.5, .medium))
            .foregroundStyle(listening ? Theme.text : Theme.onAccent)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(listening ? Theme.recordingTint : Theme.accent, in: shape)
            .overlay {
                if listening {
                    shape.strokeBorder(Theme.recording.opacity(0.4), lineWidth: 1)
                } else {
                    shape.fill(configuration.isPressed ? .black.opacity(0.16) : .white.opacity(hovering ? 0.1 : 0))
                }
            }
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

/// Everything Listener has cost this month, as one figure. A click shows what it went on.
private struct MonthFigure: View {
    let spending: MonthSpending
    let popoverScheme: ColorScheme
    @State private var showsBreakdown = false
    @State private var hovering = false

    var body: some View {
        Button {
            showsBreakdown = true
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(DisplayFormat.cost(spending.total))
                    .font(.geistMono(12, .medium))
                Text("this month")
                    .font(.geist(12))
                    .foregroundStyle(hovering ? Theme.secondaryText : Theme.tertiaryText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .opacity(hovering ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("What Listener has cost since the 1st. Click to see what it went on.")
        .accessibilityLabel("\(DisplayFormat.cost(spending.total)) this month")
        .accessibilityHint("Shows what it went on")
        .popover(isPresented: $showsBreakdown, arrowEdge: .trailing) {
            SpendingBreakdown(spending: spending)
                .environment(\.colorScheme, popoverScheme)
        }
    }
}

/// The month's cost by what it went on: calls, recordings and dictation, with what each
/// paid for.
private struct SpendingBreakdown: View {
    let spending: MonthSpending

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("Calls", spending.calls, detail: callsDetail)
            Hairline()
            row(
                "Recordings", spending.recordings,
                detail: "Summaries by Claude. Transcribing is done on this Mac, free.")
            Hairline()
            row("Dictation", spending.dictation, detail: dictationDetail)
            Hairline()
            HStack(alignment: .firstTextBaseline) {
                Text(Self.monthName)
                    .font(.geist(13, .medium))
                Spacer(minLength: 12)
                Text(DisplayFormat.cost(spending.total))
                    .font(.geistMono(13, .medium))
            }
        }
        .foregroundStyle(Theme.text)
        .padding(16)
        .frame(width: 300)
    }

    private func row(_ title: String, _ part: MonthSpending.Part, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.geist(13, .medium))
                Text("\(part.count)")
                    .font(.geistMono(11))
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 12)
                Text(DisplayFormat.cost(part.total))
                    .font(.geistMono(12))
            }
            Text(detail)
                .font(.geist(11.5))
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMMM"
        return "\(detail) Counted from \(formatter.string(from: since)): earlier dictations are not in this."
    }

    private static var monthName: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "MMMM"
        return formatter.string(from: Date())
    }
}

/// Banners about the app, such as a hotkey another app has taken or a summary that is
/// ready. They used to live in the floating window, which now only shows for calls.
private struct AppNotices: View {
    let model: CallModel

    var body: some View {
        let notices = model.appNotices.items
        if !notices.isEmpty {
            VStack(spacing: 6) {
                ForEach(notices) { notice in
                    NoticeBanner(notice: notice, perform: model.perform) { model.dismissAppNotice(notice) }
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 12)
        }
    }
}

/// Whether a call can start. Until one can, it leads to the setup checklist.
private struct CallStatusLine: View {
    let model: MainWindowModel

    var body: some View {
        let blocked = !model.call.isInCall && Readiness.blocksStart(model.call.readiness)
        let line = HStack(spacing: 8) {
            Circle()
                .fill(dot)
                .frame(width: 6, height: 6)
            Text(text)
            if blocked {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
            }
        }
        .font(.geist(12))
        .foregroundStyle(Theme.secondaryText)
        if blocked {
            Button {
                model.section = .calls
                model.calls.showSetup()
            } label: {
                line.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Shows what Listener still needs before a call")
            .accessibilityLabel("Setup needs a look")
        } else {
            line.accessibilityElement(children: .combine)
        }
    }

    private var dot: Color {
        switch model.call.phase {
        case .listening: Theme.recording
        case .starting, .stopping: Theme.amber
        case .idle, .finished: Readiness.blocksStart(model.call.readiness) ? Theme.amber : Theme.ready
        }
    }

    private var text: String {
        switch model.call.phase {
        case .listening: "Listening"
        case .starting: "Starting"
        case .stopping: "Saving the call"
        case .idle, .finished: Readiness.blocksStart(model.call.readiness) ? "Setup needs a look" : "Ready to listen"
        }
    }
}

/// The call type the next call starts with, under Start: "as a Work call".
private struct CallTypePicker: View {
    let model: MainWindowModel

    var body: some View {
        let call = model.call
        Menu {
            ForEach(call.callTypes, id: \.self) { name in
                Button {
                    call.selectCallType(name)
                } label: {
                    if name == call.callType {
                        Label(name, systemImage: "checkmark")
                    } else {
                        Text(name)
                    }
                }
            }
            Divider()
            Button("Edit Call Types…") { model.section = .callTypes }
        } label: {
            HStack(spacing: 5) {
                Text(article(for: call.callType))
                    .foregroundStyle(Theme.tertiaryText)
                Text(call.callType)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .font(.geist(12.5))
            .foregroundStyle(Theme.secondaryText)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PickerButtonStyle())
        .fixedSize()
        .help("The kind of call the next call is: it changes how answers go")
        .accessibilityLabel("Call type")
        .accessibilityValue(call.callType)
    }

    private func article(for name: String) -> String {
        "aeiouAEIOU".contains(name.first ?? "x") ? "as an" : "as a"
    }
}

private struct PickerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
