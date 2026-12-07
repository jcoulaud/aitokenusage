import Foundation
import Testing

@testable import AITokenUsageCore

/// Reads the signed-in accounts of this Mac through the real CLIs. Run with
/// `make live-test`; it prints what the menu bar would show.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AITU_LIVE"] == "1"))
struct LiveTests {
    @Test func readsEverySignedInAccount() async throws {
        let snapshot = await UsageReader(context: .current(appVersion: "test")).read()
        for account in snapshot.accounts {
            let windows = account.windows.map { "\($0.label) \(Int($0.usedPercent))%" }.joined(separator: ", ")
            print("\(account.provider.displayName) · \(account.plan ?? "?") · \(account.name): \(windows)")
        }
        for tool in snapshot.tools { print("\(tool.provider.displayName): \(tool.state)") }
        let problems = snapshot.tools.filter { $0.hasFailure || $0.state == .missingCLI }
        #expect(problems.isEmpty)
        #expect(!snapshot.accounts.isEmpty)
    }
}
