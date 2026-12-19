import Darwin
import Foundation
import Security
import os

/// How the app found a provider's CLI executable.
package struct ResolvedExecutable: Hashable, Sendable {
    package enum Source: Hashable, Sendable {
        /// Chosen by the person in Settings or the popover.
        case override
        /// Found on the standard command search path.
        case searchPath
        /// Found inside a native version store, desktop app bundle, or editor extension.
        case bundled
    }

    package let url: URL
    package let source: Source
}

/// Where and how the CLIs run.
package struct ProbeContext: Sendable {
    let home: URL
    /// The folders searched for the CLIs, which are also their PATH. An app
    /// started from Finder gets a short PATH, so these are fixed.
    private(set) var searchPath: [URL]
    /// An empty folder of the app's own, so no project settings or
    /// instructions apply to a probe.
    let workingDirectory: URL
    let userName: String
    let appVersion: String
    /// True to search the default folders again on each read, so a CLI
    /// installed under a new nvm version is found without a restart.
    var rescansSearchPath = false
    /// True to also search native version stores, desktop app bundles, and
    /// editor extensions when the search path has no CLI for a provider.
    var scansBundledExecutables = false
    /// True to require a valid Apple-chained vendor code signature on
    /// automatically discovered bundled binaries.
    var verifiesBundledSignatures = false
    /// Folders searched for desktop app bundles such as Codex.app.
    var applicationsDirectories: [URL]
    /// Explicit CLI executables chosen by the person, per provider.
    var customExecutables: [Provider: URL] = [:]
    /// Resolved candidate executables per enabled provider for the current read.
    private(set) var resolvedExecutables: [Provider: [ResolvedExecutable]] = [:]

    /// How long a CLI gets to answer.
    static let timeout = Duration.seconds(20)

    init(
        home: URL, searchPath: [URL], workingDirectory: URL, userName: String, appVersion: String,
        rescansSearchPath: Bool = false, scansBundledExecutables: Bool = false, verifiesBundledSignatures: Bool = false,
        applicationsDirectories: [URL]? = nil, customExecutables: [Provider: URL] = [:]
    ) {
        self.home = home
        self.searchPath = searchPath
        self.workingDirectory = workingDirectory
        self.userName = userName
        self.appVersion = appVersion
        self.rescansSearchPath = rescansSearchPath
        self.scansBundledExecutables = scansBundledExecutables
        self.verifiesBundledSignatures = verifiesBundledSignatures
        self.applicationsDirectories =
            applicationsDirectories
            ?? [URL(filePath: "/Applications", directoryHint: .isDirectory), home.appending(path: "Applications", directoryHint: .isDirectory)]
        self.customExecutables = customExecutables
    }

    /// The context of the person running the app.
    package static func current(appVersion: String) -> ProbeContext {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let userName = NSUserName()
        return ProbeContext(
            home: home, searchPath: defaultSearchPath(home: home, userName: userName),
            workingDirectory: FileManager.default.temporaryDirectory.appending(path: "app.aitokenusage/probe", directoryHint: .isDirectory),
            userName: userName, appVersion: appVersion, rescansSearchPath: true, scansBundledExecutables: true, verifiesBundledSignatures: true)
    }

    /// This context with its search path read again, when it rescans.
    func rescanned() -> ProbeContext {
        guard rescansSearchPath else { return self }
        var context = self
        context.searchPath = Self.defaultSearchPath(home: home, userName: userName)
        return context
    }

    /// This context ready for a refresh: search path rescanned, overrides applied,
    /// and each enabled provider's executables resolved once.
    func prepared(off: Set<Provider>, overrides: [Provider: URL]) -> ProbeContext {
        var context = rescanned()
        context.customExecutables = overrides
        var resolved: [Provider: [ResolvedExecutable]] = [:]
        for provider in Provider.allCases where !off.contains(provider) {
            resolved[provider] = context.discoverExecutables(for: provider)
        }
        context.resolvedExecutables = resolved
        return context
    }

    /// The usual install folders of the CLIs and of the `node` that npm
    /// installs need, then the version managers' shims and versioned Node bins.
    static func defaultSearchPath(home: URL, userName: String = "") -> [URL] {
        let installs = [
            ".local/bin", ".claude/local", ".claude/local/node_modules/.bin", ".bun/bin", ".npm-global/bin", ".npm-packages/bin", ".npm/bin",
            ".volta/bin", "Library/pnpm", ".local/share/pnpm", ".yarn/bin", ".config/yarn/global/node_modules/.bin", ".cargo/bin",
        ].map { home.appending(path: $0).path }
        var systems = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", home.appending(path: ".nix-profile/bin").path]
        if !userName.isEmpty { systems.append("/etc/profiles/per-user/\(userName)/bin") }
        systems += ["/nix/var/nix/profiles/default/bin", "/run/current-system/sw/bin"]
        let managers = [
            ".local/share/mise/shims", ".asdf/shims", ".nodenv/shims", ".proto/shims", ".local/share/fnm/aliases/default/bin",
            "Library/Application Support/fnm/aliases/default/bin",
        ].map { home.appending(path: $0).path }
        let versionedNodes =
            versionedBins(in: home.appending(path: ".nvm/versions/node", directoryHint: .isDirectory), suffix: "bin")
            + versionedBins(in: home.appending(path: ".config/nvm/versions/node", directoryHint: .isDirectory), suffix: "bin")
            + versionedBins(in: home.appending(path: ".local/share/fnm/node-versions", directoryHint: .isDirectory), suffix: "installation/bin")
            + versionedBins(in: home.appending(path: "Library/Application Support/fnm/node-versions", directoryHint: .isDirectory), suffix: "installation/bin")
            + versionedBins(in: home.appending(path: ".local/share/mise/installs/node", directoryHint: .isDirectory), suffix: "bin")
        return (installs + systems + managers + versionedNodes + ["/usr/bin", "/bin"])
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    private static func versionedBins(in directory: URL, suffix: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { directory.appending(path: $0).appending(path: suffix).path }
    }

    /// True when `url` resolves to a regular file the user can execute.
    /// Directories and broken symbolic links return false.
    package static func isExecutableRegularFile(_ url: URL) -> Bool {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        return access(url.path, X_OK) == 0
    }

    /// Validates an executable chosen by the person for `provider`, resolving
    /// a bundled binary if they picked a desktop `.app` bundle.
    package static func validatedExecutable(_ url: URL, for provider: Provider) -> URL? {
        if isExecutableRegularFile(url) { return url }
        guard url.pathExtension.lowercased() == "app", let bundled = bundledExecutable(inAppBundle: url, for: provider),
            isExecutableRegularFile(bundled)
        else { return nil }
        return bundled
    }

    private static func bundledExecutable(inAppBundle bundle: URL, for provider: Provider) -> URL? {
        switch provider {
        case .claude:
            // Require exact lowercase "claude" so /Applications/Claude.app's GUI binary
            // ("Claude") is never matched on case-insensitive macOS volumes.
            let macOS = bundle.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
            guard (try? FileManager.default.contentsOfDirectory(atPath: macOS.path))?.contains("claude") == true else { return nil }
            return macOS.appending(path: "claude")
        case .codex:
            for relative in ["Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS", "Contents/Resources"] {
                let folder = bundle.appending(path: relative, directoryHint: .isDirectory)
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.contains("codex") == true {
                    let candidate = folder.appending(path: "codex")
                    if isExecutableRegularFile(candidate) { return candidate }
                }
            }
            return nil
        case .antigravity:
            return nil
        }
    }

    /// The primary resolved executable for `provider`, if any.
    func executable(for provider: Provider) -> ResolvedExecutable? {
        executables(for: provider).first
    }

    /// The ordered candidate executables for `provider`. Uses the per-refresh
    /// snapshot when prepared, otherwise discovers on demand.
    func executables(for provider: Provider) -> [ResolvedExecutable] {
        resolvedExecutables[provider] ?? discoverExecutables(for: provider)
    }

    /// Discovers candidate executables for `provider`:
    /// 1. Explicit user selection (never falls back if set).
    /// 2. Standard `searchPath` installations.
    /// 3. Bundled native version stores, desktop app bundles, and editor
    ///    extensions when `searchPath` had no match.
    func discoverExecutables(for provider: Provider) -> [ResolvedExecutable] {
        if let override = customExecutables[provider] {
            return Self.isExecutableRegularFile(override) ? [ResolvedExecutable(url: override, source: .override)] : []
        }
        var seen = Set<String>()
        var found: [ResolvedExecutable] = []
        for folder in searchPath {
            let candidate = folder.appending(path: provider.executableName)
            guard Self.isExecutableRegularFile(candidate) else { continue }
            let canonical = candidate.resolvingSymlinksInPath().path
            if seen.insert(canonical).inserted {
                found.append(ResolvedExecutable(url: candidate, source: .searchPath))
            }
        }
        if !found.isEmpty || !scansBundledExecutables { return found }
        return bundledExecutables(for: provider, excluding: seen)
    }

    /// Bundled candidates for `provider`, verified when `verifiesBundledSignatures`
    /// is true: native version store, desktop bundles, then editor extensions.
    func bundledExecutables(for provider: Provider, excluding alreadySeen: Set<String> = []) -> [ResolvedExecutable] {
        guard scansBundledExecutables, customExecutables[provider] == nil else { return [] }
        var seen = alreadySeen
        var found: [ResolvedExecutable] = []
        for candidate in bundledCandidateURLs(for: provider) {
            guard Self.isExecutableRegularFile(candidate) else { continue }
            let canonical = candidate.resolvingSymlinksInPath().path
            guard seen.insert(canonical).inserted else { continue }
            if verifiesBundledSignatures {
                guard let teamID = provider.vendorTeamID, Self.hasValidVendorSignature(at: candidate, teamID: teamID) else { continue }
            }
            found.append(ResolvedExecutable(url: candidate, source: .bundled))
        }
        return found
    }

    private static let editorExtensionRoots = [
        ".vscode/extensions",
        ".vscode-insiders/extensions",
        ".cursor/extensions",
        ".windsurf/extensions",
        ".antigravity/extensions",
    ]

    private func bundledCandidateURLs(for provider: Provider) -> [URL] {
        switch provider {
        case .claude:
            return claudeVersionedBinaries() + claudeDesktopBinaries()
                + extensionBinaries(prefix: "anthropic.claude-code-", relativePaths: ["resources/native-binary/claude"])
        case .codex:
            #if arch(arm64)
                let archPaths = ["bin/macos-aarch64/codex", "bin/macos-x86_64/codex"]
            #else
                let archPaths = ["bin/macos-x86_64/codex"]
            #endif
            return codexDesktopBinaries() + extensionBinaries(prefix: "openai.chatgpt-", relativePaths: archPaths)
        case .antigravity:
            return []
        }
    }

    /// `~/.local/share/claude/versions/<version>`, newest version first.
    private func claudeVersionedBinaries() -> [URL] {
        let versionsDir = home.appending(path: ".local/share/claude/versions", directoryHint: .isDirectory)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: versionsDir.path)) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        return names.map { versionsDir.appending(path: $0) }
    }

    /// `~/Library/Application Support/Claude/claude-code/<version>/<hash>/claude.app/Contents/MacOS/claude`
    /// (plus direct `<version>/claude.app/...` and `<version>/claude`), newest version first.
    private func claudeDesktopBinaries() -> [URL] {
        let base = home.appending(path: "Library/Application Support/Claude/claude-code", directoryHint: .isDirectory)
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        var candidates: [URL] = []
        for version in versions {
            let versionDir = base.appending(path: version, directoryHint: .isDirectory)
            let entries = ((try? FileManager.default.contentsOfDirectory(atPath: versionDir.path)) ?? [])
                .sorted { lhs, rhs in
                    let leftTime = FileSignature(of: versionDir.appending(path: lhs))?.modified ?? 0
                    let rightTime = FileSignature(of: versionDir.appending(path: rhs))?.modified ?? 0
                    return leftTime != rightTime ? leftTime > rightTime : lhs.localizedStandardCompare(rhs) == .orderedDescending
                }
            for entry in entries {
                candidates.append(versionDir.appending(path: entry).appending(path: "claude.app/Contents/MacOS/claude"))
            }
            candidates.append(versionDir.appending(path: "claude.app/Contents/MacOS/claude"))
            candidates.append(versionDir.appending(path: "claude"))
        }
        return candidates
    }

    /// `{Codex,ChatGPT}.app` bundled signed `codex` binaries in `/Applications` and `~/Applications`.
    private func codexDesktopBinaries() -> [URL] {
        applicationsDirectories.flatMap { dir in
            [
                dir.appending(path: "Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
                dir.appending(path: "Codex.app/Contents/Resources/codex"),
                dir.appending(path: "ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
                dir.appending(path: "ChatGPT.app/Contents/Resources/codex"),
            ]
        }
    }

    /// Editor extensions matching `prefix` across supported roots, newest version first.
    private func extensionBinaries(prefix: String, relativePaths: [String]) -> [URL] {
        var matches: [(version: String, rootIndex: Int, name: String, directory: URL)] = []
        for (rootIndex, relativeRoot) in Self.editorExtensionRoots.enumerated() {
            let root = home.appending(path: relativeRoot, directoryHint: .isDirectory)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { continue }
            for name in names where name.hasPrefix(prefix) {
                let suffix = String(name.dropFirst(prefix.count))
                let version = suffix.firstMatch(of: /^(\d+(?:\.\d+)*)/).map { String($0.1) } ?? suffix
                matches.append((version: version, rootIndex: rootIndex, name: name, directory: root.appending(path: name, directoryHint: .isDirectory)))
            }
        }
        matches.sort { lhs, rhs in
            let order = lhs.version.localizedStandardCompare(rhs.version)
            if order != .orderedSame { return order == .orderedDescending }
            if lhs.rootIndex != rhs.rootIndex { return lhs.rootIndex < rhs.rootIndex }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
        }
        return matches.flatMap { match in
            relativePaths.map { match.directory.appending(path: $0) }
        }
    }

    private struct SignatureKey: Hashable, Sendable {
        let path: String
        let teamID: String
    }

    private static let verifiedSignatures = OSAllocatedUnfairLock<[SignatureKey: (signature: FileSignature, valid: Bool)]>(initialState: [:])

    /// True when `url` carries a valid Apple-chained code signature from `teamID`.
    /// Cached by file signature so a binary is only hashed once until replaced.
    static func hasValidVendorSignature(at url: URL, teamID: String) -> Bool {
        guard teamID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        let resolved = url.resolvingSymlinksInPath()
        let key = SignatureKey(path: resolved.path, teamID: teamID)
        let fileSignature = FileSignature(of: resolved)
        if let fileSignature, let cached = verifiedSignatures.withLock({ $0[key] }), cached.signature == fileSignature {
            return cached.valid
        }
        var staticCode: SecStaticCode?
        let valid: Bool
        if SecStaticCodeCreateWithPath(resolved as CFURL, [], &staticCode) == errSecSuccess, let staticCode {
            var requirement: SecRequirement?
            let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\"" as CFString
            if SecRequirementCreateWithString(rule, [], &requirement) == errSecSuccess, let requirement {
                valid = SecStaticCodeCheckValidity(staticCode, [], requirement) == errSecSuccess
            } else {
                valid = false
            }
        } else {
            valid = false
        }
        if let fileSignature {
            verifiedSignatures.withLock { $0[key] = (fileSignature, valid) }
        }
        return valid
    }

    /// True when the provider's desktop app is on this Mac.
    func hasApp(_ provider: Provider) -> Bool {
        provider.appFolder.map { FileManager.default.fileExists(atPath: home.appending(path: $0).path) } ?? false
    }

    /// Creates the working folder, which the system may have emptied since the last read.
    func prepare() throws {
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
    }

    /// The command that runs the provider's CLI in `folder`, with only the
    /// variables it needs.
    func command(
        for folder: ConfigFolder, executable: ResolvedExecutable? = nil, arguments: [String], extraEnvironment: [String: String] = [:], input: [String]
    ) throws -> CLICommand {
        guard let chosen = executable ?? self.executable(for: folder.provider) else { throw ProbeError.cliNotFound }
        var pathFolders = searchPath.map(\.path)
        if chosen.source != .bundled {
            let binDir = chosen.url.deletingLastPathComponent().path
            if let existing = pathFolders.firstIndex(of: binDir) {
                pathFolders.remove(at: existing)
            }
            pathFolders.insert(binDir, at: 0)
        }
        var environment = [
            "HOME": home.path,
            "PATH": pathFolders.joined(separator: ":"),
            // Claude Code finds its Keychain item by the user name.
            "USER": userName,
        ].merging(extraEnvironment) { $1 }
        // With the variable set, even to the default folder, Claude Code reads another Keychain item.
        if !folder.isDefault, let variable = folder.provider.folderVariable { environment[variable] = folder.url.path }
        return CLICommand(executable: chosen.url, arguments: arguments, environment: environment, workingDirectory: workingDirectory, input: input)
    }

    /// Validates that a previously resolved `executable` is still eligible for `provider`.
    func isEligible(_ executable: ResolvedExecutable, for provider: Provider) -> Bool {
        if let override = customExecutables[provider] {
            return executable.source == .override && executable.url == override && Self.isExecutableRegularFile(override)
        }
        guard executable.source != .override, Self.isExecutableRegularFile(executable.url) else { return false }
        if executable.source == .bundled, verifiesBundledSignatures {
            guard let teamID = provider.vendorTeamID, Self.hasValidVendorSignature(at: executable.url, teamID: teamID) else { return false }
        }
        return true
    }

    /// The command for an explicit, user-initiated browser sign-in.
    /// Discards stdout and stderr so sensitive OAuth URLs never enter the app,
    /// while keeping macOS `open` available on PATH.
    func signInCommand(for provider: Provider, folder: ConfigFolder? = nil, executable: ResolvedExecutable? = nil) throws -> CLICommand {
        guard let arguments = provider.signInArguments else { throw ProbeError.cliNotFound }
        let chosen = executable.flatMap { isEligible($0, for: provider) ? $0 : nil } ?? self.executable(for: provider)
        guard let chosen else { throw ProbeError.cliNotFound }
        if provider == .antigravity, !AntigravityProbe.supportsBrowserSignIn(at: chosen.url) { throw ProbeError.cliNotFound }
        let target = folder ?? ConfigFolder(provider: provider, url: home.appending(path: provider.folderPrefix ?? ""), isDefault: true)
        let extra: [String: String] =
            switch provider {
            case .claude: ClaudeProbe.environment
            case .codex: [:]
            case .antigravity: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
            }
        var command = try command(for: target, executable: chosen, arguments: arguments, extraEnvironment: extra, input: [])
        command.closesInput = true
        command.discardsOutput = true
        return command
    }
}

enum ProbeError: Error, Equatable {
    case cliNotFound
    case notSignedIn
    case noPlan
    case noLimits
    /// The folder signed in to another account while its CLI answered.
    case accountChanged
    /// The installed version, too old to read usage safely.
    case tooOld(String)
}
