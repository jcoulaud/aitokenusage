import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct GrokProbeTests {
    static let folder = ConfigFolder(provider: .grok, url: URL(filePath: "/Users/me/.grok"), isDefault: true)
    static let checkedAt = Date(timeIntervalSince1970: 1_786_000_000)

    @Test func readsTheCreditsOfThePeriod() throws {
        let line = """
            {"jsonrpc":"2.0","id":2,"result":{"subscription_tier":"SUBSCRIPTION_TIER_SUPER_GROK_HEAVY","config":{"creditUsagePercent":12.5,\
            "currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-08-06T00:00:00Z","end":"2026-08-13T00:00:00Z"}}}}
            """
        let billing = try #require(try GrokProbe.answer(in: Data(line.utf8)))
        let usage = try GrokProbe.accountUsage(billing, folder: Self.folder, checkedAt: Self.checkedAt)
        #expect(usage.id == "grok:/Users/me/.grok")
        #expect(usage.name == "Grok")
        #expect(usage.plan == "SuperGrok Heavy")
        #expect(usage.windows.map(\.label) == ["Week"])
        #expect(usage.windows[0].usedPercent == 12.5)
        #expect(usage.windows[0].duration == 604_800)
    }

    @Test func fallsBackToTheOnDemandShareThenZero() throws {
        let onDemand = """
            {"id":2,"result":{"config":{"currentPeriod":{"end":"2026-08-13T00:00:00Z"},"onDemandUsed":{"val":250},"onDemandCap":{"val":1000}}}}
            """
        let billing = try #require(try GrokProbe.answer(in: Data(onDemand.utf8)))
        #expect(try GrokProbe.accountUsage(billing, folder: Self.folder, checkedAt: Self.checkedAt).windows[0].usedPercent == 25)
        let periodOnly = #"{"id":2,"result":{"config":{"currentPeriod":{"end":"2026-08-13T00:00:00Z"}}}}"#
        let unused = try #require(try GrokProbe.answer(in: Data(periodOnly.utf8)))
        #expect(try GrokProbe.accountUsage(unused, folder: Self.folder, checkedAt: Self.checkedAt).windows[0].usedPercent == 0)
    }

    @Test func tellsASignedOutCLI() throws {
        let line = #"{"id":2,"error":{"code":-32000,"message":"Authentication required: run `grok login`"}}"#
        #expect(throws: ProbeError.notSignedIn) { try GrokProbe.answer(in: Data(line.utf8)) }
        let unsupported = #"{"id":2,"error":{"code":-32601,"message":"Method not found"}}"#
        #expect(throws: ProbeError.noLimits) { try GrokProbe.answer(in: Data(unsupported.utf8)) }
        #expect(try GrokProbe.answer(in: Data(#"{"id":1,"result":{}}"#.utf8)) == nil)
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
                {"id":"other-5h","window":"5h","remaining_fraction":1.0,"reset_time":"2026-09-13T05:29:19Z"},
                {"id":"off","window":"weekly","disabled":true,"remaining_fraction":0.2}]}]}}}
            """
        let usage = try AntigravityProbe.accountUsage(Data(report.utf8), folder: Self.folder, checkedAt: .now)
        #expect(usage.name == "Antigravity")
        #expect(usage.windows.map(\.label) == ["Gemini Models week", "Gemini Models session", "Claude and GPT models session"])
        #expect(abs(usage.windows[0].usedPercent - 14) < 0.001)
        #expect(usage.windows[1].duration == 18_000)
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
