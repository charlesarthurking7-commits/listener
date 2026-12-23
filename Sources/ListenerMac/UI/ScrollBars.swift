import AppKit
import SwiftUI

extension View {
    /// On what a scroll view holds. Where macOS keeps scroll bars in view, as it does with a
    /// mouse, this one is thin and quiet like the rest of the window. One that shows only
    /// while scrolling stays macOS's own.
    func thinScrollBar() -> some View {
        background { ScrollBarStyler() }
    }

    /// On a scroll view in the bottom right corner of a window, whose rounding would cut
    /// the end of the scroll bar off.
    func scrollBarClearOfCorner() -> some View {
        contentMargins(.bottom, 10, for: .scrollIndicators)
    }
}

private struct ScrollBarStyler: NSViewRepresentable {
    func makeNSView(context: Context) -> StylerView {
        let view = StylerView()
        NotificationCenter.default.addObserver(
            view, selector: #selector(StylerView.style), name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil)
        return view
    }

    func updateNSView(_ nsView: StylerView, context: Context) {}

    final class StylerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            style()
        }

        @objc func style() {
            guard let scrollView = enclosingScrollView else {
                return
            }
            let staysInView = NSScroller.preferredScrollerStyle == .legacy
            if staysInView != (scrollView.verticalScroller is ThinScroller) {
                scrollView.verticalScroller = staysInView ? ThinScroller() : NSScroller()
            }
        }
    }
}

/// As easy to grab as macOS's, but drawn as a slim bar with no track.
private final class ThinScroller: NSScroller {
    private static let thickness: CGFloat = 6

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        let bar = NSRect(
            x: knob.midX - Self.thickness / 2, y: knob.minY + 2, width: Self.thickness, height: max(0, knob.height - 4))
        NSColor(Theme.scrollBar).setFill()
        NSBezierPath(roundedRect: bar, xRadius: Self.thickness / 2, yRadius: Self.thickness / 2).fill()
    }
}
