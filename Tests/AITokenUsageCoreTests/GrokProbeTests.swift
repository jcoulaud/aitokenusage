import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct GrokProbeTests {
    static let folder = ConfigFolder(provider: .grok, url: URL(filePath: "/Users/me/.grok"), isDefault: true)
    static let checkedAt = Date(timeIntervalSince1970: 1_786_000_000)
    static let legacy = #"{"id":2,"error":{"code":-32601,"message":"Method not found"}}"#
    static let billing = """
        {"jsonrpc":"2.0","id":3,"result":{"subscription_tier":"SUBSCRIPTION_TIER_SUPER_GROK_HEAVY","config":{"creditUsagePercent":12.5,\
        "currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-08-06T00:00:00Z","end":"2026-08-13T00:00:00Z"}}}}
        """

    /// The reading from the CLI's answer lines, as they arrive.
    private func reading(_ lines: String...) throws -> GrokProbe.Reading? {
        var exchange = GrokProbe.Exchange()
        for line in lines {
            if let reading = try exchange.take(Data(line.utf8)) { return reading }
        }
        return nil
    }

    private func usage(_ lines: String...) throws -> AccountUsage {
        var exchange = GrokProbe.Exchange()
        for line in lines {
            if let reading = try exchange.take(Data(line.utf8)) {
                return try GrokProbe.accountUsage(reading, folder: Self.folder, checkedAt: Self.checkedAt)
            }
        }
        throw CLIError.noAnswer
    }

    @Test func asksOnlyForUsageWithTheIdsItReadsBack() throws {
        let requests = try GrokProbe.input.map { try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
        #expect(requests.compactMap { $0["id"] as? Int } == [GrokProbe.Request.initialize, .usage, .billing].map(\.rawValue))
        #expect(requests.compactMap { $0["method"] as? String } == ["initialize", "_x.ai/account/usage", "_x.ai/billing"])
    }

    @Test func readsThePlanUsage() throws {
        let usage = try usage(
            #"{"id":1,"result":{}}"#, #"{"id":2,"result":{"kind":"planUsage","usage":{"period":"weekly","usedPercent":40,"resetsAtMs":1786600000000}}}"#)
        #expect(usage.id == "grok:/Users/me/.grok")
        #expect(usage.windows.map(\.label) == ["Week"])
        #expect(usage.windows[0].usedPercent == 40)
        #expect(usage.windows[0].resetsAt == Date(timeIntervalSince1970: 1_786_600_000))
    }

    @Test func readsTopLevelFieldsAndTheOnDemandShare() throws {
        let usage = try usage(#"{"id":2,"result":{"kind":"ok","period":"monthly","onDemand":{"usedCents":250,"limitCents":1000}}}"#)
        #expect(usage.windows.map(\.label) == ["Month"])
        #expect(usage.windows[0].usedPercent == 25)
    }

    @Test func readsTheCreditsOfABuildWithoutAccountUsage() throws {
        let usage = try usage(Self.legacy, Self.billing)
        #expect(usage.plan == "SuperGrok Heavy")
        #expect(usage.windows.map(\.label) == ["Week"])
        #expect(usage.windows[0].usedPercent == 12.5)
        #expect(usage.windows[0].duration == 604_800)
    }

    @Test func keepsABillingAnswerThatComesFirst() throws {
        #expect(try usage(Self.billing, Self.legacy).windows[0].usedPercent == 12.5)
    }

    @Test func readsTheOnDemandShareOfTheBilling() throws {
        let onDemand = #"{"id":3,"result":{"config":{"currentPeriod":{"end":"2026-08-13T00:00:00Z"},"onDemandUsed":{"val":250},"onDemandCap":{"val":1000}}}}"#
        #expect(try usage(Self.legacy, onDemand).windows[0].usedPercent == 25)
    }

    @Test func readsTheMonthOfABillingWithoutAPeriod() throws {
        let monthly = #"{"id":3,"result":{"config":{"used":{"val":30},"monthlyLimit":{"val":120},"billingPeriodEnd":"2026-09-01T00:00:00Z"}}}"#
        let window = try usage(Self.legacy, monthly).windows[0]
        #expect(window.label == "Month")
        #expect(window.usedPercent == 25)
        #expect(window.resetsAt == Date(timeIntervalSince1970: 1_788_220_800))
    }

    @Test func findsNoLimitsInABillingWithoutUsage() {
        let periodOnly = #"{"id":3,"result":{"config":{"currentPeriod":{"end":"2026-08-13T00:00:00Z"}}}}"#
        #expect(throws: ProbeError.noLimits) { try usage(Self.legacy, periodOnly) }
    }

    @Test func ignoresTheBillingUnlessAccountUsageIsMissing() throws {
        #expect(try reading(Self.billing) == nil)
        #expect(try usage(Self.billing, #"{"id":2,"result":{"kind":"planUsage","usage":{"usedPercent":40}}}"#).windows[0].usedPercent == 40)
    }

    @Test func tellsASignedOutCLI() throws {
        #expect(throws: ProbeError.notSignedIn) { try reading(#"{"id":2,"error":{"code":-32000,"message":"Authentication required"}}"#) }
        #expect(throws: ProbeError.notSignedIn) { try usage(#"{"id":2,"result":{"kind":"apiKey"}}"#) }
        #expect(throws: ProbeError.noLimits) { try usage(#"{"id":2,"result":{"kind":"noBillingData"}}"#) }
        #expect(throws: ProbeError.notSignedIn) { try reading(Self.legacy, #"{"id":3,"error":{"code":-1,"message":"Run grok login first"}}"#) }
    }

    @Test func namesTheTier() {
        #expect(GrokProbe.planName("SUBSCRIPTION_TIER_SUPER_GROK") == "SuperGrok")
        #expect(GrokProbe.planName("Premium+") == "Premium+")
    }
}
