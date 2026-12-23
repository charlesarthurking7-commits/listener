import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// A window as the window server lists it.
public struct ScreenWindow: Sendable, Equatable {
    public var processID: Int32
    /// 0 for ordinary windows; menus, panels and the Dock are on others.
    public var layer: Int
    public var frame: CGRect

    public init(processID: Int32, layer: Int, frame: CGRect) {
        self.processID = processID
        self.layer = layer
        self.frame = frame
    }

    /// Anything smaller is a tooltip or a status bar, not a window being worked in.
    static let smallestSide = 100.0

    /// Which of `displays` is being worked on: the one with most of the front window of
    /// `app`, the frontmost app. `windows` are front to back. A browser can have a call
    /// filling one display and the task in a smaller window on another, so the front
    /// window counts and not the largest. Nil when the app has no window on a display.
    public static func workingDisplay(app: Int32?, windows: [ScreenWindow], displays: [CGRect]) -> Int? {
        let front = windows.first {
            $0.processID == app && $0.layer == 0
                && min($0.frame.width, $0.frame.height) >= smallestSide
        }
        guard let front else {
            return nil
        }
        let shown = displays.map { display in
            let part = display.intersection(front.frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let most = shown.max(), most > 0 else {
            return nil
        }
        return shown.firstIndex(of: most)
    }
}
