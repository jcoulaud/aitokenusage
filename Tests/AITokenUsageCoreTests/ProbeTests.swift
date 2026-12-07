import Foundation
import Testing

@testable import AITokenUsageCore

private let defaultFolder = ConfigFolder(provider: .codex, url: URL(filePath: "/Users/me/.codex"), isDefault: true)

@Suite struct ClaudeProbeTests {
    static let usageLine = """
        {"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"subscription_type":"max",\
        "rate_limits_available":true,"rate_limits":{"limits":[\
        {"kind":"session","group":"session","percent":24,"percent_precise":23.8,"resets_at":"2026-12-06T22:59:59.844851+00:00","scope":null},\
        {"kind":"weekly_all","group":"weekly","percent":86,"resets_at":"2026-12-07T08:59:59.844873+00:00","scope":null},\
        {"kind":"weekly_scoped","group":"weekly","percent":7,"resets_at":"2026-12-07T08:59:59.845018+00:00","scope":{"model":{"display_name":"Fable","id":null}}},\
        {"kind":"spend","group":"extra","percent":0,"resets_at":null,"scope":null}],\
        "cedar_ember":{"eligible":true,"grants":[{"resets_left":2,"ends_at":"2026-12-12T00:00:00Z"},{"resets_left":1,"paused":true}]}}}}}
        """
    static let account = ClaudeConfig.Account(
        accountUuid: "user", organizationUuid: "org", emailAddress: "me@example.com", organizationRateLimitTier: "default_claude_max_20x")
    static let folder = ConfigFolder(provider: .claude, url: URL(filePath: "/Users/me/.claude"), isDefault: true)
    static let checkedAt = Date(timeIntervalSince1970: 1_796_500_000)

    @Test func readsEveryWindowOfTheUsageAnswer() throws {
        let usage = try #require(try ClaudeProbe.answer(in: Data(Self.usageLine.utf8)))
        let account = try ClaudeProbe.accountUsage(usage, account: Self.account, folder: Self.folder, checkedAt: Self.checkedAt)

        #expect(account.id == "claude:user:org")
        #expect(account.name == "me@example.com")
        #expect(account.plan == "Max 20x")
        #expect(account.windows.map(\.label) == ["Session", "Week", "Fable week"])
        #expect(account.windows.map(\.id) == ["session", "weekly_all", "weekly_scoped:Fable"])
        #expect(account.windows[0].usedPercent == 23.8)
        #expect(account.windows[0].resetsAt == Date(timeIntervalSince1970: 1_796_597_999))
        #expect(account.freeResets?.left(at: Self.checkedAt)?.count == 2)
        #expect(account.freeResets?.left(at: Self.checkedAt)?.firstEndsAt == Date(timeIntervalSince1970: 1_797_033_600))
    }

    @Test func readsExtraUsageWhileItIsOn() throws {
        let limits = #"{"limits":[{"kind":"weekly_all","group":"weekly","percent":100}]"#
        let answer = { (extra: String) in
            #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"rate_limits_available":true,"rate_limits":"#
                + limits + "," + extra + "}}}}"
        }
        let read = { (extra: String) throws -> [String] in
            let usage = try #require(try ClaudeProbe.answer(in: Data(answer(extra).utf8)))
            let account = try ClaudeProbe.accountUsage(usage, account: Self.account, folder: Self.folder, checkedAt: Self.checkedAt)
            return account.windows.map { "\($0.label) \(Int($0.usedPercent))" }
        }
        let money = { (minor: Int) in #"{"amount_minor":\#(minor),"currency":"EUR","exponent":2}"# }
        #expect(try read(#""spend":{"enabled":true,"used":\#(money(1000)),"limit":\#(money(4000))}"#) == ["Week 100", "Extra usage month 25"])
        #expect(try read(#""extra_usage":{"is_enabled":true,"used_credits":30,"monthly_limit":40}"#) == ["Week 100", "Extra usage month 75"])
        #expect(try read(#""spend":{"enabled":false,"used":\#(money(0)),"limit":\#(money(4250))}"#) == ["Week 100"])
        #expect(try read(#""spend":{"enabled":"yes"}"#) == ["Week 100"])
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
        #expect(throws: ProbeError.noLimits) { try ClaudeProbe.accountUsage(usage, account: Self.account, folder: Self.folder, checkedAt: .now) }
    }

    @Test func leavesOutStrictMCPUnderAManagedConfig() {
        #expect(ClaudeProbe.arguments(managedMCP: false).contains("--strict-mcp-config"))
        #expect(!ClaudeProbe.arguments(managedMCP: true).contains("--strict-mcp-config"))
    }

    @Test(arguments: [
        ("default_claude_max_20x", "Max 20x"), ("default_claude_max_5x", "Max 5x"), ("default_claude_pro", "Pro"), ("enterprise_custom", nil),
    ])
    func namesThePlanByItsTier(tier: String, plan: String?) {
        #expect(ClaudeConfig.Account(accountUuid: "u", organizationUuid: nil, emailAddress: nil, organizationRateLimitTier: tier).plan == plan)
    }
}

@Suite struct CodexProbeTests {
    static let limitsLine = """
        {"id":3,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1799184980},\
        "secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1799500000},"planType":"plus"},"accountId":"acct",\
        "rateLimitResetCredits":{"credits":[{"status":"available","expiresAt":1799600000},{"status":"used","expiresAt":1799000000}]}}}
        """
    static let accountLine = #"{"id":2,"result":{"account":{"type":"chatgpt","email":"me@example.com","planType":"plus"}}}"#
    static let checkedAt = Date(timeIntervalSince1970: 1_799_000_000)

    private func answers(_ lines: String...) throws -> (CodexProbe.AccountResult?, CodexProbe.RateLimitsResult) {
        var answers = CodexProbe.Answers()
        lines.forEach { answers.add(Data($0.utf8)) }
        let (account, limits) = try #require(answers.result)
        return (account, try #require(limits))
    }

    @Test func waitsForBothAnswersInEitherOrder() throws {
        var answers = CodexProbe.Answers()
        answers.add(Data(Self.limitsLine.utf8))
        #expect(answers.result == nil)
        answers.add(Data(#"{"jsonrpc":"2.0","method":"some/notification"}"#.utf8))
        answers.add(Data(Self.accountLine.utf8))
        #expect(answers.result != nil)
    }

    @Test func readsTheWindowsAndFreeResets() throws {
        let (account, limits) = try answers(Self.accountLine, Self.limitsLine)
        let usage = try CodexProbe.accountUsage(limits, account: account, folder: defaultFolder, checkedAt: Self.checkedAt)

        #expect(usage.id == "codex:acct")
        #expect(usage.name == "Codex")
        #expect(usage.plan == "Plus")
        #expect(usage.windows.map(\.label) == ["Session", "Week"])
        #expect(usage.windows[1].resetsAt == Date(timeIntervalSince1970: 1_799_500_000))
        #expect(usage.freeResets?.left(at: Self.checkedAt)?.count == 1)
        #expect(usage.freeResets?.left(at: Self.checkedAt)?.firstEndsAt == Date(timeIntervalSince1970: 1_799_600_000))
    }

    @Test func endsWhenTheAccountReadFails() throws {
        let (account, limits) = try answers(#"{"id":2,"error":{"code":-1,"message":"no"}}"#, Self.limitsLine)
        #expect(account == nil)
        #expect(try CodexProbe.accountUsage(limits, account: nil, folder: defaultFolder, checkedAt: .now).plan == "Plus")
    }

    @Test func namesAMonthlyWindow() throws {
        let line =
            #"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":0,"windowDurationMins":43200,"resetsAt":null},"secondary":null},"accountId":"a"}}"#
        let (_, limits) = try answers(Self.accountLine, line)
        #expect(try CodexProbe.accountUsage(limits, account: nil, folder: defaultFolder, checkedAt: .now).windows.map(\.label) == ["Month"])
    }

    @Test func readsAReplyWithoutAccountIdOrLengths() throws {
        let line = #"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":null},"secondary":{"usedPercent":9}},"accountId":null}}"#
        let (_, limits) = try answers(Self.accountLine, line)
        let usage = try CodexProbe.accountUsage(limits, account: nil, folder: defaultFolder, checkedAt: .now)
        #expect(usage.id == "codex:/Users/me/.codex")
        #expect(usage.windows.map(\.label) == ["Session", "Week"])
    }

    @Test func addsTheLimitsOfAModelWithItsOwn() throws {
        let line = """
            {"id":3,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":5,"windowDurationMins":300}},"accountId":"a",\
            "rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":5,"windowDurationMins":300}},\
            "spark":{"limitId":"spark","limitName":"Spark","secondary":{"usedPercent":100,"windowDurationMins":10080}}}}}
            """
        let (_, limits) = try answers(Self.accountLine, line)
        let usage = try CodexProbe.accountUsage(limits, account: nil, folder: defaultFolder, checkedAt: .now)
        #expect(usage.windows.map(\.label) == ["Session", "Spark week"])
        #expect(usage.windows.map(\.id) == ["primary", "Spark:secondary"])
    }

    @Test func countsResetsWithoutDetailRows() throws {
        let line = """
            {"id":3,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":300}},"accountId":"a",\
            "rateLimitResetCredits":{"availableCount":2,"credits":null}}}
            """
        let (_, limits) = try answers(Self.accountLine, line)
        let usage = try CodexProbe.accountUsage(limits, account: nil, folder: defaultFolder, checkedAt: .now)
        #expect(usage.freeResets?.left(at: .now)?.count == 2)
    }

    @Test func tellsASignedOutFolder() throws {
        var answers = CodexProbe.Answers()
        answers.add(Data(#"{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}"#.utf8))
        answers.add(Data(#"{"id":3,"error":{"code":-1,"message":"not signed in"}}"#.utf8))
        let (account, limits) = try #require(answers.result)
        #expect(limits == nil)
        #expect(throws: ProbeError.notSignedIn) {
            try CodexProbe.accountUsage(
                .init(accountId: nil, rateLimits: nil, rateLimitsByLimitId: nil, rateLimitResetCredits: nil), account: account, folder: defaultFolder,
                checkedAt: .now)
        }
    }
}
