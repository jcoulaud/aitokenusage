import Foundation
import Testing

@testable import AITokenUsageCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func account(_ id: String, _ windows: [(UsageWindow.Kind, Double, TimeInterval?)], checkedAt: Date = now) -> AccountUsage {
    AccountUsage(
        provider: .claude, accountID: id, name: "\(id)@example.com", folderName: "Claude Code · \(id)", plan: "Max 5x",
        windows: windows.enumerated().map { index, window in
            UsageWindow(id: "w\(index)", kind: window.0, usedPercent: window.1, resetsAt: window.2.map { now.addingTimeInterval($0) })
        },
        checkedAt: checkedAt)
}

private func modelWindow(_ id: String, model: String, kind: UsageWindow.Kind = .weekly, used: Double = 0) -> UsageWindow {
    UsageWindow(id: id, kind: kind, model: model, usedPercent: used, resetsAt: now.addingTimeInterval(3600))
}

@Suite struct UsageWindowTests {
    @Test func clampsPercents() {
        #expect(UsageWindow(id: "w", kind: .session, usedPercent: 140, resetsAt: nil).usedPercent == 100)
    }

    @Test func namesModelLimitsWithTheModelAsSent() {
        let window = modelWindow("m", model: "Fable")
        #expect(window.label == "Fable week")
        #expect(window.phrase == "Fable week")
        #expect(UsageWindow(id: "w", kind: .session, usedPercent: 0, resetsAt: nil).phrase == "session")
        #expect(UsageWindow(id: "w", kind: .session, usedPercent: 0, resetsAt: nil).longPhrase == "5-hour session")
        #expect(UsageWindow(id: "w", kind: .session, model: "Gemini", usedPercent: 0, resetsAt: nil, duration: 86_400).longPhrase == "Gemini 24-hour session")
        #expect(window.longPhrase == "Fable week")
    }

    @Test func listsTheShortestWindowsFirst() {
        let usage = account("a", [(.monthly, 1, nil), (.weekly, 2, nil), (.session, 3, nil), (.weekly, 4, nil)])
        #expect(usage.windows.map(\.id) == ["w2", "w1", "w3", "w0"])
    }

    @Test func tellsALimitNotStartedYet() {
        #expect(UsageWindow(id: "w", kind: .session, usedPercent: 0, resetsAt: nil).isUnused(at: now))
        #expect(UsageWindow(id: "w", kind: .session, usedPercent: 40, resetsAt: now.addingTimeInterval(-1)).isUnused(at: now))
        #expect(!UsageWindow(id: "w", kind: .session, usedPercent: 0, resetsAt: now.addingTimeInterval(60)).isUnused(at: now))
        #expect(!UsageWindow(id: "w", kind: .session, usedPercent: 1, resetsAt: nil).isUnused(at: now))
    }

    @Test func groupsTheModelsWithSeveralLimits() {
        let windows = [
            UsageWindow(id: "s", kind: .session, usedPercent: 0, resetsAt: nil), modelWindow("f", model: "Fable"),
            modelWindow("g1", model: "Gemini", kind: .session), modelWindow("g2", model: "Gemini"),
        ]
        let groups = AccountUsage(provider: .claude, accountID: "a", name: "a", folderName: "a", plan: nil, windows: windows, checkedAt: now).windowGroups
        #expect(groups.ungrouped.map(\.id) == ["s", "f"])
        #expect(groups.groups.map(\.model) == ["Gemini"])
        #expect(groups.groups.first?.windows.map(\.id) == ["g1", "g2"])
    }

    @Test func fillsNoRingForALimitTheAccountLacks() {
        let monthly = account("a", [(.monthly, 30, 3600)])
        #expect(monthly.rings(at: now, shown: .left) == (outer: 0.7, inner: 0))
        #expect(monthly.rings(at: now, shown: .used) == (outer: 0.3, inner: 0))
    }

    @Test func showsPercentsUsedOrLeft() {
        #expect(PercentShown.used.value(30) == 30)
        #expect(PercentShown.left.value(30) == 70)
        #expect(PercentShown.left.fraction(30) == 0.7)
    }
}

@Suite struct GaugeTests {
    @Test func ordersAccountsByTheirFullestWindow() {
        let accounts = [account("a", [(.session, 30, 3600), (.weekly, 50, 86400)]), account("b", [(.session, 80, 3600)])]
        let gauges = accounts.gauges(at: now)
        #expect(gauges.map(\.account.id) == ["claude:b", "claude:a"])
        #expect(gauges.map(\.percent) == [80, 50])
    }

    @Test func showsTheTimeUntilAUsedUpLimitComesBack() {
        let accounts = [account("a", [(.session, 100, 72 * 60)]), account("b", [(.session, 40, 3600)]), account("c", [(.weekly, 100, nil)])]
        let gauges = accounts.gauges(at: now, pinned: "claude:a")
        #expect(gauges.map { $0.menuBarText(at: now, shown: .left) } == ["1h 12m", "0%", "60%"])
        #expect(gauges.map { $0.backAt(now) } == [now.addingTimeInterval(72 * 60), nil, nil])
    }

    @Test func tagsAnAccountByItsFolder() {
        let codex = { (folder: String) in
            AccountUsage(provider: .codex, accountID: folder, name: "c", folderName: folder, plan: nil, windows: [], checkedAt: now)
        }
        #expect([account("work", []), codex("Codex")].tags == ["Wo", "Co"])
        // Two names that start alike tell their ends, and two folders named alike their tools.
        #expect([account("work1", []), account("work2", []), account("personal", [])].tags == ["W1", "W2", "Pe"])
        #expect([account("work", []), codex("Codex · work")].tags == ["Cl", "Co"])
    }

    @Test func countsDownToTheLaterOfTwoUsedUpLimits() {
        let gauge = [account("a", [(.session, 100, 3600), (.weekly, 100, 86_400)])].gauges(at: now).first
        #expect(gauge?.backAt(now) == now.addingTimeInterval(86_400))
        // Under 100%, two limits as full show the shorter one, as before.
        #expect([account("a", [(.session, 40, 3600), (.weekly, 40, 86_400)])].gauges(at: now).first?.window.kind == .session)
    }

    @Test func putsThePinnedAccountFirst() {
        let accounts = [account("a", [(.session, 30, 3600)]), account("b", [(.session, 80, 3600)]), account("c", [(.session, 50, 3600)])]
        #expect(accounts.gauges(at: now, pinned: "claude:a").map(\.account.id) == ["claude:a", "claude:b", "claude:c"])
        #expect(accounts.gauges(at: now, pinned: "claude:gone").map(\.account.id) == ["claude:b", "claude:c", "claude:a"])
    }

    @Test func countsAResetWindowAsEmpty() {
        let gauges = [account("a", [(.session, 95, -60), (.weekly, 40, 3600)])].gauges(at: now)
        #expect(gauges.first?.window.kind == .weekly)
    }

    @Test func refreshesAtTheNextResetOfAWindowInUse() {
        let accounts = [account("a", [(.session, 10, 7200), (.weekly, 0, 3600), (.session, 95, -60)]), account("b", [(.weekly, 5, 5400)])]
        #expect(accounts.nextReset(after: now) == now.addingTimeInterval(5400))
        #expect([account("a", [(.weekly, 0, 3600)])].nextReset(after: now) == nil)
    }
}

@Suite struct FreeResetsTests {
    @Test func countsOnlyLiveFreeResets() throws {
        let grants = [(2, now.addingTimeInterval(86400)), (1, now.addingTimeInterval(-60)), (0, nil), (1, nil)].map {
            FreeResets.Grant(count: $0.0, endsAt: $0.1)
        }
        let resets = try #require(FreeResets(grants, at: now))
        #expect(resets.left(at: now)?.count == 3)
        #expect(resets.left(at: now)?.firstEndsAt == now.addingTimeInterval(86400))
        #expect(resets.left(at: now.addingTimeInterval(2 * 86400))?.count == 1)
        #expect(FreeResets([FreeResets.Grant(count: 1, endsAt: now.addingTimeInterval(-60))], at: now) == nil)
    }
}

@Suite struct TimestampTests {
    private func date(_ json: String) throws -> Date? {
        try JSONDecoder().decode([Timestamp].self, from: Data("[\(json)]".utf8))[0].date
    }

    @Test func readsTextAndSeconds() throws {
        #expect(try date(#""2026-12-06T22:59:59.844851+00:00""#) == Date(timeIntervalSince1970: 1_796_597_999))
        #expect(try date("1799184980") == Date(timeIntervalSince1970: 1_799_184_980))
    }

    @Test func dropsTimesOutOfRange() throws {
        #expect(try date("1e20") == nil)
        #expect(try date("0") == nil)
        #expect(try date(#""1970-01-01T00:00:00Z""#) == nil)
        #expect(try date(#""9999-01-01T00:00:00Z""#) == nil)
    }
}

@Suite struct UsageAlertTests {
    @Test func warnsBeforeAMostlyUnusedWeeklyReset() {
        let alerts = UsageAlert.unused(
            for: [account("a", [(.session, 10, 3600), (.weekly, 30, 6 * 3600), (.weekly, 80, 6 * 3600), (.monthly, 10, 48 * 3600)])],
            at: now, hoursBeforeReset: 12, maxUsedPercent: 50)
        #expect(alerts.count == 1)
        #expect(alerts.first?.id == "claude:a|w1|\(Int(now.timeIntervalSince1970) + 6 * 3600)|unused")
        #expect(alerts.first?.title == "Claude Code · a (Max 5x): 70% of the week is unused")
        #expect(alerts.first?.title.contains("example.com") == false)
        let withModel = AccountUsage(
            provider: .claude, accountID: "b", name: "b", folderName: "b", plan: nil, windows: [modelWindow("m", model: "Fable")], checkedAt: now)
        #expect(UsageAlert.unused(for: [withModel], at: now, hoursBeforeReset: 12, maxUsedPercent: 50).isEmpty)
    }

    @Test func staysQuietAfterTheReset() {
        #expect(UsageAlert.unused(for: [account("a", [(.weekly, 0, -60)])], at: now, hoursBeforeReset: 12, maxUsedPercent: 50).isEmpty)
    }

    @Test func warnsNearTheLimitAndAtIt() {
        let alerts = UsageAlert.nearLimit(for: [account("a", [(.session, 85, 3600), (.weekly, 100, 86400), (.weekly, 50, 86400)])], at: now, percent: 80)
        #expect(alerts.map(\.title) == ["Claude Code · a: 85% of the session is used", "Claude Code · a: the week limit is used up"])
        #expect(alerts.map { $0.id.hasSuffix("|near") } == [true, false])
        #expect(alerts.first?.expiresAt == now.addingTimeInterval(3600))
    }

    @Test func keepsTheModelNameInTitles() {
        let account = AccountUsage(
            provider: .claude, accountID: "a", name: "a", folderName: "Claude Code", plan: nil, windows: [modelWindow("m", model: "Fable", used: 90)],
            checkedAt: now)
        #expect(UsageAlert.nearLimit(for: [account], at: now, percent: 80).map(\.title) == ["Claude Code: 90% of the Fable week is used"])
    }

    @Test func tellsWhenANearlyUsedLimitResets() {
        let previous = [account("a", [(.session, 90, -60), (.weekly, 40, -60), (.weekly, 95, 3600)], checkedAt: now.addingTimeInterval(-120))]
        let alerts = UsageAlert.reset(previous: previous, fresh: [account("a", [(.session, 90, -60)])], at: now, percent: 80)
        #expect(alerts.map(\.title) == ["Claude Code · a: the session limit reset"])
    }

    /// A reading taken after the reset still shows the old window; it is not a new reset.
    @Test func tellsAResetOnlyOnceAndOnlyFromAFreshReading() {
        let before = [account("a", [(.session, 90, -60)], checkedAt: now.addingTimeInterval(-120))]
        let after = [account("a", [(.session, 90, -60)], checkedAt: now.addingTimeInterval(-30))]
        #expect(UsageAlert.reset(previous: after, fresh: after, at: now, percent: 80).isEmpty)
        #expect(UsageAlert.reset(previous: before, fresh: [], at: now, percent: 80).isEmpty)
    }

    @Test func warnsWhenAWeekRunsOutADayEarly() {
        // 70% used 3.5 days into the week: it runs out at 5 days, 2 days before the reset.
        let early = account("a", [(.weekly, 70, 3.5 * 86_400), (.session, 99, 3600)])
        let alerts = UsageAlert.fastPace(for: [early], at: now)
        #expect(alerts.map(\.title) == ["Claude Code · a: the week is running out early"])
        #expect(alerts.first?.id.hasSuffix("|pace") == true)
        // 55% runs out at 6.4 days, less than a day before the reset.
        #expect(UsageAlert.fastPace(for: [account("a", [(.weekly, 55, 3.5 * 86_400)])], at: now).isEmpty)
        // 50% after 3 days runs out a day early exactly.
        #expect(UsageAlert.fastPace(for: [account("a", [(.weekly, 50, 4 * 86_400)])], at: now).count == 1)
        // A model's own week counts too.
        let gemini = AccountUsage(
            provider: .antigravity, accountID: "g", name: "Antigravity", folderName: "Antigravity", plan: nil,
            windows: [UsageWindow(id: "g", kind: .weekly, model: "Gemini", usedPercent: 70, resetsAt: now.addingTimeInterval(3.5 * 86_400))],
            checkedAt: now)
        #expect(UsageAlert.fastPace(for: [gemini], at: now).count == 1)
    }

    @Test func alertsOnlyForTheLimitsOfItsScope() {
        let accounts = [account("a", [(.session, 85, 3600), (.weekly, 90, 86400)])]
        #expect(UsageAlert.nearLimit(for: accounts, at: now, percent: 80, scope: .sessions).map(\.title) == ["Claude Code · a: 85% of the session is used"])
        #expect(UsageAlert.nearLimit(for: accounts, at: now, percent: 80, scope: .longer).map(\.title) == ["Claude Code · a: 90% of the week is used"])
        let previous = [account("a", [(.session, 90, -60), (.weekly, 95, -60)], checkedAt: now.addingTimeInterval(-120))]
        let resets = UsageAlert.reset(
            previous: previous, fresh: [account("a", [(.session, 90, -60), (.weekly, 95, -60)])], at: now, percent: 80, scope: .longer)
        #expect(resets.map(\.title) == ["Claude Code · a: the week limit reset"])
    }

    @Test func warnsOnceAStepWhenExtraUsageIsSpent() {
        let extra = { (percent: Double) in
            AccountUsage(
                provider: .claude, accountID: "a", name: "a", folderName: "Claude Code", plan: nil, windows: [],
                extraUsage: ExtraUsage(percent: percent, spent: Decimal(percent) * 40 / 100, budget: 40, currency: "EUR"), checkedAt: now)
        }
        #expect(UsageAlert.extraUsage(for: [extra(0)], at: now, percent: 80).isEmpty)
        let alerts = [3, 85, 100].map { UsageAlert.extraUsage(for: [extra($0)], at: now, percent: 80).first }
        #expect(
            alerts.map { $0?.title } == [
                "Claude Code: extra usage started", "Claude Code: 85% of the extra usage budget is spent",
                "Claude Code: the extra usage budget is used up",
            ])
        // One id per step of the month, remembered until the month ends: now is in January 2027.
        #expect(Set(alerts.map { $0?.id }).count == 3)
        // A later step covers the earlier ones, so a higher alert share never tells the start again.
        #expect(alerts.map { $0?.covers.count } == [0, 1, 2])
        #expect(alerts[2]?.covers.first == alerts[0]?.id)
        // A reading from before the month turned tells nothing about the new month.
        #expect(UsageAlert.extraUsage(for: [extra(50)], at: now.addingTimeInterval(20 * 86_400), percent: 80).isEmpty)
        #expect(alerts.first??.id == "claude:a|extra|1798761600|started")
        #expect(alerts.first??.expiresAt == Date(timeIntervalSince1970: 1_801_440_000))
        #expect(alerts.first??.body.hasPrefix("Use past the plan's limits is now paid: ") == true)
    }

    @Test func warnsBeforeAFreeResetExpires() throws {
        let resets = try #require(FreeResets([FreeResets.Grant(count: 2, endsAt: now.addingTimeInterval(6 * 3600))], at: now))
        let usage = AccountUsage(
            provider: .claude, accountID: "a", name: "a", folderName: "Claude Code", plan: nil, windows: [], freeResets: resets, checkedAt: now)
        #expect(UsageAlert.freeResets(for: [usage], at: now, hoursBefore: 12).map(\.title) == ["Claude Code: a free reset expires soon"])
        #expect(UsageAlert.freeResets(for: [usage], at: now, hoursBefore: 4).isEmpty)
        #expect(UsageAlert.freeResets(for: [usage], at: now.addingTimeInterval(7 * 3600), hoursBefore: 12).isEmpty)
    }

    @Test func namesAnAlertWithoutTrappingOnAFarReset() {
        let far = AccountUsage(
            provider: .claude, accountID: "a", name: "a", folderName: "a", plan: nil,
            windows: [UsageWindow(id: "w", kind: .session, usedPercent: 90, resetsAt: Date(timeIntervalSince1970: 1e20))], checkedAt: now)
        #expect(UsageAlert.nearLimit(for: [far], at: now, percent: 80).first?.id == "claude:a|w|0|near")
    }
}

@Suite struct PaceTests {
    private func window(used: Double, hoursLeft: Double) -> UsageWindow {
        UsageWindow(id: "w", kind: .session, usedPercent: used, resetsAt: now.addingTimeInterval(hoursLeft * 3600))
    }

    @Test func placesTheTickAtTheTimeGoneBy() throws {
        #expect(try #require(window(used: 10, hoursLeft: 4).pace(at: now)).elapsed == 0.2)
        // A month an hour before its reset is almost gone; one with no reset time has no pace.
        #expect(try #require(UsageWindow(id: "m", kind: .monthly, usedPercent: 10, resetsAt: now.addingTimeInterval(3600)).pace(at: now)).elapsed > 0.99)
        #expect(UsageWindow(id: "m", kind: .monthly, usedPercent: 10, resetsAt: nil).pace(at: now) == nil)
    }

    @Test func forecastsTheRunOutOnlyBeforeTheReset() {
        // 60% in the first 2 of 5 hours: 100% after 3h20m, before the reset at 5h.
        #expect(window(used: 60, hoursLeft: 3).pace(at: now)?.runsOutAt == now.addingTimeInterval(4 * 3600 / 3))
        #expect(window(used: 30, hoursLeft: 3).pace(at: now)?.runsOutAt == nil)
        // Too early in the window to tell.
        #expect(window(used: 30, hoursLeft: 4.2).pace(at: now)?.runsOutAt == nil)
        // 42% two hours in runs out at 4h46m, too close to the reset at 5h to warn.
        #expect(window(used: 42, hoursLeft: 3).pace(at: now)?.runsOutAt == nil)
    }

    /// A monthly limit lasts the calendar month before its reset.
    @Test(arguments: [("2026-03-01T00:00:00Z", 28.0), ("2026-02-01T00:00:00Z", 31.0), ("2026-05-01T00:00:00Z", 30.0), ("2026-04-01T12:00:00Z", 31.0)])
    func measuresAMonthByTheCalendar(reset: String, days: Double) throws {
        let resetsAt = try #require(ISO8601DateFormatter().date(from: reset))
        #expect(UsageWindow(id: "m", kind: .monthly, usedPercent: 10, resetsAt: resetsAt).duration == days * 86_400)
        #expect(UsageWindow(id: "m", kind: .monthly, usedPercent: 10, resetsAt: nil).duration == nil)
    }

    @Test func needsCareWhenALimitIsUsedUpOrRunsOut() {
        #expect(!account("a", [(.session, 30, 3 * 3600)]).needsCare(at: now, nearLimit: 100))
        #expect(account("a", [(.session, 60, 3 * 3600)]).needsCare(at: now, nearLimit: 100))
        #expect(account("a", [(.weekly, 100, nil)]).needsCare(at: now, nearLimit: 100))
    }

    @Test func needsCareFromTheNearLimitPercent() {
        #expect(account("a", [(.weekly, 85, 6 * 24 * 3600)]).needsCare(at: now, nearLimit: 80))
        #expect(!account("a", [(.weekly, 85, 6 * 24 * 3600)]).needsCare(at: now, nearLimit: 90))
    }

    @Test func levelsAWindowByItsUseAndPace() {
        let level = { (used: Double, nearLimit: Double) in
            account("a", [(.session, used, 3 * 3600)]).windows[0].level(at: now, measuredAt: now, nearLimit: nearLimit)
        }
        #expect(level(30, 80) == .normal)
        #expect(level(30, 25) == .warn)
        #expect(level(60, 80) == .warn)
        #expect(level(100, 80) == .critical)
    }

    @Test func showsAPercentUsedOrLeft() {
        #expect(PercentShown.used.text(37.6) == "38%")
        #expect(PercentShown.left.text(37.6) == "62%")
    }

    @Test func forecastsFromTheCurrentReadingAlone() {
        let steady = window(used: 40, hoursLeft: 3)
        #expect(steady.pace(at: now)?.runsOutAt == nil)
        let fast = window(used: 60, hoursLeft: 3)
        #expect(fast.pace(at: now)?.runsOutAt == now.addingTimeInterval(4 * 3600 / 3))
        // Waiting for the clock cannot make a reading taken too early reliable.
        #expect(fast.pace(at: now, measuredAt: now.addingTimeInterval(-3900))?.runsOutAt == nil)
    }

    @Test func dropsAForecastThatHasPassed() {
        // Read at 60% two hours in: the forecast said 3h20m, and it is now 4h in.
        let window = window(used: 60, hoursLeft: 1)
        #expect(window.pace(at: now, measuredAt: now.addingTimeInterval(-2 * 3600))?.runsOutAt == nil)
    }
}

@Suite struct RefreshPolicyTests {
    @Test func refreshesOftenOnlyWhileACLIIsInUse() {
        let policy = RefreshPolicy()
        #expect(policy.interval(lastActivity: nil, now: now) == policy.idleInterval)
        #expect(policy.interval(lastActivity: now.addingTimeInterval(-60), now: now) == policy.activeInterval)
        #expect(policy.interval(lastActivity: now.addingTimeInterval(-policy.activityWindow), now: now) == policy.idleInterval)
    }

    @Test func retriesSoonAfterAFailedRead() {
        let policy = RefreshPolicy()
        #expect([1, 2, 3, 5, 100, 5000].map { policy.interval(lastActivity: nil, failedRefreshes: $0, now: now) } == [60, 120, 240, 900, 900, 900])
        #expect(policy.interval(lastActivity: now, failedRefreshes: 3, now: now) == policy.activeInterval)
    }

    @Test func readsEachToolAtItsOwnPace() {
        let policy = RefreshPolicy()
        let active = now.addingTimeInterval(policy.activeInterval)
        let idle = now.addingTimeInterval(policy.idleInterval)
        #expect(policy.due([.claude: active, .codex: idle], at: active) == [.claude])
        // Reads due within a minute of each other share a refresh.
        #expect(policy.due([.claude: active, .codex: active.addingTimeInterval(50)], at: active) == [.claude, .codex])
    }
}

@Suite struct ServiceStatusTests {
    @Test(arguments: [("none", ServiceStatus.Severity.operational), ("minor", .minor), ("major", .major), ("critical", .major), ("maintenance", .maintenance)])
    func readsTheIndicator(indicator: String, severity: ServiceStatus.Severity) throws {
        let data = Data(#"{"page":{"id":"x"},"status":{"indicator":"\#(indicator)","description":"Something"}}"#.utf8)
        let status = try ServiceStatus.parse(data, provider: .claude, page: URL(filePath: "/"))
        #expect(status.severity == severity)
        #expect(status.summary == "Something")
    }
}

@Suite struct ToolStatusTests {
    @Test(arguments: [
        (ToolStatus.State.off, false), (.notInstalled, false), (.ready(accounts: 1, problem: nil), false), (.ready(accounts: 1, problem: "x"), true),
        (.signedOut, true), (.missingCLI, true), (.tooOld(version: "1"), true), (.failing("x"), true),
    ])
    func asksForAStepOnlyFromAToolThatIsThere(state: ToolStatus.State, needsAttention: Bool) {
        #expect(ToolStatus(provider: .codex, state: state).needsAttention == needsAttention)
    }

    @Test func offersTheNextStep() {
        let action = { (state: ToolStatus.State) in ToolStatus(provider: .codex, state: state).action?.title }
        #expect(action(.signedOut) == "Sign in")
        #expect(action(.missingCLI) == "Locate…")
        #expect(action(.notInstalled) == "Setup Guide ↗")
        #expect(action(.tooOld(version: "1")) == "Update Guide ↗")
        #expect(action(.ready(accounts: 1, problem: "x")) == "Retry")
        #expect(action(.ready(accounts: 1, problem: nil)) == nil)
        #expect(ToolStatus(provider: .codex, state: .signedOut).summary == "Signed out. Sign in once in your browser.")
        #expect(ToolStatus(provider: .antigravity, state: .signedOut).action == .copy("agy"))
        #expect(ToolStatus(provider: .antigravity, state: .signedOut).summary == "Signed out. Run `agy` in Terminal.")
        #expect(
            ToolStatus(provider: .antigravity, state: .tooOld(version: "1.5.20")).summary
                == "Version 1.5.20 can’t report usage. Update to 1.5.22 or later.")
        let bundledCodex = ToolStatus(
            provider: .codex, state: .signedOut,
            executable: ResolvedExecutable(url: URL(filePath: "/Applications/Codex.app/Contents/Resources/codex"), source: .bundled))
        #expect(bundledCodex.summary == "Signed out. Sign in once in your browser.")
        #expect(bundledCodex.action == .signIn(fallbackCommand: "'/Applications/Codex.app/Contents/Resources/codex' login"))
        let bundledClaude = ToolStatus(
            provider: .claude, state: .signedOut,
            executable: ResolvedExecutable(
                url: URL(filePath: "/Users/me/Library/Application Support/Claude/claude-code/2.1/hash/claude.app/Contents/MacOS/claude"),
                source: .bundled))
        #expect(bundledClaude.summary == "Claude Desktop and Claude Code use separate sign-ins. Continue in your browser once.")
        #expect(
            bundledClaude.action
                == .signIn(
                    fallbackCommand:
                        "'/Users/me/Library/Application Support/Claude/claude-code/2.1/hash/claude.app/Contents/MacOS/claude' auth login"))
        let workFolder = ConfigFolder(provider: .codex, url: URL(filePath: "/Users/me/.codex_work"), isDefault: false)
        let scoped = ToolStatus(provider: .codex, state: .signedOut, signInFolder: workFolder)
        #expect(scoped.action == .signIn(fallbackCommand: "CODEX_HOME='/Users/me/.codex_work' codex login"))
        let ambiguous = ToolStatus(provider: .codex, state: .signedOut, hasAmbiguousSignInFolders: true)
        #expect(ambiguous.summary == "Signed out. Sign in to the folder you want in Terminal.")
        #expect(ambiguous.action == .copy("codex login"))
    }
}

@Suite struct SummaryTests {
    @Test func copiesTheLimitsAsText() {
        let summary = account("a", [(.session, 24, 3600), (.weekly, 86, nil)]).summary(at: now, shown: .used, hidingEmail: false)
        let lines = summary.split(separator: "\n")
        #expect(lines.first == "Claude Code · a · a@example.com (Max 5x)")
        #expect(lines[1].hasPrefix("Session: 24% used, resets "))
        #expect(lines[2] == "Week: 86% used")
    }

    @Test func hidesTheEmailWhenAsked() {
        let account = account("a", [(.session, 24, 3600)])
        #expect(account.shownName(hidingEmail: false) == "a@example.com")
        #expect(account.shownName(hidingEmail: true) == "Claude Code · a")
        #expect(account.nameWithTool(hidingEmail: false) == "a@example.com · Claude Code")
        #expect(account.nameWithTool(hidingEmail: true) == "Claude Code · a")
        #expect(account.summary(at: now, shown: .left, hidingEmail: true).hasPrefix("Claude Code · a (Max 5x)\nSession: 76% left"))
    }
}

@Suite struct TimeTextTests {
    @Test func countsDownToAReset() {
        #expect(TimeText.countdown(now.addingTimeInterval(30), now: now) == "<1m")
        #expect(TimeText.countdown(now.addingTimeInterval(18 * 60), now: now) == "18m")
        #expect(TimeText.countdown(now.addingTimeInterval(2 * 3600 + 41 * 60), now: now) == "2h 41m")
        #expect(TimeText.countdown(now.addingTimeInterval(3 * 86_400 + 4 * 3600 + 60), now: now) == "3d 4h")
    }

    @Test func tellsHowLongAgo() {
        #expect(TimeText.ago(now.addingTimeInterval(-30), now: now) == "just now")
        #expect(TimeText.ago(now.addingTimeInterval(-4 * 60), now: now) == "4 min ago")
        #expect(TimeText.ago(now.addingTimeInterval(-2 * 3600), now: now) == "2 h ago")
        #expect(TimeText.ago(now.addingTimeInterval(-47 * 3600), now: now) == "47 h ago")
        #expect(TimeText.ago(now.addingTimeInterval(-3 * 86_400), now: now) == "3 days ago")
    }

    @Test func countsFreeResets() throws {
        let ends = now.addingTimeInterval(3600)
        let resets = try #require(FreeResets([FreeResets.Grant(count: 2, endsAt: ends)], at: now))
        #expect(TimeText.freeResets(resets, now: now) == "2 free resets, first expires \(TimeText.reset(ends, now: now))")
        let one = try #require(FreeResets([FreeResets.Grant(count: 1, endsAt: nil)], at: now))
        #expect(TimeText.freeResets(one, now: now) == "1 free reset")
    }
}

@Suite struct RefreshScheduleTests {
    @Test func aSlowToolCannotConsumeTheResetCheck() {
        let reading = account("work", [(.session, 91, 3)])
        let slow = now.addingTimeInterval(4)
        var schedule = RefreshSchedule()
        schedule.update(requested: [.claude, .antigravity], off: [.codex], accounts: [reading], fresh: [reading.id], failed: [], at: slow)
        #expect(schedule.earliest == now.addingTimeInterval(18))
        #expect(schedule.due(at: slow).isEmpty)
        #expect(schedule.due(at: now.addingTimeInterval(18)) == [.claude])
        #expect(UsageAlert.reset(previous: [reading], fresh: [reading], at: slow, percent: 80).isEmpty)
        #expect(reading.freshnessNote(at: slow, stale: false)?.contains("estimated") == true)
        #expect(reading.summary(at: slow, shown: .left, hidingEmail: true).contains("estimated"))

        // A refresh just before the grace period ends can still get the old window.
        let early = account("work", [(.session, 91, 3)], checkedAt: slow)
        #expect(early.freshnessNote(at: slow, stale: false)?.contains("estimated") == true)
        schedule.update(requested: [.claude], off: [.codex], accounts: [early], fresh: [early.id], failed: [], at: slow)
        #expect(schedule.earliest == now.addingTimeInterval(18))
        let later = now.addingTimeInterval(19)
        let current = account("work", [(.session, 3, 3600)], checkedAt: later)
        schedule.update(requested: [.claude], off: [.codex], accounts: [current], fresh: [current.id], failed: [], at: later)
        #expect(schedule.due(at: later).isEmpty)
        #expect(current.freshnessNote(at: later, stale: false) == nil)
        #expect(UsageAlert.reset(previous: [reading], fresh: [current], at: later, percent: 80).map(\.body) == ["97% is left now."])
    }

    @Test func aFailedEarlyRefreshKeepsTheResetCheck() {
        var schedule = RefreshSchedule()
        let reading = account("work", [(.session, 90, 30)])
        let check = now.addingTimeInterval(45)
        schedule.update(requested: [.claude], off: [], accounts: [reading], fresh: [reading.id], failed: [], at: now)
        schedule.update(requested: [.claude], off: [], accounts: [reading], fresh: [], failed: [.claude], at: now.addingTimeInterval(10))
        #expect(schedule.earliest == check)
        schedule.update(requested: [.claude], off: [], accounts: [reading], fresh: [], failed: [.claude], at: check)
        #expect(schedule.earliest == check.addingTimeInterval(120))
    }

    @Test func preservesOverdueChecksAcrossOtherReadsAndBacksOffOnFailure() {
        var schedule = RefreshSchedule()
        let reading = account("work", [(.session, 91, 3)])
        let end = now.addingTimeInterval(40)
        schedule.update(requested: [.claude], off: [], accounts: [reading], fresh: [reading.id], failed: [], at: end)
        schedule.update(requested: [.codex], off: [], accounts: [reading], fresh: [], failed: [], at: end)
        #expect(schedule.due(at: end) == [.claude])
        schedule.update(requested: [.claude], off: [], accounts: [reading], fresh: [], failed: [.claude], at: end)
        #expect(schedule.earliest == end.addingTimeInterval(60))
        #expect(schedule.due(at: end).isEmpty)
        #expect(reading.summary(at: end, shown: .used, hidingEmail: true, stale: true).contains("Last read"))
        let retry = end.addingTimeInterval(60)
        schedule.update(requested: [.claude], off: [], accounts: [reading], fresh: [], failed: [.claude], at: retry)
        #expect(schedule.earliest == retry.addingTimeInterval(120))
        schedule.update(requested: [.claude], off: [.claude], accounts: [], fresh: [], failed: [], at: retry)
        #expect(schedule.earliest == end.addingTimeInterval(900))
        schedule.active(.codex, at: retry)
        #expect(schedule.earliest == end.addingTimeInterval(120))
        schedule.wake(at: retry)
        #expect(schedule.due(at: retry) == [.codex])
    }
}

@Suite struct DisplayTests {
    @Test func keepsModelWarningsSeparateFromPlanLimits() throws {
        let plan = UsageWindow(id: "plan", kind: .weekly, usedPercent: 10, resetsAt: now.addingTimeInterval(3600))
        let model = modelWindow("preview", model: "Preview", used: 100)
        let reading = { (windows: [UsageWindow]) in
            AccountUsage(provider: .codex, accountID: "work", name: "work", folderName: "Codex · work", plan: nil, windows: windows, checkedAt: now)
        }
        let mixed = reading([model, plan])
        let expired = UsageWindow(id: "old", kind: .weekly, model: "Fable", usedPercent: 90, resetsAt: now.addingTimeInterval(-30))
        let available = reading([expired, plan])
        #expect(available.freshnessNote(at: now, stale: false) != nil)
        #expect(mixed.needsCare(at: now, nearLimit: 80))
        #expect(mixed.rings(at: now, shown: .used).outer == 0.1)
        #expect([mixed].gauges(at: now).first?.menuBarText(at: now, shown: .used) == "10%")
        #expect(mixed.windowGroups.ungrouped.count == 2)
        let only = try #require([reading([model])].gauges(at: now).first)
        #expect(only.window.label == "Preview week")
        #expect(only.backAt(now) != nil)
        #expect(only.menuBarText(at: now, shown: .used) == "Preview 1h 0m")
    }

    @Test func keepsTheLastFractionDistinctFromZero() {
        let reading = account("work", [(.session, 99.6, 200)])
        #expect([reading].gauges(at: now).first?.menuBarText(at: now, shown: .used) == ">99%")
        #expect(reading.summary(at: now, shown: .left, hidingEmail: true).contains("<1% left"))
        #expect(PercentShown.left.text(100) == "0%")
        #expect(PercentShown.used.text(0.1) == "<1%")
        #expect(PercentShown.used.text(100) == "100%")
        #expect(reading.freshnessNote(at: now, stale: false) == nil)
        #expect(reading.freshnessNote(at: now.addingTimeInterval(120), stale: true) == "Last read 2 min ago")
    }

    @Test func keepsPrivateLabelsDistinctAndStableAcrossReadOrder() throws {
        let raw = ["b", "a", "c"].map { id in
            AccountUsage(
                provider: .codex, accountID: id, name: "alex@example.org", folderName: "Codex · alex@example.org", plan: nil,
                windows: [UsageWindow(id: "w", kind: .session, usedPercent: 85, resetsAt: nil)], checkedAt: now)
        }
        let named = raw.labeled(aliases: ["codex:b": "  Work  ", "codex:c": "person@example.org"])
        #expect(named[0].shownName(hidingEmail: false) == "Work")
        #expect(named[1].shownName(hidingEmail: true) == "Codex · Account 1")
        #expect(named[2].shownName(hidingEmail: true) == "Codex · Account 2")
        #expect(named.allSatisfy { !$0.summary(at: now, shown: .used, hidingEmail: true).contains("@") })
        #expect(UsageAlert.nearLimit(for: named, at: now, percent: 80).allSatisfy { !$0.title.contains("@") })
        let same = raw.labeled(aliases: Dictionary(uniqueKeysWithValues: raw.map { ($0.id, "Work") }))
        let reserved = raw.labeled(aliases: ["codex:b": "Account 1"])
        #expect(Set(reserved.map(\.folderName)).count == 3)
        #expect(Set(same.tags).count == 3)
        #expect(same.tags == Array(Array(same.reversed()).tags.reversed()))
        #expect(AccountUsage.alias(String(repeating: "A", count: 40))?.count == 32)
    }

    @Test func outagesSurviveTwoMissedPollsAndClearOnRecovery() throws {
        let page = try #require(Provider.claude.statusPage)
        let incident = ServiceStatus(provider: .claude, severity: .major, summary: "Outage", page: page)
        let ok = ServiceStatus(provider: .claude, severity: .operational, summary: "OK", page: page)
        var history = StatusHistory()
        #expect(history.update(providers: [.claude], results: [.claude: incident], at: now) == [incident])
        let cached = history.update(providers: [.claude], results: [:], at: now.addingTimeInterval(600))
        #expect(cached.first?.severity == .major)
        #expect(cached.first?.summary.contains("last checked") == true)
        #expect(history.update(providers: [.claude], results: [:], at: now.addingTimeInterval(900)).first?.severity == .unknown)
        #expect(history.update(providers: [.claude], results: [.claude: ok], at: now.addingTimeInterval(901)).isEmpty)
        #expect(history.update(providers: [.claude], results: [:], at: now.addingTimeInterval(902)).isEmpty)
        #expect(history.update(providers: [.claude], results: [:], at: now.addingTimeInterval(1600)).first?.severity == .unknown)
        history.restrict(to: [])
        #expect(history.update(providers: [.antigravity], results: [:], at: now).isEmpty)
    }
}
