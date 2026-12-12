import Foundation

/// One limit of a plan, such as the 5-hour session or the weekly cap.
package struct UsageWindow: Hashable, Sendable, Identifiable {
    /// From the shortest window to the longest, the order the popover shows them in.
    enum Kind: Comparable, Sendable {
        case session, weekly, monthly

        var usualDuration: TimeInterval? {
            switch self {
            case .session: 5 * 3600
            case .weekly: 7 * 24 * 3600
            case .monthly: nil
            }
        }

        var name: String {
            switch self {
            case .session: "session"
            case .weekly: "week"
            case .monthly: "month"
            }
        }
    }

    package let id: String
    let kind: Kind
    /// The model a limit of its own applies to, such as "Fable"; nil for the plan's limits.
    package let model: String?
    /// From 0 to 100.
    let usedPercent: Double
    package let resetsAt: Date?
    /// A pending check can survive a missing date. Never used to forecast
    /// usage or to show an unconfirmed reset as a reported one.
    fileprivate(set) var scheduledReset: Date?
    /// The window's length: 5 hours for a session, a week for a week, and
    /// the calendar month before the reset for a month, unless the CLI says otherwise.
    let duration: TimeInterval?

    /// Such as "Session" or "Week".
    package var period: String { kind.name.capitalized }
    /// Such as "Session", "Week", or "Fable week" for one model's limit.
    package var label: String { model.map { "\($0) \(kind.name)" } ?? period }
    /// The label inside a sentence: "session", "week" or "Fable week".
    package var phrase: String { model.map { "\($0) \(kind.name)" } ?? kind.name }
    /// The phrase with a session's length in hours: "5-hour session".
    package var longPhrase: String {
        guard kind == .session, let duration, let hours = Int(exactly: duration / 3600) else { return phrase }
        return [model, "\(hours)-hour session"].compactMap(\.self).joined(separator: " ")
    }

    init(id: String, kind: Kind, model: String? = nil, usedPercent: Double, resetsAt: Date?, duration: TimeInterval? = nil) {
        self.id = id
        self.kind = kind
        self.model = model
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
        self.scheduledReset = resetsAt
        self.duration = duration ?? kind.usualDuration ?? resetsAt.flatMap(Self.monthBefore)
    }

    /// The length of the calendar month before `reset`, in UTC, where the
    /// providers' months turn: February before a reset on March 1.
    private static func monthBefore(_ reset: Date) -> TimeInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(byAdding: .month, value: -1, to: reset).map { reset.timeIntervalSince($0) }
    }

    /// How far the deadline of one window can move between CLI replies.
    static let resetDrift: TimeInterval = 60

    /// The share of a window that must go by before a forecast means more than noise.
    static let forecastStart = 0.2
    /// The share of a window a forecast must leave before the reset, so a
    /// limit that would run out just before it does not warn.
    static let forecastMargin = 0.1

    /// How far into the window `date` is, and when the limit runs out if use
    /// goes on at the pace it had at `measuredAt`, when the percent was read:
    /// using only this reading and the time since the window started.
    package func pace(at date: Date, measuredAt: Date? = nil) -> Pace? {
        guard let resetsAt, let duration, duration > 0, resetsAt > date else { return nil }
        let start = resetsAt.addingTimeInterval(-duration)
        let elapsed = min(max(date.timeIntervalSince(start) / duration, 0), 1)
        let measured = measuredAt ?? date
        guard measured.timeIntervalSince(start) >= duration * Self.forecastStart, usedPercent > 0, usedPercent < 100 else {
            return Pace(elapsed: elapsed, runsOutAt: nil)
        }
        // Percents per second.
        let rate = usedPercent / measured.timeIntervalSince(start)
        let runsOutAt = measured.addingTimeInterval((100 - usedPercent) / rate)
        return Pace(elapsed: elapsed, runsOutAt: runsOutAt > date && runsOutAt < resetsAt.addingTimeInterval(-duration * Self.forecastMargin) ? runsOutAt : nil)
    }

    /// How the window stands at `date`: critical once used up; warn at
    /// `nearLimit` percent or when it runs out before the reset at the pace
    /// it had at `measuredAt`.
    package func level(at date: Date, measuredAt: Date, nearLimit: Double) -> Level {
        let percent = percent(at: date)
        if percent >= 100 { return .critical }
        return percent >= nearLimit || pace(at: date, measuredAt: measuredAt)?.runsOutAt != nil ? .warn : .normal
    }

    package enum Level: Sendable {
        case normal, warn, critical
    }

    func hasEstimatedReset(at date: Date) -> Bool {
        usedPercent > 0 && resetsAt.map { $0 <= date } == true
    }

    /// True when the window has no use and no reset ahead: a limit not started yet.
    package func isUnused(at date: Date) -> Bool {
        percent(at: date) == 0 && (resetsAt.map { $0 <= date } ?? true)
    }

    /// The percent used at `date`: 0 once the window has reset, since the
    /// CLIs report nothing new until the next use.
    package func percent(at date: Date) -> Double {
        if let resetsAt, resetsAt <= date { return 0 }
        return usedPercent
    }
}

/// Where a window stands against an even pace.
package struct Pace: Hashable, Sendable {
    /// The share of the window gone by, from 0 to 1.
    package let elapsed: Double
    /// When the limit runs out at the pace so far, if that is ahead and before it resets.
    package let runsOutAt: Date?
}

/// Limit resets the provider granted, which the person can spend to empty a limit early.
package struct FreeResets: Hashable, Sendable {
    struct Grant: Hashable, Sendable {
        let count: Int
        let endsAt: Date?
    }

    private let grants: [Grant]

    /// The resets of `grants`, or nil when none is left.
    init?(_ grants: [Grant], at now: Date) {
        self.grants = grants
        guard left(at: now) != nil else { return nil }
    }

    /// The resets not expired at `date`, and when the first of them expires,
    /// or nil when none is left. A reading kept after a failed refresh loses
    /// its grants as they expire.
    package func left(at date: Date) -> (count: Int, firstEndsAt: Date?)? {
        let live = grants.filter { $0.count > 0 && ($0.endsAt.map { $0 > date } ?? true) }
        guard !live.isEmpty else { return nil }
        return (live.reduce(0) { $0 + $1.count }, live.compactMap(\.endsAt).min())
    }
}

/// The plan limits of one signed-in account.
package struct AccountUsage: Hashable, Sendable, Identifiable {
    /// Stable across refreshes: the provider and the provider's account id.
    package let id: String
    package let provider: Provider
    /// The account's email, or its config folder's name.
    package private(set) var name: String
    /// Its config folder's name, such as "Claude Code · work", which names
    /// it where an email must not show.
    private(set) var folderName: String
    fileprivate var needsNeutralLabel: Bool
    package let plan: String?
    package fileprivate(set) var windows: [UsageWindow]
    package let freeResets: FreeResets?
    /// The extra usage spent this month, while it is on.
    package let extraUsage: ExtraUsage?
    package let checkedAt: Date

    init(
        provider: Provider, accountID: String, name: String, folderName: String, plan: String?, windows: [UsageWindow], freeResets: FreeResets? = nil,
        extraUsage: ExtraUsage? = nil, checkedAt: Date
    ) {
        self.id = Self.id(provider: provider, accountID: accountID)
        self.provider = provider
        self.name = name
        self.needsNeutralLabel = folderName.contains("@")
        self.folderName = folderName.contains("@") ? provider.displayName : folderName
        self.plan = plan
        self.windows = windows.enumerated()
            .sorted { ($0.element.kind, $0.offset) < ($1.element.kind, $1.offset) }
            .map(\.element)
        self.freeResets = freeResets
        self.extraUsage = extraUsage
        self.checkedAt = checkedAt
    }

    static func id(provider: Provider, accountID: String) -> ID {
        "\(provider.rawValue):\(accountID)"
    }

    /// This reading as `folder` shows it, though `original`, a folder signed
    /// in to the same account, read it: under `folder`'s own name.
    func read(through folder: ConfigFolder, insteadOf original: ConfigFolder) -> AccountUsage {
        var usage = self
        usage.needsNeutralLabel = folder.displayName.contains("@")
        usage.folderName = folder.displayName.contains("@") ? provider.displayName : folder.displayName
        if name == original.accountName { usage.name = folder.accountName }
        return usage
    }

    package static func alias(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("@"), !trimmed.contains(where: \.isNewline) else { return nil }
        return String(trimmed.prefix(32))
    }

    /// A safe label for this reading, without changing its identity or config path.
    func labeled(_ label: String, replacingName: Bool) -> AccountUsage {
        var copy = self
        copy.needsNeutralLabel = false
        copy.folderName = "\(provider.displayName) · \(label)"
        if replacingName { copy.name = label }
        return copy
    }

    /// The account's email, or its config folder's name while emails are
    /// hidden, as on a shared screen.
    package func shownName(hidingEmail: Bool) -> String {
        hidingEmail && name.contains("@") ? folderName : name
    }

    /// The shown name with its tool, as in a list of every tool's accounts:
    /// "a@example.com · Claude Code", or "Claude Code · work" while emails
    /// are hidden, as a folder's name already tells the tool.
    package func nameWithTool(hidingEmail: Bool) -> String {
        let shown = shownName(hidingEmail: hidingEmail)
        let tool = provider.displayName
        return shown == tool || shown.hasPrefix("\(tool) · ") ? shown : "\(shown) · \(tool)"
    }

    /// The account's limits as text to paste: its folder, email and plan,
    /// then a line for each limit, then its extra usage.
    package func summary(at date: Date, shown: PercentShown, hidingEmail: Bool, stale: Bool = false) -> String {
        let name = shownName(hidingEmail: hidingEmail)
        let title = (name.contains("@") ? "\(folderName) · \(name)" : folderName) + (plan.map { " (\($0))" } ?? "")
        let limits = windows.map { window in
            let reset = window.resetsAt.flatMap { $0 > date ? ", resets \(TimeText.reset($0, now: date))" : nil } ?? ""
            return "\(window.label): \(shown.text(window.percent(at: date))) \(shown.rawValue)\(reset)"
        }
        let age = freshnessNote(at: date, stale: stale)
        return ([title] + [age].compactMap(\.self) + limits + [extraUsage?.text()].compactMap(\.self)).joined(separator: "\n")
    }

    /// True when a limit shows a warning: used up, used to `nearLimit`
    /// percent, or running out before it resets at the pace so far.
    package func needsCare(at date: Date, nearLimit: Double) -> Bool {
        windows.contains { $0.level(at: date, measuredAt: checkedAt, nearLimit: nearLimit) != .normal }
    }

    /// The windows of the models with more than one limit of their own,
    /// under the model's name. A model with one limit shows in `ungrouped`
    /// as "Fable week".
    package var windowGroups: (ungrouped: [UsageWindow], groups: [(model: String, windows: [UsageWindow])]) {
        let models = windows.compactMap(\.model)
        let grouped = models.reduce(into: [String]()) { grouped, model in
            if !grouped.contains(model), models.count(where: { $0 == model }) > 1 { grouped.append(model) }
        }
        return (
            windows.filter { !grouped.contains($0.model ?? "") },
            grouped.map { model in (model, windows.filter { $0.model == model }) }
        )
    }

    /// A model-specific limit does not block the rest of a plan.
    package var gaugeWindows: [UsageWindow] {
        let plan = windows.filter { $0.model == nil }
        return plan.isEmpty ? windows : plan
    }

    func nextResetCheck(delay: TimeInterval) -> Date? {
        windows.compactMap { window -> Date? in
            guard window.usedPercent > 0, let date = window.scheduledReset else { return nil }
            let check = date.addingTimeInterval(delay)
            return check > checkedAt ? check : nil
        }.min()
    }

    package func freshnessNote(at date: Date, stale: Bool) -> String? {
        let inferred = windows.contains { $0.hasEstimatedReset(at: date) }
        let age = "Last read \(TimeText.ago(checkedAt, now: date))"
        if inferred { return "\(age). Reset estimated. Waiting for the new window." }
        return stale ? age : nil
    }

    /// The fullest longer limit and the fullest session limit at `date`,
    /// each from 0 to 1 as `shown`; 0 for a kind the account does not have.
    package func rings(at date: Date, shown: PercentShown) -> (outer: Double, inner: Double) {
        let fullest = { (isSession: Bool) in
            gaugeWindows.filter { ($0.kind == .session) == isSession }.map { $0.percent(at: date) }.max().map(shown.fraction) ?? 0
        }
        return (fullest(false), fullest(true))
    }
}

/// Usage paid past the plan's limits, from a monthly budget. It never stops
/// the person, so it is not a limit.
package struct ExtraUsage: Hashable, Sendable {
    /// Absent when the CLI reports spending without a budget.
    let percent: Double?
    /// What was spent and the budget, when the CLI tells them in money.
    let spent: Decimal?
    let budget: Decimal?
    let currency: String?

    init(percent: Double?, spent: Decimal? = nil, budget: Decimal? = nil, currency: String? = nil) {
        self.percent = percent.flatMap { $0.isFinite ? min(max($0, 0), 100) : nil }
        self.spent = spent
        self.budget = budget
        self.currency = currency
    }

    /// "Extra usage: €10.00 of €40.00 this month", or "Extra usage: 25% of
    /// this month's budget spent" without amounts.
    package func text(locale: Locale = .current) -> String {
        "Extra usage: \(amountText(locale: locale))"
    }

    /// "€10.00 of €40.00 this month", or "25% of this month's budget spent".
    func amountText(locale: Locale = .current) -> String {
        guard let spent, let currency else {
            return percent.map { "\(PercentShown.used.text($0)) of this month's budget spent" } ?? "Budget unavailable"
        }
        let style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
        guard let budget else { return "\(spent.formatted(style)) this month" }
        return "\(spent.formatted(style)) of \(budget.formatted(style)) this month"
    }
}

/// The fullest window of an account.
package struct AccountGauge: Hashable, Sendable {
    package let account: AccountUsage
    package let window: UsageWindow
    package let percent: Double

    /// When the window comes back, while it is used up at `date`.
    package func backAt(_ date: Date) -> Date? {
        percent >= 100 ? window.resetsAt.flatMap { $0 > date ? $0 : nil } : nil
    }

    /// What the menu bar shows: the percent as `shown`, or the time until
    /// the reset once the limit is used up, such as "1h 12m".
    package func menuBarText(at date: Date, shown: PercentShown) -> String {
        let amount = backAt(date).map { TimeText.countdown($0, now: date) } ?? shown.text(percent)
        guard let model = window.model, !model.isEmpty else { return amount }
        let label = model.count > 8 ? "\(model.prefix(7))…" : model
        return "\(label) \(amount)"
    }
}

extension Array where Element == AccountUsage {
    /// Carry forward only a pending deadline for the same account and limit.
    /// The new reading supplies all percentages and all forecast inputs.
    package func keepingPendingResets(from previous: [AccountUsage]) -> [AccountUsage] {
        map { account in
            guard let before = previous.first(where: { $0.id == account.id }) else { return account }
            var current = account
            for index in current.windows.indices {
                let window = current.windows[index]
                guard window.resetsAt == nil, window.usedPercent > 0,
                    let old = before.windows.first(where: { $0.id == window.id && $0.kind == window.kind && $0.model == window.model }),
                    let deadline = old.scheduledReset, deadline > current.checkedAt
                else { continue }
                current.windows[index].scheduledReset = deadline
            }
            return current
        }
    }

    /// Each account's fullest window, of two used up the one that resets
    /// later, which holds the account back longer: the `pinned` account
    /// first, then the fullest, so the menu bar shows the account closest to
    /// its limit. A pinned account not read now leaves the fullest first.
    package func gauges(at date: Date, pinned: AccountUsage.ID? = nil) -> [AccountGauge] {
        let rank = { (gauge: AccountGauge) in (gauge.percent, gauge.backAt(date) ?? .distantPast) }
        return compactMap { account in
            account.gaugeWindows
                .map { AccountGauge(account: account, window: $0, percent: $0.percent(at: date)) }
                .max { rank($0) < rank($1) }
        }
        .sorted { ($0.account.id == pinned ? 1 : 0, $0.percent) > ($1.account.id == pinned ? 1 : 0, $1.percent) }
    }

    /// The account to use while `account` is used up: of the others with
    /// 1% or more of the plan left, one of the same tool first, then the
    /// one with the most left.
    package func withMostRoom(besides account: AccountUsage, at date: Date) -> AccountGauge? {
        gauges(at: date)
            .filter { $0.account.id != account.id && $0.percent <= 99 && !$0.account.gaugeWindows.contains(where: { $0.hasEstimatedReset(at: date) }) }
            .min { ($0.account.provider == account.provider ? 0 : 1, $0.percent) < ($1.account.provider == account.provider ? 0 : 1, $1.percent) }
    }

    /// Aliases are local. Keep addresses out of alerts even with privacy mode off.
    package func labeled(aliases: [String: String]) -> [AccountUsage] {
        let named = map { account in
            guard let alias = aliases[account.id].flatMap(AccountUsage.alias) else { return account }
            return account.labeled(alias, replacingName: true)
        }
        let groups = Dictionary(grouping: named, by: \.folderName)
        // Reserve literal labels first, including aliases like "Account 1".
        var taken = Set(groups.keys)
        var numbered: [String: String] = [:]
        for key in groups.keys.sorted() {
            guard let group = groups[key], group.count > 1 || group.first?.needsNeutralLabel == true else { continue }
            var number = 0
            for account in group.sorted(by: { $0.id < $1.id }) {
                let tool = account.provider.displayName
                let base = key == tool ? "Account" : String(key.split(separator: " · ").last ?? "")
                var label: String
                repeat {
                    number += 1
                    label = "\(base) \(number)"
                } while !taken.insert("\(tool) · \(label)").inserted
                numbered[account.id] = label
            }
        }
        return named.map { account in
            guard let label = numbered[account.id] else { return account }
            return account.labeled(label, replacingName: !account.name.contains("@"))
        }
    }

    /// Two letters that tell each account beside its percent in the menu
    /// bar: the start of its folder's name, "Wo" for "Claude Code · work"
    /// and "Co" for "Codex". Where two would read the same, the name's first
    /// and last letters, "W1" and "W2", else the start of each tool's name.
    package var tags: [String] {
        let names = map { $0.folderName.split(separator: " · ").last.map(String.init) ?? $0.folderName }
        var tags = names.map { String($0.prefix(2)).capitalized }
        for alternate in [names.map { "\($0.prefix(1))\($0.suffix(1))".capitalized }, map { String($0.provider.displayName.prefix(2)) }] {
            let counts = Dictionary(grouping: tags, by: { $0 })
            for i in indices where (counts[tags[i]]?.count ?? 0) > 1 { tags[i] = alternate[i] }
        }
        var taken = Set<String>()
        for i in indices.sorted(by: { self[$0].id < self[$1].id }) {
            var number = 1
            while !taken.insert(tags[i]).inserted {
                tags[i] = "\(self[i].provider.displayName.prefix(1))\(number)"
                number += 1
            }
        }
        return tags
    }

    /// The soonest reset after `date` of a window with use, when the
    /// percents shown drop to 0.
    package func nextReset(after date: Date) -> Date? {
        flatMap(\.windows).filter { $0.usedPercent > 0 }.compactMap(\.resetsAt).filter { $0 > date }.min()
    }
}

/// What the percents show: the share used, or the share left.
package enum PercentShown: String, CaseIterable, Sendable {
    case used, left

    /// `usedPercent` as shown, from 0 to 100.
    package func value(_ usedPercent: Double) -> Double {
        self == .used ? usedPercent : 100 - usedPercent
    }

    /// `usedPercent` as shown, rounded: "38%".
    package func text(_ usedPercent: Double) -> String {
        let amount = value(usedPercent)
        if amount > 99 && amount < 100 { return ">99%" }
        if amount > 0 && amount < 1 { return "<1%" }
        return "\(Int(amount.rounded()))%"
    }

    /// `usedPercent` as shown, from 0 to 1.
    package func fraction(_ usedPercent: Double) -> Double {
        value(usedPercent) / 100
    }
}
