import AITokenUsageCore
import AppKit
import Sparkle
import SwiftUI

/// The menu bar item, its popover, its menu, and the settings window.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let updates: SPUStandardUpdaterController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    /// The popover's color behind its whole frame, so the arrow matches the panel.
    private let backdrop = NSBox()
    private let menu = NSMenu()
    private var settingsWindow: NSWindow?
    private let settingsRoute = SettingsRoute()
    private let popoverScreen = PopoverScreen()
    /// The display the popover opened on.
    private var popoverDisplay: NSNumber?
    /// Draws the item again when a limit resets or a countdown moves, even if no refresh follows.
    private var resetRedraw: Task<Void, Never>?
    /// What the item shows now, so a change elsewhere in the model draws nothing.
    private var drawn: Drawn?

    private struct Drawn: Equatable {
        let lines: [String]
        let rings: [Double]
        let hasOutage: Bool
        let needsAttention: Bool
        let tint: NSColor?
        let summary: String
    }
    private lazy var hotKey = HotKey { [weak self] in self?.togglePopover(activating: true) }

    init(model: AppModel, updates: SPUStandardUpdaterController) {
        self.model = model
        self.updates = updates
        super.init()
        let content = NSHostingController(
            rootView: PopoverView(
                model: model, screen: popoverScreen, openSettings: { [weak self] in self?.showSettings() }, showUpdate: { [weak self] in self?.showUpdate() }))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.behavior = .transient
        backdrop.boxType = .custom
        backdrop.borderWidth = 0
        backdrop.fillColor = NSColor(Theme.background)
        backdrop.autoresizingMask = [.width, .height]

        menu.delegate = self
        let refreshItem = NSMenuItem(title: "Refresh", action: #selector(refresh), keyEquivalent: "r")
        refreshItem.target = self
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        // Sparkle's controller turns the item off while a check runs.
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates), keyEquivalent: "")
        updatesItem.target = updates
        menu.items = [
            refreshItem, settingsItem, updatesItem, .separator(),
            NSMenuItem(title: "Quit AI Token Usage", action: #selector(NSApplication.terminate), keyEquivalent: "q"),
        ]

        // The person may drag the item out of the menu bar; opening the app again brings it back.
        statusItem.behavior = .removalAllowed
        statusItem.autosaveName = "AITokenUsage"
        // The autosaved state would keep a removed item hidden after a relaunch.
        statusItem.isVisible = true
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleClick)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        render()
        followShortcut()
        NotificationCenter.default.addObserver(self, selector: #selector(itemMoved), name: NSWindow.didMoveNotification, object: nil)
    }

    /// A menu bar manager such as Ice or Bartender can hide the item while the
    /// popover is open. The popover would then stay on screen without its item,
    /// and no click would close it, so it closes with the item. A manager
    /// pushes the item sideways off the screen; only the horizontal position
    /// counts, as a menu bar that hides itself moves the item up.
    @objc private func itemMoved(_ notification: Notification) {
        guard popover.isShown, let window = statusItem.button?.window, notification.object as? NSWindow === window,
            let screen = NSScreen.screens.first(where: { $0.displayNumber == popoverDisplay })?.frame
        else { return }
        if !(screen.minX...screen.maxX).contains(window.frame.midX) { popover.performClose(nil) }
    }

    /// Registers the global shortcut, and again whenever the person changes it.
    private func followShortcut() {
        withObservationTracking {
            // While Settings records a new shortcut, pressing the old one must not open the popover.
            let shortcut = model.recordsShortcut ? nil : model.preferences.shortcut
            model.unavailableShortcut = hotKey.register(shortcut) ? nil : shortcut
        } onChange: { [weak self] in
            Task { @MainActor in self?.followShortcut() }
        }
    }

    /// Draws the item, and again whenever what it shows changes.
    private func render() {
        withObservationTracking(draw) { [weak self] in
            Task { @MainActor in self?.render() }
        }
    }

    private func draw() {
        guard let button = statusItem.button else { return }
        let now = Date.now
        let gauges = model.accounts.gauges(at: now, pinned: model.preferences.pinnedAccountID)
        let shown = gauges.prefix(model.preferences.menuBarStyle.shownLimits)
        let percentShown = model.preferences.percentShown
        // What the tooltip tells, also with the icon alone.
        let told = shown.isEmpty ? Array(gauges.prefix(1)) : Array(shown)
        // Among every account, so one keeps its tag whichever two show.
        let tags = shown.count > 1 ? Dictionary(zip(model.accounts.map(\.id), model.accounts.tags)) { first, _ in first } : [:]
        let rings = gauges.first?.account.rings(at: now, shown: percentShown) ?? (0, 0)
        let uncertain = Set(
            told.compactMap { gauge in
                gauge.account.freshnessNote(at: now, stale: model.stale[gauge.account.id] != nil) == nil ? nil : gauge.account.id
            })
        let state = Drawn(
            // Two bare percents do not tell their accounts apart, so each gets its account's tag.
            lines: shown.map { gauge in
                (tags[gauge.account.id].map { "\($0) " } ?? "") + (uncertain.contains(gauge.account.id) ? "≈" : "")
                    + gauge.menuBarText(at: now, shown: percentShown)
            },
            rings: [rings.0, rings.1], hasOutage: model.visibleOutages.contains { $0.severity != .unknown },
            needsAttention: !uncertain.isEmpty || !model.toolsNeedingAttention.isEmpty || model.availableUpdate != nil,
            tint: tint(of: told), summary: summary(of: told, at: now, percentShown: percentShown))
        if state != drawn {
            drawn = state
            button.image = MenuBarIcon.image(lines: state.lines, rings: rings, hasOutage: state.hasOutage, needsAttention: state.needsAttention)
            button.contentTintColor = state.tint
            button.toolTip = state.summary.isEmpty ? "AI Token Usage" : state.summary
            button.setAccessibilityLabel(state.summary.isEmpty ? "AI Token Usage" : "AI Token Usage. \(state.summary)")
        }
        resetRedraw?.cancel()
        resetRedraw = nil
        // A countdown to a used-up limit's reset moves every minute.
        let countdown = !uncertain.isEmpty || told.contains { $0.backAt(now) != nil } ? now.addingTimeInterval(30) : nil
        guard let next = [model.accounts.nextReset(after: now), countdown].compactMap(\.self).min() else { return }
        resetRedraw = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled else { return }
            self?.draw()
        }
    }

    /// Red once a limit `gauges` show is used up, orange near one, when the person wants the color.
    private func tint(of gauges: [AccountGauge]) -> NSColor? {
        guard model.preferences.tintsMenuBar, let fullest = gauges.map(\.percent).max() else { return nil }
        if fullest >= 100 { return .systemRed }
        return fullest >= Double(model.preferences.nearLimitPercent) ? .systemOrange : nil
    }

    /// The tooltip: each account of `gauges`, the outages, and the tools that need a step.
    private func summary(of gauges: [AccountGauge], at now: Date, percentShown: PercentShown) -> String {
        let limits = gauges.map { gauge in
            let name = gauge.account.nameWithTool(hidingEmail: model.preferences.hidesEmails)
            let note = gauge.account.freshnessNote(at: now, stale: model.stale[gauge.account.id] != nil).map { ". \($0)" } ?? ""
            let limit = "\(name), \(gauge.window.phrase)"
            if let back = gauge.backAt(now) { return "\(limit) used up, back in \(TimeText.countdown(back, now: now))\(note)" }
            return "\(limit) \(percentShown.text(gauge.percent)) \(percentShown.rawValue)\(note)"
        }
        let outages = model.visibleOutages.map { "\($0.provider.displayName): \($0.summary)" }
        let attention = model.toolsNeedingAttention.map(\.provider.displayName)
        let step = attention.isEmpty ? nil : "\(attention.formatted(.list(type: .and))) \(attention.count == 1 ? "needs" : "need") a step in Settings"
        let update = model.availableUpdate.map { "Version \($0) is available" }
        return (limits + outages + [step, update].compactMap(\.self)).joined(separator: ". ")
    }

    /// A left click opens the popover; a right click or Control-click, the menu.
    @objc private func handleClick() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        } else {
            togglePopover(activating: false)
        }
    }

    /// The menu is taken off again once it closes, so the next left click opens the popover.
    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    /// Opening the app again while it runs shows the item and its popover.
    func reopen() {
        statusItem.isVisible = true
        if !popover.isShown { togglePopover(activating: true) }
    }

    /// `activating` brings the app forward first, as a shortcut pressed in
    /// another app needs for the popover to take keys.
    private func togglePopover(activating: Bool) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        if activating { NSApp.activate() }
        if let height = button.window?.screen?.visibleFrame.height { popoverScreen.height = height }
        popoverDisplay = button.window?.screen?.displayNumber
        model.refreshIfOld()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let window = popover.contentViewController?.view.window
        if let frame = window?.contentView?.superview, backdrop.superview !== frame {
            backdrop.frame = frame.bounds
            frame.addSubview(backdrop, positioned: .below, relativeTo: nil)
        }
        window?.makeKey()
    }

    /// Brings Sparkle's window for the update a scheduled check found to the front.
    func showUpdate() {
        popover.performClose(nil)
        NSApp.activate()
        updates.checkForUpdates(nil)
    }

    @objc private func refresh() { model.refreshNow() }

    @objc private func openSettings() { showSettings() }

    /// Opens the settings, on the Tools pane when a tool needs a step.
    private func showSettings() {
        popover.performClose(nil)
        if !model.toolsNeedingAttention.isEmpty { settingsRoute.pane = .tools }
        let window =
            settingsWindow
            ?? {
                let window = NSWindow(
                    contentViewController: NSHostingController(rootView: SettingsView(model: model, updater: updates.updater, route: settingsRoute)))
                window.title = "AI Token Usage Settings"
                // The sidebar runs to the top, and the pane shows its own title.
                window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.isReleasedWhenClosed = false
                window.center()
                settingsWindow = window
                return window
            }()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

extension NSScreen {
    /// The display's id, which stays the same when its resolution changes.
    fileprivate var displayNumber: NSNumber? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }
}
