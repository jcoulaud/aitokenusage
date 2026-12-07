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
    static let ink2 = dynamic(light: 0x5A5D66, dark: 0xB4B6BD)
    static let ink3 = dynamic(light: 0x676A73, dark: 0x9A9DA6)
    static let warn = dynamic(light: 0xB25000, dark: 0xF0A35A)

    static func brand(_ provider: Provider) -> Color {
        switch provider {
        case .claude: dynamic(light: 0xD97757, dark: 0xE08A6C)
        case .codex: dynamic(light: 0x6A5AE0, dark: 0x8F84F5)
        case .grok: dynamic(light: 0x2B2D31, dark: 0xD9DADD)
        case .antigravity: dynamic(light: 0x3B78E7, dark: 0x7BAAF7)
        }
    }

    /// The tint behind a provider's logo.
    static func markTile(_ provider: Provider) -> Color {
        switch provider {
        case .claude: dynamic(light: 0xFBE7E0, dark: 0xD97757, darkAlpha: 0.2)
        case .codex: dynamic(light: 0xE8E5FC, dark: 0x6A5AE0, darkAlpha: 0.24)
        case .grok: dynamic(light: 0xE6E7EA, dark: 0xFFFFFF, darkAlpha: 0.12)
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

/// The words for times, as the popover shows them.
enum TimeText {
    /// "23:59" within a day, "Thu 08:38" within 6 days, "Jan 5" later.
    static func reset(_ date: Date, now: Date) -> String {
        let left = date.timeIntervalSince(now)
        if left < 86_400 { return date.formatted(.dateTime.hour().minute()) }
        if left <= 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "just now", "4 min ago", "2 h ago".
    static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        return minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) h ago"
    }

    /// "2 free resets, first ends Dec 12".
    static func freeResets(_ resets: FreeResets, now: Date) -> String? {
        guard let left = resets.left(at: now) else { return nil }
        let count = "\(left.count) free \(left.count == 1 ? "reset" : "resets")"
        guard let ends = left.firstEndsAt else { return count }
        return "\(count), \(left.count == 1 ? "ends" : "first ends") \(reset(ends, now: now))"
    }
}
