import Foundation
import ListenerCore
import UserNotifications

/// The macOS notification that says a transcript is ready, and opens the recording
/// when clicked. Permission is asked for with the first import, never at launch.
@MainActor
final class ImportNotifier: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let directoryKey = "directory"

    /// Opens a saved recording, given its folder.
    var openRecording: ((URL) -> Void)?
    /// Nil when Listener runs as a bare binary: notifications belong to an app bundle.
    private let center: UNUserNotificationCenter?

    override init() {
        center = Bundle.main.bundleIdentifier == nil ? nil : .current()
        super.init()
        // Set at launch, so a click on a notification from before a restart still arrives.
        center?.delegate = self
    }

    /// macOS asks the user once. After that this does nothing.
    func askPermission() {
        center?.requestAuthorization(options: [.alert, .sound]) { allowed, error in
            let outcome = error.map(ErrorText.describe) ?? (allowed ? "allowed" : "not allowed")
            Log.ui.info("Notifications for finished imports: \(outcome, privacy: .public)")
        }
    }

    /// Posts "Transcript ready" for a saved recording. False when notifications are not
    /// allowed, so the caller can say it in the window instead.
    func transcriptReady(title: String, directory: URL) async -> Bool {
        guard let center else {
            return false
        }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else {
            return false
        }
        let content = UNMutableNotificationContent()
        content.title = "Transcript ready"
        content.body = title
        content.sound = .default
        content.userInfo = [Self.directoryKey: directory.path]
        do {
            try await center.add(UNNotificationRequest(identifier: directory.path, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let path = response.notification.request.content.userInfo[Self.directoryKey] as? String else {
            return
        }
        await MainActor.run {
            openRecording?(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    /// Shown even while Listener is in front: the window may be on another section.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
