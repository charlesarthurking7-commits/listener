import ListenerCore
import SwiftUI

/// Saved calls on the left, newest first and grouped by day, with a search across
/// everything said; the picked call on the right. The Recordings section is the same
/// page over imported recordings, with the way in for new ones: a link to paste, a
/// file to choose, or a file dropped anywhere on it.
struct CallsView: View {
    let model: CallsModel
    @State private var isTargeted = false

    var body: some View {
        let page = HStack(spacing: 0) {
            CallList(model: model)
                .frame(width: 320)
                .background(Theme.pane)
            VerticalHairline()
            if let live = model.liveCallID, model.selection == live {
                LiveCallView(model: model)
            } else if let detail = model.detail {
                CallDetailView(model: model, detail: detail)
                    .id(detail.call.id)
            } else {
                NoCallView(model: model)
            }
        }
        if model.kind == .recordings {
            page
                .overlay {
                    if isTargeted {
                        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    model.imports.add(urls)
                    return true
                } isTargeted: {
                    isTargeted = $0
                }
        } else {
            page
        }
    }
}

private struct CallList: View {
    @Bindable var model: CallsModel
    @State private var importing = false

    var body: some View {
        let isRecordings = model.kind == .recordings
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: isRecordings ? "Recordings" : "Calls", inset: Theme.paneInset) {
                Text(retention)
                    .font(.geist(12))
                    .foregroundStyle(Theme.tertiaryText)
                    .help(
                        "Keep calls for, in Settings under Storage and privacy: older "
                            + "\(isRecordings ? "recordings" : "calls") are deleted at launch")
                if isRecordings {
                    Button {
                        importing = true
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                    .buttonStyle(SoftButtonStyle(small: true))
                    .help("Transcribe a video from a link, or a recording on this Mac")
                    .popover(isPresented: $importing, arrowEdge: .bottom) {
                        ImportPopover(imports: model.imports, isPresented: $importing)
                    }
                    .onChange(of: importing) { _, isOpen in
                        // As the popover closes, SwiftUI puts the cursor in the search
                        // field, which would look in use.
                        if !isOpen {
                            DispatchQueue.main.async {
                                NSApp.mainWindow?.makeFirstResponder(nil)
                            }
                        }
                    }
                }
            }
            SearchField(prompt: "Search everything that was said", text: $model.query)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            if model.callTypes.count > 1 {
                ScrollView(.horizontal) {
                    Segments(
                        options: [.init(value: nil, title: "All")]
                            + model.callTypes.map { .init(value: $0, title: $0) },
                        selection: $model.typeFilter, label: "Call type", loose: true
                    )
                    .padding(.horizontal, 12)
                }
                .scrollIndicators(.never)
                .padding(.top, 10)
            }
            let imports = isRecordings ? model.imports.rows : []
            if model.groups.isEmpty && imports.isEmpty {
                EmptyList(model: model)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !imports.isEmpty {
                            GroupHeading(title: "Importing", detail: imports.count == 1 ? "" : "one at a time")
                            ForEach(imports) { item in
                                ImportRow(item: item, isOnHold: model.imports.isOnHold) {
                                    model.imports.remove(item.id)
                                }
                            }
                        }
                        ForEach(model.groups) { group in
                            GroupHeading(title: group.title, detail: CallText.days(group.rows.map(\.call.startedAt)))
                            ForEach(group.rows) { row in
                                CallRow(row: row, isOn: model.selection == row.id) {
                                    model.selection = row.id
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var retention: String {
        let days = model.call.settings.storage.retentionDays
        return days <= 0 ? "Kept forever" : "Kept \(days) days"
    }
}

/// The line over a group of rows: its name, and a note on the right.
private struct GroupHeading: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.geist(12, .medium))
                .foregroundStyle(Theme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Text(detail)
                .font(.geist(12))
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }
}

/// A recording on its way to becoming a call: what it is, how far it has got and a
/// button to stop it. One that failed says why until it is dismissed.
private struct ImportRow: View {
    let item: ImportQueue.Item
    /// Imports wait while a call runs.
    let isOnHold: Bool
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.geist(13.5))
                .lineSpacing(2)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .truncationMode(.middle)
            if case .running(let stage) = item.state {
                ProgressView(value: stage.fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(Theme.accent)
                    .accessibilityLabel(stage.label)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(status)
                    .font(.geist(12))
                    .foregroundStyle(isFailed ? Theme.danger : Theme.tertiaryText)
                    .monospacedDigit()
                    .lineLimit(isFailed ? 8 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(isFailed ? "Dismiss" : "Cancel", action: remove)
                    .buttonStyle(LinkButtonStyle())
                    .help(isFailed ? "Take this off the list" : "Stop the import and delete its audio")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title), \(status)")
    }

    private var isFailed: Bool {
        if case .failed = item.state {
            return true
        }
        return false
    }

    private var status: String {
        switch item.state {
        case .waiting:
            return isOnHold ? "Waiting for the call to end" : "Waiting"
        case .failed(let reason):
            return reason
        case .running(let stage):
            guard let fraction = stage.fraction else {
                return stage.label
            }
            return "\(stage.label) · \(Int((fraction * 100).rounded(.down)))%"
        }
    }
}

/// Where a recording comes in: a link to paste, or a file to choose.
private struct ImportPopover: View {
    let imports: ImportsModel
    @Binding var isPresented: Bool
    @State private var link = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Transcribe a recording")
                .font(.geist(13, .medium))
            HStack(spacing: 8) {
                TextField("Paste a link to a video", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .font(.geist(13))
                    .onSubmit(add)
                Button("Transcribe", action: add)
                    .buttonStyle(FilledButtonStyle(small: true))
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
            if let problem {
                Text(problem)
                    .font(.geist(11.5))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("It is transcribed on this Mac. Audio from a link is deleted afterwards.")
                    .font(.geist(11))
                    .lineSpacing(2)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Choose a File…") {
                    isPresented = false
                    imports.chooseFiles()
                }
                .buttonStyle(SoftButtonStyle(small: true))
                .fixedSize()
            }
        }
        .padding(14)
        .frame(width: 400)
    }

    private func add() {
        guard !link.trimmingCharacters(in: .whitespaces).isEmpty else {
            return
        }
        problem = imports.add(link)
        if problem == nil {
            isPresented = false
        }
    }
}

private struct EmptyList: View {
    let model: CallsModel

    var body: some View {
        VStack(spacing: 6) {
            Spacer()
            if model.isSearching {
                ProgressView()
                    .controlSize(.small)
            } else if !model.query.isEmpty {
                Text("Nothing matches \u{201C}\(model.query)\u{201D}")
                    .heading(14)
                Text("Search finds words in titles, summaries and transcripts.")
                    .font(.geist(12.5))
                    .foregroundStyle(Theme.tertiaryText)
            } else if model.kind == .recordings {
                Text("No recordings yet")
                    .heading(14)
                Text("Press Import to transcribe a video or a file.")
                    .font(.geist(12.5))
                    .foregroundStyle(Theme.tertiaryText)
            } else {
                Text("No calls yet")
                    .heading(14)
                Text("Calls appear here once they end.")
                    .font(.geist(12.5))
                    .foregroundStyle(Theme.tertiaryText)
            }
            Spacer()
            Spacer()
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

/// A call in the list: its title, then its type, length and what is left to do, with
/// when it was on the right.
private struct CallRow: View {
    let row: CallsModel.Row
    let isOn: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.isLive ? "This call" : CallText.title(row.call))
                    .font(.geist(13.5))
                    .lineSpacing(2)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let snippet = row.snippet {
                    Text(SnippetText.attributed(snippet))
                        .font(.geist(12.5))
                        .lineSpacing(2)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if row.isLive {
                        Circle()
                            .fill(Theme.recording)
                            .frame(width: 6, height: 6)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2.5 }
                    }
                    meta
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(CallText.margin(row.call.startedAt))
                        .monospacedDigit()
                }
                .font(.geist(12))
                .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rowBackground(isOn: isOn, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var meta: Text {
        if row.isLive {
            return Text("Live").foregroundColor(Theme.recordingText).fontWeight(.medium)
                + Text(" · \(row.call.callType ?? "Call")")
        }
        // A recording says where it came from, where a call says what kind it was.
        var line = Text(row.call.recording.map { $0.site ?? "File" } ?? row.call.callType ?? "Call")
        if let duration = row.call.duration {
            line = line + Text(" · \(CallText.minutes(duration))")
        }
        if row.call.summaryDue {
            return line + Text(" · writing the summary")
        }
        if row.call.myOpenActionItems > 0 {
            return line + Text(" · ")
                + Text("\(row.call.myOpenActionItems) to do").foregroundColor(Theme.text).fontWeight(.medium)
        }
        return line
    }

    private var spokenLabel: String {
        var parts = [
            row.isLive ? "This call, live" : CallText.title(row.call),
            row.call.recording.map { $0.site ?? "File" } ?? row.call.callType ?? "Call",
            CallText.when(row.call.startedAt),
        ]
        if let duration = row.call.duration {
            parts.append(DisplayFormat.clock(duration))
        }
        if row.call.myOpenActionItems > 0 {
            parts.append("\(row.call.myOpenActionItems) to do")
        }
        if let snippet = row.snippet {
            parts.append("\(snippet.speaker.spokenName): \(snippet.text)")
        }
        return parts.joined(separator: ", ")
    }
}

private struct NoCallView: View {
    let model: CallsModel

    var body: some View {
        VStack(spacing: 0) {
            SectionBar { Spacer() }
            if model.kind == .calls, Readiness.needsAttention(model.call.readiness) {
                SetupChecklist(model: model.call)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var words: (title: String, detail: String) {
        switch (model.kind, model.calls.isEmpty) {
        case (.calls, true):
            (
                "Your calls will be here",
                "After each call: what was said, the answers Listener suggested, and a summary with action items and a follow-up email."
            )
        case (.calls, false):
            ("Pick a call", "Its summary, transcript and answers show here.")
        case (.recordings, true):
            (
                "Transcribe a video or a recording",
                "Press Import and paste a link, or drop an audio or video file here. It is transcribed on this Mac, and Claude writes what it covers. Audio from a link is deleted once it is transcribed."
            )
        case (.recordings, false):
            ("Pick a recording", "Its summary and transcript show here.")
        }
    }

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: 0) {
            Spacer()
            Text(words.title)
                .heading(17)
            Text(words.detail)
                .font(.geist(13.5))
                .lineSpacing(4)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.top, 8)
            Spacer()
            Spacer()
        }
    }
}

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
            word.backgroundColor = Theme.amber.opacity(0.22)
            result.append(word)
            cursor = match.upperBound
        }
        result.append(AttributedString(text[cursor...]))
        return result
    }
}

/// The call being listened to: its answers and transcript as they come, and the
/// buttons for both, so the main window works as well as the floating one.
private struct LiveCallView: View {
    let model: CallsModel

    var body: some View {
        let call = model.call
        VStack(spacing: 0) {
            SectionBar {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Theme.recording)
                        .frame(width: 7, height: 7)
                        .background(Circle().fill(Theme.recording.opacity(0.2)).frame(width: 13, height: 13))
                    Text("Live")
                        .font(.geist(13, .medium))
                    if let since = call.listeningSince {
                        TimelineView(.periodic(from: since, by: 1)) { context in
                            Text(DisplayFormat.clock(context.date.timeIntervalSince(since)))
                                .font(.geistMono(12, .medium))
                                .foregroundStyle(Theme.recordingText)
                        }
                    }
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Listening now")
                Spacer(minLength: 12)
                AnswerButtons(call: call)
                Button {
                    model.showFloatingWindow?()
                } label: {
                    Image(systemName: "macwindow")
                }
                .buttonStyle(IconButtonStyle())
                .help("Show the floating window")
                .accessibilityLabel("Show the floating window")
                Button(action: call.stop) {
                    Label {
                        Text("Stop")
                    } icon: {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.recording).frame(width: 8, height: 8)
                    }
                }
                .buttonStyle(SoftButtonStyle())
                .fixedSize()
                .disabled(call.phase != .listening)
                .accessibilityLabel("Stop listening")
            }
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    if let id = call.answerID {
                        AnswerCardView(model: call, maxTextHeight: max(proxy.size.height * 0.5, 160))
                            .id(id)
                            .frame(maxWidth: 700)
                            .padding(.horizontal, Theme.pageInset)
                            .padding(.top, 20)
                            .padding(.bottom, 6)
                    }
                    if call.hasTranscript {
                        TranscriptView(model: call)
                            .frame(maxWidth: 700)
                            .padding(.horizontal, Theme.pageInset - Theme.gutter)
                    } else {
                        VStack(spacing: 8) {
                            Spacer()
                            Text("Listening")
                                .heading(17)
                            Text("The transcript appears here as people speak.")
                                .font(.geist(13.5))
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Spacer()
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            }
        }
    }
}

/// The six answers, each with its hotkey in the tooltip.
struct AnswerButtons: View {
    let call: CallModel
    /// Shares out the width, as under Stop in the sidebar.
    var fills = false

    var body: some View {
        if fills {
            // The words only fit two across in the sidebar.
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    button(.quick)
                    button(.deep)
                }
                HStack(spacing: 6) {
                    button(.plan)
                    button(.solution)
                }
                HStack(spacing: 6) {
                    button(.screen)
                    button(.recap)
                }
            }
        } else {
            // Icons alone where the bar has no room for the words.
            ViewThatFits(in: .horizontal) {
                row(titled: true)
                row(titled: false)
            }
            .layoutPriority(1)
        }
    }

    private func row(titled: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(AnswerKind.allCases, id: \.self) { button($0, titled: titled) }
        }
    }

    private func button(_ kind: AnswerKind, titled: Bool = true) -> some View {
        let hotkey = call.activeHotkeys[kind.hotkeyAction]
        let name = kind.hotkeyAction.title
        return Button {
            call.ask(kind)
        } label: {
            if fills {
                Text(kind.title)
                    .frame(maxWidth: .infinity)
            } else if titled {
                Label(kind.title, systemImage: kind.symbol)
                    .fixedSize()
            } else {
                Image(systemName: kind.symbol)
                    .imageScale(.small)
            }
        }
        .buttonStyle(SoftButtonStyle(small: fills))
        .disabled(!call.canAsk)
        .help(hotkey.map { "\(name): \($0.displayString)" } ?? name)
        .accessibilityLabel(name)
    }
}
