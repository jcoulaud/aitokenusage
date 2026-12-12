import AppKit
import SwiftUI

/// The popover's colors, each with its light and dark value.
enum Theme {
    static let background = dynamic(light: 0xEEF0F3, dark: 0x1C1D21, alpha: 0.96)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x2A2C31)
    static let track = dynamic(light: 0xDCDFE4, dark: 0x3D3F46)
    static let line = dynamic(light: 0xE3E5EA, dark: 0x383A40)
    static let ink = dynamic(light: 0x0F1012, dark: 0xF2F2F4)
    static let secondaryInk = dynamic(light: 0x5A5D66, dark: 0xB4B6BD)
    static let tertiaryInk = dynamic(light: 0x676A73, dark: 0x9A9DA6)
    /// A limit near its end or running out before its reset: amber, apart from every brand.
    static let warn = dynamic(light: 0x8A5A00, dark: 0xF2C14E)
    /// A limit used up, an outage, or a step a tool needs.
    static let critical = dynamic(light: 0xC4281C, dark: 0xFF6B60)
    /// Room left on an account in the tool summary.
    static let available = dynamic(light: 0x208456, dark: 0x57C689)
    /// The fill of a limit row, the same for every provider.
    static let fill = dynamic(light: 0x4A4D55, dark: 0xC4C6CC)

    private static func dynamic(light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return rgb(isDark ? dark : light, alpha: alpha)
            })
    }

    private static func rgb(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
