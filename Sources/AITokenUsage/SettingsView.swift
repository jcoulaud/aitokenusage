import AITokenUsageCore
import Carbon.HIToolbox
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications

/// The panes of the settings window, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case menuBar
    case tools
    case notifications
    case about

    var id: Self { self }

    var title: String { self == .menuBar ? "Menu Bar" : rawValue.capitalized }

    fileprivate var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .menuBar: "menubar.rectangle"
        case .tools: "terminal.fill"
        case .notifications: "bell.badge.fill"
        case .about: "info"
        }
    }

    fileprivate var tint: Color {
        switch self {
        case .general: .gray
        case .menuBar: .teal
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
    /// Tall enough for General and Notifications to show without scrolling.
    private static let size = CGSize(width: 680, height: 650)

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: Self.sidebarWidth)
            Divider().ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(route.pane.title)
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.leading, 20)
                    .padding(.top, 4)
                switch route.pane {
                case .general: GeneralPane(model: model)
                case .menuBar: MenuBarPane(model: model)
                case .tools: ToolsPane(model: model)
                case .notifications: NotificationsPane(preferences: model.preferences)
                case .about: AboutPane(updater: updater)
                }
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

/// Only style the outer scroll views in Settings, leaving embedded controls alone.
final class SettingsController: NSHostingController<SettingsView> {
    override func viewDidLayout() {
        super.viewDidLayout()
        installScrollbars(in: view)
    }

    private func installScrollbars(in view: NSView) {
        if let scroll = view as? NSScrollView {
            if let current = scroll.verticalScroller, !(current is SettingsScroller) {
                scroll.verticalScroller = SettingsScroller(frame: current.frame)
            }
            return
        }
        for child in view.subviews { installScrollbars(in: child) }
    }
}

/// Keep AppKit's full drag target, scrolling behavior and automatic fading.
private final class SettingsScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard !knob.isEmpty else { return }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let width: CGFloat = contrast ? 6 : 4
        let thumb = NSRect(x: knob.midX - width / 2, y: knob.minY, width: width, height: knob.height)
        NSColor.labelColor.withAlphaComponent(contrast ? 0.65 : 0.32).setFill()
        NSBezierPath(roundedRect: thumb, xRadius: width / 2, yRadius: width / 2).fill()
    }
}

/// A pane's rows, grouped. A pane hangs its `.task` and `.onReceive` on
/// the form: a section scrolled out of sight may not run them.
private struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
    }
}

private struct GeneralPane: View {
    let model: AppModel
    @State private var loginStatus = SMAppService.mainApp.status

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsForm {
            Section("Popover") {
                Picker("Reset times", selection: $preferences.resetTimes) {
                    ForEach(ResetTimes.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("One line per account, with its limits a click away", isOn: $preferences.compactPopover)
                Toggle("Show when a limit runs out at this pace", isOn: $preferences.showsPaceNotes)
                Toggle("Show when a used-up limit comes back", isOn: $preferences.showsUsedUpNotes)
                Toggle("Hide email addresses", isOn: $preferences.hidesEmails)
            }
            Section {
                LabeledContent("Shortcut to open") { ShortcutRecorder(model: model) }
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
        }
        // The person comes back from System Settings after approving the login item.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    /// On while the login item is on or waits for approval; only a click
    /// registers or removes it.
    private var opensAtLogin: Binding<Bool> {
        Binding {
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { opens in
            LoginItem.setEnabled(opens)
            loginStatus = SMAppService.mainApp.status
        }
    }
}

private struct MenuBarPane: View {
    let model: AppModel
    private var preferences: Preferences { model.preferences }
    private static let statusPageNames = Provider.allCases.filter { $0.statusPage != nil }.map(\.displayName).formatted(.list(type: .or))

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsForm {
            Section {
                TimelineView(.periodic(from: .now, by: 30)) { tick in
                    ScrollView(.horizontal) {
                        HStack(spacing: 16) {
                            ForEach(model.menuBarDisplays(at: tick.date)) { item in
                                Image(nsImage: item.image)
                                    .foregroundStyle(model.menuBarTint(item).map { Color(nsColor: $0) } ?? .primary)
                                    .help(item.summary)
                                    .accessibilityLabel(item.summary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                }
                Picker("Layout", selection: $preferences.menuBarLayout) {
                    Text("One icon").tag(MenuBarLayout.single)
                    Text("Per tool").tag(MenuBarLayout.tool)
                    Text("Per account").tag(MenuBarLayout.account)
                }
                .pickerStyle(.segmented)
                if preferences.menuBarLayout == .single {
                    Picker("Icon", selection: $preferences.showsToolIcon) {
                        Text("Rings").tag(false)
                        Text("Tool").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Picker("Show", selection: $preferences.menuBarStyle) {
                        ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Account", selection: $preferences.pinnedAccountID) {
                        Text("The fullest").tag(String?.none)
                        ForEach(model.accounts) {
                            Text($0.nameWithTool(hidingEmail: preferences.hidesEmails)).tag(Optional($0.id))
                        }
                        if let pinned = preferences.pinnedAccountID, !model.accounts.contains(where: { $0.id == pinned }) {
                            Text("An account not read now").tag(Optional(pinned))
                        }
                    }
                } else {
                    Picker("Show", selection: $preferences.menuBarIconsOnly) {
                        Text("Icon and percent").tag(false)
                        Text("Icon only").tag(true)
                    }
                }
                Picker("Percents", selection: $preferences.percentShown) {
                    ForEach(PercentShown.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if preferences.menuBarLayout != .single {
                selection
            }
            Section("Warnings") {
                Toggle("Warning sign during a \(Self.statusPageNames) outage", isOn: $preferences.outageBadge)
                if preferences.outageBadge {
                    Toggle("Check enabled tools even without accounts", isOn: $preferences.monitorAllTools)
                }
                Toggle("Orange near a limit, red once one is used up", isOn: $preferences.tintsMenuBar)
            }
        }
    }

    private var selection: some View {
        let accounts = model.accounts.filter { !$0.gaugeWindows.isEmpty }
        let tools = Provider.allCases.filter { tool in accounts.contains { $0.provider == tool } }
        return Section {
            if accounts.isEmpty {
                Text("Accounts appear here when the app reads their limits.").foregroundStyle(.secondary)
            } else if preferences.menuBarLayout == .tool {
                ForEach(tools, id: \.self) { tool in
                    visibility(tool.displayName, id: tool, choices: tools, hidden: \.hiddenMenuTools)
                }
            } else {
                ForEach(accounts) { account in
                    visibility(
                        account.nameWithTool(hidingEmail: preferences.hidesEmails), id: account.id, choices: accounts.map(\.id), hidden: \.hiddenMenuAccounts)
                }
            }
        } header: {
            Text(preferences.menuBarLayout == .tool ? "Tools" : "Accounts")
        } footer: {
            Text(
                preferences.menuBarLayout == .tool
                    ? "Each tool shows the account closest to its limit. Command-drag icons to rearrange them."
                    : "Letters distinguish accounts for the same tool. Command-drag icons to rearrange them.")
        }
    }

    private func visibility<ID: Hashable>(_ title: String, id: ID, choices: [ID], hidden: ReferenceWritableKeyPath<Preferences, Set<ID>>) -> some View {
        let selected = Set(choices).subtracting(preferences[keyPath: hidden])
        return Toggle(
            title,
            isOn: Binding {
                !preferences[keyPath: hidden].contains(id)
            } set: { show in
                if show { preferences[keyPath: hidden].remove(id) } else { preferences[keyPath: hidden].insert(id) }
            }
        )
        .disabled(selected == [id])
    }
}

private struct ToolsPane: View {
    let model: AppModel
    /// Shown after the person picked a folder no CLI is signed in to.
    @State private var refusedFolder: String?

    var body: some View {
        SettingsForm {
            Section {
                ToolsView(model: model, tools: model.tools)
                ForEach(model.missingAddedPaths, id: \.self) { path in
                    let shortPath = model.preferences.visiblePath(
                        (path as NSString).abbreviatingWithTildeInPath,
                        fallback: "Added folder \((model.preferences.addedFolderPaths.firstIndex(of: path) ?? 0) + 1)")
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shortPath).font(.system(size: 12))
                            Text("Not read: missing, signed out, or its tool is off").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Remove \(shortPath)", systemImage: "minus.circle") { model.remove(addedPath: path) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .help("Stop reading this folder")
                    }
                }
                HStack {
                    if let refusedFolder {
                        Text("No Claude Code or Codex account is signed in to \(model.preferences.visiblePath(refusedFolder, fallback: "this folder")).")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Add Config Folder…", action: addFolder).controlSize(.small)
                        .help("Read a Claude Code or Codex folder outside your home folder, such as one CLAUDE_CONFIG_DIR or CODEX_HOME names")
                }
            }
            if !model.accounts.isEmpty {
                Section {
                    ForEach(model.originalAccounts) { account in
                        LabeledContent(account.nameWithTool(hidingEmail: model.preferences.hidesEmails)) {
                            TextField(
                                "Alias",
                                text: Binding(
                                    get: { model.preferences.aliases[account.id] ?? "" },
                                    set: { text in
                                        guard !text.contains("@") else { return }
                                        model.preferences.aliases[account.id] = text.isEmpty ? nil : String(text.prefix(32))
                                    })
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 160)
                        }
                    }
                } header: {
                    Text("Account names")
                } footer: {
                    Text(
                        "Aliases appear on this Mac, including in notifications. Use up to 32 characters without @. Clear an alias to restore the original name."
                    )
                }
            }
        }
    }

    /// Asks for a folder, hidden ones shown, as config folders usually are.
    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.prompt = "Add"
        panel.message = "Choose a Claude Code or Codex config folder."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            refusedFolder = model.add(folder: url) ? nil : (url.path as NSString).abbreviatingWithTildeInPath
        }
    }
}

/// Records the shortcut that opens the popover: the next key pressed with
/// ⌃ or ⌥, or with ⌘ and ⇧. Escape cancels.
private struct ShortcutRecorder: View {
    let model: AppModel
    @State private var monitor: Any?
    /// True after a key pressed without the modifiers a shortcut needs.
    @State private var needsModifier = false

    var body: some View {
        HStack(spacing: 6) {
            Button(model.recordsShortcut ? (needsModifier ? "Add ⌃, ⌥ or ⇧⌘" : "Type a shortcut") : model.preferences.shortcut?.title ?? "Record Shortcut") {
                if model.recordsShortcut { stop() } else { start() }
            }
            .help(model.recordsShortcut ? "Press Escape to cancel" : "Click, then press the shortcut")
            if model.preferences.shortcut != nil, !model.recordsShortcut {
                Button("Remove Shortcut", systemImage: "xmark.circle.fill") { model.preferences.shortcut = nil }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: stop)
        // Closing Settings only hides its window, so the view stays: leaving it ends the recording.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
    }

    private func start() {
        stop()
        needsModifier = false
        model.recordsShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == UInt16(kVK_Escape) {
                    stop()
                } else if let shortcut = GlobalShortcut(event) {
                    model.preferences.shortcut = shortcut
                    stop()
                } else {
                    needsModifier = true
                }
            }
            return nil
        }
    }

    private func stop() {
        // Any window losing focus calls this: only a recording has something to end.
        guard monitor != nil || model.recordsShortcut else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        model.recordsShortcut = false
    }
}

private struct NotificationsPane: View {
    @Bindable var preferences: Preferences
    /// Off in System Settings, so no alert can show.
    @State private var authorization: UNAuthorizationStatus?

    var body: some View {
        SettingsForm {
            if authorization == .notDetermined {
                Section {
                    Button("Turn On Notifications") {
                        Task {
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                            await readAuthorization()
                        }
                    }
                }
            } else if authorization == .denied {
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
                Toggle("Warn about Claude's paid extra usage", isOn: $preferences.extraUsageAlerts)
                Picker("Almost used up at", selection: $preferences.nearLimitPercent) {
                    ForEach([75, 80, 90, 95], id: \.self) { Text("\($0)% used").tag($0) }
                }
                .help("Also controls the warning color in the menu bar and popover")
                Picker("For", selection: $preferences.alertScope) {
                    ForEach(UsageAlert.Scope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!preferences.nearLimitAlerts && !preferences.resetAlerts)
            }
            Section {
                Toggle("Warn before a week or month resets mostly unused", isOn: $preferences.unusedQuotaAlerts)
                Picker("If less than", selection: $preferences.alertMaxUsedPercent) {
                    ForEach([25, 50, 75], id: \.self) { Text("\($0)% is used").tag($0) }
                }
                .disabled(!preferences.unusedQuotaAlerts)
                Toggle("Warn before a free reset expires", isOn: $preferences.freeResetAlerts)
                Picker("When", selection: $preferences.alertHoursBeforeReset) {
                    ForEach([6, 12, 24], id: \.self) { Text("\($0) hours before").tag($0) }
                }
                .disabled(!preferences.unusedQuotaAlerts && !preferences.freeResetAlerts)
            } header: {
                Text("Reminders")
            }
            Section("Pace") {
                Toggle("Warn when a week is on pace to run out a day early", isOn: $preferences.paceAlerts)
            }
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
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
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
        SettingsForm {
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
}

extension UsageAlert.Scope {
    fileprivate var title: String {
        switch self {
        case .all: "Every limit"
        case .sessions: "Sessions only"
        case .longer: "Weeks and months only"
        }
    }
}
