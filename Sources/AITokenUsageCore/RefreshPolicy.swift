import Foundation

/// How often to refresh each tool: often while its CLI is in use, rarely
/// while it is idle, since every refresh starts the CLI once per account.
package struct RefreshPolicy: Sendable {
    package let activeInterval: TimeInterval = 2 * 60
    let idleInterval: TimeInterval = 15 * 60
    /// How long after the last session log write a CLI counts as in use.
    let activityWindow: TimeInterval = 5 * 60
    /// How long after a reset to read, so the CLI reports the new window.
    let resetDelay: TimeInterval = 15
    /// Reads due this close together share one refresh.
    let grouping: TimeInterval = 60

    package init() {}

    /// The time to the next refresh. After `failedRefreshes` refreshes in a
    /// row with a failed read, such as a CLI too slow on a busy Mac, it
    /// retries after 1 minute, then 2, then 4, up to the usual interval.
    package func interval(lastActivity: Date?, failedRefreshes: Int = 0, now: Date) -> TimeInterval {
        let usual = lastActivity.map { now.timeIntervalSince($0) < activityWindow } == true ? activeInterval : idleInterval
        guard failedRefreshes > 0 else { return usual }
        return min(60 * pow(2, Double(failedRefreshes - 1)), usual)
    }

    /// When a tool read at `lastRead` is due again: after its interval, or
    /// `resetDelay` after the next `reset` of one of its limits.
    package func next(lastRead: Date, lastActivity: Date?, failedRefreshes: Int, reset: Date?, now: Date) -> Date {
        let usual = lastRead.addingTimeInterval(interval(lastActivity: lastActivity, failedRefreshes: failedRefreshes, now: now))
        return reset.map { min(usual, $0.addingTimeInterval(resetDelay)) } ?? usual
    }

    /// The tools to read at `date`, from when each is due: every one due
    /// by then or within `grouping` after it.
    package func due(_ next: [Provider: Date], at date: Date) -> Set<Provider> {
        Set(next.filter { $0.value <= date.addingTimeInterval(grouping) }.keys)
    }
}
