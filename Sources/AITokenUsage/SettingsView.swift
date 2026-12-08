import AITokenUsageCore
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications

/// The panes of the settings window, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case tools
    case notifications
    case about

    var id: Self { self }

    var title: String { rawValue.capitalized }

    fileprivate var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .tools: "terminal.fill"
        case .notifications: "bell.badge.fill"
        case .about: "info"
        }
    }

    fileprivate var tint: Color {
        switch self {
        case .general: .gray
        case .tools: .indigo
        case .notifications: .red
        case .about: .blue
        }
    }
}

/// The pane the settings window shows, set from outside to open on one.
@MainActor
@Observable
final class SettingsRoute {
    var pane = SettingsPane.general
}

/// The settings window: a sidebar of panes, and the chosen pane beside it.
struct SettingsView: View {
    let model: AppModel
    let updater: SPUUpdater
    let route: SettingsRoute

    private static let sidebarWidth: CGFloat = 190
    private static let size = CGSize(width: 680, height: 432)

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: Self.sidebarWidth)
            Divider().ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(route.pane.title)
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.leading, 20)
                    .padding(.top, 4)
                Form {
                    switch route.pane {
                    case .general: GeneralPane(model: model)
                    case .tools: ToolsPane(model: model)
                    case .notifications: NotificationsPane(preferences: model.preferences)
                    case .about: AboutPane(updater: updater)
                    }
                }
                .formStyle(.grouped)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        // Taller for many tools and folders; the width fits every pane.
        .frame(width: Self.size.width)
        .frame(minHeight: Self.size.height, idealHeight: Self.size.height, maxHeight: .infinity)
    }

    private var sidebar: some View {
        // Clicking the empty space below the rows keeps the pane.
        List(
            selection: Binding {
                route.pane
            } set: {
                route.pane = $0 ?? route.pane
            }
        ) {
            ForEach(SettingsPane.allCases) { pane in
                HStack(spacing: 8) {
                    Image(systemName: pane.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(pane.tint.gradient, in: .rect(cornerRadius: 5))
                    Text(pane.title)
                    Spacer()
                    if pane == .tools, !model.toolsNeedingAttention.isEmpty {
                        Text("\(model.toolsNeedingAttention.count)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(.red, in: .capsule)
                            .accessibilityLabel("\(model.toolsNeedingAttention.count) need a step")
                    }
                }
                .padding(.vertical, 2)
                .tag(pane)
            }
        }
        .listStyle(.sidebar)
        .safeAreaPadding(.top, 8)
    }
}

private struct GeneralPane: View {
    let model: AppModel
    @State private var loginStatus = SMAppService.mainApp.status

    var body: some View {
        @Bindable var preferences = model.preferences
        Section("Menu bar") {
            Picker("Show", selection: $preferences.menuBarStyle) {
                ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
            }
            Picker("Account", selection: $preferences.pinnedAccountID) {
                Text("The fullest").tag(String?.none)
                ForEach(model.accounts) {
                    Text("\($0.shownName(hidingEmail: preferences.hidesEmails)) · \($0.provider.displayName)").tag(Optional($0.id))
                }
                if let pinned = preferences.pinnedAccountID, !model.accounts.contains(where: { $0.id == pinned }) {
                    Text("An account not read now").tag(Optional(pinned))
                }
            }
            Picker("Percents", selection: $preferences.percentShown) {
                ForEach(PercentShown.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Warning sign during a \(Self.statusPageNames) outage", isOn: $preferences.outageBadge)
        }
        Section("Popover") {
            Picker("Reset times", selection: $preferences.resetTimes) {
                ForEach(ResetTimes.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Hide email addresses", isOn: $preferences.hidesEmails)
        }
        Section {
            Picker("Shortcut to open", selection: $preferences.shortcut) {
                ForEach(GlobalShortcut.allCases) { Text($0.title).tag($0) }
            }
            if let taken = model.unavailableShortcut {
                Text("\(taken.title) is not available.").font(.footnote).foregroundStyle(.red)
            }
            Toggle("Open at login", isOn: opensAtLogin)
            if loginStatus == .requiresApproval {
                HStack {
                    Text("Allow AI Token Usage in Login Items to finish.").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
                }
            }
        }
        // The person comes back from System Settings after approving the login item.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private static let statusPageNames = Provider.allCases.filter { $0.statusPage != nil }.map(\.displayName).formatted(.list(type: .or))

    /// On while the login item is on or waits for approval; only a click
    /// registers or removes it.
    private var opensAtLogin: Binding<Bool> {
        Binding {
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { opens in
            try? opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            loginStatus = SMAppService.mainApp.status
        }
    }
}

private struct ToolsPane: View {
    let model: AppModel

    var body: some View {
        Section {
            ToolsView(model: model, tools: model.tools)
        } footer: {
            if !model.otherTools.isEmpty {
                Text(
                    "Also on this Mac: \(model.otherTools.map(\.displayName).formatted(.list(type: .and))). "
                        + "The app can't show their limits without reading your login, which it never does."
                )
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct NotificationsPane: View {
    @Bindable var preferences: Preferences
    /// Off in System Settings, so no alert can show.
    @State private var isDenied = false

    var body: some View {
        if isDenied {
            Section {
                HStack {
                    Text("Notifications are off for AI Token Usage in System Settings.").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    if let settings = Self.notificationSettings {
                        Button("Open Notifications") { NSWorkspace.shared.open(settings) }.controlSize(.small)
                    }
                }
            }
        }
        Section("Almost used up") {
            Toggle("Warn when a limit is almost used up", isOn: $preferences.nearLimitAlerts)
            Toggle("Tell me when that limit resets", isOn: $preferences.resetAlerts)
            Picker("Almost used up at", selection: $preferences.nearLimitPercent) {
                ForEach([75, 80, 90, 95], id: \.self) { Text("\($0)% used").tag($0) }
            }
            .disabled(!preferences.nearLimitAlerts && !preferences.resetAlerts)
        }
        Section {
            Toggle("Warn before a limit resets mostly unused", isOn: $preferences.unusedQuotaAlerts)
            Group {
                Picker("When", selection: $preferences.alertHoursBeforeReset) {
                    ForEach([6, 12, 24], id: \.self) { Text("\($0) hours before the reset").tag($0) }
                }
                Picker("If less than", selection: $preferences.alertMaxUsedPercent) {
                    ForEach([25, 50, 75], id: \.self) { Text("\($0)% is used").tag($0) }
                }
            }
            .disabled(!preferences.unusedQuotaAlerts)
        } header: {
            Text("Unused limits")
        } footer: {
            Text("For weekly and monthly limits.").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("Pace") {
            Toggle("Warn when a week is on pace to run out a day early", isOn: $preferences.paceAlerts)
        }
        .task { await readAuthorization() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await readAuthorization() }
        }
    }

    private static let notificationSettings = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")

    private func readAuthorization() async {
        // Notification Center needs an app bundle; a bare `swift run` has none.
        guard Bundle.main.bundleIdentifier != nil else { return }
        isDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

private struct AboutPane: View {
    let updater: SPUUpdater
    @State private var checksAutomatically: Bool
    /// Off while a check runs, and when the updater could not start.
    @State private var canCheck: Bool

    init(updater: SPUUpdater) {
        self.updater = updater
        checksAutomatically = updater.automaticallyChecksForUpdates
        canCheck = updater.canCheckForUpdates
    }

    var body: some View {
        Section {
            LabeledContent("AI Token Usage", value: "Version \(Bundle.main.appVersion)")
            LabeledContent("Website") { Link("aitokenusage.app", destination: URL(string: "https://aitokenusage.app")!) }
            LabeledContent("What's new") { Link("Changelog", destination: URL(string: "https://aitokenusage.app/changelog")!) }
            LabeledContent("Feedback") { Link("Report an issue", destination: URL(string: "https://github.com/jcoulaud/aitokenusage/issues")!) }
        }
        Section {
            Toggle("Check for updates automatically", isOn: $checksAutomatically)
                .onChange(of: checksAutomatically) { updater.automaticallyChecksForUpdates = checksAutomatically }
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!canCheck)
                .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
        } header: {
            Text("Updates")
        } footer: {
            Text("A check reads the list of releases on GitHub and sends nothing about this Mac.")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("Privacy") {
            Text("Your limits come from the AI tools on this Mac: the app asks each one, as you would in Terminal.")
            Text("It never reads a password, a token or the Keychain, and sends no analytics.")
        }
    }
}
