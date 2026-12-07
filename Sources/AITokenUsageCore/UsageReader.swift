import Foundation

/// The result of one refresh.
package struct UsageSnapshot: Sendable {
    package let accounts: [AccountUsage]
    /// The accounts whose probe failed this time and show their last reading.
    package let stale: Set<AccountUsage.ID>
    /// Every supported tool's status, in `Provider` order.
    package let tools: [ToolStatus]
    /// The AI tools on this Mac whose limits the app cannot show.
    package let otherTools: [OtherTool]
    /// The folders read, whose session logs show when a CLI is in use.
    package let folders: [ConfigFolder]
}

/// Reads every signed-in account's limits through its CLI.
package actor UsageReader {
    typealias Results = [URL: Result<AccountUsage, any Error>]

    private let context: ProbeContext
    private var lastReading: [URL: AccountUsage] = [:]

    package init(context: ProbeContext) {
        self.context = context
    }

    /// Probes every config folder of the providers that are not `off` at once.
    package func read(off: Set<Provider> = []) async -> UsageSnapshot {
        let folders = Provider.allCases.filter { !off.contains($0) }.flatMap { ConfigFolder.all($0, in: context.home) }
        try? context.prepare()
        let results = await probeAll(folders)
        let merged = Self.merge(folders: folders, results: results, last: lastReading) { [context] in $0.accountID(home: context.home) }
        lastReading = merged.readings
        let tools = Provider.allCases.map { provider in
            off.contains(provider)
                ? ToolStatus(provider: provider, state: .off)
                : ToolStatus.from(
                    provider, folders: folders.filter { $0.provider == provider }, results: results.filter { !merged.passing.contains($0.key) },
                    accounts: merged.accounts.count { $0.provider == provider },
                    isInstalled: context.executable(provider.executableName) != nil, hasApp: context.hasApp(provider))
        }
        return UsageSnapshot(
            accounts: merged.accounts, stale: merged.stale, tools: tools, otherTools: OtherTool.installed(in: context), folders: folders)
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
        let stale: Set<AccountUsage.ID>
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
        var shown: [AccountUsage.ID: (usage: AccountUsage, isStale: Bool)] = [:]
        var order: [AccountUsage.ID] = []
        var passing: Set<URL> = []
        for folder in folders {
            var isStale = true
            switch results[folder.url] {
            case .success(let usage):
                readings[folder.url] = usage
                isStale = false
            case .failure(ProbeError.notSignedIn):
                readings[folder.url] = nil
            case .failure(ProbeError.cliNotFound) where !folder.provider.hasConfigFolders:
                continue
            case .failure(ProbeError.cliNotFound):
                break
            default:
                if let current = accountID(folder), readings[folder.url]?.id != current { readings[folder.url] = nil }
                if readings[folder.url] != nil { passing.insert(folder.url) }
            }
            guard let usage = readings[folder.url] else { continue }
            if let existing = shown[usage.id] {
                if existing.isStale, !isStale { shown[usage.id] = (usage, false) }
            } else {
                shown[usage.id] = (usage, isStale)
                order.append(usage.id)
            }
        }
        return Merged(
            accounts: order.compactMap { shown[$0]?.usage }, stale: Set(order.filter { shown[$0]?.isStale == true }), passing: passing,
            readings: readings)
    }

    private static func probe(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        switch folder.provider {
        case .claude: try await ClaudeProbe.read(folder, in: context)
        case .codex: try await CodexProbe.read(folder, in: context)
        case .grok: try await GrokProbe.read(folder, in: context)
        case .antigravity: try await AntigravityProbe.read(folder, in: context)
        }
    }
}
