import ListenerCore
import SwiftUI

/// The live transcript, newest line at the bottom. It follows the newest line until the
/// user scrolls up, then stays put and offers "Jump to latest" until they come back.
///
/// Built to stay cheap for an hour-long call: rows are lazy, equatable and keyed by
/// turn, and settled turns and live text are separate lists that read separate model
/// slices, so interim words redraw only the live rows.
struct TranscriptView: View {
    let model: CallModel
    /// Kept clear at its sides, inside the scroller.
    var inset: CGFloat = 0
    @State private var followsLatest = true
    @State private var isUserScrolling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bottom = "bottom"

    var body: some View {
        ScrollViewReader { proxy in
            rows
                .onScrollPhaseChange { _, phase in
                    isUserScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                }
                .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                    ScrollMetrics(
                        offset: geometry.contentOffset.y,
                        distanceFromBottom: geometry.contentSize.height - geometry.visibleRect.maxY
                    )
                } action: { old, new in
                    if new.distanceFromBottom <= 24 {
                        followsLatest = true
                    } else if isUserScrolling, new.offset < old.offset - 1 {
                        // Only the user scrolling up unpins. New lines, rows being measured
                        // and the answer card changing size above all move the content too,
                        // and must not stop the following.
                        followsLatest = false
                    }
                }
                // An answer above takes some of the height at once. The scroll keeps its place at
                // the bottom but not always the rows there, so it is asked for them.
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.containerSize.height
                } action: { _, _ in
                    if followsLatest {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
                .onAppear {
                    // Rows are measured as they appear, so the first offset can fall short.
                    Task {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
                .onChange(of: model.transcriptRevision) {
                    if followsLatest {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !followsLatest {
                        JumpToLatestButton {
                            followsLatest = true
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                proxy.scrollTo(Self.bottom, anchor: .bottom)
                            }
                        }
                        .padding(12)
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: followsLatest)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transcript")
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SettledRows(model: model)
                LiveRows(model: model)
                Color.clear
                    .frame(height: 12)
                    .id(Self.bottom)
            }
            .padding(.horizontal, inset)
            .thinScrollBar()
        }
        .modifier(SoftTopEdge())
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .alignment)
        // While following, growing text and a card appearing above both keep the newest
        // line in place at the bottom. After scrolling up, nothing moves.
        .defaultScrollAnchor(followsLatest ? .bottom : nil, for: .sizeChanges)
    }
}

private struct ScrollMetrics: Equatable {
    var offset: CGFloat
    var distanceFromBottom: CGFloat
}

private struct SettledRows: View {
    let model: CallModel

    var body: some View {
        ForEach(model.settledRows) { row in
            TranscriptRowView(row: row)
                .equatable()
        }
    }
}

private struct LiveRows: View {
    let model: CallModel

    var body: some View {
        ForEach(model.liveRows) { row in
            TranscriptRowView(row: row)
                .equatable()
        }
    }
}

/// One turn. The first of a run by the same speaker carries the speaker's name and when
/// they started; text still being recognised is dimmed until it settles.
private struct TranscriptRowView: View, Equatable {
    let row: TranscriptRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if row.showsSpeaker {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.speaker.spokenName)
                        .font(.detailStrong)
                        .foregroundStyle(row.speaker.tint)
                    if let start = row.start {
                        Text(DisplayFormat.clock(start))
                            .font(.clock)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(height: 16)
            }
            Text(row.text)
                .font(.prose)
                .lineSpacing(4)
                .foregroundStyle(row.isInterim ? Theme.secondaryText : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, row.showsSpeaker ? 16 : 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let speaker = row.speaker.spokenName
        return row.isInterim ? "\(speaker), still speaking: \(row.text)" : "\(speaker): \(row.text)"
    }
}

/// Floats over the transcript, so on macOS 26 it is Liquid Glass; earlier it is a
/// material capsule.
private struct JumpToLatestButton: View {
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Label("Jump to latest", systemImage: "arrow.down")
                .labelStyle(TightLabelStyle())
                .font(.detailStrong)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(FloatingCapsule())
        .help("Follow the newest line again")
    }
}

private struct FloatingCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            materialCapsule(content)
        }
    }

    private func materialCapsule(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.edge, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

/// Lines scrolling up to the answer card fade out over a few points instead of being cut
/// off under its edge and shadow. The mask is fixed to the view, not the content, so the
/// render server draws it once rather than on every scroll.
private struct SoftTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 18)
                Rectangle()
            }
        }
    }
}
