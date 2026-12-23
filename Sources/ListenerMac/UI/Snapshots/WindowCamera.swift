import AppKit

#if DEBUG
    /// Pictures of Listener's own windows, put together by the window server, so glass, blurs
    /// and scrolling content look as they do on screen: a view that draws itself into a bitmap
    /// leaves all three out. An app may picture its own windows without any permission.
    @MainActor
    enum WindowCamera {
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

        /// The screen as it is shown, where macOS lets Listener record it.
        static func pictureOfScreen(in frame: NSRect) -> CGImage? {
            guard CGPreflightScreenCaptureAccess() else {
                return nil
            }
            let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
            return createScreenImage?(
                flipped(frame), CGWindowListOption.optionOnScreenOnly.rawValue, kCGNullWindowID, options.rawValue)?
                .takeRetainedValue()
        }

        /// Whether a part of a picture, in pixels from its top left, came out with nothing on
        /// it: one flat colour, or see-through anywhere. A menu's material is not quite solid.
        static func isEmpty(_ picture: CGImage, in area: CGRect) -> Bool {
            guard let part = picture.cropping(to: area), let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else {
                return true
            }
            var pixels = [UInt32](repeating: 0, count: part.width * part.height)
            pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8,
                    bytesPerRow: part.width * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
            }
            return pixels.allSatisfy { $0 == pixels[0] } || pixels.contains { $0 >> 24 < 128 }
        }

        /// The SDK marks these functions as gone in favour of ScreenCaptureKit, which needs
        /// permission even for an app's own windows. macOS still has them.
        private static let createImage =
            dlsym(everywhere, "CGWindowListCreateImageFromArray").map { unsafeBitCast($0, to: CreateImage.self) }
        private static let createScreenImage =
            dlsym(everywhere, "CGWindowListCreateImage").map { unsafeBitCast($0, to: CreateScreenImage.self) }
        private static let everywhere = UnsafeMutableRawPointer(bitPattern: -2)

        private typealias CreateImage = @convention(c) (CGRect, CFArray?, UInt32) -> Unmanaged<CGImage>?
        private typealias CreateScreenImage =
            @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?

        /// Core Graphics counts from the top of the first screen, AppKit from its bottom.
        private static func flipped(_ frame: NSRect) -> CGRect {
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
        }
    }
#endif
