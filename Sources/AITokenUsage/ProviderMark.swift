import AITokenUsageCore
import AppKit
import SwiftUI

/// A provider's logo on its tinted tile, or its one-color mark for a
/// provider without a bundled logo.
struct ProviderMark: View {
    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = logoName.flatMap(NSImage.init(named:)) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(nsImage: Self.markImage(provider)).resizable().scaledToFit().foregroundStyle(Theme.brand(provider))
            }
        }
        .frame(width: 13, height: 13)
        .frame(width: 22, height: 22)
        .background(Theme.markTile(provider), in: .rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    /// The bundled logo, nil for a provider without one.
    private var logoName: String? {
        switch provider {
        case .claude: "claude"
        case .codex: colorScheme == .dark ? "codex-dark" : "codex-light"
        case .grok, .antigravity: nil
        }
    }

    private static let markSize: CGFloat = 16

    /// The provider's one-color mark in a 16pt template image.
    private static func markImage(_ provider: Provider) -> NSImage {
        let image = NSImage(size: NSSize(width: markSize, height: markSize), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch provider {
            case .claude: drawBurst(context)
            case .codex: drawPrompt(context)
            case .grok: drawSlashedRing(context)
            case .antigravity: drawArch(context)
            }
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawBurst(_ context: CGContext) {
        let center = CGPoint(x: markSize / 2, y: markSize / 2)
        context.setLineWidth(1.9)
        for ray in 0..<10 {
            let angle = CGFloat(ray) * .pi / 5 + .pi / 2
            context.move(to: CGPoint(x: center.x + 2 * cos(angle), y: center.y + 2 * sin(angle)))
            context.addLine(to: CGPoint(x: center.x + 7 * cos(angle), y: center.y + 7 * sin(angle)))
        }
    }

    private static func drawPrompt(_ context: CGContext) {
        context.setLineWidth(1.6)
        let square = CGRect(x: 0, y: 0, width: markSize, height: markSize).insetBy(dx: 1, dy: 1.5)
        context.addPath(CGPath(roundedRect: square, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
        context.move(to: CGPoint(x: 4.5, y: 10.5))
        context.addLine(to: CGPoint(x: 7, y: 8))
        context.addLine(to: CGPoint(x: 4.5, y: 5.5))
        context.move(to: CGPoint(x: 8.5, y: 5.5))
        context.addLine(to: CGPoint(x: 11.5, y: 5.5))
    }

    private static func drawSlashedRing(_ context: CGContext) {
        context.setLineWidth(1.7)
        context.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 11, height: 11))
        context.move(to: CGPoint(x: 1.5, y: 1.5))
        context.addLine(to: CGPoint(x: 14.5, y: 14.5))
    }

    private static func drawArch(_ context: CGContext) {
        context.setLineWidth(1.9)
        context.move(to: CGPoint(x: 2.5, y: 2.5))
        context.addCurve(to: CGPoint(x: 13.5, y: 2.5), control1: CGPoint(x: 4, y: 17), control2: CGPoint(x: 12, y: 17))
    }
}
