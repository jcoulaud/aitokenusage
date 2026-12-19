import Foundation
import os

/// The result of one refresh.
package struct UsageSnapshot: Sendable {
    package let accounts: [AccountUsage]
    /// The accounts whose probe failed this time and show their last
    /// reading, with why the probe failed.
    package let stale: [AccountUsage.ID: String]
    /// Every supported tool's status, in `Provider` order.
    package let tools: [ToolStatus]
    /// Every signed-in config folder of the tools turned on, hidden or not.
    package let folders: [ConfigFolder]
    /// The folders not hidden, whose CLIs were started.
    package let readFolders: [ConfigFolder]
    /// The account each folder last read, by the folder's URL.
    package let accountByFolder: [URL: AccountUsage]
    /// The accounts this refresh read, not kept from an earlier one; none
    /// in a progress snapshot.
    package var readNow: Set<AccountUsage.ID> = []
    /// Path-based identities that signed out or switched to an API key in this refresh.
    package var signedOutIDs: Set<String> = []
}

/// Reads every signed-in account's limits through its CLI.
package actor UsageReader {
    typealias Results = [URL: Result<AccountUsage, any Error>]

    private var context: ProbeContext
    private var lastReading: [URL: AccountUsage] = [:]
    /// What each folder's last probe returned, which a read of other providers keeps.
    private var lastResults: Results = [:]
    /// The executable each provider last ran with, kept across partial reads.
    private var lastExecutables: [Provider: ResolvedExecutable] = [:]

    package init(context: ProbeContext) {
        self.context = context
    }

    /// Probes every config folder of the providers that are not `off`, the
    /// `added` ones too, except the folders whose path is in `hidden`. With
    /// `only`, it probes the folders of those providers and the folders
    /// never read. Set `includeNew` to false to probe only the requested providers.
    /// `progress` gets a snapshot as each probe ends, with the folders still
    /// probing as their last probe left them, so a fast CLI shows before a
    /// slow one answers. Its tools are empty: a tool still probing would
    /// show as signed out.
    package func read(
        off: Set<Provider> = [], hidden: Set<String> = [], added: [URL] = [], executables: [Provider: URL] = [:], only: Set<Provider>? = nil,
        includeNew: Bool = true, progress: (@Sendable (UsageSnapshot) async -> Void)? = nil
    ) async -> UsageSnapshot {
        context = context.prepared(off: off, overrides: executables)
        let folders = ConfigFolder.all(in: context.home, off: off, added: added)
        let previous = lastResults.filter { url, _ in
            guard !hidden.contains(url.path), let folder = folders.first(where: { $0.url == url }) else { return false }
            guard let current = folder.accountID(home: context.home), let last = lastReading[url] else { return true }
            return last.id == current
        }
        let readFolders = folders.filter { !hidden.contains($0.url.path) }
        let probed = readFolders.filter { (only?.contains($0.provider) ?? true) || (includeNew && previous[$0.url] == nil) }
        let last = lastReading
        let previousExecutables = lastExecutables.filter { provider, executable in
            !off.contains(provider) && !(only?.contains(provider) ?? true)
                && (executables[provider] == nil || executables[provider] == executable.url)
        }
        let snapshot = { [context] (fresh: Results, used: [Provider: ResolvedExecutable], withTools: Bool) in
            Self.snapshot(
                results: previous.merging(fresh) { $1 }, fresh: Set(fresh.keys), last: last, folders: folders, readFolders: readFolders,
                off: off, usedExecutables: previousExecutables.merging(used) { $1 }, withTools: withTools, context: context)
        }
        try? context.prepare()
        let outcome = await probeAll(probed) { done, used in
            guard let progress, !Task.isCancelled else { return }
            await progress(snapshot(done, used, false))
        }
        let final = snapshot(outcome.results, outcome.executables, !Task.isCancelled)
        if !Task.isCancelled {
            lastReading = final.accountByFolder
            lastResults = previous.merging(outcome.results) { $1 }
            lastExecutables = previousExecutables.merging(outcome.executables) { $1 }
            for (url, reading) in lastReading {
                if case .success = lastResults[url] { lastResults[url] = .success(reading) }
            }
        }
        return final
    }

    /// Runs an explicit, user-initiated CLI browser sign-in for `provider`.
    /// Uses `executable` when it is still eligible, else resolves freshly.
    /// Returns true when the CLI exits cleanly (status 0).
    package func signIn(
        _ provider: Provider, folder: ConfigFolder? = nil, executable: ResolvedExecutable? = nil, executables: [Provider: URL] = [:],
        timeout: Duration = .seconds(5 * 60)
    ) async -> Bool {
        let active = context.prepared(off: [], overrides: executables)
        try? active.prepare()
        guard let command = try? active.signInCommand(for: provider, folder: folder, executable: executable) else { return false }
        let code = try? await CLIProcess.run(command, timeout: timeout)
        return code == 0
    }

    private static func snapshot(
        results: Results, fresh: Set<URL>, last: [URL: AccountUsage], folders: [ConfigFolder], readFolders: [ConfigFolder], off: Set<Provider>,
        usedExecutables: [Provider: ResolvedExecutable], withTools: Bool, context: ProbeContext
    ) -> UsageSnapshot {
        let merged = merge(folders: readFolders, results: results, last: last, fresh: fresh) { $0.accountID(home: context.home) }
        let tools = Provider.allCases.filter { _ in withTools }.map { provider in
            let own = readFolders.filter { $0.provider == provider }
            let executable = usedExecutables[provider] ?? context.executable(for: provider)
            let browserSignIn = provider != .antigravity || executable.map { AntigravityProbe.supportsBrowserSignIn(at: $0.url) } ?? false
            return off.contains(provider)
                ? ToolStatus(provider: provider, state: .off)
                : ToolStatus.from(
                    provider, folders: own, results: results.filter { !merged.passing.contains($0.key) },
                    accounts: merged.accounts.count { $0.provider == provider },
                    allHidden: own.isEmpty && folders.contains { $0.provider == provider },
                    executable: executable, hasApp: context.hasApp(provider), supportsBrowserSignIn: browserSignIn)
        }
        return UsageSnapshot(
            accounts: merged.accounts, stale: merged.stale, tools: tools, folders: folders,
            readFolders: readFolders.filter { results[$0.url] != nil }, accountByFolder: merged.readings, readNow: withTools ? merged.readNow : [],
            signedOutIDs: withTools ? merged.signedOutIDs : [])
    }

    /// Resolves bundled fallback candidates at most once per provider during a refresh.
    private final class FallbackCache: Sendable {
        private let cached = OSAllocatedUnfairLock<[Provider: [ResolvedExecutable]]>(initialState: [:])

        func bundled(for provider: Provider, excluding tried: Set<String>, in context: ProbeContext) -> [ResolvedExecutable] {
            let candidates = cached.withLock { store in
                if let existing = store[provider] { return existing }
                let found = context.bundledExecutables(for: provider)
                store[provider] = found
                return found
            }
            return candidates.filter { !tried.contains($0.url.resolvingSymlinksInPath().path) }
        }
    }

    /// Probes `folders` at once, each Claude account once: folders signed in
    /// to one account take the first one's result, and the next one is
    /// probed only when that fails. `each` gets the results so far as each
    /// account's probe ends.
    private func probeAll(
        _ folders: [ConfigFolder], each: (Results, [Provider: ResolvedExecutable]) async -> Void
    ) async -> (results: Results, executables: [Provider: ResolvedExecutable]) {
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
        let fallbacks = FallbackCache()
        return await withTaskGroup(of: (Results, [Provider: ResolvedExecutable]).self) { [context] group in
            for siblings in groups {
                group.addTask { await Self.probe(siblings, in: context, fallbacks: fallbacks) }
            }
            var results = Results()
            var executables: [Provider: ResolvedExecutable] = [:]
            for await (done, used) in group {
                results.merge(done) { $1 }
                executables.merge(used) { $1 }
                if !Task.isCancelled { await each(results, executables) }
            }
            return (results, executables)
        }
    }

    /// The first of `siblings` to answer gives its reading, under each
    /// one's own folder name, to every other one, but to a folder found
    /// signed out or switched to another account meanwhile.
    private static func probe(
        _ siblings: [ConfigFolder], in context: ProbeContext, fallbacks: FallbackCache
    ) async -> (Results, [Provider: ResolvedExecutable]) {
        var results = Results()
        var executables: [Provider: ResolvedExecutable] = [:]
        for folder in siblings {
            let (result, used) = await probe(folder, in: context, fallbacks: fallbacks)
            if let used { executables[folder.provider] = used }
            switch result {
            case .success(let usage):
                for sibling in siblings {
                    if case .failure(let error) = results[sibling.url], let failure = error as? ProbeError,
                        failure == .notSignedIn || failure == .accountChanged
                    {
                        continue
                    }
                    results[sibling.url] = .success(sibling == folder ? usage : usage.read(through: sibling, insteadOf: folder))
                }
                return (results, executables)
            case .failure(let error):
                results[folder.url] = .failure(error)
                if Task.isCancelled { return (results, executables) }
            }
        }
        return (results, executables)
    }

    /// What a refresh shows.
    struct Merged {
        let accounts: [AccountUsage]
        let stale: [AccountUsage.ID: String]
        /// The folders whose failed probe the account's stale reading already tells.
        let passing: Set<URL>
        /// The reading each folder keeps for the next refresh.
        let readings: [URL: AccountUsage]
        let readNow: Set<AccountUsage.ID>
        let signedOutIDs: Set<String>
    }

    /// The accounts to show from `results` and the `last` readings. A folder
    /// whose probe fails keeps its last reading, unless `accountID` tells it
    /// signed in to another account since, and one found signed out loses
    /// it. Two folders signed in to one account show it once, a fresh
    /// reading over a stale one.
    static func merge(
        folders: [ConfigFolder], results: Results, last: [URL: AccountUsage], fresh: Set<URL> = [],
        accountID: (ConfigFolder) -> AccountUsage.ID?
    ) -> Merged {
        enum Source: Int { case stale, cached, fresh }
        var readings: [URL: AccountUsage] = [:]
        var shown: [AccountUsage.ID: (usage: AccountUsage, folder: ConfigFolder, failure: String?, source: Source)] = [:]
        var order: [AccountUsage.ID] = []
        var passing: Set<URL> = []
        var signedOutIDs: Set<String> = []
        for folder in folders {
            let url = folder.url
            let current = accountID(folder)
            let usage: AccountUsage
            let failure: String?
            switch results[url] {
            case .success(let reading):
                guard current == nil || current == reading.id else { continue }
                usage = reading
                failure = nil
            case .failure(ProbeError.notSignedIn), .failure(ProbeError.noPlan):
                if fresh.contains(url), folder.provider != .claude {
                    signedOutIDs.insert(AccountUsage.id(provider: folder.provider, accountID: url.path))
                }
                continue
            case .failure(ProbeError.accountChanged):
                continue
            case .failure(let error):
                guard let reading = last[url], current == nil || current == reading.id else { continue }
                usage = reading
                if case ProbeError.cliNotFound = error {
                    guard current == reading.id else { continue }
                    failure = "its command is missing"
                } else {
                    failure = ToolStatus.describe(error)
                    passing.insert(url)
                }
            case nil:
                continue
            }
            readings[url] = usage
            let source: Source = failure != nil ? .stale : fresh.contains(url) ? .fresh : .cached
            if let existing = shown[usage.id] {
                guard (source.rawValue, usage.checkedAt) > (existing.source.rawValue, existing.usage.checkedAt) else { continue }
                shown[usage.id] = (usage.read(through: existing.folder, insteadOf: folder), existing.folder, failure, source)
            } else {
                shown[usage.id] = (usage, folder, failure, source)
                order.append(usage.id)
            }
        }
        for folder in folders {
            guard let reading = readings[folder.url], let selected = shown[reading.id] else { continue }
            readings[folder.url] = selected.folder == folder ? selected.usage : selected.usage.read(through: folder, insteadOf: selected.folder)
        }
        return Merged(
            accounts: order.compactMap { shown[$0]?.usage }, stale: shown.compactMapValues(\.failure), passing: passing,
            readings: readings, readNow: Set(shown.values.compactMap { $0.source == .fresh ? $0.usage.id : nil }), signedOutIDs: signedOutIDs)
    }

    private static func probe(
        _ folder: ConfigFolder, in context: ProbeContext, fallbacks: FallbackCache
    ) async -> (Result<AccountUsage, any Error>, ResolvedExecutable?) {
        let initial = context.executables(for: folder.provider)
        guard !initial.isEmpty else { return (.failure(ProbeError.cliNotFound), nil) }
        var lastError: any Error = ProbeError.cliNotFound
        var lastCandidate: ResolvedExecutable?
        for candidate in initial {
            do {
                return (.success(try await runProbe(folder, executable: candidate, in: context)), candidate)
            } catch CLIError.launchFailed(let code) {
                lastError = CLIError.launchFailed(code)
                lastCandidate = candidate
            } catch {
                return (.failure(error), candidate)
            }
        }
        // Only automatic search-path candidates fall back to bundled binaries on launch failure.
        if initial.first?.source == .searchPath {
            let tried = Set(initial.map { $0.url.resolvingSymlinksInPath().path })
            for candidate in fallbacks.bundled(for: folder.provider, excluding: tried, in: context) {
                do {
                    return (.success(try await runProbe(folder, executable: candidate, in: context)), candidate)
                } catch CLIError.launchFailed(let code) {
                    lastError = CLIError.launchFailed(code)
                    lastCandidate = candidate
                } catch {
                    return (.failure(error), candidate)
                }
            }
        }
        return (.failure(lastError), lastCandidate)
    }

    private static func runProbe(_ folder: ConfigFolder, executable: ResolvedExecutable, in context: ProbeContext) async throws -> AccountUsage {
        switch folder.provider {
        case .claude: try await ClaudeProbe.read(folder, executable: executable, in: context)
        case .codex: try await CodexProbe.read(folder, executable: executable, in: context)
        case .antigravity: try await AntigravityProbe.read(folder, executable: executable, in: context)
        }
    }
}
