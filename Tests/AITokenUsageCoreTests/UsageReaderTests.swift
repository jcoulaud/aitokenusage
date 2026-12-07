import Foundation
import Testing

@testable import AITokenUsageCore

/// The reader against a fake `claude` that answers, or fails while its
/// config folder holds a `fail` file.
@Suite struct UsageReaderTests {
    let home: URL
    let bin: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        bin = home.appending(path: "bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        // Two folders signed in to one account.
        for folder in [".claude", ".claude-copy"] {
            try FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true)
        }
        let account = Data(#"{"oauthAccount":{"accountUuid":"user","organizationUuid":"org","emailAddress":"me@example.com"}}"#.utf8)
        try account.write(to: home.appending(path: ".claude.json"))
        try account.write(to: home.appending(path: ".claude-copy/.claude.json"))
    }

    private func installClaude() throws {
        let script = """
            #!/bin/sh
            dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
            [ -e "$dir/fail" ] && exit 1
            read init; read usage
            echo '\(ClaudeProbeTests.usageLine)'
            """
        let file = bin.appending(path: "claude")
        try Data(script.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func reader() -> UsageReader {
        UsageReader(context: ProbeContext(home: home, searchPath: [bin, URL(filePath: "/bin")], workingDirectory: home, userName: "me", appVersion: "test"))
    }

    @Test func dropsASignedOutCodexFolder() async throws {
        let codex = home.appending(path: ".codex")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try Data().write(to: codex.appending(path: "config.toml"))
        let script = """
            #!/bin/sh
            echo '{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}'
            echo '{"id":3,"error":{"code":-32600,"message":"not signed in"}}'
            """
        let file = bin.appending(path: "codex")
        try Data(script.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        try installClaude()

        let snapshot = await reader().read()
        #expect(snapshot.accounts.map(\.provider) == [.claude])
        #expect(snapshot.tools.map(\.state) == [.ready(accounts: 1, problem: nil), .signedOut, .notInstalled, .notInstalled])
        #expect(snapshot.stale.isEmpty)
    }

    @Test func startsNoCLIOfAToolTurnedOff() async throws {
        try installClaude()
        let snapshot = await reader().read(off: [.claude])
        #expect(snapshot.accounts.isEmpty)
        #expect(snapshot.tools.first?.state == .off)
    }

    /// A fake `agy` that prints `version`, and writes the arguments it was asked its report with.
    private func installAgy(version: String) throws {
        let report = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.5}]}]}}}"#
        let script = """
            #!/bin/sh
            [ "$1" = "--version" ] && { echo "agy \(version)"; exit 0; }
            echo "$*" > "$HOME/asked"
            printf '%s' '\(report)'
            """
        let file = bin.appending(path: "agy")
        try Data(script.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    @Test func neverAsksAnOldAntigravityForItsReport() async throws {
        try installAgy(version: "1.1.9")
        let snapshot = await reader().read()
        #expect(snapshot.tools.last?.state == .tooOld(version: "1.1.9"))
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: "asked").path))
    }

    @Test(arguments: [("1.2.0", "-p /usage --output-format json"), ("1.5.22", "usage --json")])
    func readsAntigravityFromItsReport(version: String, arguments: String) async throws {
        try installAgy(version: version)
        let snapshot = await reader().read()
        #expect(snapshot.tools.last?.state == .ready(accounts: 1, problem: nil))
        #expect(snapshot.accounts.first?.windows.map(\.usedPercent) == [50])
        #expect(try String(contentsOf: home.appending(path: "asked"), encoding: .utf8) == arguments + "\n")
    }

    @Test func reportsAMissingCLI() async {
        let snapshot = await reader().read()
        #expect(snapshot.accounts.isEmpty)
        #expect(snapshot.tools.first?.state == .missingCLI)
    }

    @Test func showsOneAccountForTwoFolders() async throws {
        try installClaude()
        let snapshot = await reader().read()
        #expect(snapshot.accounts.map(\.id) == ["claude:user:org"])
        #expect(snapshot.stale.isEmpty)
    }

    @Test func prefersAFreshReadingOverAStaleOne() async throws {
        try installClaude()
        let reader = reader()
        _ = await reader.read()
        try Data().write(to: home.appending(path: ".claude/fail"))

        let snapshot = await reader.read()
        #expect(snapshot.accounts.count == 1)
        #expect(snapshot.stale.isEmpty)
    }

    @Test func keepsTheLastReadingWhenEveryProbeFails() async throws {
        try installClaude()
        let reader = reader()
        _ = await reader.read()
        try Data().write(to: home.appending(path: ".claude/fail"))
        try Data().write(to: home.appending(path: ".claude-copy/fail"))

        let snapshot = await reader.read()
        #expect(snapshot.accounts.count == 1)
        #expect(snapshot.stale == ["claude:user:org"])
        // The account's own line tells it is not fresh; the tool needs no step.
        #expect(snapshot.tools.first?.state == .ready(accounts: 1, problem: nil))
    }

    @Test func reportsAFailedReadWithNothingToShow() async throws {
        try installClaude()
        try Data().write(to: home.appending(path: ".claude/fail"))
        try Data().write(to: home.appending(path: ".claude-copy/fail"))
        let snapshot = await reader().read()
        #expect(snapshot.tools.first?.state == .failing("it ended without an answer"))
    }

    @Test func reportsTheAntigravityAppWithoutItsCLI() async throws {
        try FileManager.default.createDirectory(at: home.appending(path: ".gemini/antigravity"), withIntermediateDirectories: true)
        let snapshot = await reader().read()
        #expect(snapshot.tools.last?.state == .missingCLI)
    }
}
