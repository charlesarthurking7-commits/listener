import ListenerCore
import SwiftUI

/// The notes Claude wrote, each part named in the margin.
struct SummaryPage: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            if let summary = detail.summary {
                Lines(title: "Summary", lines: summary.summary)
                ActionItems(title: "Yours to do", items: summary.actionItems.filter(\.isMine)) {
                    model.setDone($0, for: $1)
                }
                ActionItems(title: "Waiting on others", items: summary.actionItems.filter { !$0.isMine }) {
                    model.setDone($0, for: $1)
                }
                Lines(title: "Decided", lines: summary.decisions)
                Lines(title: "Still open", lines: summary.openQuestions)
                if let email = summary.email {
                    Email(email: email)
                }
                ForEach(Array(summary.other.enumerated()), id: \.offset) { _, section in
                    Lines(title: section.heading, lines: section.bullets ?? [section.text])
                }
                if summary.cutShort {
                    Entry(title: "") {
                        Text("The summary reached its length limit, so its end is missing.")
                            .font(.detail)
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
            } else {
                NoSummary(model: model, detail: detail)
            }
        }
    }
}

private struct Lines: View {
    let title: String
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            Entry(title: title) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(Markdown.styled(line))
                            .font(.prose)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// The user's action items, or everyone else's, with how many are ticked.
private struct ActionItems: View {
    let title: String
    let items: [CallSummary.ActionItem]
    let setDone: (Bool, CallSummary.ActionItem) -> Void

    var body: some View {
        if !items.isEmpty {
            Entry(title: title, detail: "\(items.filter(\.done).count) of \(items.count) done") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        ActionItemRow(item: item) { setDone($0, item) }
                            .padding(.top, index == 0 ? 0 : 12)
                    }
                }
            }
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
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Checkbox(isOn: item.done, isMine: item.isMine)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                Text(words)
                    .font(.prose)
                    .lineSpacing(5)
                    .foregroundStyle(item.done ? Theme.tertiaryText : Theme.text)
                    .strikethrough(item.done, color: Theme.tertiaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([ownerName, item.text].compactMap { $0 }.joined(separator: ": "))
        .accessibilityValue(item.done ? "Done" : "Not done")
        .accessibilityAddTraits(.isToggle)
    }

    private var words: AttributedString {
        guard let ownerName else {
            return Markdown.styled(capitalisingFirstLetter(item.text))
        }
        var owner = AttributedString("\(ownerName)  ")
        owner.face = .system(size: 14, weight: .semibold)
        return owner + Markdown.styled(item.text)
    }

    /// Who it is for, with the user as "You", unless it is the user's alone: those are
    /// listed under their own heading.
    private var ownerName: String? {
        guard let owner = item.owner, owner != "Me" else {
            return nil
        }
        return owner.replacingOccurrences(of: #"\bMe\b"#, with: "You", options: .regularExpression)
    }

    /// Notes write "**Me**: send it", which reads as "send it" once the owner is not shown.
    private func capitalisingFirstLetter(_ text: String) -> String {
        guard let first = text.firstIndex(where: { !"*_`".contains($0) }), text[first].isLowercase else {
            return text
        }
        return text.replacingCharacters(in: first...first, with: text[first].uppercased())
    }
}

private struct Email: View {
    let email: CallSummary.Email

    var body: some View {
        Entry(title: "Follow-up email") {
            VStack(alignment: .leading, spacing: 10) {
                if let subject = email.subject {
                    Text(subject)
                        .fontWeight(.semibold)
                }
                Text(email.body)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.prose)
            .textSelection(.enabled)
        }
    }
}

private struct NoSummary: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        Entry(title: "Summary") {
            Text(reason)
                .font(.prose)
                .lineSpacing(5)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if isWriting {
                ShimmerBars()
                    .frame(maxWidth: 420)
                    .frame(height: ShimmerView.height)
                    .padding(.top, 18)
            } else if model.canWriteSummary, !detail.turns.isEmpty {
                Button("Write the summary", action: model.writeSummary)
                    .buttonStyle(MainButtonStyle())
                    .padding(.top, 16)
            }
        }
    }

    private var isWriting: Bool { detail.call.writingSummary || model.isWritingSummary }

    private var isRecording: Bool { detail.call.recording != nil }

    private var reason: String {
        if isWriting {
            let what = isRecording ? "recording" : "call"
            return "Claude is writing the notes for this \(what). They show here when they are ready."
        }
        if detail.turns.isEmpty {
            return "Nothing was said on this call, so there is nothing to summarise."
        }
        if !model.canWriteSummary {
            return isRecording
                ? "There isn't one: summaries need an Anthropic API key. The transcript is on the next tab."
                : "There isn't one: summaries need an Anthropic API key. The transcript and answers are on the next tabs."
        }
        return isRecording
            ? "There isn't one yet. Claude can write what the recording covers, its main points, and the claims and numbers in it."
            : "There isn't one yet. Claude can write what was decided, the action items and a follow-up email."
    }
}

enum Markdown {
    /// A line with its **bold** and *italics*.
    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
