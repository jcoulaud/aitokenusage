import Foundation

/// The words for times, as the popover shows them.
package enum TimeText {
    /// "23:59" within a day, "Thu 08:38" within 6 days, "Jan 5" later.
    package static func reset(_ date: Date, now: Date) -> String {
        let left = date.timeIntervalSince(now)
        if left < 86_400 { return date.formatted(.dateTime.hour().minute()) }
        if left <= 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "just now", "4 min ago", "2 h ago".
    package static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        return minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) h ago"
    }

    /// "2 free resets, first ends Dec 12".
    package static func freeResets(_ resets: FreeResets, now: Date) -> String? {
        guard let left = resets.left(at: now) else { return nil }
        let count = "\(left.count) free \(left.count == 1 ? "reset" : "resets")"
        guard let ends = left.firstEndsAt else { return count }
        return "\(count), \(left.count == 1 ? "ends" : "first ends") \(reset(ends, now: now))"
    }
}
