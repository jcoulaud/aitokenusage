import Foundation
import Testing

@testable import AITokenUsageCore

/// The reader against fake CLIs: a `claude` that answers, or fails while its
/// config folder holds a `fail` file.
@Suite final class UsageReaderTests {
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

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private func installScript(_ name: String, _ body: String) throws {
        let file = bin.appending(path: name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func installClaude() throws {
        try installScript(
            "claude",
            """
            dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
            : > "$dir/asked"
            [ -e "$dir/fail" ] && exit 1
            read init; read usage
            echo '\(ClaudeProbeTests.usageLine)'
            """)
    }

    /// A fake `agy` that prints `version`, and writes the arguments it was
    /// asked its report with; it logs each version check, and waits `delay`
    /// seconds before its report.
    private func installAgy(version: String, delay: Double = 0) throws {
        let report = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.5}]}]}}}"#
        try installScript(
            "agy",
            """
            [ "$1" = "--version" ] && { echo version >> "$HOME/checks"; echo "agy \(version)"; exit 0; }
            echo "$*" > "$HOME/asked"
            sleep \(delay)
            printf '%s' '\(report)'
            """)
    }

    private func reader() -> UsageReader {
        UsageReader(
            context: ProbeContext(
                home: home, searchPath: [bin, URL(filePath: "/bin")], workingDirectory: home.appending(path: "work"), userName: "me", appVersion: "test"))
    }

    @Test func dropsASignedOutCodexFolder() async throws {
        let codex = home.appending(path: ".codex")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try Data().write(to: codex.appending(path: "config.toml"))
        try installScript(
            "codex",
            """
            echo '{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}'
            echo '{"id":3,"error":{"code":-32600,"message":"not signed in"}}'
            """)
        try installClaude()

        let snapshot = await reader().read()
        #expect(snapshot.accounts.map(\.provider) == [.claude])
        #expect(snapshot.tools.map(\.state) == [.ready(accounts: 1, problem: nil), .signedOut, .notInstalled])
        #expect(snapshot.stale.isEmpty)
    }

    @Test func startsNoCLIOfAToolTurnedOff() async throws {
        try installClaude()
        let snapshot = await reader().read(off: [.claude])
        #expect(snapshot.accounts.isEmpty)
        #expect(snapshot.tools.first?.state == .off)
    }

    @Test func startsNoCLIForAHiddenFolder() async throws {
        try installClaude()
        let copy = home.appending(path: ".claude-copy", directoryHint: .isDirectory)
        let snapshot = await reader().read(hidden: [copy.path])
        #expect(snapshot.accounts.map(\.id) == ["claude:user:org"])
        #expect(snapshot.folders.filter { $0.provider == .claude }.map(\.shortPath) == ["~/.claude", "~/.claude-copy"])
        #expect(snapshot.accountByFolder[copy] == nil)
        #expect(FileManager.default.fileExists(atPath: home.appending(path: ".claude/asked").path))
        #expect(!FileManager.default.fileExists(atPath: copy.appending(path: "asked").path))
    }

    @Test func tellsWhenEveryFolderIsHidden() async throws {
        try installClaude()
        let hidden = Set([".claude", ".claude-copy"].map { home.appending(path: $0).path })
        let snapshot = await reader().read(hidden: hidden)
        #expect(snapshot.accounts.isEmpty)
        #expect(!snapshot.readFolders.contains { $0.provider == .claude })
        #expect(snapshot.tools.first?.state == .hidden)
        #expect(snapshot.tools.first?.needsAttention == false)
    }

    @Test(arguments: ["1.1.11", "1.5.21"])
    func neverAsksAnOldAntigravityForItsReport(version: String) async throws {
        try installAgy(version: version)
        let snapshot = await reader().read()
        #expect(snapshot.tools.last?.state == .tooOld(version: version))
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: "asked").path))
    }

    @Test func readsAntigravityFromItsReport() async throws {
        try installAgy(version: "1.5.22")
        let snapshot = await reader().read()
        #expect(snapshot.tools.last?.state == .ready(accounts: 1, problem: nil))
        #expect(snapshot.accounts.first?.windows.map(\.usedPercent) == [50])
        #expect(try String(contentsOf: home.appending(path: "asked"), encoding: .utf8) == "usage --json\n")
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
        #expect(snapshot.stale == ["claude:user:org": "it ended without an answer"])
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

    @Test func startsClaudeOnceForTwoFoldersOfOneAccount() async throws {
        try installClaude()
        let reader = reader()
        let snapshot = await reader.read()
        let copy = home.appending(path: ".claude-copy", directoryHint: .isDirectory)
        #expect(FileManager.default.fileExists(atPath: home.appending(path: ".claude/asked").path))
        #expect(!FileManager.default.fileExists(atPath: copy.appending(path: "asked").path))
        // The folder not asked shows the account it shares, under its own name.
        #expect(snapshot.accountByFolder[copy]?.id == "claude:user:org")
        #expect(snapshot.accountByFolder[copy]?.folderName == "Claude Code · copy")

        try Data().write(to: home.appending(path: ".claude/fail"))
        let next = await reader.read()
        #expect(FileManager.default.fileExists(atPath: copy.appending(path: "asked").path))
        #expect(next.stale.isEmpty)
    }

    @Test func checksTheAntigravityVersionOncePerInstall() async throws {
        try installAgy(version: "1.5.22")
        let reader = reader()
        _ = await reader.read()
        _ = await reader.read()
        let checks = { (try? String(contentsOf: self.home.appending(path: "checks"), encoding: .utf8)) ?? "" }
        #expect(checks() == "version\n")
        // An update replaces the file.
        try installAgy(version: "1.5.23")
        let snapshot = await reader.read()
        #expect(checks() == "version\nversion\n")
        #expect(snapshot.tools.last?.state == .ready(accounts: 1, problem: nil))
    }

    @Test func showsAFastToolBeforeASlowOneAnswers() async throws {
        try installClaude()
        try installAgy(version: "1.5.22", delay: 2)
        let seen = Seen()
        let snapshot = await reader().read { partial in await seen.add(partial.accounts.map(\.provider)) }
        #expect(await seen.lists.first == [.claude])
        #expect(snapshot.accounts.map(\.provider) == [.claude, .antigravity])
    }

    /// A cold start where the first folder fails and its sibling answers: one account, no problem to tell.
    @Test func coversAFailedFolderWithItsSiblingsReading() async throws {
        try installClaude()
        try Data().write(to: home.appending(path: ".claude/fail"))
        let snapshot = await reader().read()
        #expect(snapshot.accounts.map(\.id) == ["claude:user:org"])
        #expect(snapshot.tools.first?.state == .ready(accounts: 1, problem: nil))
    }

    /// While a slow tool probes again, its failed reading stays stale.
    @Test func keepsAStaleReadingStaleWhileItsToolProbes() async throws {
        try installClaude()
        try installAgy(version: "1.5.22")
        let reader = reader()
        _ = await reader.read()
        try installScript("agy", "[ \"$1\" = --version ] && { echo 'agy 1.5.22'; exit 0; }; exit 1")
        _ = await reader.read()
        try installAgy(version: "1.5.22", delay: 2)
        let seen = SeenStale()
        _ = await reader.read { partial in await seen.add(partial.stale.keys.contains { $0.hasPrefix("antigravity:") }) }
        #expect(await seen.values.first == true)
    }

    @Test func readsOnlyTheToolsAskedAndKeepsTheOthers() async throws {
        try installClaude()
        try installAgy(version: "1.5.22")
        let reader = reader()
        _ = await reader.read()
        try FileManager.default.removeItem(at: home.appending(path: ".claude/asked"))
        let snapshot = await reader.read(only: [.antigravity])
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".claude/asked").path))
        #expect(snapshot.accounts.map(\.provider) == [.claude, .antigravity])
        #expect(snapshot.stale.isEmpty)
        #expect(snapshot.tools.first?.state == .ready(accounts: 1, problem: nil))
    }

    /// A folder signed in to another account since is read again with any tool.
    @Test func readsAFolderAgainOnceItsAccountChanged() async throws {
        try installClaude()
        try installAgy(version: "1.5.22")
        let reader = reader()
        _ = await reader.read()
        let other = Data(#"{"oauthAccount":{"accountUuid":"other","emailAddress":"other@example.com"}}"#.utf8)
        try other.write(to: home.appending(path: ".claude-copy/.claude.json"))
        try? FileManager.default.removeItem(at: home.appending(path: ".claude-copy/asked"))
        let snapshot = await reader.read(only: [.antigravity])
        #expect(FileManager.default.fileExists(atPath: home.appending(path: ".claude-copy/asked").path))
        #expect(snapshot.accounts.filter { $0.provider == .claude }.count == 2)
        // The first folder's account was kept, not read again.
        #expect(snapshot.readNow.contains("claude:other"))
        #expect(!snapshot.readNow.contains("claude:user:org"))
    }

    @Test func reportsTheAntigravityAppWithoutItsCLI() async throws {
        try FileManager.default.createDirectory(at: home.appending(path: ".gemini/antigravity"), withIntermediateDirectories: true)
        let snapshot = await reader().read()
        #expect(snapshot.tools.last?.state == .missingCLI)
    }
}

/// The lists of providers a read's progress gave, in order.
private actor Seen {
    var lists: [[Provider]] = []
    func add(_ list: [Provider]) { lists.append(list) }
}

/// Whether each progress of a read had a stale Antigravity account.
private actor SeenStale {
    var values: [Bool] = []
    func add(_ value: Bool) { values.append(value) }
}

/// How a refresh merges its results with the last readings.
@Suite struct MergeTests {
    static let work = ConfigFolder(provider: .claude, url: URL(filePath: "/Users/me/.claude-work"), isDefault: false)
    static let copy = ConfigFolder(provider: .claude, url: URL(filePath: "/Users/me/.claude-copy"), isDefault: false)

    private func reading(_ accountID: String) -> AccountUsage {
        AccountUsage(
            provider: .claude, accountID: accountID, name: accountID, folderName: accountID, plan: nil,
            windows: [UsageWindow(id: "w", kind: .session, usedPercent: 10, resetsAt: nil)], checkedAt: .now)
    }

    private func merge(
        _ results: UsageReader.Results, last: [URL: AccountUsage] = [:], folders: [ConfigFolder] = [work], accountID: String? = nil
    ) -> UsageReader.Merged {
        UsageReader.merge(folders: folders, results: results, last: last) { _ in accountID.map { AccountUsage.id(provider: .claude, accountID: $0) } }
    }

    @Test func keepsTheLastReadingOfAFailedProbe() {
        let merged = merge([Self.work.url: .failure(CLIError.timedOut)], last: [Self.work.url: reading("a")], accountID: "a")
        #expect(merged.accounts.map(\.id) == ["claude:a"])
        #expect(merged.stale == ["claude:a": "it did not answer in time"])
        #expect(merged.passing == [Self.work.url])
    }

    @Test func dropsAReadingKeptForAnAccountTheFolderLeft() {
        let merged = merge([Self.work.url: .success(reading("a"))], last: [Self.work.url: reading("a")], accountID: "b")
        #expect(merged.accounts.isEmpty)
        #expect(merged.readings.isEmpty)
    }

    @Test func dropsTheReadingOfAnotherAccount() {
        let merged = merge([Self.work.url: .failure(CLIError.timedOut)], last: [Self.work.url: reading("a")], accountID: "b")
        #expect(merged.accounts.isEmpty)
        #expect(merged.passing.isEmpty)
    }

    @Test func dropsTheReadingOfASignedOutFolder() {
        let merged = merge([Self.work.url: .failure(ProbeError.notSignedIn)], last: [Self.work.url: reading("a")])
        #expect(merged.accounts.isEmpty)
        #expect(merged.readings.isEmpty)
    }

    @Test func forgetsAFolderThatIsGone() {
        #expect(merge([:], last: [Self.copy.url: reading("a")], folders: []).readings.isEmpty)
    }

    @Test func showsAnAccountOnceFreshOverStale() {
        let merged = merge(
            [Self.work.url: .failure(CLIError.timedOut), Self.copy.url: .success(reading("a"))], last: [Self.work.url: reading("a")],
            folders: [Self.work, Self.copy], accountID: "a")
        #expect(merged.accounts.map(\.id) == ["claude:a"])
        #expect(merged.stale.isEmpty)
    }
}
