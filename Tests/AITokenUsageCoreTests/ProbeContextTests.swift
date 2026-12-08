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
}
