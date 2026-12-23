import ListenerCore
import SwiftUI

/// The suggested answer: what kind and how fast it came, then the words in a large size on
/// the window itself, with notes meant only for the user and any code set apart. Long
/// answers scroll.
struct AnswerCardView: View {
    let model: CallModel
    let maxTextHeight: CGFloat

    private static let headerHeight: CGFloat = 24
    private static let spacing: CGFloat = 8
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 16
    /// Everything but the words: the header, the space under it and the padding.
    static let chromeHeight = headerHeight + spacing + topPadding + bottomPadding

    var body: some View {
        if let card = model.answer {
            VStack(alignment: .leading, spacing: Self.spacing) {
                AnswerHeader(card: card, model: model)
                    .frame(height: Self.headerHeight)
                    .padding(.horizontal, Theme.windowInset)
                AnswerContent(card: card, blocks: model.answerBlocks, maxTextHeight: textHeight)
                if let solution = model.waitingSolution {
                    WaitingSolution(solution: solution, model: model)
                        .padding(.horizontal, Theme.windowInset)
                }
            }
            .padding(.top, Self.topPadding)
            .padding(.bottom, Self.bottomPadding)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(card.tier == .recap ? "Recap so far" : "Suggested answer")
        }
    }

    /// The solution's row under a plan comes out of the room for its words.
    private var textHeight: CGFloat {
        model.waitingSolution == nil ? maxTextHeight : maxTextHeight - WaitingSolution.height - Self.spacing
    }
}

private struct AnswerHeader: View {
    let card: AnswerCard
    let model: CallModel
    @State private var copied = false

    private var kind: AnswerKind { AnswerKind(card) }

    var body: some View {
        HStack(spacing: 8) {
            Text(kind.title)
                .font(.detailStrong)
                .foregroundStyle(Theme.accentText)
                .accessibilityLabel(kind.hotkeyAction.title)
            // With the arrows showing, a narrow window has room for the time alone.
            ViewThatFits(in: .horizontal) {
                Text([detail, DisplayFormat.modelName(card.model)].compactMap { $0 }.joined(separator: " · "))
                Text(detail ?? DisplayFormat.modelName(card.model))
            }
            .font(.clock)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
            .help(card.model)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                if let position = model.answerPosition, position.count > 1 {
                    AnswerStepper(position: position, model: model)
                        .padding(.trailing, 4)
                }
                trailing
                Button(action: model.dismissAnswer) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .help(card.isActive ? "Stop and dismiss" : "Dismiss")
                .accessibilityLabel("\(card.isActive ? "Stop and dismiss" : "Dismiss") the \(kind.noun)")
            }
            // The cross itself lines up with the edge of the words.
            .padding(.trailing, -7)
        }
    }

    private var detail: String? {
        switch card.status {
        case .waiting: card.tier == .deep ? "Thinking" : "Writing"
        case .streaming, .finished: card.firstTokenMs.map { DisplayFormat.latency(milliseconds: $0) }
        case .failed: nil
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch card.status {
        case .waiting:
            EmptyView()
        case .failed:
            Button("Try again") { model.ask(kind) }
                .buttonStyle(QuietButtonStyle(small: true))
                .accessibilityLabel("Try the \(kind.noun) again")
        case .streaming, .finished:
            // Half an answer, or one that is only a note, is nothing to paste.
            Button(action: copy) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .disabled(card.status != .finished || !model.canCopyAnswer)
            .help(model.copiesCode ? "Copy the code" : "Copy the \(kind.noun), without the notes for you")
            .accessibilityLabel(copied ? "Copied" : model.copiesCode ? "Copy the code" : "Copy the \(kind.noun)")
            .task(id: copied) {
                if copied {
                    try? await Task.sleep(for: .seconds(1.6))
                    copied = false
                }
            }
        }
    }

    private func copy() {
        if model.copyAnswer() {
            copied = true
        }
    }
}

/// The solution written behind the plan: on its way, then ready to look at. Pressing it
/// puts the solution in the plan's place.
private struct WaitingSolution: View {
    let solution: AnswerCard
    let model: CallModel

    private static let buttonHeight: CGFloat = 32
    private static let topPadding: CGFloat = 6
    static let height = topPadding + buttonHeight

    var body: some View {
        Button(action: model.showWaitingSolution) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.detailStrong)
                    .foregroundStyle(isReady ? Theme.text : Theme.secondaryText)
                Spacer(minLength: 4)
                if isReady {
                    Text("Show")
                        .font(.detailStrong)
                        .foregroundStyle(Theme.accentText)
                } else if solution.isActive {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Self.buttonHeight)
        }
        .buttonStyle(RowButtonStyle(isOn: true))
        .padding(.top, Self.topPadding)
        .help("Show the solution")
        .accessibilityLabel(label)
        .accessibilityHint("Shows the solution")
    }

    private var isReady: Bool { solution.status == .finished }

    private var label: String {
        switch solution.status {
        case .waiting, .streaming: "Writing the solution"
        case .finished: "The solution is ready"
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
            Text("\(position.number) of \(position.count)")
                .font(.clock)
                .foregroundStyle(Theme.secondaryText)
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

    var body: some View {
        switch card.status {
        case .waiting:
            ShimmerBars()
                .frame(height: ShimmerView.height)
                .padding(.vertical, 6)
                .padding(.horizontal, Theme.windowInset)
                .accessibilityLabel(card.tier == .deep ? "Thinking" : "Writing the \(AnswerKind(card).noun)")
        case .streaming, .finished:
            AnswerText(blocks: blocks, maxHeight: maxTextHeight)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.detail)
                        .foregroundStyle(Theme.warning)
                        .accessibilityHidden(true)
                    Text(message)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Theme.windowInset)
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
                        Text("If you want to chip in")
                            .font(.detailStrong)
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.top, 14)
                            .accessibilityHidden(true)
                    }
                    AnswerBlockView(block: block)
                        .equatable()
                        .padding(.top, block.id == chipIn ? 5 : spacing(above: block))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.windowInset)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                height = newHeight
            }
            .thinScrollBar()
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
                // Gone before the chevron, which would otherwise sit on a word.
                LinearGradient(
                    colors: [.black, .black.opacity(moreBelow ? 0 : 1)], startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.6)
                )
                .frame(height: 44)
            }
        }
        .overlay(alignment: .bottom) {
            if moreBelow {
                Image(systemName: "chevron.compact.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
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
            return 6
        }
        return 10
    }
}
