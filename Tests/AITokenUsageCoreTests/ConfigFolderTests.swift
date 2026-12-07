import Foundation
import Testing

@testable import AITokenUsageCore

@Suite final class ConfigFolderTests {
    let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private func folder(_ name: String) throws -> URL {
        let url = home.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func signInClaude(_ file: URL, uuid: String) throws {
        try Data(#"{"oauthAccount":{"accountUuid":"\#(uuid)","emailAddress":"\#(uuid)@example.com"},"other":[1,2]}"#.utf8).write(to: file)
    }

    @Test func findsSignedInClaudeFoldersDefaultFirst() throws {
        try signInClaude(home.appending(path: ".claude.json"), uuid: "a")
        _ = try folder(".claude")
        try signInClaude(try folder(".claude-work").appending(path: ".claude.json"), uuid: "b")
        _ = try folder(".claude_signed_out")
        _ = try folder(".claude.bak")

        let folders = ConfigFolder.all(.claude, in: home)
        #expect(folders.map(\.url.lastPathComponent) == [".claude", ".claude-work"])
        #expect(folders.map(\.isDefault) == [true, false])
        #expect(folders[1].claudeAccount(home: home)?.emailAddress == "b@example.com")
    }

    /// A linked `.claude.json`, as a dotfiles repository makes, is read; a pipe is not.
    @Test func readsOnlyARegularClaudeConfig() throws {
        let real = home.appending(path: "elsewhere.json")
        try signInClaude(real, uuid: "a")
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".claude.json"), withDestinationURL: real)
        _ = try folder(".claude")
        #expect(ConfigFolder.all(.claude, in: home).map(\.url.lastPathComponent) == [".claude"])

        let pipe = try folder(".claude-pipe").appending(path: ".claude.json")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        #expect(ConfigFolder.readRegularFile(pipe) == nil)
        #expect(ConfigFolder.readRegularFile(real) != nil)
    }

    @Test func findsCodexHomesByTheirFiles() throws {
        try Data().write(to: try folder(".codex_personal").appending(path: "config.toml"))
        try Data().write(to: try folder(".codex").appending(path: "auth.json"))
        _ = try folder(".codex-notes")

        #expect(ConfigFolder.all(.codex, in: home).map(\.url.lastPathComponent) == [".codex", ".codex_personal"])
    }

    @Test func findsGrokHomesByTheirLogin() throws {
        try Data().write(to: try folder(".grok").appending(path: "auth.json"))
        _ = try folder(".grok-old")

        let folders = ConfigFolder.all(.grok, in: home)
        #expect(folders.map(\.url.lastPathComponent) == [".grok"])
        #expect(folders.first?.activityURL?.lastPathComponent == "sessions")
    }

    @Test func readsAntigravityThroughTheHomeFolder() {
        #expect(ConfigFolder.all(.antigravity, in: home).map(\.url) == [home])
        #expect(ConfigFolder.all(.antigravity, in: home).first?.activityURL == nil)
    }

    @Test func countsALinkedFolderOnce() throws {
        let real = try folder(".codex")
        try Data("{}".utf8).write(to: real.appending(path: "auth.json"))
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".codex-link"), withDestinationURL: real)

        #expect(ConfigFolder.all(.codex, in: home).map(\.url.lastPathComponent) == [".codex"])
    }

    @Test func namesFoldersAfterTheirSuffix() {
        #expect(ConfigFolder(provider: .codex, url: home.appending(path: ".codex"), isDefault: true).displayName == "Codex")
        #expect(ConfigFolder(provider: .codex, url: home.appending(path: ".codex_newground"), isDefault: false).displayName == "Codex · newground")
    }

    @Test(arguments: [(".claude-work", true), (".claude2", true), (".claude_x.y", true), (".claude.json", false), (".claude-..x", false), (".claude", false)])
    func recognizesAccountFolderNames(name: String, isAccount: Bool) {
        #expect(ConfigFolder.isAccountFolderName(name, prefix: ".claude") == isAccount)
    }
}
