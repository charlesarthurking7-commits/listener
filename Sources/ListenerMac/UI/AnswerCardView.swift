import ListenerCore
import SwiftUI

/// The suggested answer: tier, model and time to the first word as quiet metadata, then
/// the words in a large size, with notes meant only for the user and any code set
/// apart. Long answers scroll inside the card.
struct AnswerCardView: View {
    let model: CallModel
    let maxTextHeight: CGFloat

    private static let headerHeight: CGFloat = 24
    private static let spacing: CGFloat = 8
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 14
    /// Everything but the words: the header, the space under it and the padding.
    static let chromeHeight = headerHeight + spacing + topPadding + bottomPadding

    var body: some View {
        if let card = model.answer {
            VStack(alignment: .leading, spacing: Self.spacing) {
                AnswerHeader(card: card, model: model)
                    .frame(height: Self.headerHeight)
                AnswerContent(card: card, blocks: model.answerBlocks, maxTextHeight: maxTextHeight) {
                    model.ask(AnswerKind(card))
                }
                if let solution = model.waitingSolution {
                    WaitingSolution(solution: solution, model: model)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.top, Self.topPadding)
            .padding(.bottom, Self.bottomPadding)
            .panel(stroke: border(card), lineWidth: 1)
            .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(card.tier == .recap ? "Recap so far" : "Suggested answer")
        }
    }

    private func border(_ card: AnswerCard) -> Color {
        if case .failed = card.status {
            return Theme.danger.opacity(0.45)
        }
        return Theme.border
    }
}

private struct AnswerHeader: View {
    let card: AnswerCard
    let model: CallModel
    @State private var copied = false

    private var kind: AnswerKind { AnswerKind(card) }

    var body: some View {
        HStack(spacing: 8) {
            KindBadge(kind: kind)
            // With the arrows showing, a narrow window has room for the time alone.
            ViewThatFits(in: .horizontal) {
                meta(showsModel: true)
                meta(showsModel: detail == nil)
            }
            .font(Theme.metaFont)
            .foregroundStyle(Theme.tertiaryText)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if let position = model.answerPosition, position.count > 1 {
                AnswerStepper(position: position, model: model)
            }
            trailing
            Button(action: model.dismissAnswer) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help(card.isActive ? "Stop and dismiss" : "Dismiss")
            .accessibilityLabel("\(card.isActive ? "Stop and dismiss" : "Dismiss") the \(kind.noun)")
        }
    }

    private func meta(showsModel: Bool) -> some View {
        HStack(spacing: 6) {
            if showsModel {
                Text(DisplayFormat.modelName(card.model))
                    .help(card.model)
            }
            if let detail {
                if showsModel {
                    Text("·")
                }
                Text(detail)
                    .monospacedDigit()
            }
        }
    }

    private var detail: String? {
        switch card.status {
        case .waiting:
            card.tier == .deep ? "Thinking…" : "Writing…"
        case .streaming, .finished:
            card.firstTokenMs.map { DisplayFormat.latency(milliseconds: $0) }
        case .failed:
            nil
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch card.status {
        case .waiting:
            EmptyView()
        case .failed:
            Button {
                model.ask(kind)
            } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SoftButtonStyle(small: true))
            .accessibilityLabel("Try the \(kind.noun) again")
        case .streaming, .finished:
            if copied {
                Label("Copied", systemImage: "checkmark")
                    .labelStyle(CompactLabelStyle(spacing: 4))
                    .font(.geist(11.5, .medium))
                    .foregroundStyle(Theme.ready)
                    .padding(.trailing, 4)
                    .transition(.opacity)
                    .accessibilityLabel("Copied")
            } else {
                // Half an answer, or one that is only a note, is nothing to paste.
                Button(action: copy) {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .disabled(card.status != .finished || !model.canCopyAnswer)
                .help(model.copiesCode ? "Copy the code" : "Copy the \(kind.noun), without the notes for you")
                .accessibilityLabel(model.copiesCode ? "Copy the code" : "Copy the \(kind.noun)")
            }
        }
    }

    private func copy() {
        guard model.copyAnswer() else {
            return
        }
        withAnimation(.easeOut(duration: 0.15)) {
            copied = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeOut(duration: 0.25)) {
                copied = false
            }
        }
    }
}

/// The solution written behind the card: on its way, then ready to look at. Pressing it
/// puts the solution on the card.
private struct WaitingSolution: View {
    let solution: AnswerCard
    let model: CallModel

    var body: some View {
        Button(action: model.showWaitingSolution) {
            HStack(spacing: 7) {
                Image(systemName: AnswerKind.solution.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isReady ? Theme.accentText : Theme.tertiaryText)
                Text(label)
                    .font(.geist(12, .medium))
                    .foregroundStyle(isReady ? Theme.text : Theme.secondaryText)
                Spacer(minLength: 4)
                if isReady {
                    Text("Show")
                        .font(.geist(11.5, .medium))
                        .foregroundStyle(Theme.accentText)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                isReady ? Theme.accentTint : Theme.hover, in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 6)
        .padding(.top, 2)
        .help("Show the solution")
        .accessibilityLabel(label)
        .accessibilityHint("Shows the solution")
    }

    private var isReady: Bool { solution.status == .finished }

    private var label: String {
        switch solution.status {
        case .waiting, .streaming: "Writing the solution…"
        case .finished: "Solution ready"
        case .failed: "The solution failed"
        }
    }
}

/// Steps through the call's answers: a new answer takes the card's place, and the one
/// before it is a press away.
private struct AnswerStepper: View {
    let position: AnswerPosition
    let model: CallModel

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", .previousAnswer, back: true)
                .disabled(!position.hasEarlier)
            Text("\(position.number)/\(position.count)")
                .font(Theme.metaFont)
                .monospacedDigit()
                .foregroundStyle(Theme.tertiaryText)
                .accessibilityLabel("Answer \(position.number) of \(position.count)")
            arrow("chevron.right", .nextAnswer, back: false)
                .disabled(!position.hasLater)
        }
    }

    private func arrow(_ symbol: String, _ action: HotkeyAction, back: Bool) -> some View {
        let hotkey = model.activeHotkeys[action]?.displayString
        return Button {
            model.stepAnswer(back: back)
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(IconButtonStyle(size: 22))
        .help(hotkey.map { "\(action.title): \($0)" } ?? action.title)
        .accessibilityLabel(action.title)
    }
}

private struct AnswerContent: View {
    let card: AnswerCard
    let blocks: [AnswerBlock]
    let maxTextHeight: CGFloat
    let retry: @MainActor () -> Void

    var body: some View {
        switch card.status {
        case .waiting:
            ShimmerBars()
                .frame(height: ShimmerView.height)
                .padding(.top, 6)
                .padding(.trailing, 8)
                .padding(.bottom, 4)
                .accessibilityLabel(card.tier == .deep ? "Thinking" : "Writing the \(AnswerKind(card).noun)")
        case .streaming, .finished:
            AnswerText(blocks: blocks, maxHeight: maxTextHeight)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.danger)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.geist(13))
                        .foregroundStyle(Theme.proseText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.trailing, 8)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("The answer failed: \(message)")
                if !blocks.isEmpty {
                    AnswerText(blocks: blocks, maxHeight: maxTextHeight)
                }
            }
        }
    }
}

/// Sized to the words up to `maxHeight`, then scrolls, with the last line fading out
/// and a chevron while there is more below. Each block is its own equatable view and
/// blocks only ever append, so a new word redraws the last block alone.
private struct AnswerText: View {
    let blocks: [AnswerBlock]
    let maxHeight: CGFloat
    @State private var height: CGFloat = 0
    @State private var moreBelow = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let chipIn = chipInBlock
                ForEach(blocks) { block in
                    if block.id == chipIn {
                        SectionLabel("If you want to chip in")
                            .padding(.top, 12)
                            .padding(.bottom, 2)
                            .accessibilityHidden(true)
                    }
                    AnswerBlockView(block: block, spacingAbove: block.id == chipIn ? 4 : spacing(above: block))
                        .equatable()
                }
            }
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                height = newHeight
            }
        }
        .frame(height: min(max(height, 24), maxHeight))
        .scrollIndicators(height > maxHeight ? .visible : .never)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 4
        } action: { _, more in
            moreBelow = more
        }
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(
                    colors: [.black, .black.opacity(moreBelow ? 0 : 1)], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 28)
            }
        }
        .overlay(alignment: .bottom) {
            if moreBelow {
                Image(systemName: "chevron.compact.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 10)
                    .background(Theme.surface, in: Capsule())
                    .allowsHitTesting(false)
                    .accessibilityLabel("More below")
            }
        }
    }

    /// When nothing was asked, the prompt has the answer open with a note saying so; any
    /// words after it are optional, and labelled so they don't read as a cue to speak.
    private var chipInBlock: Int? {
        guard let first = blocks.first, case .note = first.kind, first.text.hasPrefix("Nothing asked of you") else {
            return nil
        }
        return blocks.dropFirst().first { block in
            if case .note = block.kind {
                return false
            }
            return true
        }?.id
    }

    private func spacing(above block: AnswerBlock) -> CGFloat {
        guard block.id > 0, block.id <= blocks.count else {
            return 0
        }
        if case .bullet = block.kind, case .bullet = blocks[block.id - 1].kind {
            return 4
        }
        return 8
    }
}

private struct AnswerBlockView: View, Equatable {
    let block: AnswerBlock
    let spacingAbove: CGFloat

    var body: some View {
        content
            .padding(.top, spacingAbove)
    }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .paragraph:
            words
        case .bullet(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(Theme.answerFont)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(minWidth: 12)
                    .accessibilityHidden(true)
                words
            }
        case .note:
            NoteAside(spans: block.spans)
        case .code:
            CodeBlock(code: block.text)
        }
    }

    private var words: some View {
        Text(Self.styled(block.spans, codeSize: Theme.answerSize - 2))
            .font(Theme.answerFont)
            .foregroundStyle(Theme.text)
            .tracking(-0.15)
            .lineSpacing(Theme.answerLineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The spans as one text. Code keeps its own font, a little smaller than the words
    /// around it since a fixed width runs wide.
    static func styled(_ spans: [AnswerSpan], codeSize: CGFloat) -> AttributedString {
        var text = AttributedString()
        for span in spans {
            var run = AttributedString(span.text)
            switch span.style {
            case .plain:
                break
            case .bold:
                run[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = .geist(Theme.answerSize, .semibold)
            case .note:
                run[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = .geist(15)
                run[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Theme.amber
            case .code:
                run[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = .geistMono(codeSize)
                run[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = Theme.selection
            }
            text += run
        }
        return text
    }
}

/// A line in [square brackets]: for the user's eyes only, so it reads as an aside and
/// never as part of what to say.
private struct NoteAside: View {
    let spans: [AnswerSpan]

    private var text: String { spans.map(\.text).joined() }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SectionLabel("For you", tint: Theme.amber)
            Text(styled)
                .font(.geist(13))
                .lineSpacing(2.5)
                .foregroundStyle(Theme.proseText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .panel(Theme.noteFill, radius: 8, stroke: Theme.noteBorder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Note for you, not to say: \(text)")
    }

    /// The note's own words keep the note's look; only the code it quotes is restyled.
    private var styled: AttributedString {
        var text = AttributedString()
        for span in spans {
            var run = AttributedString(span.text)
            if span.style == .code {
                run[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = .geistMono(12)
            }
            text += run
        }
        return text
    }
}
