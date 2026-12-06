import Foundation

/// A notification about a limit. Each has an id per account, window, reset
/// and kind, so each one shows once.
public struct UsageAlert: Hashable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    /// Until when the id must be remembered to show the alert once.
    public let expiresAt: Date

    /// Limits used up to `percent` or more, and used up entirely. Titles name
    /// the config folder, never the email: notifications can show on a
    /// locked or shared screen.
    public static func nearLimit(for accounts: [AccountUsage], at now: Date, percent threshold: Double) -> [UsageAlert] {
        alerts(for: accounts) { account, window in
            let percent = window.percent(at: now)
            guard percent >= threshold, let resetsAt = window.resetsAt else { return nil }
            let isFull = percent >= 100
            return UsageAlert(
                id: id(account, window, kind: isFull ? "full" : "near"),
                title: isFull
                    ? "\(account.folderName): the \(window.label.lowercased()) limit is used up"
                    : "\(account.folderName): \(Int(percent.rounded()))% of the \(window.label.lowercased()) is used",
                body: "It resets \(resetsAt.formatted(.relative(presentation: .named, unitsStyle: .wide)))", expiresAt: resetsAt)
        }
    }

    /// Limits that were used to `percent` or more and have reset since.
    /// `accounts` is the reading before the latest refresh, since the new
    /// one shows the next window.
    public static func reset(for accounts: [AccountUsage], at now: Date, percent threshold: Double) -> [UsageAlert] {
        alerts(for: accounts) { account, window in
            guard window.usedPercent >= threshold, let resetsAt = window.resetsAt, resetsAt <= now else { return nil }
            return UsageAlert(
                id: id(account, window, kind: "reset"), title: "\(account.folderName): the \(window.label.lowercased()) limit reset",
                body: "All of it is available again.", expiresAt: now.addingTimeInterval(24 * 3600))
        }
    }

    /// Weekly and monthly limits that reset within `hoursBeforeReset` with
    /// less than `maxUsedPercent` used. The 5-hour session resets too often
    /// to be worth one, and a model's own limit sits unused whenever the
    /// person does not pick that model.
    public static func unused(for accounts: [AccountUsage], at now: Date, hoursBeforeReset: Double, maxUsedPercent: Double) -> [UsageAlert] {
        alerts(for: accounts) { account, window in
            guard window.kind != .session, window.model == nil, let resetsAt = window.resetsAt, resetsAt > now,
                resetsAt.timeIntervalSince(now) <= hoursBeforeReset * 3600, window.usedPercent < maxUsedPercent
            else { return nil }
            let plan = account.plan.map { " (\($0))" } ?? ""
            return UsageAlert(
                id: id(account, window, kind: "unused"),
                title: "\(account.folderName)\(plan): \(100 - Int(window.usedPercent.rounded()))% of the \(window.label.lowercased()) is unused",
                body: "It resets \(resetsAt.formatted(.relative(presentation: .named))). The rest is lost then.", expiresAt: resetsAt)
        }
    }

    private static func alerts(for accounts: [AccountUsage], _ make: (AccountUsage, UsageWindow) -> UsageAlert?) -> [UsageAlert] {
        accounts.flatMap { account in account.windows.compactMap { make(account, $0) } }
    }

    private static func id(_ account: AccountUsage, _ window: UsageWindow, kind: String) -> String {
        "\(account.id)|\(window.id)|\(Int(window.resetsAt?.timeIntervalSince1970 ?? 0))|\(kind)"
    }
}
