import AppKit

/// The menu bar image: the app icon's two nested rings, up to two percents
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
    static func image(lines: [String], rings: Rings, hasOutage: Bool, needsAttention: Bool) -> NSImage {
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
            drawRings(rings, in: CGRect(x: lead, y: markY, width: ringsSize, height: ringsSize), context: context)
            // `draw(at:)` places the bottom of the line, below the baseline by the descender.
            // One line centers its digits' cap height on the rings; two lines share the height.
            let lineHeight = stacked ? height / 2 : height
            for (index, line) in lines.enumerated() {
                let baseline = height - lineHeight * CGFloat(index + 1) + (lineHeight - font.capHeight) / 2
                (line as NSString).draw(at: NSPoint(x: lead + ringsSize + 3, y: baseline + font.descender), withAttributes: attributes)
            }
            if needsAttention {
                // On the rings' top right corner, with a gap cut around it so it reads in one color.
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
