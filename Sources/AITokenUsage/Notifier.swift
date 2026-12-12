import AITokenUsageCore
import Foundation
import UserNotifications

/// Only an explicit choice in Welcome or Settings can prompt for permission.
@MainActor
enum Notifier {
    static func isAuthorized() async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    static func post(id: String, title: String, body: String) async -> Bool {
        guard await isAuthorized() else { return false }
        return await submit(id: id, title: title, body: body)
    }

    /// The caller has checked authorization before selecting the alert.
    static func post(_ alert: UsageAlert) async -> Bool {
        await submit(id: alert.id, title: alert.title, body: alert.body)
    }

    private static func submit(id: String, title: String, body: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        return (try? await UNUserNotificationCenter.current().add(request)) != nil
    }
}
