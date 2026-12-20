import AITokenUsageCore
import AppKit

/// The menu bar image: the rings or a tool symbol, up to two percents
/// beside them, stacked when there are two, a warning sign during an outage
/// and a dot when a tool needs a step or an update is out.
@MainActor
enum MenuBarIcon {
    typealias Rings = (outer: Double, inner: Double)

    private static let ringsSize: CGFloat = 16
    private static let warning = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))

    /// `rings` fill from 0 to 1: the outer ring for the week or month, the
    /// inner one for the session.
    static func image(provider: Provider?, lines: [String], rings: Rings, hasOutage: Bool, needsAttention: Bool, tint: NSColor?) -> NSImage {
        let symbol = provider.flatMap { NSImage(named: "menu-\($0.rawValue)") }
        let stacked = lines.count > 1
        let font = NSFont.monospacedDigitSystemFont(ofSize: stacked ? 9 : NSFont.systemFontSize, weight: stacked ? .semibold : .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textWidth = lines.map { ceil(($0 as NSString).size(withAttributes: attributes).width) }.max() ?? 0
        let lead = hasOutage ? (warning?.size.width ?? 0) + 4 : 0
        let height: CGFloat = 18
        let width = lead + ringsSize + (lines.isEmpty ? 0 : 3 + textWidth)

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            if tint != nil { context.beginTransparencyLayer(auxiliaryInfo: nil) }
            if hasOutage, let warning {
                warning.draw(in: NSRect(origin: NSPoint(x: 0, y: (height - warning.size.height) / 2), size: warning.size))
            }
            let markY = (height - ringsSize) / 2
            let rect = CGRect(x: lead, y: markY, width: ringsSize, height: ringsSize)
            if let symbol {
                symbol.draw(in: rect)
            } else {
                drawRings(rings, in: rect, context: context)
            }
            // `draw(at:)` places the bottom of the line, below the baseline by the descender.
            // One line centers its digits' cap height on the rings; two lines share the height.
            let lineHeight = stacked ? height / 2 : height
            for (index, line) in lines.enumerated() {
                let baseline = height - lineHeight * CGFloat(index + 1) + (lineHeight - font.capHeight) / 2
                (line as NSString).draw(at: NSPoint(x: lead + ringsSize + 3, y: baseline + font.descender), withAttributes: attributes)
            }
            if needsAttention {
                // On the icon’s top right corner, with a gap cut around it so it reads in one color.
                let center = CGPoint(x: lead + ringsSize - 2, y: markY + ringsSize - 2)
                context.setBlendMode(.clear)
                context.fillEllipse(in: CGRect(origin: center, size: .zero).insetBy(dx: -4.25, dy: -4.25))
                context.setBlendMode(.normal)
                context.setFillColor(NSColor.black.cgColor)
                context.fillEllipse(in: CGRect(origin: center, size: .zero).insetBy(dx: -2.75, dy: -2.75))
            }
            // A status button can show the black template mask when given a content tint.
            // Color just this layer's opaque pixels and keep the tracks and edges translucent.
            if let tint {
                context.setBlendMode(.sourceIn)
                context.setFillColor(tint.cgColor)
                context.fill(bounds)
                context.endTransparencyLayer()
            }
            return true
        }
        image.isTemplate = tint == nil
        return image
    }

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

extension MenuBarButton {
    @MainActor func image(tints: [NSColor?]) -> NSImage {
        // AppKit applies template colors to the whole button. If one tool has a
        // warning color, draw the others in the normal foreground color.
        let template = tints.allSatisfy { $0 == nil }
        let icons = zip(displays, tints).map { display, tint in
            MenuBarIcon.image(
                provider: display.provider, lines: display.lines, rings: (display.outer, display.inner),
                hasOutage: display.hasOutage, needsAttention: display.needsAttention, tint: template ? nil : tint ?? .labelColor)
        }
        guard let first = icons.first else { return NSImage() }
        guard icons.count > 1 else { return first }
        let spacing: CGFloat = 8
        let width = icons.dropFirst().reduce(first.size.width) { $0 + spacing + $1.size.width }
        let image = NSImage(size: NSSize(width: width, height: first.size.height), flipped: false) { _ in
            var x: CGFloat = 0
            for icon in icons {
                icon.draw(in: NSRect(origin: NSPoint(x: x, y: 0), size: icon.size))
                x += icon.size.width + spacing
            }
            return true
        }
        image.isTemplate = template
        return image
    }
}

extension AppModel {
    func menuBarButtons(at now: Date) -> [MenuBarButton] {
        let layout = preferences.menuBarLayout
        let lines = layout == .single ? preferences.menuBarStyle.shownLimits : (preferences.menuBarIconsOnly ? 0 : 1)
        return accounts.menuBarDisplays(
            at: now, layout: layout, pinned: preferences.pinnedAccountID, hiddenTools: preferences.hiddenMenuTools,
            hiddenAccounts: preferences.hiddenMenuAccounts, lineCount: lines, showsToolIcon: preferences.showsToolIcon,
            percentShown: preferences.percentShown, hidesEmails: preferences.hidesEmails, stale: stale, visibleOutages: visibleOutages,
            attentionTools: toolsNeedingAttention.map(\.provider), availableUpdate: availableUpdate
        ).buttons
    }

    func menuBarTint(_ display: MenuBarDisplay) -> NSColor? {
        guard preferences.tintsMenuBar, let fullest = display.percentUsed else { return nil }
        if fullest >= 100 { return .systemRed }
        return fullest >= Double(preferences.nearLimitPercent) ? .systemOrange : nil
    }
}
