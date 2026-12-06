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
        #expect(snapshot.failures == 0)
        #expect(snapshot.stale.isEmpty)
    }

    @Test func reportsAMissingCLI() async {
        let snapshot = await reader().read()
        #expect(snapshot.accounts.isEmpty)
        #expect(snapshot.missingCLIs == [.claude])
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
        #expect(snapshot.failures == 2)
    }
}
