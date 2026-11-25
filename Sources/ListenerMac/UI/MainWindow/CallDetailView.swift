import ListenerCore
import SwiftUI

/// One call's page: the summary Claude wrote, the transcript with the suggested answers
/// where they were asked for, and the answers on their own, under the call's title, its
/// figures and who spoke when.
struct CallDetailView: View {
    @Bindable var model: CallsModel
    let detail: CallDetail

    var body: some View {
        VStack(spacing: 0) {
            SectionBar {
                Segments(options: tabs, selection: $model.tab, label: "Show")
                    .fixedSize()
                Spacer(minLength: 0)
                switch tab {
                case .summary:
                    if detail.summary?.email != nil {
                        CopyButton(title: "Copy follow-up email", symbol: "envelope", action: model.copyEmail)
                    }
                case .transcript:
                    CopyButton(title: "Copy transcript", symbol: "doc.on.doc", action: model.copyTranscript)
                        .disabled(detail.turns.isEmpty)
                case .answers:
                    EmptyView()
                }
                Button(action: model.revealInFinder) {
                    Image(systemName: "folder")
                }
                .buttonStyle(IconButtonStyle())
                .help("Show its files in Finder")
                .accessibilityLabel("Show in Finder")
                Menu {
                    if detail.summaryMarkdown != nil {
                        Button("Open summary.md", action: model.openSummaryFile)
                    }
                    if model.canWriteSummary {
                        Button(
                            detail.summary == nil ? "Write the Summary" : "Write the Summary Again",
                            action: model.writeSummary
                        )
                        .disabled(model.isWritingSummary || detail.turns.isEmpty)
                    }
                    Button(
                        model.kind == .recordings ? "Open Recordings Folder" : "Open Sessions Folder",
                        action: model.openFolder)
                    Divider()
                    Button("Move to Bin…", action: model.delete)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(IconButtonStyle())
                .fixedSize()
                .accessibilityLabel("More")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let message = model.message {
                        MessageBanner(text: message) { model.message = nil }
                            .padding(.bottom, 18)
                    }
                    CallHeading(detail: detail)
                    switch tab {
                    case .summary:
                        SummaryPage(model: model, detail: detail)
                    case .transcript:
                        TranscriptPage(detail: detail, query: model.query)
                    case .answers:
                        AnswersPage(model: model, detail: detail)
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, Theme.pageInset)
                .padding(.top, 24)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension CallDetailView {
    /// Nobody asked for answers on a recording, so it has no tab for them.
    private var tabs: [Segments<CallsModel.Tab>.Option] {
        let tabs: [Segments<CallsModel.Tab>.Option] = [
            .init(value: .summary, title: "Summary"), .init(value: .transcript, title: "Transcript"),
        ]
        guard detail.call.recording == nil else {
            return tabs
        }
        return tabs + [.init(value: .answers, title: "Answers", count: detail.answers.count)]
    }

    /// The tab on screen: a recording opened from a call's Answers shows its summary.
    private var tab: CallsModel.Tab {
        detail.call.recording != nil && model.tab == .answers ? .summary : model.tab
    }
}

/// The bar's one button with words on it, which shrinks to its icon in a narrow window.
private struct CopyButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: symbol)
                    .fixedSize()
                Image(systemName: symbol)
                    .imageScale(.small)
            }
        }
        .buttonStyle(SoftButtonStyle())
        .layoutPriority(1)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The call's title, with its type and when over it, and its figures and who spoke when
/// on a tile under it.
private struct CallHeading: View {
    let detail: CallDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(kicker)
                .font(.geist(12.5))
                .foregroundStyle(Theme.tertiaryText)
            Text(CallText.title(detail.call))
                .heading(24)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            if let recording = detail.call.recording {
                RecordingSource(source: recording.source)
                    .padding(.top, 8)
            }
            VStack(alignment: .leading, spacing: 18) {
                Figures(detail: detail)
                if !detail.turns.isEmpty {
                    CallTimeline(detail: detail)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tile()
            .padding(.top, 20)
        }
    }

    /// "Work call · Today 14:05"
    private var kicker: String {
        [detail.call.callType, CallText.when(detail.call.startedAt)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Where a recording came from: its link, which opens in the browser, or its file's name.
private struct RecordingSource: View {
    let source: String

    var body: some View {
        if let saved = URL(string: source), saved.scheme?.hasPrefix("http") == true {
            // Recordings saved before links were tidied still hold the site's tracking codes.
            let link = ImportSource.withoutTrackingCodes(saved)
            Link(destination: link) {
                Label(link.absoluteString, systemImage: "link")
                    .labelStyle(CompactLabelStyle(spacing: 5))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.geist(12.5))
            .foregroundStyle(Theme.accentText)
            .help("Open the link")
        } else {
            Label(source, systemImage: "doc")
                .labelStyle(CompactLabelStyle(spacing: 5))
                .font(.geist(12.5))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// The call's length, how long each side spoke, its turns and its cost. A recording has
/// no sides to tell apart.
private struct Figures: View {
    let detail: CallDetail

    var body: some View {
        let call = detail.call
        let me = detail.talkTime[.me] ?? 0
        let them = detail.talkTime[.them] ?? 0
        HStack(alignment: .top, spacing: 8) {
            if let duration = call.duration {
                Figure(value: DisplayFormat.clock(duration), label: "Length")
            }
            if call.recording == nil, me > 0 || them > 0 {
                Figure(value: DisplayFormat.clock(me), label: "You spoke")
                Figure(value: DisplayFormat.clock(them), label: "They spoke")
            }
            Figure(value: "\(call.turnCount)", label: call.turnCount == 1 ? "Turn" : "Turns")
            if let cost = call.cost {
                Figure(value: DisplayFormat.cost(cost.total), label: "Cost")
                    .help(
                        "Speech to text \(DisplayFormat.cost(cost.speechCost)), Claude \(DisplayFormat.cost(cost.modelCost))"
                    )
            }
        }
    }
}

private struct Figure: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.geistMono(17))
                .tracking(-0.4)
            Text(label)
                .font(.geist(12))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Who spoke when, as one bar across the call: you in the text colour, them in grey, and
/// a mark in the accent over each moment an answer was asked for, named where there is
/// room.
private struct CallTimeline: View {
    let detail: CallDetail

    var body: some View {
        let length = max(detail.call.duration ?? 0, detail.turns.map(\.end).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                draw(length: length, in: &context, size: size)
            }
            // The room over the bar is for the marks of answers, which a recording never has.
            .frame(height: detail.call.recording == nil ? 30 : 8)
            HStack(spacing: 14) {
                Text("0:00")
                    .font(.geistMono(11))
                Spacer(minLength: 8)
                if detail.call.recording == nil {
                    Key(color: Theme.text, label: "You")
                    Key(color: Theme.otherSpeaker, label: "Them")
                } else {
                    Key(color: Theme.otherSpeaker, label: "Speech")
                }
                Spacer(minLength: 8)
                Text(DisplayFormat.clock(length))
                    .font(.geistMono(11))
            }
            .font(.geist(12))
            .foregroundStyle(Theme.tertiaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel(length: length))
    }

    private func draw(length: Double, in context: inout GraphicsContext, size: CGSize) {
        let bar = CGRect(x: 0, y: size.height - 8, width: size.width, height: 8)
        let track = Path(roundedRect: bar, cornerRadius: 2)
        context.fill(track, with: .color(Theme.selection))
        var turns = context
        turns.clip(to: track)
        for turn in detail.turns {
            let start = turn.start / length * size.width
            let end = max(turn.end / length * size.width, start + 1.5)
            turns.fill(
                Path(CGRect(x: start, y: bar.minY, width: end - start, height: bar.height)),
                with: .color(turn.speaker == .me ? Theme.text : Theme.otherSpeaker))
        }
        let answers = detail.answers.sorted { $0.askedAt < $1.askedAt }
        let marks = answers.map { min(max($0.askedAt / length * size.width, 1), size.width - 1) }
        var labelEnd = -CGFloat.infinity
        for (index, answer) in answers.enumerated() {
            let x = marks[index]
            // A line down to the bar, with a square on top of it.
            context.fill(Path(CGRect(x: x - 0.75, y: 6, width: 1.5, height: bar.minY - 6)), with: .color(Theme.accent))
            context.fill(Path(CGRect(x: x - 3, y: 3, width: 6, height: 6)), with: .color(Theme.accent))
            let label = context.resolve(
                Text("\(Self.label(for: AnswerKind(answer))) \(DisplayFormat.clock(answer.askedAt))")
                    .font(.geist(11.5, .medium))
                    .foregroundStyle(Theme.accentText))
            // Right of the mark where it fits, otherwise left of it, and never over the
            // last label or the marks either side.
            let width = label.measure(in: CGSize(width: 400, height: 20)).width
            let next = index + 1 < marks.count ? marks[index + 1] - 8 : size.width
            let previous = index > 0 ? marks[index - 1] + 8 : 0
            if x + 9 + width <= next, x + 9 > labelEnd + 12 {
                context.draw(label, at: CGPoint(x: x + 9, y: 7), anchor: .leading)
                labelEnd = x + 9 + width
            } else if x - 9 - width > max(labelEnd + 12, previous) {
                context.draw(label, at: CGPoint(x: x - 9, y: 7), anchor: .trailing)
                labelEnd = x
            }
        }
    }

    /// What a mark on the timeline is: "Deep answer", or just "Plan" or "Solution".
    private static func label(for kind: AnswerKind) -> String {
        kind == .plan || kind == .solution ? kind.title : "\(kind.title) answer"
    }

    private func spokenLabel(length: Double) -> String {
        let answers = detail.answers.map { "\(AnswerKind($0).noun) at \(DisplayFormat.clock($0.askedAt))" }
        return (["Who spoke when, over \(DisplayFormat.clock(length))"] + answers).joined(separator: "; ")
    }
}

private struct Key: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
        }
    }
}

// MARK: Summary

private struct SummaryPage: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        if let summary = detail.summary {
            VStack(alignment: .leading, spacing: 0) {
                if !summary.summary.isEmpty {
                    SectionHeading("Summary")
                        .padding(.top, 28)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(summary.summary.enumerated()), id: \.offset) { index, line in
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(String(format: "%02d", index + 1))
                                    .font(.geistMono(11))
                                    .foregroundStyle(Theme.tertiaryText)
                                    .frame(width: 30, alignment: .leading)
                                MarkdownText(line)
                            }
                        }
                    }
                }
                let mine = summary.actionItems.filter(\.isMine)
                let others = summary.actionItems.filter { !$0.isMine }
                if !mine.isEmpty {
                    ActionItemList(title: "Your action items", items: mine) { model.setDone($0, for: $1) }
                        .padding(.top, 28)
                }
                if !others.isEmpty {
                    ActionItemList(title: "Waiting on others", items: others) { model.setDone($0, for: $1) }
                        .padding(.top, 28)
                }
                if !summary.decisions.isEmpty || !summary.openQuestions.isEmpty {
                    HStack(alignment: .top, spacing: 28) {
                        if !summary.decisions.isEmpty {
                            Lines(title: "Decided", lines: summary.decisions)
                        }
                        if !summary.openQuestions.isEmpty {
                            Lines(title: "Still open", lines: summary.openQuestions)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 28)
                }
                if let email = summary.email {
                    EmailSection(email: email, copy: model.copyEmail)
                        .padding(.top, 28)
                }
                ForEach(Array(summary.other.enumerated()), id: \.offset) { _, section in
                    if let bullets = section.bullets {
                        Lines(title: section.heading, lines: bullets)
                            .padding(.top, 28)
                    } else {
                        SectionHeading(section.heading)
                            .padding(.top, 28)
                        MarkdownText(section.text)
                    }
                }
                if summary.cutShort {
                    Text("The summary reached its length limit, so its end is missing.")
                        .font(.geist(12.5))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.top, 16)
                }
            }
        } else {
            NoSummary(model: model, detail: detail)
                .padding(.top, 28)
        }
    }
}

private struct NoSummary: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .heading(15)
                .accessibilityAddTraits(.isHeader)
            Text(reason)
                .font(.geist(14))
                .lineSpacing(4)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if model.canWriteSummary && !detail.turns.isEmpty && !detail.call.summaryDue {
                Button(action: model.writeSummary) {
                    Label(model.isWritingSummary ? "Writing…" : "Write the Summary", systemImage: "sparkles")
                }
                .buttonStyle(FilledButtonStyle())
                .disabled(model.isWritingSummary)
                .padding(.top, 8)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile()
    }

    private var title: String {
        detail.call.summaryDue || model.isWritingSummary ? "Writing the summary…" : "No summary"
    }

    private var isRecording: Bool { detail.call.recording != nil }

    private var reason: String {
        if detail.call.summaryDue || model.isWritingSummary {
            let what = isRecording ? "recording" : "call"
            return "Claude is writing the notes for this \(what). They show here when they are ready."
        }
        if detail.turns.isEmpty {
            return "Nothing was said on this call, so there is nothing to summarise."
        }
        if !model.canWriteSummary {
            return isRecording
                ? "Summaries need an Anthropic API key. The transcript is on the other tab."
                : "Summaries need an Anthropic API key. The transcript and answers are on the other tabs."
        }
        return isRecording
            ? "Claude can write one now from the transcript: what the recording covers, its main points, and the claims and numbers in it."
            : "Claude can write one now from the transcript: what was decided, the action items and a follow-up email."
    }
}

/// A line of the summary with its **bold** and *italics*, selectable for copying.
private struct MarkdownText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(
            (try? AttributedString(
                markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(text)
        )
        .font(.geist(14.5))
        .lineSpacing(5)
        .foregroundStyle(Theme.proseText)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The user's action items, or everyone else's, on a tile, with how many are ticked.
private struct ActionItemList: View {
    let title: String
    let items: [CallSummary.ActionItem]
    let setDone: (Bool, CallSummary.ActionItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(title: title) {
                Text("\(items.filter(\.done).count) of \(items.count) done")
            }
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Hairline()
                            .padding(.leading, 28)
                    }
                    ActionItemRow(item: item) { setDone($0, item) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .tile()
        }
    }
}

private struct ActionItemRow: View {
    let item: CallSummary.ActionItem
    let setDone: (Bool) -> Void

    var body: some View {
        Button {
            setDone(!item.done)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Checkbox(isOn: item.done)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                (owner + body(ownerName == nil ? capitalisingFirstLetter(item.text) : item.text))
                    .font(.geist(14.5))
                    .lineSpacing(4)
                    .foregroundStyle(item.done ? Theme.tertiaryText : Theme.text)
                    .strikethrough(item.done, color: Theme.tertiaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([ownerName, item.text].compactMap { $0 }.joined(separator: ": "))
        .accessibilityValue(item.done ? "Done" : "Not done")
        .accessibilityAddTraits(.isToggle)
    }

    /// Who it is for, with the user as "You", unless it is the user's alone: those are
    /// listed under their own heading.
    private var ownerName: String? {
        guard let owner = item.owner, owner != "Me" else {
            return nil
        }
        return owner.replacingOccurrences(of: #"\bMe\b"#, with: "You", options: .regularExpression)
    }

    private var owner: Text {
        guard let ownerName else {
            return Text("")
        }
        let tint = item.done ? Theme.tertiaryText : item.isMine ? Theme.accentText : Theme.amber
        return Text("\(ownerName)  ").font(.geist(13.5, .medium)).foregroundColor(tint)
    }

    /// Notes write "**Me**: send it", which reads as "send it" once the owner is not shown.
    private func capitalisingFirstLetter(_ text: String) -> String {
        guard let first = text.firstIndex(where: { !"*_`".contains($0) }), text[first].isLowercase else {
            return text
        }
        return text.replacingCharacters(in: first...first, with: text[first].uppercased())
    }

    private func body(_ text: String) -> Text {
        Text(
            (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(text))
    }
}

/// What was decided, or what is still open: a heading over its lines.
private struct Lines: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(title)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Theme.tertiaryText)
                            .frame(width: 4, height: 4)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                        MarkdownText(line)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct EmailSection: View {
    let email: CallSummary.Email
    let copy: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(title: "Follow-up email") {
                Button {
                    copy()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(SoftButtonStyle(small: true))
            }
            VStack(alignment: .leading, spacing: 10) {
                if let subject = email.subject {
                    Text(subject)
                        .font(.geist(14.5, .medium))
                        .textSelection(.enabled)
                }
                Text(email.body)
                    .font(.geist(14.5))
                    .lineSpacing(5)
                    .foregroundStyle(Theme.proseText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tile()
        }
    }
}

// MARK: Transcript

/// Every turn, with each suggested answer placed where it was asked for.
private struct TranscriptPage: View {
    let detail: CallDetail
    let query: String

    private enum Item: Identifiable {
        case turn(Turn)
        case answer(AnswerRecord)

        var id: String {
            switch self {
            case .turn(let turn): "t\(turn.id)"
            case .answer(let answer): "a\(answer.id)"
            }
        }
    }

    var body: some View {
        if detail.turns.isEmpty {
            Text("Nothing was transcribed on this call.")
                .font(.geist(14))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 28)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    switch item {
                    case .turn(let turn):
                        TranscriptLine(turn: turn, words: words, showsSpeaker: detail.call.recording == nil)
                    case .answer(let answer):
                        InlineAnswer(answer: answer)
                    }
                }
            }
            .padding(.top, 20)
        }
    }

    private var items: [Item] {
        var items: [Item] = []
        var answers = detail.answers.sorted { $0.askedAt < $1.askedAt }[...]
        for turn in detail.turns {
            while let next = answers.first, next.askedAt < turn.start {
                items.append(.answer(next))
                answers = answers.dropFirst()
            }
            items.append(.turn(turn))
        }
        items += answers.map(Item.answer)
        return items
    }

    private var words: [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}

private struct TranscriptLine: View {
    let turn: Turn
    let words: [String]
    /// Off for a recording, where every line would say "Them".
    var showsSpeaker = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(DisplayFormat.clock(turn.start))
                .font(.geistMono(11))
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 42, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                if showsSpeaker {
                    Text(turn.speaker.spokenName)
                        .font(.geist(12, .medium))
                        .foregroundStyle(turn.speaker.tint)
                }
                Text(highlighted)
                    .font(.geist(14))
                    .lineSpacing(4)
                    .foregroundStyle(Theme.proseText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
    }

    private var highlighted: AttributedString {
        var text = AttributedString(turn.text)
        for word in words where !word.isEmpty {
            var searchRange = text.startIndex..<text.endIndex
            while let found = text[searchRange].range(
                of: word, options: [.caseInsensitive, .diacriticInsensitive])
            {
                text[found].backgroundColor = Theme.amber.opacity(0.25)
                text[found].foregroundColor = Theme.text
                searchRange = found.upperBound..<text.endIndex
            }
        }
        return text
    }
}

private struct InlineAnswer: View {
    let answer: AnswerRecord

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(DisplayFormat.clock(answer.askedAt))
                .font(.geistMono(11))
                .foregroundStyle(Theme.accentText)
                .frame(width: 42, alignment: .leading)
                .padding(.top, 15)
            AnswerSummaryCard(answer: answer, compact: true)
        }
        .padding(.vertical, 8)
    }
}

// MARK: Answers

private struct AnswersPage: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        if detail.answers.isEmpty {
            Text("No answers were asked for on this call.")
                .font(.geist(14))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 28)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(detail.answers, id: \.id) { answer in
                    AnswerSummaryCard(answer: answer, compact: false) { model.copyAnswer(answer) }
                }
            }
            .padding(.top, 24)
        }
    }
}

/// A suggested answer as it was given: its kind, model, speed and cost, then the words,
/// with notes meant only for the user set apart.
private struct AnswerSummaryCard: View {
    let answer: AnswerRecord
    let compact: Bool
    var copy: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                KindBadge(kind: AnswerKind(answer))
                Text(meta)
                    .font(Theme.metaFont)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let copy {
                    Button(action: copy) {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .help("Copy the \(AnswerKind(answer).noun), without the notes for you")
                    .accessibilityLabel("Copy the \(AnswerKind(answer).noun)")
                }
            }
            if let error = answer.error {
                Text(error)
                    .font(.geist(12.5))
                    .foregroundStyle(Theme.danger)
            }
            ForEach(AnswerMarkup(answer.text).blocks) { block in
                AnswerLine(block: block, size: compact ? 14 : 14.5)
            }
        }
        .padding(.leading, compact ? 12 : 16)
        .padding(.trailing, compact ? 8 : 12)
        .padding(.vertical, compact ? 11 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(
            compact ? Theme.accentTint : Theme.tile, radius: compact ? 8 : Theme.cardRadius,
            stroke: compact ? .clear : Theme.border)
    }

    private var meta: String {
        var parts = [DisplayFormat.modelName(answer.model)]
        if let first = answer.latency.hotkeyToFirstToken {
            parts.append(DisplayFormat.latency(milliseconds: first))
        }
        if answer.cost > 0 {
            parts.append(DisplayFormat.preciseCost(answer.cost))
        }
        if answer.sawScreen == true, answer.screenAsk == nil {
            parts.append("with your screen")
        }
        if !compact {
            parts.insert("at \(DisplayFormat.clock(answer.askedAt))", at: 0)
        }
        return parts.joined(separator: " · ")
    }
}

private struct AnswerLine: View {
    let block: AnswerBlock
    let size: CGFloat

    var body: some View {
        switch block.kind {
        case .note:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionLabel("For you", tint: Theme.amber)
                Text(block.text)
                    .font(.geist(12.5))
                    .lineSpacing(2)
                    .foregroundStyle(Theme.proseText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .panel(Theme.noteFill, radius: 8, stroke: Theme.noteBorder)
        case .bullet(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .foregroundStyle(Theme.tertiaryText)
                words
            }
            .font(.geist(size))
        case .paragraph:
            words
        case .code:
            CodeBlock(code: block.text, selectable: true)
        }
    }

    private var words: some View {
        Text(block.text)
            .font(.geist(size))
            .lineSpacing(4)
            .foregroundStyle(Theme.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
