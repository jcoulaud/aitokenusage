import Foundation

/// A config folder of a provider's CLI: the default `~/.claude` or
/// `~/.codex`, or another account's folder beside it, such as
/// `~/.claude-work` or `~/.codex_personal`.
public struct ConfigFolder: Hashable, Sendable {
    public let provider: Provider
    public let url: URL
    public let isDefault: Bool

    /// "Codex" for the default folder, "Codex · personal" for `~/.codex_personal`.
    public var displayName: String {
        guard !isDefault else { return provider.displayName }
        let suffix = url.lastPathComponent.dropFirst(provider.folderPrefix?.count ?? 0).drop { $0 == "-" || $0 == "_" || $0 == "." }
        return "\(provider.displayName) · \(suffix)"
    }

    /// The folder the CLI writes session logs to while it works, which the
    /// app watches to refresh more often during use; nil when unknown.
    public var activityURL: URL? {
        switch provider {
        case .claude: url.appending(path: "projects", directoryHint: .isDirectory)
        case .codex, .grok: url.appending(path: "sessions", directoryHint: .isDirectory)
        case .antigravity: nil
        }
    }

    /// Every signed-in config folder of the provider in `home`, the default
    /// first, each real folder once.
    /// A provider with no config folder of its own, such as Antigravity, has
    /// one account, read through the home folder whenever its CLI is installed.
    public static func all(_ provider: Provider, in home: URL, fileManager: FileManager = .default) -> [ConfigFolder] {
        guard let prefix = provider.folderPrefix else { return [ConfigFolder(provider: provider, url: home, isDefault: true)] }
        let names = (try? fileManager.contentsOfDirectory(atPath: home.path)) ?? []
        var seen = Set<String>()
        return
            names
            .filter { $0 == prefix || isAccountFolderName($0, prefix: prefix) }
            .sorted { ($0 == prefix ? 0 : 1, $0) < ($1 == prefix ? 0 : 1, $1) }
            .compactMap { name in
                let folder = ConfigFolder(provider: provider, url: home.appending(path: name, directoryHint: .isDirectory), isDefault: name == prefix)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: folder.url.path, isDirectory: &isDirectory), isDirectory.boolValue,
                    folder.isSignedIn(home: home, fileManager: fileManager)
                else { return nil }
                return seen.insert(folder.url.resolvingSymlinksInPath().path).inserted ? folder : nil
            }
    }

    /// True for the name of another account's folder: the prefix and a suffix
    /// such as `-work` or `_personal`. A backup such as `.codex.bak` is not one.
    static func isAccountFolderName(_ name: String, prefix: String) -> Bool {
        guard name.hasPrefix(prefix) else { return false }
        let suffix = name.dropFirst(prefix.count)
        return suffix.wholeMatch(of: /[A-Za-z0-9_-][A-Za-z0-9._-]*/) != nil && !suffix.contains("..")
    }

    /// Claude Code names its account in `.claude.json`. Codex can keep its
    /// login in the Keychain, so a Codex folder only needs its `auth.json` or
    /// `config.toml`, and the CLI tells whether it is signed in; Grok keeps
    /// its login in `auth.json`. Only the files' presence is checked, so a
    /// folder that merely starts with `.codex` never gets a CLI writing its
    /// state into it.
    private func isSignedIn(home: URL, fileManager: FileManager) -> Bool {
        let present = { (names: [String]) in names.contains { fileManager.fileExists(atPath: url.appending(path: $0).path) } }
        return switch provider {
        case .claude: claudeAccount(home: home) != nil
        case .codex: present(["auth.json", "config.toml"])
        case .grok: present(["auth.json"])
        case .antigravity: true
        }
    }

    /// The id of the account signed in to this folder, when known without
    /// the CLI, so a failed read never shows the previous account's limits.
    func accountID(home: URL) -> AccountUsage.ID? {
        guard provider == .claude else { return nil }
        return claudeAccount(home: home).map { "\(Provider.claude.rawValue):\($0.id)" }
    }

    /// The account Claude Code is signed in to in this folder, from its
    /// `.claude.json`. Only `oauthAccount` is decoded; the rest of the file,
    /// such as MCP server settings, is never kept.
    func claudeAccount(home: URL) -> ClaudeConfig.Account? {
        let file = isDefault ? home.appending(path: ".claude.json") : url.appending(path: ".claude.json")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONDecoder().decode(ClaudeConfig.self, from: data))?.oauthAccount
    }
}

/// The part of Claude Code's `.claude.json` the app reads.
struct ClaudeConfig: Decodable {
    struct Account: Decodable {
        let accountUuid: String
        /// The plan's limits belong to the organization: one login can use a
        /// personal plan in one folder and a team plan in another.
        let organizationUuid: String?
        let emailAddress: String?
        /// Such as `default_claude_max_20x`.
        let organizationRateLimitTier: String?

        var id: String { [accountUuid, organizationUuid].compactMap(\.self).joined(separator: ":") }

        /// "Max 20x", "Max 5x" or "Pro", or nil for a tier the app does not know.
        var plan: String? {
            guard let tier = organizationRateLimitTier else { return nil }
            if tier.contains(/(^|_)max_20x($|_)/) { return "Max 20x" }
            if tier.contains(/(^|_)max_5x($|_)/) { return "Max 5x" }
            if tier.contains(/(^|_)pro($|_)/) { return "Pro" }
            return nil
        }
    }

    let oauthAccount: Account?
}

extension Provider {
    /// The name of the default config folder in the home folder, and the
    /// start of other accounts' folders; nil for a CLI without one.
    var folderPrefix: String? {
        switch self {
        case .claude: ".claude"
        case .codex: ".codex"
        case .grok: ".grok"
        case .antigravity: nil
        }
    }

    /// The variable that points the CLI at a config folder other than the default.
    var folderVariable: String? {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .grok: "GROK_HOME"
        case .antigravity: nil
        }
    }
}
