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

    @Test func warningsFollowTheirToolOrUseTheFirstIconWhenItIsMissing() {
        let issue = ServiceStatus(provider: .codex, severity: .major, summary: "Outage", page: URL(filePath: "/"))
        let accounts = [account("work", 10), account("home", 90, provider: .codex), account("lab", 45, provider: .antigravity)]
        let shown = accounts.menuBarDisplays(at: now, layout: .tool, visibleOutages: [issue], attentionTools: [.codex])
        #expect(shown.map(\.hasOutage) == [false, true, false])
        #expect(shown.map(\.needsAttention) == [false, true, false])
        let hidden = accounts.menuBarDisplays(at: now, layout: .tool, hiddenTools: [.codex], visibleOutages: [issue], attentionTools: [.codex])
        #expect(hidden.map(\.hasOutage) == [true, false])
        #expect(hidden.map(\.needsAttention) == [true, false])
        #expect(hidden.first?.summary.contains("Codex: Outage") == true)
        let missing = [accounts[0]].menuBarDisplays(at: now, layout: .account, attentionTools: [.codex])
        #expect(missing.first?.needsAttention == true)
        #expect(missing.first?.summary.contains("Codex needs a step") == true)
    }

    @Test func toolButtonIncludesAllVisibleToolsAndKeepsItsPosition() throws {
        let accounts = [account("work", 31), account("lab", 100, provider: .codex), account("home", 45, provider: .antigravity)]
        let tools = accounts.menuBarDisplays(at: now, layout: .tool, hidesEmails: true)
        #expect(tools.buttons.count == 1)
        let button = try #require(tools.buttons.first)
        #expect(button.id == .shared)
        #expect(button.focus == nil)
        #expect(button.displays.map(\.provider) == [.claude, .codex, .antigravity])
        #expect(button.summary == tools.map(\.summary).joined(separator: "\n"))
        #expect(!button.summary.contains("@"))
        #expect(button.ticks)

        let icons = accounts.menuBarDisplays(at: now, layout: .tool, hiddenTools: [.claude, .codex], lineCount: 0).buttons
        #expect(icons.map(\.id) == [button.id])
        #expect(icons.first?.focus == nil)
        #expect(icons.first?.displays.map(\.lines) == [[]])
        #expect(icons.first?.summary.contains("Codex") == false)
        #expect(icons.first?.ticks == false)
    }

    @Test func onlyAccountButtonsFocusAnAccount() {
        let work = account("work", 31)
        let home = account("home", 90)
        let accounts = [work, home]
        let tool = accounts.menuBarDisplays(at: now, layout: .tool, percentShown: .left)
        #expect(tool.buttons.first?.focus == nil)
        #expect(tool.first?.lines == ["10%"])
        #expect(tool.first?.percentUsed == 90)
        let icons = accounts.menuBarDisplays(at: now, layout: .account, lineCount: 0, hidesEmails: true, availableUpdate: "1.0")
        #expect(icons.map(\.lines) == [["W"], ["H"]])
        #expect(icons.buttons.map(\.focus) == [work.id, home.id])
        #expect(icons.map(\.needsAttention) == [true, false])
        #expect(icons.allSatisfy { !$0.summary.contains("@") })
    }

    @Test func toolIconsKeepTheModelNameInTheTooltip() {
        let reset = now.addingTimeInterval(3600)
        func antigravity(_ used: Double) -> AccountUsage {
            AccountUsage(
                provider: .antigravity, accountID: "agy", name: "Antigravity", folderName: "Antigravity", plan: nil,
                windows: [UsageWindow(id: "gemini", kind: .session, model: "Gemini", usedPercent: used, resetsAt: reset)], checkedAt: now)
        }
        let accounts = [antigravity(34)]
        for layout in [MenuBarLayout.tool, .account, .single] {
            let item = accounts.menuBarDisplays(at: now, layout: layout, showsToolIcon: layout == .single).first
            #expect(item?.provider == .antigravity)
            #expect(item?.lines == ["34%"])
            #expect(item?.summary.contains("Gemini") == true)
        }
        #expect(accounts.menuBarDisplays(at: now, layout: .tool, percentShown: .left).first?.lines == ["66%"])
        #expect(accounts.menuBarDisplays(at: now, layout: .tool, lineCount: 0).first?.lines == [])
        #expect([antigravity(100)].menuBarDisplays(at: now, layout: .tool).first?.lines == ["1h 0m"])
        #expect(accounts.menuBarDisplays(at: now, layout: .single).first?.lines == ["Gemini 34%"])
    }

    @Test func oneIconKeepsTheRingsByDefaultAndSupportsToolSymbolsWithAnyLineCount() {
        let accounts = [account("home", 23), account("work", 86, provider: .codex)]
        let standard = accounts.menuBarDisplays(at: now, layout: .single)
        #expect(standard.first?.provider == nil)
        #expect(standard.first?.lines == ["86%"])
        for count in 0...2 {
            let displays = accounts.menuBarDisplays(at: now, layout: .single, lineCount: count, showsToolIcon: true)
            #expect(displays.first?.provider == .codex)
            #expect(displays.first?.lines.count == count)
            #expect(displays.buttons.map(\.id) == [.shared])
            #expect(displays.buttons.first?.focus == nil)
        }
    }
}
