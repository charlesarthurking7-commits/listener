import ListenerCore
import SwiftUI

/// Every turn with its time and speaker in the margin, and each suggested answer where it
/// was asked for.
struct TranscriptPage: View {
    let detail: CallDetail
    let query: String

    private struct Item: Identifiable {
        enum Kind {
            /// `named` is off while the same person goes on.
            case turn(Turn, named: Bool)
            case answer(AnswerRecord)
        }

        var id: String
        var kind: Kind
    }

    var body: some View {
        if detail.turns.isEmpty {
            NothingHere(text: "Nothing was transcribed on this call.")
        } else {
            let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    switch item.kind {
                    case .turn(let turn, let named):
                        TranscriptLine(turn: turn, words: words, named: named)
                    case .answer(let answer):
                        AskedAnswer(answer: answer)
                    }
                }
            }
        }
    }

    private var items: [Item] {
        // Everyone on a recording would be "Them".
        let hasSides = detail.call.recording == nil
        var items: [Item] = []
        var answers = detail.answers.sorted { $0.askedAt < $1.askedAt }[...]
        var speaker: Speaker?
        func add(_ answer: AnswerRecord) {
            items.append(Item(id: "a\(answer.id)", kind: .answer(answer)))
            speaker = nil
        }
        for turn in detail.turns {
            while let next = answers.first, next.askedAt < turn.start {
                add(next)
                answers = answers.dropFirst()
            }
            items.append(Item(id: "t\(turn.id)", kind: .turn(turn, named: hasSides && turn.speaker != speaker)))
            speaker = turn.speaker
        }
        answers.forEach(add)
        return items
    }
}

private struct NothingHere: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.prose)
            .foregroundStyle(Theme.secondaryText)
    }
}

/// The margin of a line: when it was, and who said it or what was asked for.
private struct TimeMark: View {
    let time: Double
    let name: String?
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(DisplayFormat.clock(time))
                .font(.clock)
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 48, alignment: .leading)
            if let name {
                Text(name)
                    .font(.detailStrong)
                    .foregroundStyle(tint)
            }
        }
    }
}

private struct TranscriptLine: View {
    let turn: Turn
    let words: [String]
    let named: Bool

    var body: some View {
        MarginLayout {
            TimeMark(time: turn.start, name: named ? turn.speaker.spokenName : nil, tint: turn.speaker.tint)
            Text(highlighted)
                .font(.prose)
                .lineSpacing(5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var highlighted: AttributedString {
        var text = AttributedString(turn.text)
        for word in words {
            var rest = text.startIndex..<text.endIndex
            while let found = text[rest].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                text[found].backgroundColor = Theme.found
                rest = found.upperBound..<text.endIndex
            }
        }
        return text
    }
}

/// An answer in the transcript: not said, so it is set beside a rule in the accent.
private struct AskedAnswer: View {
    let answer: AnswerRecord

    var body: some View {
        MarginLayout {
            TimeMark(time: answer.askedAt, name: AnswerKind(answer).title, tint: Theme.accentText)
            AnswerWords(answer: answer)
                .padding(.leading, 14)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 2)
                }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested \(AnswerKind(answer).noun)")
    }
}

/// The answers on their own, each with how it was made in the margin.
struct AnswersPage: View {
    let model: CallsModel
    let detail: CallDetail

    var body: some View {
        if detail.answers.isEmpty {
            NothingHere(text: "No answers were asked for on this call.")
        } else {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(Array(detail.answers.enumerated()), id: \.element.id) { index, answer in
                    if index > 0 {
                        Hairline()
                    }
                    Entry(title: AnswerKind(answer).title, detail: made(answer)) {
                        AnswerWords(answer: answer)
                        CopyButton(title: "Copy") { model.copyAnswer(answer) }
                            .help("Copy the \(AnswerKind(answer).noun), without the notes for you")
                            .padding(.top, 14)
                    }
                }
            }
        }
    }

    /// When it was asked for, how fast it came, by which model and for how much.
    private func made(_ answer: AnswerRecord) -> String {
        var lines = ["At \(DisplayFormat.clock(answer.askedAt))"]
        if let first = answer.latency.hotkeyToFirstToken {
            lines[0] += ", in \(DisplayFormat.latency(milliseconds: first))"
        }
        lines.append(DisplayFormat.modelName(answer.model))
        if answer.cost > 0 {
            lines.append(DisplayFormat.preciseCost(answer.cost))
        }
        if answer.sawScreen == true, answer.screenAsk == nil {
            lines.append("With your screen")
        }
        return lines.joined(separator: "\n")
    }
}

private struct AnswerWords: View {
    let answer: AnswerRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let error = answer.error {
                Message(text: error)
            }
            ForEach(AnswerMarkup(answer.text).blocks) { block in
                AnswerBlockView(block: block, size: 14, isSelectable: true)
            }
        }
    }
}
