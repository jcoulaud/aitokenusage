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
        {"kind":"spend","group":"extra","percent":0,"resets_at":null,"scope":null}],\
        "cedar_ember":{"eligible":true,"grants":[{"resets_left":2,"ends_at":"2026-12-12T00:00:00Z"},{"resets_left":1,"paused":true}]}}}}}
        """
    static let account = ClaudeConfig.Account(
        accountUuid: "user", organizationUuid: "org", emailAddress: "me@example.com", organizationRateLimitTier: "default_claude_max_20x")
    static let folder = ConfigFolder(provider: .claude, url: URL(filePath: "/Users/me/.claude"), isDefault: true)
    static let checkedAt = Date(timeIntervalSince1970: 1_796_500_000)

    private func answer(_ line: String) throws -> ClaudeProbe.Usage? {
        try ClaudeProbe.Reply().take(Data(line.utf8))
    }

    @Test func readsEveryWindowOfTheUsageAnswer() throws {
        let usage = try #require(try answer(Self.usageLine))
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

    private func reading(extra: String) throws -> AccountUsage {
        let line =
            #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"rate_limits_available":true,"rate_limits":"#
            + #"{"limits":[{"kind":"weekly_all","group":"weekly","percent":100}],"# + extra + "}}}}"
        let usage = try #require(try answer(line))
        return try ClaudeProbe.accountUsage(usage, account: Self.account, folder: Self.folder, checkedAt: Self.checkedAt)
    }

    private func read(extra: String) throws -> (limits: [String], extra: Double?, text: String?) {
        let account = try reading(extra: extra)
        return (
            account.windows.map { "\($0.label) \(Int($0.usedPercent))" }, account.extraUsage?.percent,
            account.extraUsage?.text(locale: Locale(identifier: "en_US"))
        )
    }

    /// Extra usage is a share of a budget, never a limit of its own.
    @Test func readsExtraUsageWhileItIsOn() throws {
        let money = { (minor: Int) in #"{"amount_minor":\#(minor),"currency":"EUR","exponent":2}"# }
        let spend = try read(extra: #""spend":{"enabled":true,"used":\#(money(1000)),"limit":\#(money(4000))}"#)
        #expect(spend.limits == ["Week 100"])
        #expect(spend.extra == 25)
        #expect(spend.text == "Extra usage: €10.00 of €40.00 this month")
        let credits = try read(extra: #""extra_usage":{"is_enabled":true,"used_credits":30,"monthly_limit":40}"#)
        #expect(credits.extra == 75)
        #expect(credits.text == "Extra usage: 75% of this month's budget spent")
        #expect(try read(extra: #""spend":{"enabled":false,"used":\#(money(0)),"limit":\#(money(4250))}"#).extra == nil)
    }

    @Test func tellsExtraUsageInACurrencyWithoutMinorUnits() throws {
        let yen = { (minor: Int) in #"{"amount_minor":\#(minor),"currency":"JPY","exponent":0}"# }
        let spend = try read(extra: #""spend":{"enabled":true,"used":\#(yen(1500)),"limit":\#(yen(6000))}"#)
        #expect(spend.text == "Extra usage: ¥1,500 of ¥6,000 this month")
    }

    @Test func tellsOnlyTheShareOfAnOddAmount() throws {
        let odd = { (minor: Int) in #"{"amount_minor":\#(minor),"currency":"","exponent":-2}"# }
        let spend = try read(extra: #""spend":{"enabled":true,"used":\#(odd(10)),"limit":\#(odd(40))}"#)
        #expect(spend.text == "Extra usage: 25% of this month's budget spent")
    }

    @Test func keepsTheLimitsWhenExtraUsageChangesShape() throws {
        let read = try read(extra: #""spend":{"enabled":"yes"}"#)
        #expect(read.limits == ["Week 100"])
        #expect(read.extra == nil)
    }

    @Test func ignoresMalformedGrantsButRequiresWellFormedLimits() throws {
        let account = try reading(
            extra: #""cedar_ember":{"eligible":true,"grants":[{"resets_left":"two"}]},"extra_usage":{"is_enabled":true,"utilization":42}"#)
        #expect(account.windows.map(\.usedPercent) == [100])
        #expect(account.freeResets == nil)
        #expect(account.extraUsage?.percent == 42)
        #expect(try answer(Self.usageLine.replacing(#""percent":24"#, with: #""percent":"unknown""#)) == nil)
    }

    @Test(arguments: ["null", "false", #"{"amount_minor":0,"currency":"EUR","exponent":2}"#, #"{"amount_minor":900,"currency":"USD","exponent":2}"#])
    func preservesSpendingWithoutAUsableBudget(limit: String) throws {
        let account = try reading(extra: #""spend":{"enabled":true,"used":{"amount_minor":125,"currency":"EUR","exponent":2},"limit":\#(limit)}"#)
        let extra = try #require(account.extraUsage)
        #expect(extra.percent == nil)
        #expect(extra.budget == nil)
        #expect(extra.amountText(locale: Locale(identifier: "en_US")) == "€1.25 this month")
        let alerts = UsageAlert.extraUsage(for: [account], at: Self.checkedAt, percent: 80)
        #expect(alerts.map(\.title) == ["Claude Code: extra usage started"])
    }

    @Test func usesOnlyKnownSharesForBudgetAlerts() throws {
        let spend = #""spend":{"enabled":true,"used":{"amount_minor":1000,"currency":"EUR","exponent":2}}"#
        let credits = try reading(extra: spend + #","extra_usage":{"is_enabled":true,"used_credits":9,"monthly_limit":10}"#)
        #expect(credits.extraUsage?.percent == 90)
        #expect(credits.extraUsage?.spent == 10)
        let overspent = try reading(extra: #""extra_usage":{"is_enabled":true,"utilization":105}"#)
        #expect(overspent.extraUsage?.percent == 100)
        #expect(UsageAlert.extraUsage(for: [overspent], at: Self.checkedAt, percent: 80).first?.id.hasSuffix("|full") == true)
        let invalid = try reading(extra: spend + #","extra_usage":{"is_enabled":true,"utilization":1e300}"#)
        #expect(invalid.extraUsage?.percent == nil)
        #expect(UsageAlert.extraUsage(for: [invalid], at: Self.checkedAt, percent: 80).first?.id.hasSuffix("|started") == true)
        let zero = try reading(extra: spend.replacing("1000", with: "0"))
        #expect(UsageAlert.extraUsage(for: [zero], at: Self.checkedAt, percent: 80).isEmpty)
    }

    @Test func skipsOtherLines() throws {
        #expect(try answer(#"{"type":"system","subtype":"init"}"#) == nil)
        #expect(try answer(#"{"type":"control_response","response":{"subtype":"success","request_id":"init","response":{}}}"#) == nil)
        #expect(try answer("not json") == nil)
    }

    @Test func failsOnARefusedRequest() {
        #expect(throws: ProbeError.noLimits) {
            try answer(#"{"type":"control_response","response":{"subtype":"error","request_id":"usage","error":"nope"}}"#)
        }
        #expect(throws: ProbeError.notSignedIn) {
            try answer(#"{"type":"control_response","response":{"subtype":"error","request_id":"usage","error":"Not logged in. Please sign in."}}"#)
        }
    }

    @Test func failsWithoutLimits() throws {
        let prefix = #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"#
        let usage = try #require(try answer(prefix + #""rate_limits_available":false}}}"#))
        #expect(throws: ProbeError.noLimits) { try ClaudeProbe.accountUsage(usage, account: Self.account, folder: Self.folder, checkedAt: .now) }
    }

    @Test func classifiesClaudeAuthStatus() {
        let classify = { (json: String) in ClaudeProbe.classifyAuthStatus(Data(json.utf8)) }
        #expect(classify(#"{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty"}"#) == .notSignedIn)
        #expect(classify(#"{"loggedIn":true,"authMethod":"api_key","apiProvider":"firstParty"}"#) == .noPlan)
        #expect(classify(#"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"bedrock"}"#) == .noPlan)
        #expect(classify(#"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty"}"#) == .noLimits)
        #expect(classify(#"{"loggedIn":true,"authMethod":"oauth_token","apiProvider":"firstParty"}"#) == .noLimits)
        #expect(classify(#"{"loggedIn":true,"authMethod":"","apiProvider":""}"#) == .noLimits)
        #expect(classify(#"{"loggedIn":true,"authMethod":"future_oauth","apiProvider":"future_provider"}"#) == .noLimits)
        #expect(classify("not json") == .noLimits)
        #expect(classify("{}") == .noLimits)
    }

    @Test func sendsOnlyControlRequests() throws {
        for line in ClaudeProbe.input {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            #expect(object["type"] as? String == "control_request")
        }
    }

    @Test func runsNoHookAndWritesNoSession() {
        let arguments = ClaudeProbe.arguments(managedMCP: false)
        #expect(arguments.contains(#"{"disableAllHooks":true}"#))
        #expect(arguments.contains("--no-session-persistence"))
    }

    @Test func turnsOffTelemetryAndErrorReporting() {
        #expect(ClaudeProbe.environment["DISABLE_TELEMETRY"] == "1")
        #expect(ClaudeProbe.environment["DISABLE_ERROR_REPORTING"] == "1")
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
