import ListenerCore
import SwiftUI

/// The floating window is for calls; everything else is in the main window. It is one
/// pane, sized to what it shows: a bar with Start and the call type between calls, the
/// recording and the six answers during one with the answer under them, and "Call saved"
/// after. Notes go under the answer so they never move it while it is read. Only a call
/// with the transcript turned on gets a full window.
struct ListenerWindowView: View {
    let model: CallModel
    let room: PanelRoom
    let hide: @MainActor () -> Void
    /// Opens the main window, on a saved call when given its folder.
    let showMain: @MainActor (URL?) -> Void
    /// The height the compact window needs, or nil for the full window.
    let fitHeight: @MainActor (CGFloat?) -> Void

    var body: some View {
        Group {
            if model.isCompact {
                // The window's minimum size is measured at no width at all, where a
                // note's words would stack one per line into a window taller than the
                // screen. It is never narrower than this.
                CompactWindow(model: model, room: room, hide: hide, showMain: showMain)
                    .frame(minWidth: 320)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        fitHeight(height)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                VStack(spacing: 0) {
                    WindowBar(model: model, hide: hide, showMain: showMain)
                    TranscriptWindow(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .modifier(ReadingGround(isGlass: model.transparency == .glass))
                }
                .frame(minWidth: 320, minHeight: 360)
                .onAppear {
                    fitHeight(nil)
                }
            }
        }
        .foregroundStyle(Theme.text)
        .font(.row)
        .background { WindowBackground(transparency: model.transparency) }
        .onHover { model.pointerMoved(over: $0) }
    }
}

/// What the window draws behind its content: Solid's fill and Clear's tint, and the edge
/// that keeps the window apart from a page of the same colour. The glass is AppKit's.
private struct WindowBackground: View {
    let transparency: WindowTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
        shape.fill(fill)
            .overlay { shape.strokeBorder(Theme.edge, lineWidth: 1) }
    }

    private var fill: Color {
        switch transparency {
        case .solid: Theme.sheet
        case .glass: .clear
        case .clear: Theme.clearTint
        }
    }
}

/// Everything under the bar is there to be read, so on glass it has a ground of its own.
private struct ReadingGround: ViewModifier {
    let isGlass: Bool

    func body(content: Content) -> some View {
        content
            .background(isGlass ? Theme.reading : .clear)
            .overlay(alignment: .top) { Hairline() }
    }
}

/// The bar, the answer during a call, then any notes. A saved call's bar hides itself
/// once it has been left alone for a while.
private struct CompactWindow: View {
    let model: CallModel
    let room: PanelRoom
    let hide: @MainActor () -> Void
    let showMain: @MainActor (URL?) -> Void
    @State private var barHeight: CGFloat = 0
    @State private var notesHeight: CGFloat = 0

    private static let savedBarDuration: Duration = .seconds(10)

    var body: some View {
        VStack(spacing: 0) {
            WindowBar(model: model, hide: hide, showMain: showMain)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    barHeight = $0
                }
            if hasMore {
                VStack(spacing: 0) {
                    if let id = shownAnswer {
                        AnswerCardView(model: model, maxTextHeight: maxTextHeight)
                            .id(id)
                            .padding(.horizontal, Self.inset)
                    }
                    WindowNotes(model: model, place: shownAnswer == nil ? .underBar : .underAnswer)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            notesHeight = $0
                        }
                }
                .modifier(ReadingGround(isGlass: model.transparency == .glass))
            }
        }
        .task(id: hidesSoon) {
            guard hidesSoon else {
                return
            }
            try? await Task.sleep(for: Self.savedBarDuration)
            if !Task.isCancelled {
                hide()
            }
        }
    }

    private static let inset: CGFloat = 18

    private var shownAnswer: Int? { model.isInCall ? model.answerID : nil }

    private var hasMore: Bool {
        shownAnswer != nil || model.keptPages > 0 || !model.callNotices.isEmpty || !model.appNotices.items.isEmpty
    }

    /// The pointer over the bar holds it, and an error keeps it until it is read.
    private var hidesSoon: Bool {
        model.phase == .finished && model.outcome != nil && !model.isPointerOver
            && !model.callNotices.contains { $0.kind == .error }
    }

    /// A recap or a deep answer gets all the screen below the bar that its own header and
    /// the notes leave, so it is cut short only when the screen runs out.
    private var maxTextHeight: CGFloat {
        max(160, room.height - barHeight - AnswerCardView.chromeHeight - notesHeight)
    }
}

/// During a call with the transcript on: the answer above the transcript.
///
/// The answer is on top so that while it streams it grows downwards: its words never
/// move while being read, and the transcript keeps its newest line at the bottom.
private struct TranscriptWindow: View {
    let model: CallModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if let id = model.answerID {
                    AnswerCardView(model: model, maxTextHeight: max(proxy.size.height * 0.5, 140))
                        .id(id)
                        .padding(.horizontal, 18)
                        // Words must be readable from the first frame, so an answer slides
                        // in a few points but is never faded in.
                        .transition(
                            reduceMotion ? .identity : .asymmetric(insertion: .offset(y: -8), removal: .opacity))
                    Hairline()
                }
                WindowNotes(model: model, place: .overTranscript)
                conversation
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 18)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(reduceMotion ? nil : Theme.settle, value: model.answerID)
        }
    }

    @ViewBuilder private var conversation: some View {
        if model.hasTranscript {
            TranscriptView(model: model)
        } else if model.phase == .starting {
            BeforeWords(title: "Starting", detail: "Connecting to the microphone and system audio.", model: model)
        } else {
            BeforeWords(
                title: "Listening", detail: "The transcript appears here as people speak.\(callLine)", model: model)
        }
    }

    /// Which call type and background the call started with, e.g. "Work call, with 2 documents".
    private var callLine: String {
        guard let call = model.activeCall, !call.callType.isEmpty else {
            return ""
        }
        switch call.documents.count {
        case 0: return "\n\(call.callType)."
        case 1: return "\n\(call.callType), with 1 document."
        default: return "\n\(call.callType), with \(call.documents.count) documents."
        }
    }
}

/// In place of the transcript until there is one: what is happening, and the keys that
/// ask for each answer.
private struct BeforeWords: View {
    let title: String
    let detail: String
    let model: CallModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.heading)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .lineSpacing(3)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, 22)
            ForEach(AnswerKind.allCases, id: \.self) { kind in
                if let hotkey = model.activeHotkeys[kind.hotkeyAction] {
                    HStack {
                        Text(kind.title)
                            .foregroundStyle(Theme.secondaryText)
                        Spacer()
                        HotkeyKeycaps(hotkey: hotkey)
                    }
                    .frame(height: 30)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 18)
    }
}
