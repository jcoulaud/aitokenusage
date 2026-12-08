import Foundation

/// The result of one refresh.
package struct UsageSnapshot: Sendable {
    package let accounts: [AccountUsage]
    /// The accounts whose probe failed this time and show their last
    /// reading, with why the probe failed.
    package let stale: [AccountUsage.ID: String]
    /// Every supported tool's status, in `Provider` order.
    package let tools: [ToolStatus]
    /// The AI tools on this Mac whose limits the app cannot show.
    package let otherTools: [OtherTool]
    /// Every signed-in config folder of the tools turned on, hidden or not.
    package let folders: [ConfigFolder]
    /// The folders not hidden, whose CLIs were started.
    package let readFolders: [ConfigFolder]
    /// The account each folder last read, by the folder's URL.
    package let accountByFolder: [URL: AccountUsage]
}

/// Reads every signed-in account's limits through its CLI.
package actor UsageReader {
    typealias Results = [URL: Result<AccountUsage, any Error>]

    private var context: ProbeContext
    private var lastReading: [URL: AccountUsage] = [:]

    package init(context: ProbeContext) {
        self.context = context
    }

    /// Probes at once every config folder of the providers that are not
    /// `off`, except the folders whose path is in `hidden`.
    package func read(off: Set<Provider> = [], hidden: Set<String> = []) async -> UsageSnapshot {
        context = context.rescanned()
        let folders = Provider.allCases.filter { !off.contains($0) }.flatMap { ConfigFolder.all($0, in: context.home) }
        let readFolders = folders.filter { !hidden.contains($0.url.path) }
        try? context.prepare()
        let results = await probeAll(readFolders)
        let merged = Self.merge(folders: readFolders, results: results, last: lastReading) { [context] in $0.accountID(home: context.home) }
        lastReading = merged.readings
        let tools = Provider.allCases.map { provider in
            let own = readFolders.filter { $0.provider == provider }
            return off.contains(provider)
                ? ToolStatus(provider: provider, state: .off)
                : ToolStatus.from(
                    provider, folders: own, results: results.filter { !merged.passing.contains($0.key) },
                    accounts: merged.accounts.count { $0.provider == provider },
                    allHidden: own.isEmpty && folders.contains { $0.provider == provider },
                    isInstalled: context.executable(provider.executableName) != nil, hasApp: context.hasApp(provider))
        }
        return UsageSnapshot(
            accounts: merged.accounts, stale: merged.stale, tools: tools, otherTools: OtherTool.installed(in: context), folders: folders,
            readFolders: readFolders, accountByFolder: merged.readings)
    }

    private func probeAll(_ folders: [ConfigFolder]) async -> Results {
        await withTaskGroup(of: (URL, Result<AccountUsage, any Error>).self) { [context] group in
            for folder in folders {
                group.addTask {
                    do {
                        return (folder.url, .success(try await Self.probe(folder, in: context)))
                    } catch {
                        return (folder.url, .failure(error))
                    }
                }
            }
            return await group.reduce(into: Results()) { $0[$1.0] = $1.1 }
        }
    }

    /// What a refresh shows.
    struct Merged {
        let accounts: [AccountUsage]
        let stale: [AccountUsage.ID: String]
        /// The folders whose failed probe the account's stale reading already tells.
        let passing: Set<URL>
        /// The reading each folder keeps for the next refresh.
        let readings: [URL: AccountUsage]
    }

    /// The accounts to show from `results` and the `last` readings. A folder
    /// whose probe fails keeps its last reading, unless `accountID` tells it
    /// signed in to another account since, and one found signed out loses
    /// it. Two folders signed in to one account show it once, a fresh
    /// reading over a stale one.
    static func merge(
        folders: [ConfigFolder], results: Results, last: [URL: AccountUsage], accountID: (ConfigFolder) -> AccountUsage.ID?
    ) -> Merged {
        var readings = last.filter { url, _ in folders.contains { $0.url == url } }
        var shown: [AccountUsage.ID: (usage: AccountUsage, failure: String?)] = [:]
        var order: [AccountUsage.ID] = []
        var passing: Set<URL> = []
        for folder in folders {
            var failure: String? = "it was not read"
            switch results[folder.url] {
            case .success(let usage):
                readings[folder.url] = usage
                failure = nil
            case .failure(ProbeError.notSignedIn):
                readings[folder.url] = nil
            case .failure(ProbeError.cliNotFound) where !folder.provider.hasConfigFolders:
                continue
            case .failure(ProbeError.cliNotFound):
                failure = "its command is missing"
            case .failure(let error):
                failure = ToolStatus.describe(error)
                fallthrough
            case nil:
                if let current = accountID(folder), readings[folder.url]?.id != current { readings[folder.url] = nil }
                if readings[folder.url] != nil { passing.insert(folder.url) }
            }
            guard let usage = readings[folder.url] else { continue }
            if let existing = shown[usage.id] {
                if existing.failure != nil, failure == nil { shown[usage.id] = (usage, nil) }
            } else {
                shown[usage.id] = (usage, failure)
                order.append(usage.id)
            }
        }
        return Merged(
            accounts: order.compactMap { shown[$0]?.usage }, stale: shown.compactMapValues(\.failure), passing: passing,
            readings: readings)
    }

    private static func probe(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        switch folder.provider {
        case .claude: try await ClaudeProbe.read(folder, in: context)
        case .codex: try await CodexProbe.read(folder, in: context)
        case .antigravity: try await AntigravityProbe.read(folder, in: context)
        }
    }
}
