import Foundation

/// The words for times, as the popover shows them.
package enum TimeText {
    /// "23:59" within a day, "Thu 08:38" within 6 days, "Jan 5" later.
    package static func reset(_ date: Date, now: Date) -> String {
        let left = date.timeIntervalSince(now)
        return date.formatted(left < 86_400 ? hourStyle : left <= 6 * 86_400 ? weekdayStyle : dayStyle)
    }

    /// The time left until `date`: "18m", "2h 41m", "3d 4h", or "<1m".
    package static func countdown(_ date: Date, now: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes < 1 { return "<1m" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 24 * 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes / (24 * 60))d \(minutes / 60 % 24)h"
    }

    /// Texts as wide as the longest `reset` gives in the person's locale,
    /// such as "Wed 10:58 PM", to size a column for it.
    package static let resetSamples: [String] = {
        let date = Calendar.current.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 22, minute: 58)) ?? .now
        return [weekdayStyle, dayStyle].map { date.formatted($0) }
    }()

    private static let hourStyle = Date.FormatStyle.dateTime.hour().minute()
    private static let weekdayStyle = Date.FormatStyle.dateTime.weekday(.abbreviated).hour().minute()
    private static let dayStyle = Date.FormatStyle.dateTime.month(.abbreviated).day()

    /// "just now", "4 min ago", "2 h ago", "3 days ago".
    package static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        return minutes < 48 * 60 ? "\(minutes / 60) h ago" : "\(minutes / (24 * 60)) days ago"
    }

    /// "2 free resets, first expires Dec 12".
    package static func freeResets(_ resets: FreeResets, now: Date) -> String? {
        guard let left = resets.left(at: now) else { return nil }
        let count = "\(left.count) free \(left.count == 1 ? "reset" : "resets")"
        guard let ends = left.firstEndsAt else { return count }
        return "\(count), \(left.count == 1 ? "expires" : "first expires") \(reset(ends, now: now))"
    }
}
