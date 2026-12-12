import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct AlertSelectionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let settings = AlertSettings(
        nearLimit: true, reset: true, extraUsage: true, pace: false, unused: false, freeResets: false, percent: 80,
        scope: .all, hoursBeforeReset: 12, maxUsedPercent: 50)

    private func reading(
        _ percent: Double, _ reset: TimeInterval?, id: String = "a", window: String = "s", label: String = "Work",
        provider: Provider = .claude, checked: TimeInterval = 0
    ) -> AccountUsage {
        AccountUsage(
            provider: provider, accountID: id, name: "hidden@example.org", folderName: label, plan: nil,
            windows: [UsageWindow(id: window, kind: .session, usedPercent: percent, resetsAt: reset.map(now.addingTimeInterval))],
            checkedAt: now.addingTimeInterval(checked))
    }

    private func due(
        _ account: AccountUsage, previous: [AccountUsage] = [], choices: AlertSettings? = nil, after: TimeInterval = 0, sent: inout [String: Date]
    ) -> [UsageAlert] {
        UsageAlert.due(previous: previous, fresh: [account], others: [], at: now.addingTimeInterval(after), settings: choices ?? settings, sent: &sent)
    }

    @Test func matchesTheCurrentLimitBeforeAnnouncingAReset() {
        let old = [reading(96, -10, label: "Old", checked: -60)]
        var sent: [String: Date] = [:]
        #expect(due(reading(88, 3600), previous: old, sent: &sent).map(\.title) == ["Work: 88% of the session is used"])
        #expect(due(reading(100, nil), previous: old, sent: &sent).map(\.title) == ["Work: the session limit is used up"])
        let reset = due(reading(15, 3600), previous: old, sent: &sent)
        #expect(reset.map(\.title) == ["Work: the session limit reset"])
        #expect(reset.map(\.body) == ["85% is left now."])
        #expect(due(reading(15, -10), previous: old, sent: &sent).map(\.body) == ["The reset time has passed."])
        #expect(due(reading(15, 20), previous: old, sent: &sent).isEmpty)
        #expect(due(reading(15, 3600, id: "b"), previous: old, sent: &sent).isEmpty)
        #expect(due(reading(15, 3600, window: "other"), previous: old, sent: &sent).isEmpty)
    }

    @Test(arguments: [-60.01, -60, -1, 1, 60, 60.01, 3600])
    func comparesExactDeadlinesAfterRelaunch(shift: Double) throws {
        var sent: [String: Date] = [:]
        let first = try #require(due(reading(90, 3599.5), sent: &sent).first)
        UsageAlert.record(first, at: now, sent: &sent)
        let data = try PropertyListEncoder().encode(sent)
        var restored = try PropertyListDecoder().decode([String: Date].self, from: data)
        let next = due(reading(90, 3599.5 + shift), sent: &restored)
        #expect(next.isEmpty == (abs(shift) <= 60))
    }

    @Test func followsSuccessiveCorrectionsEvenAfterTheFirstDeadline() throws {
        var sent: [String: Date] = [:]
        let alert = try #require(due(reading(90, 10), sent: &sent).first)
        UsageAlert.record(alert, at: now, sent: &sent)
        #expect(due(reading(90, 70), after: 12, sent: &sent).isEmpty)
        #expect(due(reading(90, 130), after: 75, sent: &sent).isEmpty)
        #expect(due(reading(90, 191), after: 75, sent: &sent).count == 1)
    }

    @Test func rearmsEachUnknownDeadlineStepAndTransfersItOnDiscovery() throws {
        var sent: [String: Date] = [:]
        let warning = try #require(due(reading(99.9, nil), sent: &sent).first)
        #expect(warning.title == "Work: >99% of the session is used")
        #expect(warning.body.contains("unknown"))
        UsageAlert.record(warning, at: now, sent: &sent)
        #expect(due(reading(90, nil), sent: &sent).isEmpty)
        let full = try #require(due(reading(100, nil), sent: &sent).first)
        UsageAlert.record(full, at: now, sent: &sent)
        #expect(due(reading(100, nil), sent: &sent).isEmpty)
        #expect(due(reading(95, nil), sent: &sent).isEmpty)
        #expect(due(reading(100, nil), sent: &sent).count == 1)
        #expect(due(reading(70, nil), sent: &sent).isEmpty)
        #expect(sent.isEmpty)
        #expect(due(reading(90, nil), sent: &sent).count == 1)
        UsageAlert.record(full, at: now, sent: &sent)
        #expect(due(reading(100, 3600), sent: &sent).isEmpty)
        #expect(sent.count == 2)
        #expect(sent.values.allSatisfy { $0 == now.addingTimeInterval(3600) })
        #expect(due(reading(90, 3600), sent: &sent).isEmpty)
        #expect(due(reading(90, 7200), sent: &sent).count == 1)
    }

    @Test func undatedFullAlertDoesNotSuppressTheNextWindow() throws {
        var sent: [String: Date] = [:]
        let known = reading(90, 3600)
        let first = try #require(due(known, sent: &sent).first)
        UsageAlert.record(first, at: now, sent: &sent)
        let full = try #require([reading(100, nil, checked: 5)].keepingPendingResets(from: [known]).first)
        let alert = try #require(due(full, previous: [known], after: 5, sent: &sent).first)
        UsageAlert.record(alert, at: now, sent: &sent)
        #expect(sent.values.allSatisfy { $0 == now.addingTimeInterval(3600) })
        let next = due(reading(85, 7200, checked: 3610), previous: [full], after: 3610, sent: &sent)
        #expect(next.map(\.title) == ["Work: 85% of the session is used"])
    }

    @Test func anUndatedFullAlertAfterRelaunchRetainsTheSavedDeadline() throws {
        var sent: [String: Date] = [:]
        let warning = try #require(due(reading(90, 3600), sent: &sent).first)
        UsageAlert.record(warning, at: now, sent: &sent)
        // No previous reading after a relaunch, only the saved notification keys.
        let full = try #require(due(reading(100, nil), after: 100, sent: &sent).first)
        UsageAlert.record(full, at: now, sent: &sent)
        #expect(sent.values.allSatisfy { $0 == now.addingTimeInterval(3600) })
        #expect(due(reading(100, nil), after: 3615, sent: &sent).isEmpty)
        var corrected = sent
        #expect(due(reading(100, 3640), after: 3615, sent: &corrected).isEmpty)
        #expect(due(reading(100, nil), after: 3800, sent: &sent).isEmpty)
        #expect(due(reading(85, 7200), after: 3810, sent: &sent).map(\.title) == ["Work: 85% of the session is used"])
    }

    @Test func aMissingDateUsesTheLatestWindowWhenTwoWarningsOverlap() throws {
        let old = try #require(UsageAlert.nearLimit(for: [reading(90, 60)], at: now, percent: 80).first)
        let current = try #require(UsageAlert.nearLimit(for: [reading(90, 3600)], at: now, percent: 80).first)
        for order in [[old, current], [current, old]] {
            var sent: [String: Date] = [:]
            for alert in order { UsageAlert.record(alert, at: now, sent: &sent) }
            #expect(due(reading(90, nil), after: 75, sent: &sent).isEmpty)
            #expect(Array(sent.values) == [now.addingTimeInterval(3600)])
            #expect(due(reading(90, 3600), after: 80, sent: &sent).isEmpty)
        }
    }

    @Test func newFullAlertCannotInheritAnExpiredWindow() throws {
        var sent: [String: Date] = [:]
        let warning = try #require(due(reading(90, 60), sent: &sent).first)
        UsageAlert.record(warning, at: now, sent: &sent)
        #expect(due(reading(90, nil), after: 20, sent: &sent).isEmpty)
        let full = try #require(due(reading(100, nil), after: 300, sent: &sent).first)
        UsageAlert.record(full, at: now.addingTimeInterval(300), sent: &sent)
        #expect(due(reading(100, 3600), after: 320, sent: &sent).isEmpty)
        #expect(sent.values.allSatisfy { $0 == now.addingTimeInterval(3600) })
    }

    @Test func aTemporaryMissingDeadlineKeepsItsOriginalExpiry() throws {
        for next in [3601.0, 7200.0] {
            var sent: [String: Date] = [:]
            let alert = try #require(due(reading(90, 3600), sent: &sent).first)
            UsageAlert.record(alert, at: now, sent: &sent)
            #expect(due(reading(90, nil), sent: &sent).isEmpty)
            #expect(sent.values.first == now.addingTimeInterval(3600))
            #expect(due(reading(90, next), sent: &sent).isEmpty == (next == 3601))
        }
    }

    @Test func aMissingDatePreservesTheScheduledResetWithoutSupplyingAForecast() throws {
        let first = reading(85, 100, checked: -60)
        let second = try #require([reading(90, nil)].keepingPendingResets(from: [first]).first)
        #expect(second.windows[0].pace(at: now) == nil)
        #expect(second.windows[0].resetsAt == nil)
        #expect(second.nextResetCheck(delay: 15) == now.addingTimeInterval(115))
        var sent: [String: Date] = [:]
        let current = reading(4, 18100, checked: 116)
        let reset = due(current, previous: [second], after: 116, sent: &sent)
        #expect(reset.map(\.body) == ["96% is left now."])
        #expect(reset.first?.id == UsageAlert.id(first, first.windows[0], kind: "reset"))
        #expect([reading(90, nil, id: "b")].keepingPendingResets(from: [first]).first?.nextResetCheck(delay: 15) == nil)
    }

    @Test func changingTheThresholdAloneDoesNotRearmAnUndatedWarning() throws {
        let current = reading(85, nil)
        var sent: [String: Date] = [:]
        let alert = try #require(due(current, sent: &sent).first)
        UsageAlert.record(alert, at: now, sent: &sent)
        var choices = settings
        choices.percent = 90
        #expect(due(current, previous: [current], choices: choices, sent: &sent).isEmpty)
        #expect(due(current, previous: [current], sent: &sent).isEmpty)
        #expect(due(reading(65, nil), previous: [current], sent: &sent).isEmpty)
        #expect(due(current, previous: [reading(65, nil)], sent: &sent).count == 1)
    }

    @Test func resetOnlyStillReportsTheActualNewBalance() {
        var sent: [String: Date] = [:]
        var choices = settings
        choices.nearLimit = false
        let old = [reading(96, -10, checked: -60)]
        let result = due(reading(88, 3600), previous: old, choices: choices, sent: &sent)
        #expect(result.map(\.body) == ["12% is left now."])
    }

    @Test func reconcilesWhileDisabledAndClearsOnlyTheChangedLogin() throws {
        var sent: [String: Date] = [:]
        for id in ["a", "ab"] {
            let alert = try #require(due(reading(90, nil, id: id), sent: &sent).first)
            UsageAlert.record(alert, at: now, sent: &sent)
        }
        var choices = settings
        choices.nearLimit = false
        #expect(due(reading(90, 3600), choices: choices, sent: &sent).isEmpty)
        #expect(due(reading(90, 3600), sent: &sent).isEmpty)
        UsageAlert.clear(accountID: "claude:a", sent: &sent)
        #expect(due(reading(90, 3600), sent: &sent).count == 1)
        #expect(due(reading(90, nil, id: "ab"), sent: &sent).isEmpty)
        #expect(due(reading(50, nil, id: "ab"), choices: choices, sent: &sent).isEmpty)
        #expect(sent.isEmpty)
    }

    @Test func reevaluatesPendingAlertsWithTheCurrentSettings() {
        var sent: [String: Date] = [:]
        let pending = reading(85, 100)
        let previous = [reading(96, -10, checked: -60)]
        #expect(due(pending, previous: previous, sent: &sent).count == 1)
        #expect(sent.isEmpty)
        var choices = settings
        choices.scope = .longer
        #expect(due(pending, previous: previous, choices: choices, sent: &sent).isEmpty)
        #expect(due(reading(5, 100), previous: previous, choices: choices, sent: &sent).isEmpty)
        choices.scope = .sessions
        choices.percent = 90
        #expect(due(pending, choices: choices, sent: &sent).isEmpty)
        #expect(due(pending, after: 101, sent: &sent).isEmpty)
    }

    @Test func remembersResetNoticesByTheOldDeadline() throws {
        var sent: [String: Date] = [:]
        let current = reading(20, 3600)
        let first = try #require(due(current, previous: [reading(96, -120, checked: -300)], sent: &sent).first)
        UsageAlert.record(first, at: now, sent: &sent)
        #expect(due(current, previous: [reading(96, -60, checked: -300)], sent: &sent).isEmpty)
        #expect(due(current, previous: [reading(96, -121, checked: -300)], sent: &sent).count == 1)
    }

    @Test func separatesUnusedQuotaFromExpiringGrants() throws {
        let deadline = now.addingTimeInterval(3600)
        let grants = try #require(FreeResets([.init(count: 1, endsAt: deadline)], at: now))
        let account = AccountUsage(
            provider: .claude, accountID: "a", name: "hidden@example.org", folderName: "Work", plan: nil,
            windows: [UsageWindow(id: "week", kind: .weekly, usedPercent: 10, resetsAt: deadline)], freeResets: grants, checkedAt: now)
        var choices = settings
        var sent: [String: Date] = [:]
        choices.unused = true
        #expect(due(account, choices: choices, sent: &sent).map(\.title) == ["Work: 90% of the week is unused"])
        choices.unused = false
        choices.freeResets = true
        #expect(due(account, choices: choices, sent: &sent).map(\.title) == ["Work: a free reset expires soon"])
    }

    @Test func namesTheOtherToolEvenWithAnAlias() {
        let alert = UsageAlert.nearLimit(
            for: [reading(100, nil)], at: now, percent: 80, others: [reading(15, nil, provider: .codex)].labeled(aliases: ["codex:a": "Home"]))
        #expect(alert.first?.body.contains("Codex · Home has 85%") == true)
        #expect(alert.first?.body.contains("@") == false)
    }
}
