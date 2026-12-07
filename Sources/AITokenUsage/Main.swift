import AITokenUsageCore
import AppKit
import Sparkle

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
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel(reader: UsageReader(context: .current(appVersion: Bundle.main.appVersion)), preferences: Preferences())
        // Outside the bundle, as under `swift run`, Sparkle has no feed and would show an error.
        let updates = SPUStandardUpdaterController(
            startingUpdater: Bundle.main.bundleIdentifier != nil, updaterDelegate: nil, userDriverDelegate: nil)
        statusItem = StatusItemController(model: model, updates: updates)
        model.start()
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
