import Foundation

/// The result of one refresh.
public struct UsageSnapshot: Sendable {
    public let accounts: [AccountUsage]
    /// The accounts whose probe failed this time and show their last reading.
    public let stale: Set<AccountUsage.ID>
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
    /// its last reading while it stays signed in. Two folders signed in to
    /// one account show it once.
    public func read() async -> UsageSnapshot {
        let folders = Provider.allCases.flatMap { ConfigFolder.all($0, in: context.home) }
        let context = context
        let fresh = await withTaskGroup(of: (URL, AccountUsage?).self) { group in
            for folder in folders {
                group.addTask { (folder.url, try? await Self.probe(folder, in: context)) }
            }
            return await group.reduce(into: [URL: AccountUsage]()) { $0[$1.0] = $1.1 }
        }

        lastReading = lastReading.filter { url, _ in folders.contains { $0.url == url } }
        var accounts: [AccountUsage] = []
        var stale = Set<AccountUsage.ID>()
        for folder in folders {
            if let usage = fresh[folder.url] { lastReading[folder.url] = usage }
            guard let usage = lastReading[folder.url], !accounts.contains(where: { $0.id == usage.id }) else { continue }
            accounts.append(usage)
            if fresh[folder.url] == nil { stale.insert(usage.id) }
        }
        return UsageSnapshot(accounts: accounts, stale: stale, folders: folders)
    }

    private static func probe(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        switch folder.provider {
        case .claude: try await ClaudeProbe.read(folder, in: context)
        case .codex: try await CodexProbe.read(folder, in: context)
        }
    }
}
