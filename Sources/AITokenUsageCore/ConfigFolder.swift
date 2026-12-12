import Foundation
import os

/// A config folder of a provider's CLI: the default `~/.claude` or
/// `~/.codex`, another account's folder beside it, such as
/// `~/.claude-work` or `~/.codex_personal`, or a folder the person added.
package struct ConfigFolder: Hashable, Sendable {
    package let provider: Provider
    package let url: URL
    let isDefault: Bool
    /// True for a folder the person added, which can be anywhere.
    package var isAdded = false

    /// "~/.codex_personal", or "~/.config/codex" for a folder the person added.
    package var shortPath: String { isAdded ? (url.path as NSString).abbreviatingWithTildeInPath : "~/\(url.lastPathComponent)" }

    /// "Codex" for the default folder, "Codex · personal" for `~/.codex_personal`.
    package var displayName: String {
        isDefault ? provider.displayName : "\(provider.displayName) · \(suffix)"
    }

    func summaryName(index: Int) -> String {
        if isDefault { return "\(provider.displayName) (default)" }
        guard suffix.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil else { return "\(provider.displayName) folder \(index)" }
        return displayName
    }

    /// The account's name beside the provider's logo: "Codex" for the
    /// default folder, "personal" for `~/.codex_personal`.
    var accountName: String {
        isDefault ? provider.displayName : String(suffix)
    }

    /// "personal" for `~/.codex_personal`; the whole name of an added folder without the prefix.
    private var suffix: Substring {
        let name = url.lastPathComponent
        guard let prefix = provider.folderPrefix, name.hasPrefix(prefix) else { return Substring(name) }
        let rest = name.dropFirst(prefix.count).drop { $0 == "-" || $0 == "_" || $0 == "." }
        return rest.isEmpty ? Substring(name) : rest
    }

    /// The folder the CLI writes session logs to while it works, which the
    /// app watches to refresh more often during use; nil when unknown.
    package var activityURL: URL? {
        switch provider {
        case .claude: url.appending(path: "projects", directoryHint: .isDirectory)
        case .codex: url.appending(path: "sessions", directoryHint: .isDirectory)
        case .antigravity: nil
        }
    }

    /// Every signed-in config folder of the provider in `home`, the default
    /// first, each real folder once.
    /// A provider with no config folder of its own, such as Antigravity, has
    /// one account, read through the home folder whenever its CLI is installed.
    static func all(_ provider: Provider, in home: URL) -> [ConfigFolder] {
        guard let prefix = provider.folderPrefix else { return [ConfigFolder(provider: provider, url: home, isDefault: true)] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        var seen = Set<String>()
        return
            names
            .filter { $0 == prefix || isAccountFolderName($0, prefix: prefix) }
            .sorted { ($0 == prefix ? 0 : 1, $0) < ($1 == prefix ? 0 : 1, $1) }
            .compactMap { name in
                let folder = ConfigFolder(provider: provider, url: home.appending(path: name, directoryHint: .isDirectory), isDefault: name == prefix)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isDirectory), isDirectory.boolValue,
                    folder.isSignedIn(home: home)
                else { return nil }
                return seen.insert(folder.url.resolvingSymlinksInPath().path).inserted ? folder : nil
            }
    }

    /// The signed-in folders of the providers not `off`: the ones `all`
    /// finds, then the `added` ones, each real folder once.
    static func all(in home: URL, off: Set<Provider>, added: [URL]) -> [ConfigFolder] {
        let found = Provider.allCases.filter { !off.contains($0) }.flatMap { all($0, in: home) }
        var seen = Set(found.map { $0.url.resolvingSymlinksInPath().path })
        let extra = added.compactMap { Self.added($0, home: home) }.filter {
            !off.contains($0.provider) && seen.insert($0.url.resolvingSymlinksInPath().path).inserted
        }
        return found + extra
    }

    /// The folder at `url`, added by the person, as the config folder of the
    /// CLI signed in there: Claude Code's when it holds a signed-in
    /// `.claude.json`, else Codex's when it holds `auth.json` or
    /// `config.toml`. Nil for any other folder.
    /// The home folder is never one: it holds the default `.claude.json`.
    package static func added(_ url: URL, home: URL) -> ConfigFolder? {
        var isDirectory: ObjCBool = false
        guard url.resolvingSymlinksInPath().path != home.resolvingSymlinksInPath().path,
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return nil }
        return [Provider.claude, .codex].lazy.map { ConfigFolder(provider: $0, url: url, isDefault: false, isAdded: true) }.first { $0.isSignedIn(home: home) }
    }

    /// The config folder at `url` the person picked: one the app finds in
    /// the home folder, whatever is turned off, else the folder as `added`.
    package static func picked(_ url: URL, home: URL) -> ConfigFolder? {
        let path = url.resolvingSymlinksInPath().path
        let found = Provider.allCases.filter(\.hasConfigFolders).flatMap { all($0, in: home) }
        return found.first { $0.url.resolvingSymlinksInPath().path == path } ?? added(url, home: home)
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
    /// `config.toml`, and the CLI tells whether it is signed in. Only the
    /// files' presence is checked, so a folder that merely starts with
    /// `.codex` never gets a CLI writing its state into it.
    private func isSignedIn(home: URL) -> Bool {
        let present = { (names: [String]) in names.contains { FileManager.default.fileExists(atPath: url.appending(path: $0).path) } }
        return switch provider {
        case .claude: claudeAccount(home: home) != nil
        case .codex: present(["auth.json", "config.toml"])
        case .antigravity: true
        }
    }

    /// The id of the account signed in to this folder, when known without
    /// the CLI, so a failed read never shows the previous account's limits.
    func accountID(home: URL) -> AccountUsage.ID? {
        guard provider == .claude else { return nil }
        return claudeAccount(home: home).map { AccountUsage.id(provider: .claude, accountID: $0.id) }
    }

    /// The account Claude Code is signed in to in this folder, from its
    /// `.claude.json`. Only `oauthAccount` is decoded; the rest of the file,
    /// such as MCP server settings, is never kept.
    func claudeAccount(home: URL) -> ClaudeConfig.Account? {
        let file = isDefault ? home.appending(path: ".claude.json") : url.appending(path: ".claude.json")
        guard let config = Self.openRegularFile(file) else { return nil }
        if let cached = Self.decodedAccounts.withLock({ $0[file.path] }), cached.signature == config.signature { return cached.account }
        let data = try? config.handle.read(upToCount: Self.maxConfigBytes)
        let account = data.flatMap { try? JSONDecoder().decode(ClaudeConfig.self, from: $0) }?.oauthAccount
        Self.decodedAccounts.withLock { $0[file.path] = (config.signature, account) }
        return account
    }

    /// The account each `.claude.json` names, by path, until the file
    /// changes: the file can reach tens of megabytes, and every read asks
    /// for its account several times.
    private static let decodedAccounts = OSAllocatedUnfairLock<[String: (signature: FileSignature, account: ClaudeConfig.Account?)]>(
        initialState: [:])

    /// The largest `.claude.json` read; its project history makes it grow.
    static let maxConfigBytes = 32 << 20

    /// `file`, or the file a link such as a dotfiles one points at, opened
    /// when it is a regular file of at most `maxConfigBytes`. A pipe or a
    /// device is never opened for reading, so nothing can block the read.
    static func openRegularFile(_ file: URL) -> (handle: FileHandle, signature: FileSignature)? {
        let fd = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= off_t(maxConfigBytes) else { return nil }
        return (handle, FileSignature(info))
    }
}

/// What tells a file changed without reading it: which file it is, its size
/// and when it was last written.
struct FileSignature: Hashable, Sendable {
    let device: Int64
    let inode: UInt64
    let size: Int64
    let modified: Int
    let modifiedNanoseconds: Int

    init(_ info: stat) {
        device = Int64(info.st_dev)
        inode = UInt64(info.st_ino)
        size = Int64(info.st_size)
        modified = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
    }

    /// The signature of the file at `url`, following links; nil when there is none.
    init?(of url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        self.init(info)
    }
}

/// The part of Claude Code's `.claude.json` the app reads.
struct ClaudeConfig: Decodable {
    struct Account: Decodable, Sendable {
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
