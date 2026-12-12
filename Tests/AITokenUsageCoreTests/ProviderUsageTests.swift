import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct ProviderUsageTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func account(_ name: String, _ windows: [UsageWindow], provider: Provider = .codex, resets: FreeResets? = nil) -> AccountUsage {
        AccountUsage(
            provider: provider, accountID: name, name: "\(name)@example.org", folderName: "\(provider.displayName) · \(name)", plan: nil, windows: windows,
            freeResets: resets, checkedAt: now)
    }

    private func session(_ used: Double, reset: TimeInterval? = 3600, model: String? = nil) -> UsageWindow {
        UsageWindow(id: "session", kind: .session, model: model, usedPercent: used, resetsAt: reset.map { now.addingTimeInterval($0) })
    }

    @Test func groupsVisibleAccountsByToolInListOrder() throws {
        let work = account("work", [session(50)])
        let other = account("other", [session(20)], provider: .claude)
        let home = account("home", [session(100)])
        let groups = [work, other, home].byProvider(at: now, stale: [:])
        #expect(groups.map(\.provider) == [.claude, .codex])
        #expect(groups.first?.usedPercent == 20)
        let summary = try #require(groups.last)
        #expect(summary.accounts.map(\.id) == [work.id, home.id])
        #expect(summary.status == "1 of 2 available")
        #expect(summary.usedPercent == 75)
        #expect([AccountUsage]().byProvider(at: now, stale: [:]).isEmpty)
    }

    @Test func givesEachAccountOneVoteUsingItsTightestPlanLimit() throws {
        let week = UsageWindow(id: "week", kind: .weekly, usedPercent: 40, resetsAt: nil)
        let work = account("work", [session(100, model: "Preview"), session(11), week])
        let home = account("home", [session(100)])
        let studio = account("studio", [session(8), week])
        let spare = account("spare", [session(10)])
        let summary = try #require([work, home, studio, spare].byProvider(at: now, stale: [:]).first)
        #expect(summary.status == "3 of 4 available")
        #expect(summary.usedPercent == 47.5)
        #expect(summary.amount(shown: .left) == "53% left")
        #expect(summary.amount(shown: .used) == "48% used")
    }

    @Test func usesModelLimitsWhenThereIsNoPlanLimit() throws {
        let models = account("agy", [session(60, model: "Gemini"), session(99.8, model: "Other")], provider: .antigravity)
        let summary = try #require([models].byProvider(at: now, stale: [:]).first)
        #expect(summary.amount(shown: .left) == "<1% left")
        #expect(summary.available == 1)
    }

    @Test func namesTheFullModelWithoutBlockingTheWholeAccount() throws {
        let models = account("agy", [session(60, model: "Gemini"), session(100, model: "Other")], provider: .antigravity)
        let summary = try #require([models].byProvider(at: now, stale: [:]).first)
        #expect(summary.status == "Other session")
        #expect(summary.backAt == nil)
    }

    @Test func keepsAnActiveWeeklyBlockAfterAnEstimatedSessionReset() throws {
        let week = UsageWindow(id: "week", kind: .weekly, usedPercent: 100, resetsAt: now.addingTimeInterval(7200))
        let reading = account("work", [session(100, reset: 0), week])
        let summary = try #require([reading].byProvider(at: now, stale: [:]).first)
        #expect(summary.amount(shown: .left) == "≈0% left")
        #expect(summary.status == "Limit reached")
        #expect(summary.backAt == week.resetsAt)
    }

    @Test func excludesStaleReadingsButIncludesEstimatedResets() throws {
        let old = account("old", [session(0)])
        let pending = account("pending", [session(100, reset: 0)])
        let other = account("other", [session(89)])
        let stale = [old.id: "Timeout"]
        let summary = try #require([old, pending, other].byProvider(at: now, stale: stale).first)
        #expect(summary.status == "2 of 3 available · 1 unknown")
        #expect(summary.amount(shown: .left) == "≈56% left")
        let unknown = try #require([old].byProvider(at: now, stale: stale).first)
        #expect(unknown.usedPercent == nil)
        #expect(unknown.amount(shown: .used) == "Unknown")
        #expect(unknown.backAt == nil)
    }

    @Test func countsUnexpiredFreeResetsOnlyFromFreshAccounts() throws {
        let grants = FreeResets([.init(count: 2, endsAt: nil), .init(count: 1, endsAt: now.addingTimeInterval(30))], at: now)
        let accounts = ["work", "studio", "other"].map { account($0, [session(50)], resets: grants) }
        let stale = [accounts[0].id: "Timeout"]
        #expect(accounts.byProvider(at: now, stale: stale).first?.resetText == "6 confirmed free resets")
        #expect(accounts.byProvider(at: now, stale: [:]).first?.resetText == "9 free resets")
        #expect(accounts.byProvider(at: now.addingTimeInterval(30), stale: stale).first?.resetText == "4 confirmed free resets")
    }

    @Test func waitsForAllBlockingWindowsBeforeShowingAnAccountAsBack() throws {
        let week = UsageWindow(id: "week", kind: .weekly, usedPercent: 100, resetsAt: now.addingTimeInterval(7200))
        let soon = account("soon", [session(100, reset: 5400)])
        let later = account("later", [session(100), week])
        let missing = account("missing", [session(100, reset: nil), week])
        let summary = try #require([soon, later, missing].byProvider(at: now, stale: [:]).first)
        #expect(summary.status == "0 of 3 available")
        #expect(summary.backAt == now.addingTimeInterval(5400))
        let incomplete = try #require([later, missing].byProvider(at: now, stale: [later.id: "Timeout"]).first)
        #expect(incomplete.backAt == nil)
    }
}
