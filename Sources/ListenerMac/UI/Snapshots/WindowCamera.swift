import AppKit

/// Pictures of Listener's own windows at two pixels to the point, put together by the
/// window server, so glass and blurs look as they do on screen. An app may picture its
/// own windows without any permission.
@MainActor
enum WindowCamera {
    static let scale: CGFloat = 2

    /// `windows` from the front to the back, cropped to `frame`, or to the only window.
    static func picture(of windows: [NSWindow], in frame: NSRect? = nil) -> CGImage? {
        guard let createImage, let first = windows.first else {
            return nil
        }
        let ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        let list = ids.withUnsafeBufferPointer { pointer in
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: pointer.baseAddress), ids.count, nil)
        }
        let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        return createImage(flipped(frame ?? first.frame), list, options.rawValue)?.takeRetainedValue()
    }

    /// Draws a window at `scale` even when its screen is not Retina, as on the machines
    /// that build Listener.
    static func sharpen(_ window: NSWindow) {
        let selector = NSSelectorFromString("_setWindowResolution:displayIfChanged:")
        guard window.backingScaleFactor < scale, let method = class_getInstanceMethod(NSWindow.self, selector) else {
            return
        }
        typealias SetResolution = @convention(c) (NSWindow, Selector, CGFloat, ObjCBool) -> Void
        let old = window.backingScaleFactor
        unsafeBitCast(method_getImplementation(method), to: SetResolution.self)(window, selector, scale, true)
        NotificationCenter.default.post(
            name: NSWindow.didChangeBackingPropertiesNotification, object: window,
            userInfo: [NSWindow.oldScaleFactorUserInfoKey: old])
    }

    /// The window drawn by its own views, for when the window server's picture is not
    /// sharp. Glass is left out.
    static func drawing(of window: NSWindow) -> CGImage? {
        guard let view = window.contentView?.superview,
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
                pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else {
            return nil
        }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.cgImage
    }

    /// The SDK marks this function as gone in favour of ScreenCaptureKit, which needs
    /// permission even for an app's own windows. macOS still has it.
    private static let createImage: CreateImage? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(everywhere, "CGWindowListCreateImageFromArray").map { unsafeBitCast($0, to: CreateImage.self) }
    }()

    private typealias CreateImage = @convention(c) (CGRect, CFArray?, UInt32) -> Unmanaged<CGImage>?

    /// Core Graphics counts from the top of the first screen, AppKit from its bottom.
    private static func flipped(_ frame: NSRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
}
