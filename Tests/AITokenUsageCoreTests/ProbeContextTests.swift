import Foundation
import Testing

@testable import AITokenUsageCore

@Suite struct ProbeContextTests {
    static let home = URL(filePath: "/Users/me", directoryHint: .isDirectory)
    static let context = ProbeContext(
        home: home, searchPath: [URL(filePath: "/bin")], workingDirectory: URL(filePath: "/tmp/probe"), userName: "me", appVersion: "test")

    /// The variables the CLI of `folder` gets, with `/bin/sh` standing in for it.
    private func environment(_ folder: ConfigFolder) throws -> [String: String] {
        let bin = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bin) }
        try FileManager.default.createSymbolicLink(at: bin.appending(path: folder.provider.executableName), withDestinationURL: URL(filePath: "/bin/sh"))
        let context = ProbeContext(home: Self.home, searchPath: [bin], workingDirectory: URL(filePath: "/tmp/probe"), userName: "me", appVersion: "test")
        return try context.command(for: folder, arguments: [], input: []).environment
    }

    @Test func passesOnlyHomePathAndUser() throws {
        let environment = try environment(ConfigFolder(provider: .claude, url: Self.home.appending(path: ".claude"), isDefault: true))
        #expect(Set(environment.keys) == ["HOME", "PATH", "USER"])
        #expect(environment["HOME"] == "/Users/me")
        #expect(environment["USER"] == "me")
    }

    @Test func pointsTheCLIAtAnotherAccountsFolder() throws {
        let environment = try environment(ConfigFolder(provider: .codex, url: Self.home.appending(path: ".codex_work"), isDefault: false))
        #expect(Set(environment.keys) == ["HOME", "PATH", "USER", "CODEX_HOME"])
        #expect(environment["CODEX_HOME"] == "/Users/me/.codex_work")
    }

    @Test func throwsWithoutTheCLI() {
        #expect(throws: ProbeError.cliNotFound) {
            try Self.context.command(for: ConfigFolder(provider: .antigravity, url: Self.home, isDefault: true), arguments: [], input: [])
        }
    }

    @Test func searchesInstallsAndHomebrewBeforeVersionManagerShims() {
        let path = ProbeContext.defaultSearchPath(home: Self.home).map(\.path)
        let index = { (folder: String) in path.firstIndex { $0.hasPrefix(folder) } ?? .max }
        #expect(index("/Users/me/.local/bin") < index("/opt/homebrew/bin"))
        #expect(index("/opt/homebrew/bin") < index("/Users/me/.local/share/mise/shims"))
        #expect(index("/opt/homebrew/bin") < index("/Users/me/.asdf/shims"))
        #expect(path.suffix(2) == ["/usr/bin", "/bin"])
    }

    @Test func searchesPackageManagerAndNixFolders() {
        let path = ProbeContext.defaultSearchPath(home: Self.home).map(\.path)
        let index = { (folder: String) in path.firstIndex(of: folder) ?? .max }
        #expect(index("/Users/me/Library/pnpm") < index("/opt/homebrew/bin"))
        #expect(index("/Users/me/.nix-profile/bin") < index("/Users/me/.nodenv/shims"))
        #expect(path.contains("/opt/local/bin"))
        #expect(path.contains("/run/current-system/sw/bin"))
    }

    @Test func rescansTheSearchPathOnlyWhenAskedTo() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        var context = ProbeContext(home: home, searchPath: [], workingDirectory: home, userName: "me", appVersion: "test")
        try FileManager.default.createDirectory(at: home.appending(path: ".nvm/versions/node/v24.1.0/bin"), withIntermediateDirectories: true)
        #expect(context.rescanned().searchPath.isEmpty)
        context.rescansSearchPath = true
        #expect(context.rescanned().searchPath.contains { $0.path.hasSuffix("v24.1.0/bin") })
    }

    @Test func searchesAdditionalPackageManagerAndVersionedNodeFolders() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        for relative in [
            ".config/nvm/versions/node/v20.9.0/bin",
            ".config/nvm/versions/node/v22.10.0/bin",
            ".local/share/fnm/node-versions/v22.2.0/installation/bin",
            ".local/share/mise/installs/node/22.14.0/bin",
        ] {
            try FileManager.default.createDirectory(at: home.appending(path: relative), withIntermediateDirectories: true)
        }
        let path = ProbeContext.defaultSearchPath(home: home, userName: "me").map(\.path)
        #expect(path.contains(home.appending(path: ".cargo/bin").path))
        #expect(path.contains(home.appending(path: ".npm-packages/bin").path))
        #expect(path.contains(home.appending(path: ".config/yarn/global/node_modules/.bin").path))
        #expect(path.contains("/etc/profiles/per-user/me/bin"))
        #expect(path.contains("/nix/var/nix/profiles/default/bin"))
        let newer = try #require(path.firstIndex { $0.hasSuffix(".config/nvm/versions/node/v22.10.0/bin") })
        let older = try #require(path.firstIndex { $0.hasSuffix(".config/nvm/versions/node/v20.9.0/bin") })
        #expect(newer < older)
        #expect(path.contains { $0.hasSuffix("fnm/node-versions/v22.2.0/installation/bin") })
        #expect(path.contains { $0.hasSuffix("mise/installs/node/22.14.0/bin") })
    }

    @Test func ignoresDirectoriesAndBrokenSymlinksWhenFindingExecutables() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let badDir = root.appending(path: "bad-dir", directoryHint: .isDirectory)
        let brokenDir = root.appending(path: "broken-dir", directoryHint: .isDirectory)
        let goodDir = root.appending(path: "good-dir", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: badDir.appending(path: "claude"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: brokenDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: goodDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: brokenDir.appending(path: "claude"), withDestinationURL: root.appending(path: "does-not-exist"))
        let valid = goodDir.appending(path: "claude")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: valid)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: valid.path)

        let context = ProbeContext(
            home: root, searchPath: [badDir, brokenDir, goodDir], workingDirectory: root, userName: "me", appVersion: "test")
        #expect(context.executable(for: .claude) == ResolvedExecutable(url: valid, source: .searchPath))
        #expect(!ProbeContext.isExecutableRegularFile(badDir.appending(path: "claude")))
        #expect(!ProbeContext.isExecutableRegularFile(brokenDir.appending(path: "claude")))
    }

    @Test func discoversBundledClaudeAndCodexInPrecedenceAndVersionOrder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let apps = root.appending(path: "Applications", directoryHint: .isDirectory)
        let makeExecutable = { (url: URL) throws in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let oldExt = root.appending(path: ".vscode/extensions/anthropic.claude-code-2.1.9-darwin-arm64/resources/native-binary/claude")
        let newExt = root.appending(path: ".cursor/extensions/anthropic.claude-code-2.1.100-darwin-arm64/resources/native-binary/claude")
        let desktopClaude = root.appending(
            path: "Library/Application Support/Claude/claude-code/2.1.50/abc123/claude.app/Contents/MacOS/claude")
        let nativeClaude = root.appending(path: ".local/share/claude/versions/2.1.10")
        let newerNativeClaude = root.appending(path: ".local/share/claude/versions/2.1.100")
        for file in [oldExt, newExt, desktopClaude, nativeClaude, newerNativeClaude] { try makeExecutable(file) }

        #if arch(arm64)
            let codexArch = "macos-aarch64"
        #else
            let codexArch = "macos-x86_64"
        #endif
        let oldCodexExt = root.appending(path: ".vscode/extensions/openai.chatgpt-0.4.9/bin/\(codexArch)/codex")
        let newCodexExt = root.appending(path: ".cursor/extensions/openai.chatgpt-0.4.12/bin/\(codexArch)/codex")
        let codexDesktop = apps.appending(path: "Codex.app/Contents/Resources/codex")
        let chatGPTCodex = apps.appending(path: "ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        for file in [oldCodexExt, newCodexExt, codexDesktop, chatGPTCodex] { try makeExecutable(file) }

        let context = ProbeContext(
            home: root, searchPath: [], workingDirectory: root, userName: "me", appVersion: "test",
            scansBundledExecutables: true, verifiesBundledSignatures: false, applicationsDirectories: [apps])
        #expect(
            context.executables(for: .claude).map(\.url) == [newerNativeClaude, nativeClaude, desktopClaude, newExt, oldExt])
        #expect(context.executables(for: .codex).map(\.url) == [codexDesktop, chatGPTCodex, newCodexExt, oldCodexExt])
        #expect(context.executables(for: .claude).allSatisfy { $0.source == .bundled })
        #expect(ProbeContext.validatedExecutable(apps.appending(path: "Codex.app"), for: .codex) == codexDesktop)
        #expect(ProbeContext.validatedExecutable(apps.appending(path: "ChatGPT.app"), for: .codex) == chatGPTCodex)
        #expect(ProbeContext.validatedExecutable(apps.appending(path: "Codex.app"), for: .antigravity) == nil)
        // A desktop Claude.app whose Contents/MacOS holds "Claude" (GUI) must never match as the CLI.
        let claudeDesktopApp = apps.appending(path: "Claude.app", directoryHint: .isDirectory)
        try makeExecutable(claudeDesktopApp.appending(path: "Contents/MacOS/Claude"))
        #expect(ProbeContext.validatedExecutable(claudeDesktopApp, for: .claude) == nil)
        let claudeCLIApp = root.appending(path: "Library/Application Support/Claude/claude-code/2.1.50/abc123/claude.app")
        #expect(ProbeContext.validatedExecutable(claudeCLIApp, for: .claude) == desktopClaude)
    }

    @Test func explicitOverrideWinsAndNeverFallsBackWhenMissing() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appending(path: "bin", directoryHint: .isDirectory)
        let customDir = root.appending(path: "custom", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        let standard = bin.appending(path: "claude")
        let custom = customDir.appending(path: "my-claude")
        for file in [standard, custom] {
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }

        let chosen = ProbeContext(
            home: root, searchPath: [bin], workingDirectory: root, userName: "me", appVersion: "test",
            customExecutables: [.claude: custom])
        #expect(chosen.executables(for: .claude) == [ResolvedExecutable(url: custom, source: .override)])
        let folder = ConfigFolder(provider: .claude, url: root.appending(path: ".claude"), isDefault: true)
        let command = try chosen.command(for: folder, arguments: [], input: [])
        #expect(command.environment["PATH"]?.split(separator: ":").first == Substring(customDir.path))

        let missing = ProbeContext(
            home: root, searchPath: [bin], workingDirectory: root, userName: "me", appVersion: "test",
            customExecutables: [.claude: root.appending(path: "gone")])
        #expect(missing.executables(for: .claude).isEmpty)
    }

    @Test func keepsBundledFoldersOutOfProbePath() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let apps = root.appending(path: "Applications", directoryHint: .isDirectory)
        let codex = apps.appending(path: "Codex.app/Contents/Resources/codex")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)

        let context = ProbeContext(
            home: root, searchPath: [URL(filePath: "/bin")], workingDirectory: root, userName: "me", appVersion: "test",
            scansBundledExecutables: true, verifiesBundledSignatures: false, applicationsDirectories: [apps])
        let folder = ConfigFolder(provider: .codex, url: root.appending(path: ".codex"), isDefault: true)
        let command = try context.command(for: folder, arguments: [], input: [])
        #expect(command.executable == codex)
        #expect(command.environment["PATH"] == "/bin")
    }
}
