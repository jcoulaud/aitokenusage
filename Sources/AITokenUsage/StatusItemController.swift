import AITokenUsageCore
import AppKit
import Sparkle
import SwiftUI

/// The menu bar items, their shared popover and menu, and the settings window.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let updates: SPUStandardUpdaterController
    private var items: [MenuBarItem.ID: NSStatusItem] = [:]
    private var primary: NSStatusItem?
    private weak var anchor: NSStatusBarButton?
    private weak var menuOwner: NSStatusItem?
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
    private var drawn: [MenuBarItem.ID: MenuBarDisplay] = [:]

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
        guard popover.isShown, let window = anchor?.window, notification.object as? NSWindow === window,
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

    private func makeItem(_ id: MenuBarItem.ID) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        switch id {
        case .single:
            item.behavior = .removalAllowed
            item.autosaveName = "AITokenUsage"
        case .tool(let provider): item.autosaveName = "AITokenUsage.tool.\(provider.rawValue)"
        case .account(let account): item.autosaveName = "AITokenUsage.account.\(account)"
        }
        // A saved removal would otherwise hide the item on relaunch.
        item.isVisible = true
        item.button?.target = self
        item.button?.action = #selector(handleClick(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        return item
    }

    private func draw() {
        let now = Date.now
        let displays = model.menuBarDisplays(at: now)
        let active = Set(displays.map(\.id))
        for (id, item) in items where !active.contains(id) {
            if anchor === item.button { popover.performClose(nil) }
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
            drawn[id] = nil
        }
        // AppKit inserts a new item on the left of the previous one.
        for state in displays.reversed() {
            let tint = model.menuBarTint(state)
            guard drawn[state.id] != state || items[state.id]?.button?.contentTintColor != tint else { continue }
            let item = items[state.id] ?? makeItem(state.id)
            items[state.id] = item
            guard let button = item.button else { continue }
            drawn[state.id] = state
            button.image = state.image
            button.contentTintColor = tint
            button.toolTip = state.summary.isEmpty ? "AI Token Usage" : state.summary
            button.setAccessibilityLabel(state.summary.isEmpty ? "AI Token Usage" : "AI Token Usage. \(state.summary)")
        }
        primary = displays.first.flatMap { items[$0.id] }
        resetRedraw?.cancel()
        resetRedraw = nil
        // A countdown to a used-up limit's reset moves every minute.
        let countdown = displays.contains(where: \.ticks) ? now.addingTimeInterval(30) : nil
        guard let next = [model.accounts.nextReset(after: now), countdown].compactMap(\.self).min() else { return }
        resetRedraw = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled else { return }
            self?.draw()
        }
    }

    /// A left click opens the popover; a right click or Control-click, the menu.
    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let (id, item) = items.first(where: { $0.value.button === sender }) else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            menuOwner = item
            item.menu = menu
            sender.performClick(nil)
        } else {
            togglePopover(activating: false, item: item, focus: drawn[id]?.focus)
        }
    }

    // Detach the menu so the next left click opens the popover.
    func menuDidClose(_ menu: NSMenu) {
        menuOwner?.menu = nil
        menuOwner = nil
    }

    func reopen() {
        primary?.isVisible = true
        if !popover.isShown { togglePopover(activating: true) }
    }

    private func togglePopover(activating: Bool, item: NSStatusItem? = nil, focus: AccountUsage.ID? = nil) {
        guard let button = (item ?? primary)?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            if activating || anchor === button { return }
        }
        anchor = button
        popoverScreen.focus(model.accounts.first { $0.id == focus })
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
