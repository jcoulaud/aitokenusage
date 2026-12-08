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
    /// The accounts this refresh read, not kept from an earlier one; none
    /// in a progress snapshot.
    package var readNow: Set<AccountUsage.ID> = []
}

/// Reads every signed-in account's limits through its CLI.
package actor UsageReader {
    typealias Results = [URL: Result<AccountUsage, any Error>]

    private var context: ProbeContext
    private var lastReading: [URL: AccountUsage] = [:]
    /// What each folder's last probe returned, which a read of other providers keeps.
    private var lastResults: Results = [:]

    package init(context: ProbeContext) {
        self.context = context
    }

    /// Probes every config folder of the providers that are not `off`, the
    /// `added` ones too, except the folders whose path is in `hidden`. With
    /// `only`, it probes the folders of those providers and the folders
    /// never read, and the others keep what their last probe returned.
    /// `progress` gets a snapshot as each probe ends, with the folders still
    /// probing as their last probe left them, so a fast CLI shows before a
    /// slow one answers. Its tools are empty: a tool still probing would
    /// show as signed out.
    package func read(
        off: Set<Provider> = [], hidden: Set<String> = [], added: [URL] = [], only: Set<Provider>? = nil,
        progress: (@Sendable (UsageSnapshot) async -> Void)? = nil
    ) async -> UsageSnapshot {
        context = context.rescanned()
        let folders = ConfigFolder.all(in: context.home, off: off, added: added)
        let readFolders = folders.filter { !hidden.contains($0.url.path) }
        // A folder signed in to another account since its last read counts as never read.
        let previous = lastResults.filter { url, _ in
            guard let folder = readFolders.first(where: { $0.url == url }) else { return false }
            guard let current = folder.accountID(home: context.home), let last = lastReading[url] else { return true }
            return last.id == current
        }
        let probed = readFolders.filter { only?.contains($0.provider) ?? true || previous[$0.url] == nil }
        let last = lastReading
        let snapshot = { [context] (results: Results, withTools: Bool) in
            Self.snapshot(results: results, last: last, folders: folders, readFolders: readFolders, off: off, withTools: withTools, context: context)
        }
        try? context.prepare()
        let fresh = await probeAll(probed) { done in
            guard let progress, !Task.isCancelled else { return }
            await progress(snapshot(previous.merging(done) { $1 }, false).snapshot)
        }
        let results = previous.merging(fresh) { $1 }
        let (built, readings) = snapshot(results, !Task.isCancelled)
        var final = built
        final.readNow = Set(fresh.values.compactMap { try? $0.get().id })
        // A read stopped for a newer one keeps nothing of its own.
        if !Task.isCancelled {
            lastReading = readings
            lastResults = results
        }
        return final
    }

    /// What `results` show, over the `last` readings, and the reading each
    /// folder keeps. Without `withTools`, the tools and other tools are
    /// empty, which skips looking for the CLIs and apps.
    private static func snapshot(
        results: Results, last: [URL: AccountUsage], folders: [ConfigFolder], readFolders: [ConfigFolder], off: Set<Provider>, withTools: Bool,
        context: ProbeContext
    ) -> (snapshot: UsageSnapshot, readings: [URL: AccountUsage]) {
        let merged = merge(folders: readFolders, results: results, last: last) { $0.accountID(home: context.home) }
        let tools = Provider.allCases.filter { _ in withTools }.map { provider in
            let own = readFolders.filter { $0.provider == provider }
            return off.contains(provider)
                ? ToolStatus(provider: provider, state: .off)
                : ToolStatus.from(
                    provider, folders: own, results: results.filter { !merged.passing.contains($0.key) },
                    accounts: merged.accounts.count { $0.provider == provider },
                    allHidden: own.isEmpty && folders.contains { $0.provider == provider },
                    isInstalled: context.executable(provider.executableName) != nil, hasApp: context.hasApp(provider))
        }
        let snapshot = UsageSnapshot(
            accounts: merged.accounts, stale: merged.stale, tools: tools, otherTools: withTools ? OtherTool.installed(in: context) : [], folders: folders,
            readFolders: readFolders, accountByFolder: merged.readings)
        return (snapshot, merged.readings)
    }

    /// Probes `folders` at once, each Claude account once: folders signed in
    /// to one account take the first one's result, and the next one is
    /// probed only when that fails. `each` gets the results so far as each
    /// account's probe ends.
    private func probeAll(_ folders: [ConfigFolder], each: (Results) async -> Void) async -> Results {
        var groups: [[ConfigFolder]] = []
        var groupOfAccount: [AccountUsage.ID: Int] = [:]
        for folder in folders {
            let id = folder.accountID(home: context.home)
            if let id, let index = groupOfAccount[id] {
                groups[index].append(folder)
            } else {
                if let id { groupOfAccount[id] = groups.count }
                groups.append([folder])
            }
        }
        return await withTaskGroup(of: Results.self) { [context] group in
            for siblings in groups {
                group.addTask { await Self.probe(siblings, in: context) }
            }
            var results = Results()
            for await done in group {
                results.merge(done) { $1 }
                if !Task.isCancelled { await each(results) }
            }
            return results
        }
    }

    /// The first of `siblings` to answer gives its reading, under each
    /// one's own folder name, to every other one, but to a folder found
    /// signed out or switched to another account meanwhile.
    private static func probe(_ siblings: [ConfigFolder], in context: ProbeContext) async -> Results {
        var results = Results()
        for folder in siblings {
            do {
                let usage = try await probe(folder, in: context)
                for sibling in siblings {
                    if case .failure(let error) = results[sibling.url], let failure = error as? ProbeError,
                        failure == .notSignedIn || failure == .accountChanged
                    {
                        continue
                    }
                    results[sibling.url] = .success(sibling == folder ? usage : usage.read(through: sibling, insteadOf: folder))
                }
                return results
            } catch {
                results[folder.url] = .failure(error)
                if Task.isCancelled { return results }
            }
        }
        return results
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
            // A reading kept from an earlier read, or a sibling's, may name an
            // account the folder has left since.
            case .success(let usage) where accountID(folder).map { $0 == usage.id } ?? true:
                readings[folder.url] = usage
                failure = nil
            case .success:
                readings[folder.url] = nil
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
