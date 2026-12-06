import Foundation

/// A heads-up that a weekly or monthly limit resets soon with much of it unused.
public struct UnusedQuotaAlert: Hashable, Sendable {
    /// One per account, window and reset, so each reset alerts once.
    public let id: String
    public let title: String
    public let body: String
    public let resetsAt: Date

    /// The alerts due at `now`: windows that reset within `hoursBeforeReset`
    /// with less than `maxUsedPercent` used. The 5-hour session resets too
    /// often to be worth one.
    public static func due(for accounts: [AccountUsage], at now: Date, hoursBeforeReset: Double, maxUsedPercent: Double) -> [UnusedQuotaAlert] {
        accounts.flatMap { account in
            account.windows.compactMap { window -> UnusedQuotaAlert? in
                guard window.kind != .session, let resetsAt = window.resetsAt, resetsAt > now,
                    resetsAt.timeIntervalSince(now) <= hoursBeforeReset * 3600, window.usedPercent < maxUsedPercent
                else { return nil }
                let left = Duration.seconds(resetsAt.timeIntervalSince(now)).formatted(
                    .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 1))
                return UnusedQuotaAlert(
                    id: "\(account.id)|\(window.id)|\(Int(resetsAt.timeIntervalSince1970))",
                    title: "\(account.provider.displayName) \(window.label.lowercased()) limit resets in \(left)",
                    body: "\(account.name) has used \(Int(window.usedPercent.rounded()))%. The rest is lost at the reset.",
                    resetsAt: resetsAt)
            }
        }
    }
}
