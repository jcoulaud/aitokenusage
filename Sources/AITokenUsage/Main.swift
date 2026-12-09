import AITokenUsageCore
import AppKit
import Sparkle
import UserNotifications

@main
@MainActor
enum Main {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: StatusItemController?
    /// Sparkle keeps a weak reference to it.
    private var updateReminder: UpdateReminder?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel(reader: UsageReader(context: .current(appVersion: Bundle.main.appVersion)), preferences: Preferences())
        let reminder = UpdateReminder(model: model)
        updateReminder = reminder
        // Outside the bundle, as under `swift run`, Sparkle has no feed and would show an error.
        let updates = SPUStandardUpdaterController(
            startingUpdater: Bundle.main.bundleIdentifier != nil, updaterDelegate: nil, userDriverDelegate: reminder)
        statusItem = StatusItemController(model: model, updates: updates)
        NSApp.mainMenu = Self.mainMenu()
        // Notification Center needs an app bundle; a bare `swift run` has none.
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        model.start()
    }

    /// A click on an alert opens the popover with the limits it is about, or the update.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let isUpdate = response.notification.request.identifier == UpdateReminder.notificationID
        await MainActor.run { isUpdate ? statusItem?.showUpdate() : statusItem?.reopen() }
    }

    /// The menu bar never shows it, but its shortcuts work in the settings
    /// window: Close and Quit.
    private static func mainMenu() -> NSMenu {
        let menu = { (title: String, items: [NSMenuItem]) in
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = NSMenu(title: title)
            item.submenu?.items = items
            return item
        }
        let main = NSMenu()
        main.items = [
            menu("AI Token Usage", [NSMenuItem(title: "Quit AI Token Usage", action: #selector(NSApplication.terminate), keyEquivalent: "q")]),
            menu("File", [NSMenuItem(title: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")]),
        ]
        return main
    }

    func applicationWillTerminate(_ notification: Notification) {
        CLIProcess.stopAll()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        statusItem?.reopen()
        return false
    }
}

extension Bundle {
    /// The app's version, "dev" outside the bundle.
    var appVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
