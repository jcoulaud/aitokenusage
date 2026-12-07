import Foundation
import Testing

@testable import AITokenUsageCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func account(_ id: String, _ windows: [(UsageWindow.Kind, Double, TimeInterval?)]) -> AccountUsage {
    AccountUsage(
        provider: .claude, accountID: id, name: "\(id)@example.com", folderName: "Claude Code · \(id)", plan: "Max 5x",
        windows: windows.enumerated().map { index, window in
            UsageWindow(id: "w\(index)", kind: window.0, usedPercent: window.1, resetsAt: window.2.map { now.addingTimeInterval($0) })
        },
        checkedAt: now)
}

@Suite struct GaugeTests {
    @Test func ordersAccountsByTheirFullestWindow() {
        let accounts = [account("a", [(.session, 30, 3600), (.weekly, 50, 86400)]), account("b", [(.session, 80, 3600)])]
        let gauges = accounts.gauges(at: now)
        #expect(gauges.map(\.account.id) == ["claude:b", "claude:a"])
        #expect(gauges.map(\.percent) == [80, 50])
    }

    @Test func countsAResetWindowAsEmpty() {
        let gauges = [account("a", [(.session, 95, -60), (.weekly, 40, 3600)])].gauges(at: now)
        #expect(gauges.first?.window.kind == .weekly)
    }

    @Test func clampsPercents() {
        #expect(UsageWindow(id: "w", kind: .session, usedPercent: 140, resetsAt: nil).usedPercent == 100)
    }

    @Test func labelsModelLimits() {
        #expect(UsageWindow(id: "w", kind: .weekly, model: "Fable", usedPercent: 0, resetsAt: nil).label == "Fable week")
    }

    @Test func countsOnlyLiveFreeResets() throws {
        let resets = try #require(FreeResets([(2, now.addingTimeInterval(86400)), (1, now.addingTimeInterval(-60)), (0, nil), (1, nil)], at: now))
        #expect(resets.left(at: now)?.count == 3)
        #expect(resets.left(at: now)?.firstEndsAt == now.addingTimeInterval(86400))
        #expect(resets.left(at: now.addingTimeInterval(2 * 86400))?.count == 1)
        #expect(FreeResets([(1, now.addingTimeInterval(-60))], at: now) == nil)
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
        #expect(alerts.first?.body.contains("example.com") == false)
        let model = UsageWindow(id: "m", kind: .weekly, model: "Fable", usedPercent: 0, resetsAt: now.addingTimeInterval(3600))
        let withModel = AccountUsage(provider: .claude, accountID: "b", name: "b", folderName: "b", plan: nil, windows: [model], checkedAt: now)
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

    @Test func tellsWhenANearlyUsedLimitResets() {
        let previous = [account("a", [(.session, 90, -60), (.weekly, 40, -60), (.weekly, 95, 3600)])]
        let alerts = UsageAlert.reset(for: previous, at: now, percent: 80)
        #expect(alerts.map(\.title) == ["Claude Code · a: the session limit reset"])
    }
}

@Suite struct PaceTests {
    private func window(used: Double, hoursLeft: Double) -> UsageWindow {
        UsageWindow(id: "w", kind: .session, usedPercent: used, resetsAt: now.addingTimeInterval(hoursLeft * 3600))
    }

    @Test func placesTheTickAtTheTimeGoneBy() throws {
        #expect(try #require(window(used: 10, hoursLeft: 4).pace(at: now)).elapsed == 0.2)
        #expect(UsageWindow(id: "m", kind: .monthly, usedPercent: 10, resetsAt: now.addingTimeInterval(3600)).pace(at: now) == nil)
    }

    @Test func forecastsTheRunOutOnlyBeforeTheReset() {
        // 60% in the first 2 of 5 hours: 100% after 3h20m, before the reset at 5h.
        #expect(window(used: 60, hoursLeft: 3).pace(at: now)?.runsOutAt == now.addingTimeInterval(4 * 3600 / 3))
        #expect(window(used: 30, hoursLeft: 3).pace(at: now)?.runsOutAt == nil)
        // Too early in the window to tell.
        #expect(window(used: 30, hoursLeft: 4.8).pace(at: now)?.runsOutAt == nil)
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
        #expect([1, 2, 3, 5, 100].map { policy.interval(lastActivity: nil, failedRefreshes: $0, now: now) } == [60, 120, 240, 900, 900])
        #expect(policy.interval(lastActivity: now, failedRefreshes: 3, now: now) == policy.activeInterval)
    }
}

@Suite struct ServiceStatusTests {
    @Test(arguments: [("none", ServiceStatus.Severity.operational), ("minor", .minor), ("major", .major), ("critical", .major), ("maintenance", .maintenance)])
    func readsTheIndicator(indicator: String, severity: ServiceStatus.Severity) throws {
        let data = Data(#"{"page":{"id":"x"},"status":{"indicator":"\#(indicator)","description":"Something"}}"#.utf8)
        let status = try ServiceStatus.parse(data, provider: .claude, page: URL(string: "https://status.claude.com")!)
        #expect(status.severity == severity)
        #expect(status.summary == "Something")
    }
}
