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

@Suite struct UnusedQuotaAlertTests {
    @Test func warnsBeforeAMostlyUnusedWeeklyReset() {
        let alerts = UnusedQuotaAlert.due(
            for: [account("a", [(.session, 10, 3600), (.weekly, 30, 6 * 3600), (.weekly, 80, 6 * 3600), (.monthly, 10, 48 * 3600)])],
            at: now, hoursBeforeReset: 12, maxUsedPercent: 50)
        let model = UsageWindow(id: "m", kind: .weekly, model: "Fable", usedPercent: 0, resetsAt: now.addingTimeInterval(3600))
        let withModel = AccountUsage(provider: .claude, accountID: "b", name: "b", folderName: "b", plan: nil, windows: [model], checkedAt: now)
        #expect(UnusedQuotaAlert.due(for: [withModel], at: now, hoursBeforeReset: 12, maxUsedPercent: 50).isEmpty)
        #expect(alerts.count == 1)
        #expect(alerts.first?.id == "claude:a|w1|\(Int(now.timeIntervalSince1970) + 6 * 3600)")
        #expect(alerts.first?.title == "Claude Code · a (Max 5x): 70% of the week is unused")
        #expect(alerts.first?.body.contains("example.com") == false)
    }

    @Test func staysQuietAfterTheReset() {
        #expect(UnusedQuotaAlert.due(for: [account("a", [(.weekly, 0, -60)])], at: now, hoursBeforeReset: 12, maxUsedPercent: 50).isEmpty)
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
        let status = try ServiceStatus.parse(data, provider: .claude)
        #expect(status.severity == severity)
        #expect(status.summary == "Something")
    }
}
