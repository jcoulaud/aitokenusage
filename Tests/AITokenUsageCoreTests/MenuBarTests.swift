import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct MenuBarTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func account(_ name: String, _ amount: Double, provider: Provider = .claude) -> AccountUsage {
        AccountUsage(
            provider: provider, accountID: name, name: "private@example.com", folderName: "\(provider.displayName) · \(name)", plan: nil,
            windows: [UsageWindow(id: "week", kind: .weekly, usedPercent: amount, resetsAt: now.addingTimeInterval(60))], checkedAt: now)
    }

    @Test func singleKeepsThePinAndTheRunnerUp() {
        let work = account("work", 10)
        let items = [work, account("home", 90), account("lab", 50)].menuBarItems(at: now, layout: .single, pinned: work.id)
        #expect(items.map(\.id) == [.single])
        #expect(items.first?.gauges.map(\.percent) == [10, 90])
    }

    @Test func toolsIgnoreTheSinglePinAndKeepTheirIdentityWhenUsageChanges() {
        let work = account("work", 10)
        let codex = account("work", 45, provider: .codex)
        let items = [work, account("home", 90), codex].menuBarItems(at: now, layout: .tool, pinned: work.id)
        #expect(items.map(\.id) == [.tool(.claude), .tool(.codex)])
        #expect(items.flatMap(\.gauges).map(\.percent) == [90, 45])
        let changed = [work, account("home", 5), codex].menuBarItems(at: now, layout: .tool)
        #expect(changed.map(\.id) == items.map(\.id))
        #expect(changed.first?.gauges.first?.account.id == work.id)
        #expect([work, codex].menuBarItems(at: now, layout: .tool, hiddenTools: [.claude]).map(\.id) == [.tool(.codex)])
    }

    @Test func accountItemsUseSafeInitialsAndStayInAccountOrder() {
        let work = account("work", 10)
        let home = account("home", 90)
        let codex = account("work", 45, provider: .codex)
        let items = [work, home, codex].menuBarItems(at: now, layout: .account)
        #expect(items.map(\.id) == [.account(work.id), .account(home.id), .account(codex.id)])
        #expect(items.map(\.tag) == ["W", "H", nil])
        let filtered = [work, home].menuBarItems(at: now, layout: .account, hiddenAccounts: [home.id])
        #expect(filtered.map(\.id) == [.account(work.id)])
        #expect(filtered.first?.tag == "W")
    }

    @Test func matchingInitialsStayDistinctEvenWithoutPercentages() {
        let accounts = [account("work", 10), account("weekend", 40), account("work2", 30)]
        let tags = accounts.menuBarItems(at: now, layout: .account).compactMap(\.tag)
        #expect(Set(tags).count == 3)
        #expect(tags.allSatisfy { !$0.contains("@") })
    }

    @Test func noReadingsOrAllHiddenKeepAnEmptyLauncher() {
        let work = account("work", 10)
        let items = [work].menuBarItems(at: now, layout: .account, hiddenAccounts: [work.id])
        #expect(items.map(\.id) == [.single])
        #expect(items.first?.gauges.isEmpty == true)
        #expect([AccountUsage]().menuBarItems(at: now, layout: .tool).map(\.id) == [.single])
    }
}
