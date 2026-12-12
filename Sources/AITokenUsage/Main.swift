import AITokenUsageCore
import AppKit
import ServiceManagement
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
        // Before anything saves a setting: a first launch has none.
        let isFirstLaunch = Bundle.main.bundleIdentifier.map { UserDefaults.standard.persistentDomain(forName: $0)?.isEmpty ?? true } ?? false
        let model = AppModel(reader: UsageReader(context: .current(appVersion: Bundle.main.appVersion)), preferences: Preferences(isFirstLaunch: isFirstLaunch))
        let reminder = UpdateReminder(model: model)
        updateReminder = reminder
        // Outside the bundle, as under `swift run`, Sparkle has no feed and would show an error.
        let updates = SPUStandardUpdaterController(
            startingUpdater: Bundle.main.bundleIdentifier != nil, updaterDelegate: nil, userDriverDelegate: reminder)
        statusItem = StatusItemController(model: model, updates: updates)
        NSApp.mainMenu = Self.mainMenu()
        // Notification Center needs an app bundle; a bare `swift run` has none.
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        Task {
            if isFirstLaunch { await welcome() }
            model.start()
            if isFirstLaunch { statusItem?.reopen() }
        }
    }

    /// Offer notifications and the login item before the first read.
    private func welcome() async {
        let alert = NSAlert()
        alert.messageText = "AI Token Usage is in your menu bar"
        alert.informativeText =
            "It reads your limits from the AI tools on this Mac. Notifications tell you before a limit runs out, and when it resets."
        alert.addButton(withTitle: "Turn On Notifications")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Open at login"
        // The app has no Dock icon to bring the prompt back from behind another app's window.
        alert.window.level = .floating
        NSApp.activate()
        // From now on the settings are not empty, so the prompt never shows again.
        UserDefaults.standard.set(true, forKey: "welcomed")
        let wantsNotifications = alert.runModal() == .alertFirstButtonReturn
        if alert.suppressionButton?.state == .on { LoginItem.setEnabled(true) }
        if wantsNotifications { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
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

@MainActor
enum LoginItem {
    static func setEnabled(_ enabled: Bool) {
        do {
            try enabled ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        } catch {
            let alert = NSAlert()
            alert.messageText = enabled ? "Couldn’t turn on Open at Login" : "Couldn’t turn off Open at Login"
            alert.informativeText = "Check that AI Token Usage is in Applications and allowed in Login Items. macOS error \((error as NSError).code)."
            alert.addButton(withTitle: "Open Login Items")
            alert.addButton(withTitle: "Close")
            if alert.runModal() == .alertFirstButtonReturn { SMAppService.openSystemSettingsLoginItems() }
        }
    }
}
