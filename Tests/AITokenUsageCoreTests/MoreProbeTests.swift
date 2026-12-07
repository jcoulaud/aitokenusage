import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct GrokProbeTests {
    static let folder = ConfigFolder(provider: .grok, url: URL(filePath: "/Users/me/.grok"), isDefault: true)
    static let checkedAt = Date(timeIntervalSince1970: 1_786_000_000)
    static let legacy = #"{"id":3,"error":{"code":-32601,"message":"Method not found"}}"#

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

    @Test func readsThePlanUsage() throws {
        let usage = try usage(
            #"{"id":1,"result":{}}"#, #"{"id":2,"result":{}}"#,
            #"{"id":3,"result":{"kind":"planUsage","usage":{"period":"weekly","usedPercent":40,"resetsAtMs":1786600000000}}}"#)
        #expect(usage.id == "grok:/Users/me/.grok")
        #expect(usage.windows.map(\.label) == ["Week"])
        #expect(usage.windows[0].usedPercent == 40)
        #expect(usage.windows[0].resetsAt == Date(timeIntervalSince1970: 1_786_600_000))
    }

    @Test func readsTopLevelFieldsAndTheOnDemandShare() throws {
        let usage = try usage(#"{"id":3,"result":{"kind":"ok","period":"monthly","onDemand":{"usedCents":250,"limitCents":1000}}}"#)
        #expect(usage.windows.map(\.label) == ["Month"])
        #expect(usage.windows[0].usedPercent == 25)
    }

    @Test func readsTheCreditsOfABuildWithoutAccountUsage() throws {
        let billing = """
            {"jsonrpc":"2.0","id":4,"result":{"subscription_tier":"SUBSCRIPTION_TIER_SUPER_GROK_HEAVY","config":{"creditUsagePercent":12.5,\
            "currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-08-06T00:00:00Z","end":"2026-08-13T00:00:00Z"}}}}
            """
        let usage = try usage(Self.legacy, billing)
        #expect(usage.plan == "SuperGrok Heavy")
        #expect(usage.windows.map(\.label) == ["Week"])
        #expect(usage.windows[0].usedPercent == 12.5)
        #expect(usage.windows[0].duration == 604_800)
    }

    @Test func fallsBackToTheOnDemandShareThenZero() throws {
        let onDemand = """
            {"id":4,"result":{"config":{"currentPeriod":{"end":"2026-08-13T00:00:00Z"},"onDemandUsed":{"val":250},"onDemandCap":{"val":1000}}}}
            """
        #expect(try usage(Self.legacy, onDemand).windows[0].usedPercent == 25)
        let periodOnly = #"{"id":4,"result":{"config":{"currentPeriod":{"end":"2026-08-13T00:00:00Z"}}}}"#
        #expect(try usage(Self.legacy, periodOnly).windows[0].usedPercent == 0)
    }

    @Test func ignoresTheBillingUnlessAccountUsageIsMissing() throws {
        #expect(try reading(#"{"id":4,"result":{"config":{}}}"#) == nil)
    }

    @Test func tellsASignedOutCLI() throws {
        #expect(throws: ProbeError.notSignedIn) { try reading(#"{"id":2,"error":{"code":-32000,"message":"Authentication required"}}"#) }
        #expect(throws: ProbeError.notSignedIn) { try usage(#"{"id":3,"result":{"kind":"apiKey"}}"#) }
        #expect(throws: ProbeError.noLimits) { try usage(#"{"id":3,"result":{"kind":"noBillingData"}}"#) }
        // Another sign-in failure leaves the usage request to tell.
        #expect(try reading(#"{"id":2,"error":{"code":-32602,"message":"Unknown method id"}}"#) == nil)
    }
}

@Suite struct AntigravityProbeTests {
    static let folder = ConfigFolder(provider: .antigravity, url: URL(filePath: "/Users/me"), isDefault: true)

    @Test func readsEveryBucketUnderItsGroup() throws {
        let report = """
            {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[
              {"name":"Gemini Models","buckets":[
                {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.86,"reset_time":"2026-09-17T18:40:27Z"},
                {"id":"gemini-5h","window":"5h","remaining_fraction":0.95,"reset_time":"2026-09-13T03:48:04Z"}]},
              {"name":"Claude and GPT models","buckets":[
                {"id":"other-5h","window":"5h","remaining_fraction":1.0,"reset_time":"1970-01-01T00:00:00Z"},
                {"id":"off","window":"weekly","disabled":true,"remaining_fraction":0.2}]}]}}}
            """
        let usage = try AntigravityProbe.accountUsage(Data(report.utf8), folder: Self.folder, checkedAt: .now)
        #expect(usage.name == "Antigravity")
        #expect(usage.windows.map(\.label) == ["Gemini Models week", "Gemini Models session", "Claude and GPT models session"])
        #expect(abs(usage.windows[0].usedPercent - 14) < 0.001)
        #expect(usage.windows[1].duration == 18_000)
        // Not started yet: its reset is unknown.
        #expect(usage.windows[2].resetsAt == nil)
    }

    @Test func readsTheVersion() {
        #expect(AntigravityProbe.version(in: "agy version 1.2.3 (abc)\n") == [1, 2, 3])
        #expect(AntigravityProbe.version(in: "unknown") == nil)
    }

    @Test func tellsASignedOutCLI() {
        let failed = Data(#"{"status":"ERROR","response":"Sign in to continue"}"#.utf8)
        #expect(throws: ProbeError.notSignedIn) { try AntigravityProbe.accountUsage(failed, folder: Self.folder, checkedAt: .now) }
        #expect(throws: ProbeError.noLimits) { try AntigravityProbe.accountUsage(Data("oops".utf8), folder: Self.folder, checkedAt: .now) }
    }
}
