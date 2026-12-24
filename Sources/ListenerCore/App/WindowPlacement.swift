import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Keeps a borderless window where it can be reached, which macOS does only for windows
/// with a title bar.
public enum WindowPlacement {
    /// The part along the top it is dragged by.
    static let barHeight = 40.0
    /// How much of the bar has to be on a screen to get hold of it.
    static let grip = 60.0

    /// Where the window goes: where it is while enough of its bar is on one of `screens`,
    /// otherwise just inside the one it is mostly on, or the first when it is on none.
    public static func reachable(_ window: CGRect, on screens: [CGRect]) -> CGRect {
        let bar = CGRect(
            x: window.minX, y: window.maxY - barHeight, width: window.width, height: barHeight)
        let canBeReached = screens.contains { screen in
            let shown = screen.intersection(bar)
            return shown.width >= grip && shown.height >= barHeight / 2
        }
        guard !canBeReached, let screen = screens.max(by: { area($0, window) < area($1, window) }) else {
            return window
        }
        var placed = window
        placed.origin.x = max(min(window.minX, screen.maxX - window.width), screen.minX)
        // The bar stays on when the window is taller than the screen.
        placed.origin.y = min(max(window.minY, screen.minY), screen.maxY - window.height)
        return placed
    }

    private static func area(_ screen: CGRect, _ window: CGRect) -> CGFloat {
        let shown = screen.intersection(window)
        return shown.isNull ? 0 : shown.width * shown.height
    }
}
