import ListenerCore
import SwiftUI

/// One block of an answer: words to say, a note for the user's eyes only, or code. It is
/// equatable, so while an answer streams in only its last block is drawn again.
struct AnswerBlockView: View, Equatable {
    let block: AnswerBlock
    var size = Font.answerSize
    /// Off in the floating window, which never takes the keyboard.
    var isSelectable = false

    var body: some View {
        switch block.kind {
        case .paragraph:
            words
        case .bullet(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker == "\u{2022}" ? "\u{2013}" : marker)
                    .font(.system(size: size))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                words
            }
        case .note:
            NoteAside(spans: block.spans, size: size, isSelectable: isSelectable)
        case .code:
            CodeBlock(code: block.text, isSelectable: isSelectable)
        }
    }

    private var words: some View {
        Text(styled)
            .font(.system(size: size))
            .foregroundStyle(Theme.text)
            .lineSpacing(size * 0.3)
            .selectable(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The spans as one text. Code is a little smaller than the words around it, since a
    /// fixed width runs wide.
    private var styled: AttributedString {
        var text = AttributedString()
        for span in block.spans {
            var run = AttributedString(span.text)
            switch span.style {
            case .plain:
                break
            case .bold:
                run.face = .system(size: size, weight: .semibold)
            case .note:
                run.face = .system(size: size - 3)
                run.foregroundColor = Theme.secondaryText
            case .code:
                run.face = .system(size: size - 1.5, design: .monospaced)
                run.backgroundColor = Theme.selection
            }
            text += run
        }
        return text
    }
}

/// A line in [square brackets]: for the user's eyes only, so it is smaller and set beside
/// a rule, and never reads as part of what to say.
private struct NoteAside: View {
    let spans: [AnswerSpan]
    let size: CGFloat
    let isSelectable: Bool

    var body: some View {
        Text(styled)
            .font(.system(size: min(size - 2, 13.5)))
            .foregroundStyle(Theme.secondaryText)
            .lineSpacing(3)
            .selectable(isSelectable)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Theme.otherSide)
                    .frame(width: 2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Note for you, not to say: \(spans.map(\.text).joined())")
    }

    private var styled: AttributedString {
        var text = AttributedString("For you  ")
        text.face = .system(size: min(size - 2, 13.5), weight: .semibold)
        for span in spans {
            var run = AttributedString(span.text)
            if span.style == .code {
                run.face = .system(size: 12, design: .monospaced)
            }
            text += run
        }
        return text
    }
}

/// A fenced block of code in a fixed width. A line too long for the card wraps under its
/// own first character, so the indentation still reads.
struct CodeBlock: View {
    let code: String
    var isSelectable = false

    /// One character's width, for indenting a line by its leading spaces.
    private static let characterWidth: CGFloat = {
        let font = NSFont.monospacedSystemFont(ofSize: Font.codeSize, weight: .regular)
        return ("0" as NSString).size(withAttributes: [.font: font]).width
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let indent = line.prefix { $0 == " " }.count
                Text(line.isEmpty ? " " : String(line.dropFirst(indent)))
                    .selectable(isSelectable)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, CGFloat(indent) * Self.characterWidth)
            }
        }
        .font(.code)
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .field()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code: \(code)")
    }

    private var lines: [Substring] {
        code.replacing("\t", with: "    ").split(separator: "\n", omittingEmptySubsequences: false)
    }
}

extension View {
    @ViewBuilder
    fileprivate func selectable(_ isOn: Bool) -> some View {
        if isOn {
            textSelection(.enabled)
        } else {
            textSelection(.disabled)
        }
    }
}

extension AttributedString {
    /// SwiftUI's font for the whole text: `font` alone could as well be AppKit's.
    var face: Font? {
        get { self[AttributeScopes.SwiftUIAttributes.FontAttribute.self] }
        set { self[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = newValue }
    }
}
