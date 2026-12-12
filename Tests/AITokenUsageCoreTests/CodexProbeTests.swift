import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct CodexProbeTests {
    static let limitsLine = """
        {"id":3,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1799184980},\
        "secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1799500000},"planType":"plus"},"accountId":"acct",\
        "rateLimitResetCredits":{"credits":[{"status":"available","expiresAt":1799600000},{"status":"used","expiresAt":1799000000}]}}}
        """
    static let accountLine = #"{"id":2,"result":{"account":{"type":"chatgpt","email":"me@example.com","planType":"plus"}}}"#
    static let checkedAt = Date(timeIntervalSince1970: 1_799_000_000)
    static let folder = ConfigFolder(provider: .codex, url: URL(filePath: "/Users/me/.codex"), isDefault: true)

    private func replies(_ lines: String...) -> (CodexProbe.AccountResult?, CodexProbe.RateLimitsResult?)? {
        var replies = CodexProbe.Replies()
        return lines.lazy.compactMap { replies.take(Data($0.utf8)) }.first
    }

    private func usage(_ limitsLine: String) throws -> AccountUsage {
        let (account, limits) = try #require(replies(Self.accountLine, limitsLine))
        return try CodexProbe.accountUsage(try #require(limits), account: account, folder: Self.folder, checkedAt: Self.checkedAt)
    }

    @Test func asksWithTheIdsItReadsBack() throws {
        let ids = try CodexProbe.input(appVersion: "1").compactMap { line in
            (try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["id"] as? Int
        }
        #expect(ids == [CodexProbe.Request.initialize, .account, .rateLimits].map(\.rawValue))
    }

    @Test func waitsForBothAnswersInEitherOrder() {
        #expect(replies(Self.limitsLine, #"{"jsonrpc":"2.0","method":"some/notification"}"#) == nil)
        #expect(replies(Self.limitsLine, Self.accountLine) != nil)
    }

    @Test func readsTheWindowsAndFreeResets() throws {
        let usage = try usage(Self.limitsLine)
        #expect(usage.id == "codex:acct")
        #expect(usage.name == "Codex")
        #expect(usage.plan == "Plus")
        #expect(usage.windows.map(\.label) == ["Session", "Week"])
        #expect(usage.windows[1].resetsAt == Date(timeIntervalSince1970: 1_799_500_000))
        #expect(usage.freeResets?.left(at: Self.checkedAt)?.count == 1)
        #expect(usage.freeResets?.left(at: Self.checkedAt)?.firstEndsAt == Date(timeIntervalSince1970: 1_799_600_000))
    }

    @Test func endsWhenTheAccountReadFails() throws {
        let (account, limits) = try #require(replies(#"{"id":2,"error":{"code":-1,"message":"no"}}"#, Self.limitsLine))
        #expect(account == nil)
        #expect(try CodexProbe.accountUsage(try #require(limits), account: nil, folder: Self.folder, checkedAt: .now).plan == "Plus")
    }

    @Test func namesAMonthlyWindow() throws {
        let line =
            #"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":0,"windowDurationMins":43200,"resetsAt":null},"secondary":null},"accountId":"a"}}"#
        #expect(try usage(line).windows.map(\.label) == ["Month"])
    }

    @Test func readsAReplyWithoutAccountIdOrLengths() throws {
        let usage = try usage(
            #"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":null},"secondary":{"usedPercent":9}},"accountId":null}}"#)
        #expect(usage.id == "codex:/Users/me/.codex")
        #expect(usage.windows.map(\.label) == ["Session", "Week"])
    }

    @Test func dropsAResetTimeOutOfRange() throws {
        let usage = try usage(#"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":90,"windowDurationMins":300,"resetsAt":1e20}},"accountId":"a"}}"#)
        #expect(usage.windows[0].resetsAt == nil)
    }

    @Test func addsTheLimitsOfAModelWithItsOwn() throws {
        let usage = try usage(
            """
            {"id":3,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":5,"windowDurationMins":300}},"accountId":"a",\
            "rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":5,"windowDurationMins":300}},\
            "spark":{"limitId":"spark","limitName":"Spark","secondary":{"usedPercent":100,"windowDurationMins":10080}}}}}
            """)
        #expect(usage.windows.map(\.label) == ["Session", "Spark week"])
        #expect(usage.windows.map(\.id) == ["primary", "Spark:secondary"])
    }

    @Test func countsResetsWithoutDetailRows() throws {
        let usage = try usage(
            """
            {"id":3,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":300}},"accountId":"a",\
            "rateLimitResetCredits":{"availableCount":2,"credits":null}}}
            """)
        #expect(usage.freeResets?.left(at: .now)?.count == 2)
    }

    @Test(arguments: [#"{"availableCount":"two"}"#, #"{"credits":"unknown"}"#, #""unknown""#])
    func malformedResetCreditsDoNotDiscardLimits(credits: String) throws {
        let reading = try usage(
            #"{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":45}},"rateLimitResetCredits":\#(credits)}}"#)
        #expect(reading.windows.first?.usedPercent == 45)
        #expect(reading.freeResets == nil)
    }

    @Test func missingAccountFieldDoesNotConfirmSignOut() throws {
        let (account, _) = try #require(replies(#"{"id":2,"result":{}}"#, #"{"id":3,"error":{"code":-1}}"#))
        #expect(account == nil)
    }

    @Test func tellsASignedOutFolder() throws {
        let (account, limits) = try #require(
            replies(
                #"{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}"#, #"{"id":3,"error":{"code":-1,"message":"not signed in"}}"#))
        #expect(limits == nil)
        #expect(throws: ProbeError.notSignedIn) {
            try CodexProbe.accountUsage(
                .init(accountId: nil, rateLimits: nil, rateLimitsByLimitId: nil, rateLimitResetCredits: nil), account: account, folder: Self.folder,
                checkedAt: .now)
        }
    }
}
