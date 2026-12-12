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

    /// The tools to read at `date`, from when each is due: every one due
    /// by then or within `grouping` after it.
    package func due(_ next: [Provider: Date], at date: Date) -> Set<Provider> {
        Set(next.filter { $0.value <= date.addingTimeInterval(grouping) }.keys)
    }
}

/// Each provider has its own clock. A slow sibling cannot satisfy a post-reset read.
package struct RefreshSchedule: Sendable {
    private let policy = RefreshPolicy()
    private var lastAttempt: [Provider: Date] = [:]
    private var activity: [Provider: Date] = [:]
    private var failures: [Provider: Int] = [:]
    private var next: [Provider: Date] = [:]
    private var resetChecks: [Provider: Date] = [:]

    package init() {}

    package var earliest: Date? { next.values.min() }

    package func due(at date: Date) -> Set<Provider> {
        policy.due(next, at: date).filter { provider in
            guard let deadline = next[provider], deadline > date else { return true }
            return deadline != resetChecks[provider] && failures[provider, default: 0] == 0
        }
    }

    package func olderThan(_ age: TimeInterval, off: Set<Provider>, at date: Date) -> Set<Provider> {
        Set(Provider.allCases.filter { !off.contains($0) && date.timeIntervalSince(lastAttempt[$0] ?? .distantPast) > age })
    }

    package mutating func wake(at date: Date) {
        for provider in next.keys { next[provider] = date }
    }

    package mutating func active(_ provider: Provider, at date: Date) {
        activity[provider] = date
        guard let due = next[provider] else { return }
        let soonest = max((lastAttempt[provider] ?? .distantPast).addingTimeInterval(policy.activeInterval), date)
        next[provider] = min(due, soonest)
    }

    package mutating func update(
        requested: Set<Provider>, off: Set<Provider>, accounts: [AccountUsage], fresh: Set<AccountUsage.ID>,
        failed: Set<Provider>, at now: Date
    ) {
        for provider in Provider.allCases {
            if off.contains(provider) {
                next[provider] = nil
                lastAttempt[provider] = nil
                resetChecks[provider] = nil
                failures[provider] = nil
                activity[provider] = nil
                continue
            }
            let readings = accounts.filter { $0.provider == provider && fresh.contains($0.id) }
            // A read may end before the reset, with another tool still working. A
            // read during the grace period can also return the old, expired window.
            var reset = readings.compactMap { account in
                account.nextResetCheck(delay: policy.resetDelay)
            }.min()
            guard requested.contains(provider) else {
                if let reset, reset < next[provider] ?? .distantFuture {
                    next[provider] = reset
                    resetChecks[provider] = reset
                }
                continue
            }
            let didFail = failed.contains(provider)
            let measured = didFail ? now : readings.map(\.checkedAt).max() ?? now
            lastAttempt[provider] = measured
            failures[provider] = didFail ? failures[provider, default: 0] + 1 : 0
            let delay = policy.interval(lastActivity: activity[provider], failedRefreshes: failures[provider, default: 0], now: now)
            let usual = measured.addingTimeInterval(delay)
            if didFail, let pending = resetChecks[provider], pending > now {
                reset = min(pending, reset ?? .distantFuture)
            }
            // Never retry an already missed deadline in a tight loop on failure.
            resetChecks[provider] = reset
            next[provider] = min(usual, reset ?? .distantFuture)
        }
    }
}
