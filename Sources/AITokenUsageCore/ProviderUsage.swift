import Foundation

/// One card per tool. Each visible account contributes its fullest plan
/// limit once. The CLIs report percentages, not comparable plan sizes.
package struct ProviderUsage: Identifiable, Sendable {
    package let provider: Provider
    package var id: Provider { provider }
    package let accounts: [AccountUsage]
    package let usedPercent: Double?
    package let available: Int
    private let unknown: Int
    private let estimated: Bool
    private let modelLimit: String?
    /// The fullest limit of the only account, such as "Week".
    private let onlyLimit: String?
    /// Each fresh account's plan limits and when they were read.
    private let limits: [(window: UsageWindow, measuredAt: Date)]
    /// The first known time an account clears all of its full limits.
    package let backAt: Date?
    /// The soonest reset ahead of an account's fullest limit.
    private let nextReset: Date?

    fileprivate init(provider: Provider, accounts: [AccountUsage], at now: Date, stale: [AccountUsage.ID: String]) {
        self.provider = provider
        self.accounts = accounts
        let fresh = accounts.filter { stale[$0.id] == nil }
        limits = fresh.flatMap { account in account.gaugeWindows.map { ($0, account.checkedAt) } }
        // An idle CLI can keep reporting an expired session until the next use.
        // Match the menu bar's estimate while retaining any active weekly limit.
        let gauges = fresh.gauges(at: now)
        estimated = fresh.contains { $0.gaugeWindows.contains { $0.hasEstimatedReset(at: now) } }
        modelLimit = gauges.first { $0.window.model != nil }?.window.label
        onlyLimit = accounts.count == 1 ? gauges.first?.window.label : nil
        nextReset = gauges.compactMap { gauge in gauge.percent > 0 ? gauge.window.resetsAt.flatMap { $0 > now ? $0 : nil } : nil }.min()
        unknown = accounts.count - gauges.count
        available = gauges.count { $0.percent < 100 }
        usedPercent = gauges.isEmpty ? nil : gauges.reduce(0) { $0 + $1.percent } / Double(gauges.count)
        backAt = gauges.compactMap { gauge -> Date? in
            guard gauge.window.model == nil, let date = gauge.backAt(now) else { return nil }
            // The gauge picks the later of two full limits. If either
            // deadline is missing, we cannot say when both will clear.
            if gauge.account.gaugeWindows.contains(where: { $0.percent(at: now) >= 100 && $0.resetsAt == nil }) { return nil }
            return date
        }.min()
    }

    package func amount(shown: PercentShown) -> String {
        guard let usedPercent else { return "Unknown" }
        let prefix = unknown > 0 || estimated ? "≈" : ""
        return "\(prefix)\(shown.text(usedPercent)) \(shown.rawValue)"
    }

    package var status: String {
        if unknown == accounts.count { return "Waiting for a fresh reading" }
        if let modelLimit {
            if accounts.count == 1 { return modelLimit }
            return unknown > 0 ? "Includes model limits · \(unknown) unknown" : "Includes model limits"
        }
        if unknown > 0 { return "\(available) of \(accounts.count) available · \(unknown) unknown" }
        if let onlyLimit { return available == 1 ? onlyLimit : "Limit reached" }
        return "\(available) of \(accounts.count) available"
    }

    /// When the tool comes back once no account is available, else when
    /// the limit shown resets: "Back at 20:20", "Resets Mon 22:02", or
    /// "Next reset in 2h 41m" for several accounts as a countdown.
    package func resetText(at now: Date, countdown: Bool) -> String? {
        let text = { (date: Date) in countdown ? "in \(TimeText.countdown(date, now: now))" : TimeText.reset(date, now: now) }
        if available == 0 { return backAt.map { countdown ? "Back \(text($0))" : "Back at \(text($0))" } }
        return nextReset.map { "\(accounts.count == 1 ? "Resets" : "Next reset") \(text($0))" }
    }

    /// The color rule of the limit rows, for the whole tool: critical with
    /// no account available, warn while a plan limit of any account warns.
    package func level(at date: Date, nearLimit: Double) -> UsageWindow.Level {
        if available == 0 { return .critical }
        return limits.contains { $0.window.level(at: date, measuredAt: $0.measuredAt, nearLimit: nearLimit) != .normal } ? .warn : .normal
    }

    package var help: String {
        let basis = "Average of each account’s fullest limit. Each account counts equally."
        let partial = unknown > 0 ? " Unknown readings are excluded." : ""
        return basis + partial + (estimated ? " Some reset times have passed since the last reported use." : "")
    }
}

extension Array where Element == AccountUsage {
    package func byProvider(at now: Date, stale: [AccountUsage.ID: String]) -> [ProviderUsage] {
        Provider.allCases.compactMap { provider in
            let accounts = filter { $0.provider == provider }
            guard !accounts.isEmpty else { return nil }
            return ProviderUsage(provider: provider, accounts: accounts, at: now, stale: stale)
        }
    }
}
