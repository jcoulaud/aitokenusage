import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct AntigravityProbeTests {
    static let folder = ConfigFolder(provider: .antigravity, url: URL(filePath: "/Users/me"), isDefault: true)

    private func usage(_ report: String) throws -> AccountUsage {
        try AntigravityProbe.accountUsage(Data(report.utf8), folder: Self.folder, checkedAt: .now)
    }

    @Test func readsEveryBucketUnderItsGroup() throws {
        let usage = try usage(
            """
            {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[
              {"name":"Gemini Models","buckets":[
                {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.86,"reset_time":"2026-09-17T18:40:27Z"},
                {"id":"gemini-5h","window":"5h","remaining_fraction":0.95,"reset_time":"2026-09-13T03:48:04Z"}]},
              {"name":"Claude and GPT models","buckets":[
                {"id":"other-5h","window":"5h","remaining_fraction":1.0,"reset_time":"1970-01-01T00:00:00Z"},
                {"id":"off","window":"weekly","disabled":true,"remaining_fraction":0.2}]}]}}}
            """)
        #expect(usage.name == "Antigravity")
        // Shortest first, under the group's name without "models".
        #expect(usage.windows.map(\.label) == ["Gemini session", "Claude and GPT session", "Gemini week"])
        #expect(usage.windows.map(\.id) == ["Gemini Models:gemini-5h", "Claude and GPT models:other-5h", "Gemini Models:gemini-weekly"])
        #expect(abs(usage.windows[2].usedPercent - 14) < 0.001)
        #expect(usage.windows[0].duration == 18_000)
        // A window not started yet reports its reset at the Unix epoch.
        #expect(usage.windows[1].resetsAt == nil)
    }

    @Test func ignoresUnrelatedResponseDataOnSuccess() throws {
        let reading = try usage(
            #"{"status":"SUCCESS","response":{},"command":{"data":{"groups":[{"buckets":[{"remaining_fraction":0.5}]}]}}}"#)
        #expect(reading.windows.first?.usedPercent == 50)
    }

    @Test func readsTheVersion() {
        #expect(AntigravityProbe.version(in: "agy version 1.2.3 (abc)\n") == [1, 2, 3])
        #expect(AntigravityProbe.version(in: "unknown") == nil)
    }

    @Test(arguments: [("agy 1.5.22", nil), ("agy 2.0.0", nil), ("agy 1.5.21", "1.5.21"), ("agy 1.1.11", "1.1.11"), ("agy", "unknown")])
    func asksOnlyAVersionWithTheUsageCommand(output: String, tooOld: String?) {
        if let tooOld {
            #expect(throws: ProbeError.tooOld(tooOld)) { try AntigravityProbe.checkVersion(output) }
        } else {
            #expect(throws: Never.self) { try AntigravityProbe.checkVersion(output) }
        }
    }

    @Test func tellsASignedOutCLI() {
        #expect(throws: ProbeError.notSignedIn) { try usage(#"{"status":"ERROR","response":"Sign in to continue"}"#) }
        #expect(throws: ProbeError.notSignedIn) { try usage(#"{"status":"LOGIN_REQUIRED"}"#) }
        #expect(throws: ProbeError.noLimits) { try usage("oops") }
    }

    @Test func keepsAFailedReportApartFromASignOut() {
        #expect(throws: ProbeError.noLimits) { try usage(#"{"status":"ERROR","response":"Login service unavailable","debug":"Sign in to continue"}"#) }
        #expect(throws: ProbeError.noLimits) { try usage(#"{"status":"ERROR","response":"Authentication service unavailable"}"#) }
        #expect(throws: ProbeError.noLimits) { try usage(#"{"status":"ERROR","response":"Could not reach the quota service"}"#) }
        #expect(throws: ProbeError.noLimits) { try usage(#"{"status":"INTERRUPTED"}"#) }
    }
}
