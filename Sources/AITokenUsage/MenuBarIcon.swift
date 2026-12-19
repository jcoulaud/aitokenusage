import AITokenUsageCore
import AppKit

/// The menu bar image: the rings or a tool symbol, up to two percents
/// beside them, stacked when there are two, a warning sign during an outage
/// and a dot when a tool needs a step or an update is out. It is a template
/// image, so the menu bar colors it for any wallpaper, appearance and selection.
@MainActor
enum MenuBarIcon {
    typealias Rings = (outer: Double, inner: Double)

    private static let ringsSize: CGFloat = 16
    private static let warning = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))

    /// `rings` fill from 0 to 1: the outer ring for the week or month, the
    /// inner one for the session.
    static func image(provider: Provider?, lines: [String], rings: Rings, hasOutage: Bool, needsAttention: Bool) -> NSImage {
        let symbol = provider.flatMap { NSImage(named: "menu-\($0.rawValue)") }
        let stacked = lines.count > 1
        let font = NSFont.monospacedDigitSystemFont(ofSize: stacked ? 9 : NSFont.systemFontSize, weight: stacked ? .semibold : .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textWidth = lines.map { ceil(($0 as NSString).size(withAttributes: attributes).width) }.max() ?? 0
        let lead = hasOutage ? (warning?.size.width ?? 0) + 4 : 0
        let height: CGFloat = 18
        let width = lead + ringsSize + (lines.isEmpty ? 0 : 3 + textWidth)

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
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
            return true
        }
        image.isTemplate = true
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

/// Settings and the status items draw the same template, including warning signs.
struct MenuBarDisplay: Identifiable, Equatable {
    let id: MenuBarItem.ID
    let provider: Provider?
    let lines: [String]
    let outer: Double
    let inner: Double
    let hasOutage: Bool
    let needsAttention: Bool
    let tint: NSColor?
    let summary: String
    let ticks: Bool

    @MainActor var image: NSImage {
        MenuBarIcon.image(provider: provider, lines: lines, rings: (outer, inner), hasOutage: hasOutage, needsAttention: needsAttention)
    }
}

extension AppModel {
    func menuBarDisplays(at now: Date) -> [MenuBarDisplay] {
        let accounts = self.accounts
        let items = accounts.menuBarItems(
            at: now, layout: preferences.menuBarLayout, pinned: preferences.pinnedAccountID,
            hiddenTools: preferences.hiddenMenuTools, hiddenAccounts: preferences.hiddenMenuAccounts)
        let percentShown = preferences.percentShown
        let style = preferences.menuBarStyle
        let tags =
            style == .twoFullest && preferences.menuBarLayout == .single
            ? Dictionary(zip(accounts.map(\.id), accounts.tags)) { first, _ in first } : [:]
        return items.enumerated().map { index, item in
            let single = item.id == .single
            let count = single ? style.shownLimits : (preferences.menuBarIconsOnly ? 0 : 1)
            let told = Array(item.gauges.prefix(max(1, count)))
            let first = told.first?.account
            let provider = single ? nil : first?.provider
            let rings = first?.rings(at: now, shown: percentShown) ?? (0, 0)
            let uncertain = Set(
                told.compactMap { gauge in
                    gauge.account.freshnessNote(at: now, stale: stale[gauge.account.id] != nil) == nil ? nil : gauge.account.id
                })
            var lines = told.prefix(count).map { gauge in
                let tag = told.count > 1 ? tags[gauge.account.id] : item.tag
                return (tag.map { "\($0) " } ?? "") + (uncertain.contains(gauge.account.id) ? "≈" : "")
                    + gauge.menuBarText(at: now, shown: percentShown)
            }
            if count == 0, let tag = item.tag { lines = [tag] }
            let outages = visibleOutages.filter { provider == nil || $0.provider == provider }
            let attention = toolsNeedingAttention.filter { provider == nil || $0.provider == provider }.map(\.provider.displayName)
            let update = index == 0 ? availableUpdate : nil
            return MenuBarDisplay(
                id: item.id, provider: style == .tool ? first?.provider : provider, lines: lines, outer: rings.0, inner: rings.1,
                hasOutage: outages.contains { $0.severity != .unknown }, needsAttention: !uncertain.isEmpty || !attention.isEmpty || update != nil,
                tint: tint(of: told), summary: summary(of: told, at: now, percentShown: percentShown, outages: outages, attention: attention, update: update),
                ticks: !uncertain.isEmpty || told.contains { $0.backAt(now) != nil })
        }
    }

    /// Red once a limit `gauges` show is used up, orange near one, when the person wants the color.
    private func tint(of gauges: [AccountGauge]) -> NSColor? {
        guard preferences.tintsMenuBar, let fullest = gauges.map(\.percent).max() else { return nil }
        if fullest >= 100 { return .systemRed }
        return fullest >= Double(preferences.nearLimitPercent) ? .systemOrange : nil
    }

    /// The tooltip: each account of `gauges`, the outages, and the tools that need a step.
    private func summary(of gauges: [AccountGauge], at now: Date, percentShown: PercentShown, outages: [ServiceStatus], attention: [String], update: String?)
        -> String
    {
        let limits = gauges.map { gauge in
            let name = gauge.account.nameWithTool(hidingEmail: preferences.hidesEmails)
            let note = gauge.account.freshnessNote(at: now, stale: stale[gauge.account.id] != nil).map { ". \($0)" } ?? ""
            let limit = "\(name), \(gauge.window.phrase)"
            if let back = gauge.backAt(now) { return "\(limit) used up, back in \(TimeText.countdown(back, now: now))\(note)" }
            return "\(limit) \(percentShown.text(gauge.percent)) \(percentShown.rawValue)\(note)"
        }
        let reports = outages.map { "\($0.provider.displayName): \($0.summary)" }
        let step = attention.isEmpty ? nil : "\(attention.formatted(.list(type: .and))) \(attention.count == 1 ? "needs" : "need") a step in Settings"
        let version = update.map { "Version \($0) is available" }
        return (limits + reports + [step, version].compactMap(\.self)).joined(separator: ". ")
    }
}
