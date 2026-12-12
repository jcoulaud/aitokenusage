import Foundation

/// A notification about a limit. Each has an id per account, window, reset
/// and kind, so each one shows once.
package struct UsageAlert: Hashable, Sendable {
    package let id: String
    package let title: String
    package let body: String
    /// Until when the id must be remembered to show the alert once.
    package let expiresAt: Date
    /// The ids of the alerts this one makes pointless, remembered with it.
    package var covers: [String] = []

    /// How long a reset alert's id is remembered.
    static let resetAlertLifetime: TimeInterval = 24 * 3600

    /// The limits an alert is for.
    package enum Scope: String, CaseIterable, Sendable {
        case all, sessions, longer

        func includes(_ window: UsageWindow) -> Bool {
            switch self {
            case .all: true
            case .sessions: window.kind == .session
            case .longer: window.kind != .session
            }
        }
    }

    /// Limits of `scope` used up to `percent` or more, and used up entirely.
    /// A used-up limit names the one of `others` with the most room, the
    /// account to use meanwhile. Titles name the config folder, never the
    /// email: notifications can show on a locked or shared screen.
    package static func nearLimit(
        for accounts: [AccountUsage], at now: Date, percent threshold: Double, scope: Scope = .all, others: [AccountUsage] = []
    ) -> [UsageAlert] {
        alerts(for: accounts) { account, window in
            let percent = window.percent(at: now)
            guard scope.includes(window), percent >= threshold, percent > 0 else { return nil }
            let isFull = percent >= 100
            var body = window.resetsAt.map { "It resets \(relative($0, to: now))" } ?? "The reset time is unknown"
            if isFull, window.model == nil, let gauge = others.withMostRoom(besides: account, at: now) {
                let other = gauge.account
                let tool = other.provider.displayName
                let name =
                    other.provider == account.provider || other.folderName == tool || other.folderName.hasPrefix("\(tool) · ")
                    ? other.folderName : "\(tool) · \(other.folderName)"
                body += ". \(roomText(gauge, name: name))."
            }
            return UsageAlert(
                id: id(account, window, kind: isFull ? "full" : "near"),
                title: isFull
                    ? "\(account.folderName): the \(window.phrase) limit is used up"
                    : "\(account.folderName): \(PercentShown.used.text(percent)) of the \(window.phrase) is used",
                body: body, expiresAt: window.resetsAt ?? .distantFuture, covers: isFull ? [id(account, window, kind: "near")] : [])
        }
    }

    /// "Claude Code · work has 65% of its week left": the room of an
    /// account by its fullest limit, under `name`.
    package static func roomText(_ gauge: AccountGauge, name: String) -> String {
        "\(name) has \(PercentShown.left.text(gauge.percent)) of its \(gauge.window.phrase) left"
    }

    /// Extra usage, once per month and step: when the first of it is spent,
    /// at `percent` of the budget, and when the budget is used up. A later
    /// step covers the earlier ones, so none shows after it.
    package static func extraUsage(for accounts: [AccountUsage], at now: Date, percent threshold: Double) -> [UsageAlert] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return accounts.compactMap { account in
            guard let extra = account.extraUsage, let month = calendar.dateInterval(of: .month, for: account.checkedAt), month.end > now else {
                return nil
            }
            let share = extra.percent ?? 0
            guard share > 0 || (extra.spent ?? 0) > 0 else { return nil }
            let titles = [
                "extra usage started", "\(PercentShown.used.text(share)) of the extra usage budget is spent", "the extra usage budget is used up",
            ]
            let step = share >= 100 ? 2 : share > 0 && share >= threshold ? 1 : 0
            let ids = ["started", "near", "full"].map { "\(account.id)|extra|\(Int(month.start.timeIntervalSince1970))|\($0)" }
            return UsageAlert(
                id: ids[step], title: "\(account.folderName): \(titles[step])",
                body: step == 0 ? "Use past the plan's limits is now paid: \(extra.amountText())." : "\(extra.amountText()).",
                expiresAt: month.end, covers: Array(ids[..<step]))
        }
    }

    /// Free resets that expire within `hoursBefore`, to spend before they are lost.
    package static func freeResets(for accounts: [AccountUsage], at now: Date, hoursBefore: Double) -> [UsageAlert] {
        accounts.compactMap { account in
            guard let endsAt = account.freeResets?.left(at: now)?.firstEndsAt, endsAt.timeIntervalSince(now) <= hoursBefore * 3600 else { return nil }
            return UsageAlert(
                id: "\(account.id)|freeReset|\(Int(endsAt.timeIntervalSince1970))|expires", title: "\(account.folderName): a free reset expires soon",
                body: "It expires \(relative(endsAt, to: now)). Spend it to empty a limit before then.", expiresAt: endsAt)
        }
    }

    /// Limits of `scope` in the `previous` reading that were used to `percent` or more
    /// and reset since that reading was taken, for the accounts that `fresh`
    /// read again just now. A failed read in between keeps the last good
    /// reading, so its reset is still told. The fresh reading may still show
    /// the old window, since the CLIs report nothing new until the next use.
    package static func reset(
        previous: [AccountUsage], fresh: [AccountUsage], at now: Date, percent threshold: Double, scope: Scope = .all, warnsNearLimit: Bool = true
    ) -> [UsageAlert] {
        alerts(for: previous) { account, window in
            guard scope.includes(window), window.usedPercent >= threshold, let resetsAt = window.scheduledReset,
                resetsAt > account.checkedAt, resetsAt <= now, let current = fresh.first(where: { $0.id == account.id }), current.checkedAt >= resetsAt,
                let limit = current.windows.first(where: { $0.id == window.id && $0.kind == window.kind && $0.model == window.model }),
                !warnsNearLimit || limit.percent(at: now) < threshold
            else { return nil }
            if let deadline = limit.resetsAt, deadline > now, abs(deadline.timeIntervalSince(resetsAt)) <= UsageWindow.resetDrift { return nil }
            let expired = limit.resetsAt.map { $0 <= now } ?? false
            return UsageAlert(
                id: id(account, window, kind: "reset"), title: "\(current.folderName): the \(limit.phrase) limit reset",
                body: expired ? "The reset time has passed." : "\(PercentShown.left.text(limit.usedPercent)) is left now.",
                expiresAt: now.addingTimeInterval(resetAlertLifetime))
        }
    }

    /// Weekly and monthly limits that reset within `hoursBeforeReset` with
    /// less than `maxUsedPercent` used. The 5-hour session resets too often
    /// to be worth one, and a model's own limit sits unused whenever the
    /// person does not pick that model.
    package static func unused(for accounts: [AccountUsage], at now: Date, hoursBeforeReset: Double, maxUsedPercent: Double) -> [UsageAlert] {
        alerts(for: accounts) { account, window in
            guard window.kind != .session, window.model == nil, let resetsAt = window.resetsAt, resetsAt > now,
                resetsAt.timeIntervalSince(now) <= hoursBeforeReset * 3600, window.usedPercent < maxUsedPercent
            else { return nil }
            let plan = account.plan.map { " (\($0))" } ?? ""
            return UsageAlert(
                id: id(account, window, kind: "unused"),
                title: "\(account.folderName)\(plan): \(PercentShown.left.text(window.usedPercent)) of the \(window.phrase) is unused",
                body: "It resets \(relative(resetsAt, to: now)). The rest is lost then.", expiresAt: resetsAt)
        }
    }

    /// How long before its reset a weekly limit must run out for the pace alert.
    static let fastPaceLead: TimeInterval = 24 * 3600

    /// Weekly limits, the plan's or a model's, that run out `fastPaceLead`
    /// or more before they reset at the pace they had when read, while there is
    /// still time to slow down.
    package static func fastPace(for accounts: [AccountUsage], at now: Date) -> [UsageAlert] {
        alerts(for: accounts) { account, window in
            guard window.kind == .weekly, let resetsAt = window.resetsAt,
                let runsOutAt = window.pace(at: now, measuredAt: account.checkedAt)?.runsOutAt, resetsAt.timeIntervalSince(runsOutAt) >= fastPaceLead
            else { return nil }
            return UsageAlert(
                id: id(account, window, kind: "pace"), title: "\(account.folderName): the \(window.phrase) is running out early",
                body: "At this pace it runs out \(relative(runsOutAt, to: now)), and resets \(relative(resetsAt, to: now)).", expiresAt: resetsAt)
        }
    }

    private static func alerts(for accounts: [AccountUsage], _ make: (AccountUsage, UsageWindow) -> UsageAlert?) -> [UsageAlert] {
        accounts.flatMap { account in account.windows.compactMap { make(account, $0) } }
    }

    static func id(_ account: AccountUsage, _ window: UsageWindow, kind: String) -> String {
        let deadline = kind == "reset" ? window.scheduledReset : window.resetsAt
        return "\(account.id)|\(window.id)|\(deadline.map(timestamp) ?? "0")|\(kind)"
    }

    private static func timestamp(_ date: Date) -> String {
        let seconds = date.timeIntervalSince1970
        guard let whole = Int(exactly: seconds.rounded()) else { return "0" }
        return seconds == Double(whole) ? String(whole) : String(seconds)
    }

    /// Such as "in 3 hours" or "tomorrow".
    private static func relative(_ date: Date, to now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
