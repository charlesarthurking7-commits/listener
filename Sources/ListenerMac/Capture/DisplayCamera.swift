import AppKit
import ImageIO
import ListenerCore
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One still picture of the display the user is working on, for an answer asked with
/// the screen. Nothing is captured at any other time. Listener's own windows are left
/// out, so an answer never reads the one before it.
public struct DisplayCamera: ScreenCamera {
    /// Measured on a screen of syntax-coloured code: at 0.85 the model misread the code
    /// in four answers of six, at 0.95 in none, the same as a PNG, which is far larger
    /// once a screen has photos or video on it.
    static let jpegQuality = 0.95

    public init() {}

    public func picture() async throws -> PromptImage {
        do {
            return try await capture()
        } catch let error as CaptureError {
            throw error
        } catch {
            throw CaptureError.screenPicture(ErrorText.describe(error))
        }
    }

    private func capture() async throws -> PromptImage {
        try CapturePermissions.requireScreenRecording()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = Self.workingDisplay(in: content) else {
            throw CaptureError.screenPicture("no display was found.")
        }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])

        // The display's own pixels, scaled down to the most the API reads: sent any larger,
        // the picture is scaled again on arrival and is slower to send.
        let scale = Double(filter.pointPixelScale)
        let size = PromptImage.fitted(
            width: Int(Double(display.width) * scale), height: Int(Double(display.height) * scale))
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = false

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return PromptImage(data: try Self.jpeg(image), mediaType: "image/jpeg")
    }

    /// The display with the window being worked in: Listener's window never takes focus,
    /// so that is the frontmost app's front window. Otherwise the main display.
    static func workingDisplay(in content: SCShareableContent) -> SCDisplay? {
        let working = ScreenWindow.workingDisplay(
            app: NSWorkspace.shared.frontmostApplication?.processIdentifier, windows: windowsFrontToBack(),
            displays: content.displays.map(\.frame))
        return working.map { content.displays[$0] }
            ?? content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
    }

    /// The windows on screen. ScreenCaptureKit lists them too, but does not promise an order.
    private static func windowsFrontToBack() -> [ScreenWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard let processID = window[kCGWindowOwnerPID as String] as? Int32,
                let layer = window[kCGWindowLayer as String] as? Int,
                let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else {
                return nil
            }
            return ScreenWindow(processID: processID, layer: layer, frame: frame)
        }
    }

    static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        let type = UTType.jpeg.identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else {
            throw CaptureError.screenPicture("it could not be encoded.")
        }
        let options = [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.screenPicture("it could not be encoded.")
        }
        return data as Data
    }
}
