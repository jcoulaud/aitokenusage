import Foundation

/// The result of one refresh.
public struct UsageSnapshot: Sendable {
    public let accounts: [AccountUsage]
    /// The accounts whose probe failed this time and show their last reading.
    public let stale: Set<AccountUsage.ID>
    /// The providers with a signed-in folder but no CLI on the search path.
    public let missingCLIs: Set<Provider>
    /// The signed-in folders whose probe failed this time.
    public let failures: Int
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

    /// Probes every config folder at once. A folder whose probe fails keeps
    /// its last reading, and one found signed out loses it. Two folders
    /// signed in to one account show it once, a fresh reading over a stale one.
    public func read() async -> UsageSnapshot {
        let folders = Provider.allCases.flatMap { ConfigFolder.all($0, in: context.home) }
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
        var missingCLIs = Set<Provider>()
        var failures = 0
        for folder in folders {
            let isStale: Bool
            switch results[folder.url] {
            case .success(let usage):
                lastReading[folder.url] = usage
                isStale = false
            case .failure(ProbeError.notSignedIn):
                lastReading[folder.url] = nil
                continue
            case .failure(ProbeError.cliNotFound(let provider)) where provider.folderPrefix == nil:
                // No folder says the tool is used, so a missing CLI only means it is not installed.
                continue
            case .failure(ProbeError.cliNotFound(let provider)):
                missingCLIs.insert(provider)
                isStale = true
            default:
                failures += 1
                isStale = true
                // The folder signed in to another account since its last reading.
                if let current = folder.accountID(home: context.home), lastReading[folder.url]?.id != current { lastReading[folder.url] = nil }
            }
            guard let usage = lastReading[folder.url] else { continue }
            if let existing = shown[usage.id] {
                if existing.isStale, !isStale { shown[usage.id] = (usage, false) }
            } else {
                shown[usage.id] = (usage, isStale)
                order.append(usage.id)
            }
        }
        return UsageSnapshot(
            accounts: order.compactMap { shown[$0]?.usage }, stale: Set(order.filter { shown[$0]?.isStale == true }),
            missingCLIs: missingCLIs, failures: failures, folders: folders)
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
