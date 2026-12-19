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
        #expect(snapshot.signedOutIDs == ["codex:\(codex.path)"])
        #expect(snapshot.tools.map(\.state) == [.ready(accounts: 1, problem: nil), .signedOut, .notInstalled])
        #expect(snapshot.stale.isEmpty)
    }

    @Test func switchingToAnAPIKeyClearsThePathIdentityWithoutAnAlert() async throws {
        let codex = home.appending(path: ".codex")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try Data().write(to: codex.appending(path: "config.toml"))
        try installScript(
            "codex",
            """
            echo '\(CodexProbeTests.accountLine)'
            echo '{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":45}}}}'
            """)
        let reader = reader()
        let first = await reader.read()
        #expect(first.accounts.map(\.id) == ["codex:\(codex.path)"])
        try installScript(
            "codex",
            """
            echo '{"id":2,"result":{"account":{"type":"apiKey"}}}'
            echo '{"id":3,"error":{"code":-1}}'
            """)
        let snapshot = await reader.read()
        let status = try #require(snapshot.tools.first { $0.provider == .codex })
        #expect(status.state == .noPlan)
        #expect(status.summary.contains("API key"))
        #expect(!status.needsAttention && !status.hasFailure)
        #expect(status.action == nil)
        #expect(snapshot.accounts.isEmpty && snapshot.stale.isEmpty)
        #expect(snapshot.signedOutIDs == ["codex:\(codex.path)"])
        let unrelated = await reader.read(only: [.claude])
        #expect(unrelated.signedOutIDs.isEmpty)
        #expect(unrelated.tools.first { $0.provider == .codex }?.state == .noPlan)
    }

    @Test func retainsAntigravityDuringAnOutageUntilAnExplicitSignOut() async throws {
        let reader = reader()
        try installAgy(version: "1.5.22")
        let first = await reader.read()
        let id = try #require(first.accounts.first?.id)
        for response in ["Authentication service unavailable", "Sign in to continue"] {
            try installScript(
                "agy",
                """
                [ "$1" = "--version" ] && { echo 'agy 1.5.22'; exit 0; }
                echo '{"status":"ERROR","response":"\(response)"}'
                """)
            let snapshot = await reader.read()
            if response == "Sign in to continue" {
                #expect(snapshot.accounts.isEmpty)
                #expect(snapshot.signedOutIDs == [id])
                #expect(snapshot.tools.last?.state == .signedOut)
            } else {
                #expect(snapshot.accounts == first.accounts)
                #expect(snapshot.stale[id] != nil)
                #expect(snapshot.signedOutIDs.isEmpty)
            }
        }
    }

    @Test func strictRetrySkipsNewFoldersAndTheNextReadUsesTheirFreshLimits() async throws {
        try installClaude()
        let reader = reader()
        let copy = home.appending(path: ".claude-copy", directoryHint: .isDirectory)
        let first = await reader.read(hidden: [copy.path])
        #expect(first.accounts.first?.windows.first?.usedPercent == 23.8)
        let retry = await reader.read(only: [.codex], includeNew: false)
        #expect(retry.accounts == first.accounts)
        #expect(retry.readNow.isEmpty)
        #expect(!retry.readFolders.contains { $0.url == copy })
        #expect(!FileManager.default.fileExists(atPath: copy.appending(path: "asked").path))
        let line = ClaudeProbeTests.usageLine.replacing("23.8", with: "95")
        try installScript("claude", "read init; read usage; echo '\(line)'")
        let next = await reader.read(only: [.codex])
        #expect(next.accounts.first?.windows.first?.usedPercent == 95)
        #expect(next.accounts.first?.folderName == "Claude Code")
        #expect(next.readNow == ["claude:user:org"])
        #expect(next.accountByFolder[copy]?.folderName == "Claude Code · copy")
        let kept = await reader.read(hidden: [copy.path], only: [.codex])
        #expect(kept.accounts == next.accounts)
        #expect(kept.readNow.isEmpty)
    }

    @Test func retryDefersAChangedLoginWithoutReportingSignOut() async throws {
        try installClaude()
        let reader = reader()
        let hidden = Set([home.appending(path: ".claude-copy").path])
        let first = await reader.read(hidden: hidden)
        #expect(first.accounts.count == 1)
        try Data(#"{"oauthAccount":{"accountUuid":"new"}}"#.utf8).write(to: home.appending(path: ".claude.json"))
        let retry = await reader.read(hidden: hidden, only: [.codex], includeNew: false)
        #expect(retry.accounts.isEmpty)
        #expect(retry.folders.contains { $0.provider == .claude && $0.isDefault })
        #expect(retry.tools.first?.state == .pending)
        let next = await reader.read(hidden: hidden, only: [.codex])
        #expect(next.accounts.first?.id == "claude:new")
    }

    @Test func namesAFailedFolderAndOffersRetryWithoutExposingAnAddress() async throws {
        try installClaude()
        let added = home.appending(path: "private/alex@example.org", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: added, withIntermediateDirectories: true)
        try Data(#"{"oauthAccount":{"accountUuid":"other"}}"#.utf8).write(to: added.appending(path: ".claude.json"))
        try Data().write(to: added.appending(path: "fail"))
        let snapshot = await reader().read(added: [added])
        let status = try #require(snapshot.tools.first)
        #expect(status.state == .ready(accounts: 1, problem: "Claude Code folder 3: it ended without an answer"))
        #expect(status.action?.title == "Retry")
        #expect(status.needsAttention && status.hasFailure)
        #expect(!status.summary.contains("@") && !status.summary.contains("/"))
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

    @Test func usesABundledCLIAndQuotesSignedOutCommandsWhenNotOnSearchPath() async throws {
        let apps = home.appending(path: "Applications", directoryHint: .isDirectory)
        let codex = apps.appending(path: "Codex.app/Contents/Resources/codex")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(
            """
            #!/bin/sh
            echo '{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}'
            echo '{"id":3,"error":{"code":-32600,"message":"not signed in"}}'
            """.utf8
        ).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)
        let codexFolder = home.appending(path: ".codex", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: codexFolder, withIntermediateDirectories: true)
        try Data().write(to: codexFolder.appending(path: "config.toml"))

        let reader = UsageReader(
            context: ProbeContext(
                home: home, searchPath: [URL(filePath: "/bin")], workingDirectory: home.appending(path: "work"), userName: "me", appVersion: "test",
                scansBundledExecutables: true, verifiesBundledSignatures: false, applicationsDirectories: [apps]))
        let snapshot = await reader.read()
        let status = try #require(snapshot.tools.first { $0.provider == .codex })
        #expect(status.state == .signedOut)
        #expect(status.executable == ResolvedExecutable(url: codex, source: .bundled))
        #expect(status.summary.contains("Sign in once in your browser."))
        #expect(status.action == .signIn(fallbackCommand: "'\(codex.path)' login"))
    }

    @Test func fallsBackToNextAutomaticCandidateOnlyOnLaunchFailure() async throws {
        let brokenBin = home.appending(path: "broken-bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: brokenBin, withIntermediateDirectories: true)
        // A non-existent shebang interpreter causes posix_spawn to fail with ENOENT (CLIError.launchFailed).
        let broken = brokenBin.appending(path: "claude")
        try Data("#!/nonexistent/interpreter\n".utf8).write(to: broken)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: broken.path)
        try installClaude()

        let context = ProbeContext(
            home: home, searchPath: [brokenBin, bin, URL(filePath: "/bin")], workingDirectory: home.appending(path: "work"), userName: "me",
            appVersion: "test")
        let snapshot = await UsageReader(context: context).read()
        #expect(snapshot.accounts.map(\.id) == ["claude:user:org"])
        #expect(snapshot.tools.first?.state == .ready(accounts: 1, problem: nil))

        // An explicit user override never falls back to another candidate.
        let overrideSnapshot = await UsageReader(context: context).read(executables: [.claude: broken])
        #expect(overrideSnapshot.accounts.isEmpty)
        #expect(overrideSnapshot.tools.first?.state == .failing("it could not start"))
    }

    @Test func reportsTheFallbackBundledExecutableWhenSignedOutAfterLaunchFailure() async throws {
        let brokenBin = home.appending(path: "broken-codex-bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: brokenBin, withIntermediateDirectories: true)
        let broken = brokenBin.appending(path: "codex")
        try Data("#!/nonexistent/interpreter\n".utf8).write(to: broken)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: broken.path)

        let apps = home.appending(path: "Applications", directoryHint: .isDirectory)
        let codex = apps.appending(path: "Codex.app/Contents/Resources/codex")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(
            """
            #!/bin/sh
            echo '{"id":2,"result":{"account":null,"requiresOpenaiAuth":true}}'
            echo '{"id":3,"error":{"code":-32600,"message":"not signed in"}}'
            """.utf8
        ).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)
        let codexFolder = home.appending(path: ".codex", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: codexFolder, withIntermediateDirectories: true)
        try Data().write(to: codexFolder.appending(path: "config.toml"))

        let reader = UsageReader(
            context: ProbeContext(
                home: home, searchPath: [brokenBin, URL(filePath: "/bin")], workingDirectory: home.appending(path: "work"), userName: "me",
                appVersion: "test", scansBundledExecutables: true, verifiesBundledSignatures: false, applicationsDirectories: [apps]))
        let snapshot = await reader.read()
        let status = try #require(snapshot.tools.first { $0.provider == .codex })
        #expect(status.state == .signedOut)
        #expect(status.executable == ResolvedExecutable(url: codex, source: .bundled))
        #expect(status.action == .signIn(fallbackCommand: "'\(codex.path)' login"))
    }

    @Test func classifiesAmbiguousClaudeUsageThroughAuthStatus() async throws {
        let noLimits =
            #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":"#
            + #"{"subscription_type":null,"rate_limits_available":false}}}"#
        try installScript(
            "claude",
            """
            if [ "$1" = "auth" ] && [ "$2" = "status" ]; then
              echo '{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty"}'
              exit 1
            fi
            read init; read usage
            echo '\(noLimits)'
            """)
        let signedOut = await reader().read()
        #expect(signedOut.tools.first?.state == .signedOut)
        // Two visible folders (`.claude` and `.claude-copy`): ambiguous, so offers Terminal copy.
        #expect(signedOut.tools.first?.action == .copy("claude auth login"))
        let singleFolder = await reader().read(hidden: [home.appending(path: ".claude-copy").path])
        #expect(singleFolder.tools.first?.state == .signedOut)
        #expect(singleFolder.tools.first?.action == .signIn(fallbackCommand: "claude auth login"))

        try installScript(
            "claude",
            """
            if [ "$1" = "auth" ] && [ "$2" = "status" ]; then
              echo '{"loggedIn":true,"authMethod":"api_key","apiProvider":"firstParty"}'
              exit 0
            fi
            read init; read usage
            echo '\(noLimits)'
            """)
        let apiKey = await reader().read()
        #expect(apiKey.tools.first?.state == .noPlan)

        try installScript(
            "claude",
            """
            if [ "$1" = "auth" ] && [ "$2" = "status" ]; then
              echo 'error: unknown option'
              exit 1
            fi
            read init; read usage
            echo '\(noLimits)'
            """)
        let unknown = await reader().read()
        #expect(unknown.tools.first?.state == .failing("its answer had no limits"))
    }

    @Test func runsExplicitSignInAndReportsExitStatus() async throws {
        try installScript(
            "claude",
            """
            echo "$*" > "$HOME/signin-args"
            [ "$1" = "auth" ] && [ "$2" = "login" ] && exit 0
            exit 1
            """)
        let ok = await reader().signIn(.claude, timeout: .seconds(5))
        #expect(ok)
        #expect(try String(contentsOf: home.appending(path: "signin-args"), encoding: .utf8) == "auth login\n")

        try installScript("claude", "exit 1")
        let failed = await reader().signIn(.claude, timeout: .seconds(5))
        #expect(!failed)
    }

    @Test func suppressesPopoverAttentionForChatGPTAppWithoutCodexFolder() async throws {
        let apps = home.appending(path: "Applications", directoryHint: .isDirectory)
        let codex = apps.appending(path: "ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)

        let reader = UsageReader(
            context: ProbeContext(
                home: home, searchPath: [URL(filePath: "/bin")], workingDirectory: home.appending(path: "work"), userName: "me", appVersion: "test",
                scansBundledExecutables: true, verifiesBundledSignatures: false, applicationsDirectories: [apps]))
        let snapshot = await reader.read()
        let status = try #require(snapshot.tools.first { $0.provider == .codex })
        #expect(status.state == .signedOut)
        #expect(!status.needsAttention)
        #expect(status.action == .signIn(fallbackCommand: "'\(codex.path)' login"))
    }

    @Test func enablesBrowserSignInForAntigravityFrom1528() async throws {
        let reader = reader()
        try installScript(
            "agy",
            """
            [ "$1" = "--version" ] && { echo 'agy 1.5.27'; exit 0; }
            echo '{"status":"ERROR","response":"Sign in to continue"}'
            """)
        let older = await reader.read()
        #expect(older.tools.last?.state == .signedOut)
        #expect(older.tools.last?.action == .copy("agy"))

        try installScript(
            "agy",
            """
            [ "$1" = "--version" ] && { echo 'agy 1.5.28'; exit 0; }
            [ "$1" = "login" ] && { echo "$*" > "$HOME/agy-signin"; exit 0; }
            echo '{"status":"ERROR","response":"Sign in to continue"}'
            """)
        let newer = await reader.read()
        #expect(newer.tools.last?.state == .signedOut)
        #expect(newer.tools.last?.action == .signIn(fallbackCommand: "agy"))
        #expect(await reader.signIn(.antigravity, executable: newer.tools.last?.executable, timeout: .seconds(5)))
        #expect(try String(contentsOf: home.appending(path: "agy-signin"), encoding: .utf8) == "login\n")
    }

    @Test func switchesBetweenExplicitOverrideAndAutomaticResolution() async throws {
        try installClaude()
        let reader = reader()
        let missing = home.appending(path: "no-such-claude")
        let failed = await reader.read(executables: [.claude: missing])
        #expect(failed.accounts.isEmpty)
        #expect(failed.tools.first?.state == .missingCLI)

        let recovered = await reader.read(executables: [:])
        #expect(recovered.accounts.map(\.id) == ["claude:user:org"])
        #expect(recovered.tools.first?.state == .ready(accounts: 1, problem: nil))
    }

    @Test func keepsAntigravityOpenGuardWithAnOverrideExecutable() async throws {
        let customDir = home.appending(path: "custom-agy", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        let customAgy = customDir.appending(path: "agy")
        let report = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.5}]}]}}}"#
        try Data(
            """
            #!/bin/sh
            [ "$1" = "--version" ] && { echo "agy 1.5.22"; exit 0; }
            echo "$PATH" > "$HOME/agy-path"
            printf '%s' '\(report)'
            """.utf8
        ).write(to: customAgy)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: customAgy.path)

        let snapshot = await reader().read(executables: [.antigravity: customAgy])
        #expect(snapshot.tools.last?.state == .ready(accounts: 1, problem: nil))
        let pathParts = try String(contentsOf: home.appending(path: "agy-path"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":").map(String.init)
        #expect(pathParts.first?.hasSuffix("/launchers") == true)
        #expect(pathParts.contains(customDir.path))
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

    @Test func missingCommandCannotKeepThePreviousLogin() {
        let result = merge([Self.work.url: .failure(ProbeError.cliNotFound)], last: [Self.work.url: reading("a")], accountID: "b")
        #expect(result.accounts.isEmpty && result.readings.isEmpty)
        let unknown = merge([Self.work.url: .failure(ProbeError.cliNotFound)], last: [Self.work.url: reading("a")])
        #expect(unknown.accounts.isEmpty && unknown.readings.isEmpty)
        let unchanged = merge([Self.work.url: .failure(ProbeError.cliNotFound)], last: [Self.work.url: reading("a")], accountID: "a")
        #expect(unchanged.stale["claude:a"] == "its command is missing")
    }

    @Test func ranksCurrentSuccessBeforeTimeAndKeepsThePreferredName() {
        func sample(_ folder: ConfigFolder, _ seconds: TimeInterval) -> AccountUsage {
            AccountUsage(
                provider: .claude, accountID: "a", name: folder.accountName, folderName: folder.displayName, plan: nil,
                windows: [], checkedAt: Date(timeIntervalSince1970: seconds))
        }
        let results: UsageReader.Results = [Self.work.url: .success(sample(Self.work, 20)), Self.copy.url: .success(sample(Self.copy, 10))]
        for fresh in [Set([Self.copy.url]), Set(results.keys)] {
            let merged = UsageReader.merge(folders: [Self.work, Self.copy], results: results, last: [:], fresh: fresh) { _ in "claude:a" }
            #expect(merged.accounts == [sample(Self.work, fresh.count == 1 ? 10 : 20)])
            #expect(merged.readNow == ["claude:a"])
        }
        let switched = UsageReader.merge(folders: [Self.copy], results: results, last: [:], fresh: [Self.copy.url]) { _ in "claude:b" }
        #expect(switched.readNow.isEmpty)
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
