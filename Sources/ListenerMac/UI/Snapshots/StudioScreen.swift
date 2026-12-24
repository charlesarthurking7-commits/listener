import AppKit

#if DEBUG
    /// A Retina screen that exists only in memory, with room for every window at two pixels to
    /// the point. The pictures are then the same on any machine, a build server's plain screen
    /// included, and nothing shows on a real one. macOS has no public way to make one.
    @MainActor
    final class StudioScreen {
        private static let size = NSSize(width: 1600, height: 1700)

        let screen: NSScreen
        /// The screen lasts as long as this does.
        private let display: NSObject

        private init(screen: NSScreen, display: NSObject) {
            self.screen = screen
            self.display = display
        }

        /// Nil where macOS refuses to make one.
        static func make() async -> StudioScreen? {
            guard let display = makeDisplay(), let id = display.value(forKey: "displayID") as? CGDirectDisplayID else {
                return nil
            }
            // It takes a moment to join the others.
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else {
                    continue
                }
                if screen.backingScaleFactor == 2 {
                    return StudioScreen(screen: screen, display: display)
                }
                useRetinaMode(of: id)
            }
            return nil
        }

        private static func makeDisplay() -> NSObject? {
            guard let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
                let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
                let mode = makeMode()
            else {
                return nil
            }
            let descriptor = descriptorClass.init()
            descriptor.setValue("Listener snapshots", forKey: "name")
            descriptor.setValue(DispatchQueue.main, forKey: "queue")
            descriptor.setValue(Int(size.width * 2), forKey: "maxPixelsWide")
            descriptor.setValue(Int(size.height * 2), forKey: "maxPixelsHigh")
            // About 220 pixels to the inch, like a MacBook's own screen.
            let millimetres = NSSize(width: size.width * 0.23, height: size.height * 0.23)
            descriptor.setValue(NSValue(size: millimetres), forKey: "sizeInMillimeters")
            for key in ["vendorID", "productID", "serialNum"] {
                descriptor.setValue(1, forKey: key)
            }
            let settings = settingsClass.init()
            settings.setValue(1, forKey: "hiDPI")
            settings.setValue([mode], forKey: "modes")

            let blank = allocate("CGVirtualDisplay")
            let made = blank?.perform(NSSelectorFromString("initWithDescriptor:"), with: descriptor)
            let display = made?.takeRetainedValue() as? NSObject
            _ = display?.perform(NSSelectorFromString("applySettings:"), with: settings)
            return display
        }

        /// One mode, in points. Its initialiser takes numbers, which `perform` cannot pass.
        private static func makeMode() -> NSObject? {
            let selector = NSSelectorFromString("initWithWidth:height:refreshRate:")
            guard let mode = allocate("CGVirtualDisplayMode"), let method = mode.method(for: selector) else {
                return nil
            }
            typealias Initialise =
                @convention(c) (NSObject, Selector, UInt32, UInt32, Double) -> Unmanaged<NSObject>?
            let initialise = unsafeBitCast(method, to: Initialise.self)
            return initialise(mode, selector, UInt32(size.width), UInt32(size.height), 60)?.takeRetainedValue()
        }

        private static func allocate(_ name: String) -> NSObject? {
            let type = NSClassFromString(name) as? NSObject.Type
            return type?.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject
        }

        private static func useRetinaMode(of id: CGDirectDisplayID) {
            let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
            let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []
            if let retina = modes.first(where: { $0.width == Int(size.width) && $0.pixelWidth == $0.width * 2 }) {
                CGDisplaySetDisplayMode(id, retina, nil)
            }
        }
    }

    extension NSScreen {
        fileprivate var displayID: CGDirectDisplayID? {
            deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        }
    }
#endif
