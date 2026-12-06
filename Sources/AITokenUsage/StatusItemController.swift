import AITokenUsageCore
import AppKit
import SwiftUI

/// The menu bar item, its popover, and the settings window.
@MainActor
final class StatusItemController: NSObject {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
        let content = NSHostingController(rootView: PopoverView(model: model) { [weak self] in self?.showSettings() })
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.behavior = .transient
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        render()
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
        button.image = MenuBarIcon.image(lines: shown.map { "\(Int($0.percent.rounded()))%" }, outage: model.outageSeverity)
        let summary = gauges.first.map { "\($0.account.name): \($0.window.label) \(Int($0.percent.rounded()))% used" } ?? "No account"
        button.toolTip = summary
        button.setAccessibilityLabel("AI Token Usage. \(summary)")
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.refreshIfOld()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showSettings() {
        popover.performClose(nil)
        let window =
            settingsWindow
            ?? {
                let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
                window.title = "AI Token Usage Settings"
                window.styleMask = [.titled, .closable]
                window.isReleasedWhenClosed = false
                window.center()
                settingsWindow = window
                return window
            }()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

/// The menu bar image: the app icon's two nested rings, up to two percents
/// stacked beside them, and a dot during an outage. It draws in the menu
/// bar's text color, so it suits light and dark menu bars.
enum MenuBarIcon {
    static func image(lines: [String], outage: ServiceStatus.Severity?) -> NSImage {
        let symbolSize = NSSize(width: 16, height: 16)
        let font = NSFont.monospacedDigitSystemFont(ofSize: lines.count > 1 ? 9 : 13, weight: lines.count > 1 ? .semibold : .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let textWidth = lines.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        let lineHeight = font.ascender - font.descender
        let height: CGFloat = 18
        let size = NSSize(width: ceil(symbolSize.width + (lines.isEmpty ? 0 : 3 + textWidth)), height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            let symbolRect = NSRect(x: 0, y: (height - symbolSize.height) / 2, width: symbolSize.width, height: symbolSize.height)
            drawRings(in: symbolRect)
            let top = (height + lineHeight * CGFloat(lines.count)) / 2
            for (index, line) in lines.enumerated() {
                let origin = NSPoint(x: symbolSize.width + 3, y: top - lineHeight * CGFloat(index + 1) - font.descender)
                (line as NSString).draw(at: origin, withAttributes: attributes)
            }
            if let outage {
                (outage == .major ? NSColor.systemRed : NSColor.systemOrange).setFill()
                NSBezierPath(ovalIn: NSRect(x: symbolRect.maxX - 5, y: symbolRect.maxY - 5, width: 6, height: 6)).fill()
            }
            return true
        }
        return image
    }

    /// An outer ring three quarters full and an inner ring half full, each
    /// over a faint track, as in the app icon.
    private static func drawRings(in rect: NSRect) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        for (radius, fraction) in [(6.5, 0.75), (3.0, 0.5)] as [(CGFloat, CGFloat)] {
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 2
            NSColor.labelColor.withAlphaComponent(0.3).setStroke()
            track.stroke()

            let fill = NSBezierPath()
            fill.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
            fill.lineWidth = 2
            fill.lineCapStyle = .round
            NSColor.labelColor.setStroke()
            fill.stroke()
        }
    }
}
