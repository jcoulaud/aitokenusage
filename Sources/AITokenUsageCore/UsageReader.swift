import Foundation

/// The result of one refresh.
public struct UsageSnapshot: Sendable {
    public let accounts: [AccountUsage]
    /// The accounts whose probe failed this time and show their last reading.
    public let stale: Set<AccountUsage.ID>
    /// Every supported tool's status, in `Provider` order.
    public let tools: [ToolStatus]
    /// The AI tools on this Mac whose limits the app cannot show.
    public let otherTools: [OtherTool]
    /// The folders read, whose session logs show when a CLI is in use.
    public let folders: [ConfigFolder]
}

/// Reads every signed-in account's limits through its CLI.
public actor UsageReader {
    private let context: ProbeContext
    private var lastReading: [URL: AccountUsage] = [:]

    public init(context: ProbeContext) {
        self.context = context
    }

    /// Probes every config folder of the providers that are not `off` at
    /// once. A folder whose probe fails keeps its last reading, and one found
    /// signed out loses it. Two folders signed in to one account show it
    /// once, a fresh reading over a stale one.
    public func read(off: Set<Provider> = []) async -> UsageSnapshot {
        let providers = Provider.allCases.filter { !off.contains($0) }
        let folders = providers.flatMap { ConfigFolder.all($0, in: context.home) }
        let context = context
        let results = await withTaskGroup(of: (URL, Result<AccountUsage, any Error>).self) { group in
            for folder in folders {
                group.addTask {
                    do {
                        return (folder.url, .success(try await Self.probe(folder, in: context)))
                    } catch {
                        return (folder.url, .failure(error))
                    }
                }
            }
            return await group.reduce(into: [URL: Result<AccountUsage, any Error>]()) { $0[$1.0] = $1.1 }
        }

        lastReading = lastReading.filter { url, _ in folders.contains { $0.url == url } }
        var shown: [AccountUsage.ID: (usage: AccountUsage, isStale: Bool)] = [:]
        var order: [AccountUsage.ID] = []
        // Folders whose read failed but whose last reading still shows: a
        // passing failure the account's "Not refreshed since" line already tells.
        var covered: Set<URL> = []
        for folder in folders {
            let isStale: Bool
            var isPassing = false
            switch results[folder.url] {
            case .success(let usage):
                lastReading[folder.url] = usage
                isStale = false
            case .failure(ProbeError.notSignedIn):
                lastReading[folder.url] = nil
                continue
            case .failure(ProbeError.cliNotFound) where folder.provider.folderPrefix == nil:
                continue
            case .failure(ProbeError.cliNotFound):
                isStale = true
            default:
                isStale = true
                isPassing = true
                // The folder signed in to another account since its last reading.
                if let current = folder.accountID(home: context.home), lastReading[folder.url]?.id != current { lastReading[folder.url] = nil }
            }
            guard let usage = lastReading[folder.url] else { continue }
            if isPassing { covered.insert(folder.url) }
            if let existing = shown[usage.id] {
                if existing.isStale, !isStale { shown[usage.id] = (usage, false) }
            } else {
                shown[usage.id] = (usage, isStale)
                order.append(usage.id)
            }
        }
        let accounts = order.compactMap { shown[$0]?.usage }
        let tools = Provider.allCases.map { provider in
            off.contains(provider)
                ? ToolStatus(provider: provider, state: .off)
                : ToolStatus.from(
                    provider, folders: folders.filter { $0.provider == provider }, results: results.filter { !covered.contains($0.key) },
                    accounts: accounts.count { $0.provider == provider },
                    isInstalled: context.executable(provider.executableName) != nil,
                    hasApp: provider.appFolder.map { FileManager.default.fileExists(atPath: context.home.appending(path: $0).path) } ?? false)
        }
        return UsageSnapshot(
            accounts: accounts, stale: Set(order.filter { shown[$0]?.isStale == true }), tools: tools,
            otherTools: OtherTool.installed(in: context), folders: folders)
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
