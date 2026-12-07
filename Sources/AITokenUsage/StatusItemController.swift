import AITokenUsageCore
import AppKit
import SwiftUI

/// The menu bar item, its popover, its menu, and the settings window.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let menu = NSMenu()
    private var settingsWindow: NSWindow?
    private let settingsRoute = SettingsRoute()
    private lazy var hotKey = HotKey { [weak self] in self?.togglePopover(activating: true) }

    init(model: AppModel) {
        self.model = model
        super.init()
        let content = NSHostingController(rootView: PopoverView(model: model) { [weak self] in self?.showSettings() })
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.behavior = .transient

        menu.delegate = self
        menu.items = [
            NSMenuItem(title: "Refresh", action: #selector(refresh), keyEquivalent: "r"),
            NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","),
            .separator(),
            NSMenuItem(title: "Quit AI Token Usage", action: #selector(NSApplication.terminate), keyEquivalent: "q"),
        ]
        menu.items.dropLast().forEach { $0.target = self }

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
    }

    /// Registers the global shortcut, and again whenever the person changes it.
    private func followShortcut() {
        withObservationTracking {
            hotKey.register(model.preferences.shortcut)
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
        let gauges = model.menuBarGauges
        let shown = gauges.prefix(model.preferences.menuBarStyle.shownLimits)
        let outages = model.visibleOutages
        let attention = model.toolsNeedingAttention.map(\.provider.displayName)
        let showsRemaining = model.preferences.showsRemaining
        // What the percents show: used, or left with "Left" in the settings.
        let shownPercent = { (gauge: AccountGauge) in Int((showsRemaining ? 100 - gauge.percent : gauge.percent).rounded()) }
        button.image = MenuBarIcon.image(
            parts: shown.map { (provider: $0.account.provider, text: "\(shownPercent($0))%") },
            rings: gauges.first.map { rings(of: $0.account, showsRemaining: showsRemaining) } ?? (0, 0), hasOutage: !outages.isEmpty,
            needsAttention: !attention.isEmpty)
        let fullest = gauges.first.map {
            "\($0.account.provider.displayName) \($0.window.label.lowercased()), \(shownPercent($0)) percent \(showsRemaining ? "left" : "used")"
        }
        let outage = outages.map { "\($0.provider.displayName): \($0.summary)" }
        let step = attention.isEmpty ? nil : "\(attention.formatted(.list(type: .and))) \(attention.count == 1 ? "needs" : "need") a step in Settings"
        let summary = ([fullest] + outage + [step]).compactMap(\.self).joined(separator: ". ")
        button.toolTip = summary.isEmpty ? "AI Token Usage" : summary
        button.setAccessibilityLabel(summary.isEmpty ? "AI Token Usage" : "AI Token Usage. \(summary)")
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
        model.refreshIfOld()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// The account's fullest session limit and fullest longer limit, used or
    /// left as the percents show.
    private func rings(of account: AccountUsage, showsRemaining: Bool) -> MenuBarIcon.Rings {
        let fullest = { (isSession: Bool) in
            let used = account.windows.filter { ($0.kind == .session) == isSession }.map { $0.percent(at: .now) }.max() ?? 0
            return (showsRemaining ? 100 - used : used) / 100
        }
        return (outer: fullest(false), inner: fullest(true))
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
                let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, route: settingsRoute)))
                window.title = "AI Token Usage Settings"
                // The sidebar runs to the top, and the pane shows its own title.
                window.styleMask = [.titled, .closable, .fullSizeContentView]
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

/// The menu bar image: each shown account's one-color provider mark and
/// percent, or a ring at the fullest account's fraction when no percent shows, a
/// warning sign before them during an outage, and a dot on the first mark
/// when a tool needs a step. It is a template image, so the
/// menu bar colors it for any wallpaper, appearance and selection.
@MainActor
enum MenuBarIcon {
    private static let markSize: CGFloat = 16
    private static let gap: CGFloat = 8
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    private static let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
    private static let warning = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))

    /// `rings` fill the icon-only glyph, from 0 to 1: the outer ring for the
    /// week or month, the inner one for the session, as in the app icon.
    static func image(parts: [(provider: Provider, text: String)], rings: Rings, hasOutage: Bool, needsAttention: Bool) -> NSImage {
        let widths = parts.map { markSize + 3 + ceil(($0.text as NSString).size(withAttributes: attributes).width) }
        let lead = hasOutage ? (warning?.size.width ?? 0) + 4 : 0
        let width = lead + (parts.isEmpty ? markSize : widths.reduce(0, +) + gap * CGFloat(parts.count - 1))
        let height: CGFloat = 18

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            if hasOutage, let warning {
                warning.draw(in: NSRect(origin: NSPoint(x: 0, y: (height - warning.size.height) / 2), size: warning.size))
            }
            let markY = (height - markSize) / 2
            if parts.isEmpty {
                drawRings(rings, in: CGRect(x: lead, y: markY, width: markSize, height: markSize), context: context)
            }
            var x = lead
            for (part, partWidth) in zip(parts, widths) {
                context.saveGState()
                context.translateBy(x: x, y: markY)
                mark(part.provider, context: context)
                context.restoreGState()
                // `draw(at:)` places the bottom of the line, below the baseline by the descender.
                // Centering the digits' cap height lines them up with the mark.
                let baseline = (height - font.capHeight) / 2
                (part.text as NSString).draw(at: NSPoint(x: x + markSize + 3, y: baseline + font.descender), withAttributes: attributes)
                x += partWidth + gap
            }
            if needsAttention {
                // On the mark's top right corner, with a gap cut around it so it reads in one color.
                let center = CGPoint(x: lead + markSize - 2, y: markY + markSize - 2)
                context.setBlendMode(.clear)
                context.fillEllipse(in: CGRect(origin: center, size: .zero).insetBy(dx: -4.25, dy: -4.25))
                context.setBlendMode(.normal)
                context.setFillColor(NSColor.black.cgColor)
                context.fillEllipse(in: CGRect(origin: center, size: .zero).insetBy(dx: -2.75, dy: -2.75))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// One-color marks in a 16pt square, as Accordic draws them.
    private static func mark(_ provider: Provider, context: CGContext) {
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineCap(.round)
        switch provider {
        case .claude:
            // A burst of rays.
            let center = CGPoint(x: markSize / 2, y: markSize / 2)
            context.setLineWidth(1.9)
            for ray in 0..<10 {
                let angle = CGFloat(ray) * .pi / 5 + .pi / 2
                context.move(to: CGPoint(x: center.x + 2 * cos(angle), y: center.y + 2 * sin(angle)))
                context.addLine(to: CGPoint(x: center.x + 7 * cos(angle), y: center.y + 7 * sin(angle)))
            }
        case .codex:
            // A prompt, ">_", in a rounded square.
            context.setLineWidth(1.6)
            context.setLineJoin(.round)
            let square = CGRect(x: 0, y: 0, width: markSize, height: markSize).insetBy(dx: 1, dy: 1.5)
            context.addPath(CGPath(roundedRect: square, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
            context.move(to: CGPoint(x: 4.5, y: 10.5))
            context.addLine(to: CGPoint(x: 7, y: 8))
            context.addLine(to: CGPoint(x: 4.5, y: 5.5))
            context.move(to: CGPoint(x: 8.5, y: 5.5))
            context.addLine(to: CGPoint(x: 11.5, y: 5.5))
        case .grok:
            // A ring crossed by a slash.
            context.setLineWidth(1.7)
            context.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 11, height: 11))
            context.move(to: CGPoint(x: 1.5, y: 1.5))
            context.addLine(to: CGPoint(x: 14.5, y: 14.5))
        case .antigravity:
            // An arch rising off the ground.
            context.setLineWidth(1.9)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: 2.5, y: 2.5))
            context.addCurve(to: CGPoint(x: 13.5, y: 2.5), control1: CGPoint(x: 4, y: 17), control2: CGPoint(x: 12, y: 17))
        }
        context.strokePath()
    }

    /// The provider's one-color mark alone, for a provider without a logo.
    static func markImage(_ provider: Provider) -> NSImage {
        let image = NSImage(size: NSSize(width: markSize, height: markSize), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            mark(provider, context: context)
            return true
        }
        image.isTemplate = true
        return image
    }

    typealias Rings = (outer: Double, inner: Double)

    /// The app icon's two nested rings, each filled clockwise from the top
    /// over a faint track.
    private static func drawRings(_ rings: Rings, in rect: CGRect, context: CGContext) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        context.setLineWidth(2)
        context.setLineCap(.round)
        for (radius, fraction) in [(6.5, rings.outer), (3, rings.inner)] {
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.3).cgColor)
            context.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            context.strokePath()
            let filled = CGFloat(min(max(fraction, 0), 1))
            guard filled > 0 else { continue }
            context.setStrokeColor(NSColor.black.cgColor)
            context.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * filled, clockwise: true)
            context.strokePath()
        }
    }
}
