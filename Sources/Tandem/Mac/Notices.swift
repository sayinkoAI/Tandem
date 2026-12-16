import Foundation
@preconcurrency import UserNotifications

/// Notifications for the owner: a wake that went through, or one that didn't.
enum Notices {
    private final class Presenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
        /// Show the banner even while Tandem's own panel is in front.
        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    }

    private static let presenter = Presenter()

    /// Notifications need an app bundle. Tests and previews run without one.
    private static var center: UNUserNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let center = UNUserNotificationCenter.current()
        center.delegate = presenter
        return center
    }

    /// Ask macOS for permission. False when the owner has said no.
    static func ask() async -> Bool {
        guard let center else { return false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Check current permission without prompting. False only when explicitly denied.
    static func isAllowed() async -> Bool {
        guard let center else { return true }
        return await center.notificationSettings().authorizationStatus != .denied
    }

    static func post(_ title: String, _ body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
