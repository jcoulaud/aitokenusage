import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct ClaudeProbeTests {
    static let usageLine = """
        {"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"subscription_type":"max",\
        "rate_limits_available":true,"rate_limits":{"limits":[\
        {"kind":"session","group":"session","percent":24,"percent_precise":23.8,"resets_at":"2026-12-06T22:59:59.844851+00:00","scope":null},\
        {"kind":"weekly_all","group":"weekly","percent":86,"resets_at":"2026-12-07T08:59:59.844873+00:00","scope":null},\
        {"kind":"weekly_scoped","group":"weekly","percent":7,"resets_at":"2026-12-07T08:59:59.845018+00:00","scope":{"model":{"display_name":"Fable","id":null}}},\
        {"kind":"spend","group":"extra","percent":0,"resets_at":null,"scope":null}]}}}}
        """

    @Test func readsEveryWindowOfTheUsageAnswer() throws {
        let usage = try #require(try ClaudeProbe.answer(in: Data(Self.usageLine.utf8)))
        let account = try ClaudeProbe.accountUsage(usage, accountID: "uuid", name: "me@example.com", checkedAt: .now)

        #expect(account.id == "claude:uuid")
        #expect(account.plan == "Max")
        #expect(account.windows.map(\.label) == ["Session", "Weekly", "Weekly · Fable"])
        #expect(account.windows.map(\.id) == ["session", "weekly_all", "weekly_scoped:Fable"])
        #expect(account.windows[0].usedPercent == 23.8)
        #expect(account.windows[0].resetsAt == Date(timeIntervalSince1970: 1_796_597_999))
    }

    @Test func skipsOtherLines() throws {
        #expect(try ClaudeProbe.answer(in: Data(#"{"type":"system","subtype":"init"}"#.utf8)) == nil)
        #expect(
            try ClaudeProbe.answer(in: Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"init","response":{}}}"#.utf8)) == nil)
        #expect(try ClaudeProbe.answer(in: Data("not json".utf8)) == nil)
    }

    @Test func failsOnARefusedRequest() {
        let line = #"{"type":"control_response","response":{"subtype":"error","request_id":"usage","error":"nope"}}"#
        #expect(throws: ProbeError.noLimits) { try ClaudeProbe.answer(in: Data(line.utf8)) }
    }

    @Test func failsWithoutLimits() throws {
        let line = #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"rate_limits_available":false}}}"#
        let usage = try #require(try ClaudeProbe.answer(in: Data(line.utf8)))
        #expect(throws: ProbeError.noLimits) { try ClaudeProbe.accountUsage(usage, accountID: "uuid", name: "me", checkedAt: .now) }
    }
}

@Suite struct CodexProbeTests {
    static let limitsLine = """
        {"id":3,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1799184980},\
        "secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1799500000},"planType":"plus"},"accountId":"acct"}}
        """
    static let accountLine = #"{"id":2,"result":{"account":{"type":"chatgpt","email":"me@example.com","planType":"plus"}}}"#

    @Test func waitsForBothAnswersInEitherOrder() throws {
        var answers = CodexProbe.Answers()
        answers.add(Data(Self.limitsLine.utf8))
        #expect(answers.result == nil)
        answers.add(Data(#"{"jsonrpc":"2.0","method":"some/notification"}"#.utf8))
        answers.add(Data(Self.accountLine.utf8))
        let (account, limits) = try #require(answers.result)
        let usage = try CodexProbe.accountUsage(try #require(limits), account: account, folderName: ".codex", checkedAt: .now)

        #expect(usage.id == "codex:acct")
        #expect(usage.name == "me@example.com")
        #expect(usage.plan == "Plus")
        #expect(usage.windows.map(\.kind) == [.session, .weekly])
        #expect(usage.windows[1].resetsAt == Date(timeIntervalSince1970: 1_799_500_000))
    }

    @Test func namesTheAccountByItsFolderWithoutAnEmail() throws {
        var answers = CodexProbe.Answers()
        answers.add(Data(#"{"id":2,"error":{"code":-1,"message":"no"}}"#.utf8))
        answers.add(Data(Self.limitsLine.utf8))
        let (account, limits) = try #require(answers.result)
        #expect(try CodexProbe.accountUsage(try #require(limits), account: account, folderName: ".codex_work", checkedAt: .now).name == ".codex_work")
    }

    @Test func namesAMonthlyWindow() throws {
        let line =
            #"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":0,"windowDurationMins":43200,"resetsAt":null},"secondary":null},"accountId":"a"}}"#
        var answers = CodexProbe.Answers()
        answers.add(Data(CodexProbeTests.accountLine.utf8))
        answers.add(Data(line.utf8))
        let limits = try #require(answers.result?.1)
        #expect(try CodexProbe.accountUsage(limits, account: nil, folderName: ".codex", checkedAt: .now).windows.map(\.kind) == [.monthly])
    }
}
