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
            throw CaptureError.noDisplay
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

    /// The display holding the frontmost app's largest window: Listener's window never
    /// takes focus, so that is the app being worked in. Otherwise the main display.
    static func workingDisplay(in content: SCShareableContent) -> SCDisplay? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let window = content.windows
            .filter { $0.owningApplication?.processID == front && $0.windowLayer == 0 && $0.isOnScreen }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let window {
            let centre = CGPoint(x: window.frame.midX, y: window.frame.midY)
            if let display = content.displays.first(where: { $0.frame.contains(centre) }) {
                return display
            }
        }
        return content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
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
