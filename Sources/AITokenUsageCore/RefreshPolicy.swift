import Foundation

/// How often to refresh: often while a CLI is in use, rarely while it is
/// idle, since every refresh starts each CLI once.
public struct RefreshPolicy: Sendable {
    public var activeInterval: TimeInterval = 2 * 60
    public var idleInterval: TimeInterval = 15 * 60
    /// How long after the last session log write the CLIs count as in use.
    public var activityWindow: TimeInterval = 5 * 60

    public init() {}

    public func interval(lastActivity: Date?, now: Date) -> TimeInterval {
        guard let lastActivity, now.timeIntervalSince(lastActivity) < activityWindow else { return idleInterval }
        return activeInterval
    }
}
