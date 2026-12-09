import Sparkle
import UserNotifications

/// Sparkle's gentle reminders. The app has no Dock icon, so the window of an
/// update found by a scheduled check would open behind the other apps.
/// Instead the app posts a notification, puts a dot on the menu bar item and
/// a line in the popover, and opens the window when the person asks.
@MainActor
// Sparkle calls the delegate on the main thread.
final class UpdateReminder: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    nonisolated static let notificationID = "update"
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Sparkle still opens the window itself when it can bring it to the front, as just after launch.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        model.availableUpdate = version
        Task {
            _ = await Notifier.post(
                id: Self.notificationID, title: "AI Token Usage \(version) is available", body: "Click to see what changed and install it.")
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
    }

    /// The person installed or skipped the update, or asked to be reminded later.
    func standardUserDriverWillFinishUpdateSession() {
        model.availableUpdate = nil
    }
}
