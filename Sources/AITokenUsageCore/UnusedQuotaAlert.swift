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
    /// often to be worth one, and a model's own limit sits unused whenever
    /// the person does not pick that model.
    public static func due(for accounts: [AccountUsage], at now: Date, hoursBeforeReset: Double, maxUsedPercent: Double) -> [UnusedQuotaAlert] {
        accounts.flatMap { account in
            account.windows.compactMap { window -> UnusedQuotaAlert? in
                guard window.kind != .session, window.model == nil, let resetsAt = window.resetsAt, resetsAt > now,
                    resetsAt.timeIntervalSince(now) <= hoursBeforeReset * 3600, window.usedPercent < maxUsedPercent
                else { return nil }
                let unused = 100 - Int(window.usedPercent.rounded())
                // No email: notifications can show on a locked or shared screen.
                let plan = account.plan.map { " (\($0))" } ?? ""
                return UnusedQuotaAlert(
                    id: "\(account.id)|\(window.id)|\(Int(resetsAt.timeIntervalSince1970))",
                    title: "\(account.folderName)\(plan): \(unused)% of the \(window.label.lowercased()) is unused",
                    body: "It resets \(resetsAt.formatted(.relative(presentation: .named))). The rest is lost then.",
                    resetsAt: resetsAt)
            }
        }
    }
}
