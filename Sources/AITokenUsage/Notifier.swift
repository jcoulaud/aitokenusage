import AITokenUsageCore
import Foundation
import UserNotifications

/// Shows alerts in Notification Center.
enum Notifier {
    static func post(_ alert: UsageAlert) async -> Bool {
        await post(id: alert.id, title: alert.title, body: alert.body)
    }

    /// True when macOS showed the alert. macOS asks the person once; after
    /// that the request returns their choice at once.
    static func post(id: String, title: String, body: String) async -> Bool {
        // Notification Center needs an app bundle; a bare `swift run` has none.
        guard Bundle.main.bundleIdentifier != nil else { return false }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        return (try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))) != nil
    }
}
