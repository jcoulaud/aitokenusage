import AITokenUsageCore
import AppKit
import SwiftUI

/// The popover's colors, each with its light and dark value.
enum Theme {
    static let background = dynamic(light: 0xEEF0F3, dark: 0x1C1D21, alpha: 0.96)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x2A2C31)
    static let sunken = dynamic(light: 0xE6E8EC, dark: 0x33353B)
    static let track = dynamic(light: 0xDCDFE4, dark: 0x3D3F46)
    static let line = dynamic(light: 0xE3E5EA, dark: 0x383A40)
    static let ink = dynamic(light: 0x0F1012, dark: 0xF2F2F4)
    static let secondaryInk = dynamic(light: 0x5A5D66, dark: 0xB4B6BD)
    static let tertiaryInk = dynamic(light: 0x676A73, dark: 0x9A9DA6)
    /// A limit near its end or running out before its reset: amber, apart from every brand.
    static let warn = dynamic(light: 0x8A5A00, dark: 0xF2C14E)
    /// A limit used up, an outage, or a step a tool needs.
    static let critical = dynamic(light: 0xC4281C, dark: 0xFF6B60)
    /// A bar's fill, the same for every provider, so only warn and critical stand out.
    static let fill = dynamic(light: 0x4A4D55, dark: 0xC4C6CC)

    static func brand(_ provider: Provider) -> Color {
        switch provider {
        case .claude: dynamic(light: 0xD97757, dark: 0xE08A6C)
        case .codex: dynamic(light: 0x6A5AE0, dark: 0x8F84F5)
        case .antigravity: dynamic(light: 0x3B78E7, dark: 0x7BAAF7)
        }
    }

    /// The tint behind a provider's logo.
    static func markTile(_ provider: Provider) -> Color {
        switch provider {
        case .claude: dynamic(light: 0xFBE7E0, dark: 0xD97757, darkAlpha: 0.2)
        case .codex: dynamic(light: 0xE8E5FC, dark: 0x6A5AE0, darkAlpha: 0.24)
        case .antigravity: dynamic(light: 0xE2ECFC, dark: 0x3B78E7, darkAlpha: 0.24)
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return rgb(isDark ? dark : light, alpha: isDark ? darkAlpha ?? alpha : alpha)
            })
    }

    private static func rgb(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
