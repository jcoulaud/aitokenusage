import Foundation

/// How often to refresh: often while a CLI is in use, rarely while it is
/// idle, since every refresh starts each CLI once.
public struct RefreshPolicy: Sendable {
    public var activeInterval: TimeInterval = 2 * 60
    public var idleInterval: TimeInterval = 15 * 60
    /// How long after the last session log write the CLIs count as in use.
    public var activityWindow: TimeInterval = 5 * 60

    public init() {}

    /// The time to the next refresh. After `failedRefreshes` refreshes in a
    /// row with a failed read, such as a CLI too slow on a busy Mac, it
    /// retries after 1 minute, then 2, then 4, up to the usual interval.
    public func interval(lastActivity: Date?, failedRefreshes: Int = 0, now: Date) -> TimeInterval {
        let usual = lastActivity.map { now.timeIntervalSince($0) < activityWindow } == true ? activeInterval : idleInterval
        guard failedRefreshes > 0 else { return usual }
        return min(60 * pow(2, Double(min(failedRefreshes, 8) - 1)), usual)
    }
}
