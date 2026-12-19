import AITokenUsageCore
import AppKit
import Network
import Observation

/// The app's state: the accounts, the outages, and when to refresh.
@MainActor
@Observable
final class AppModel {
    private var readings: [AccountUsage] = []
    var originalAccounts: [AccountUsage] { readings.labeled(aliases: [:]) }
    var accounts: [AccountUsage] { readings.labeled(aliases: preferences.aliases) }
    /// The accounts showing their last reading, with why the refresh failed.
    private(set) var stale: [AccountUsage.ID: String] = [:]
    /// Every supported tool's status, from the last refresh.
    private(set) var tools: [ToolStatus] = []
    private(set) var folders: [ConfigFolder] = []
    private(set) var accountByFolder: [URL: AccountUsage] = [:]
    private(set) var outages: [ServiceStatus] = []
    private(set) var lastAttempt: Date?
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
    /// Providers currently waiting for an explicit browser sign-in.
    private(set) var signingIn: Set<Provider> = []
    /// Providers whose last browser sign-in failed, offering Terminal copy instead.
    private(set) var signInFailed: Set<Provider> = []
    /// The version a scheduled check found, until the person installs or skips it.
    var availableUpdate: String?
    /// The chosen shortcut, when it could not be registered.
    var unavailableShortcut: GlobalShortcut?
    /// True while Settings records a new shortcut, which turns the current one off.
    var recordsShortcut = false
    let preferences: Preferences

    @ObservationIgnored private let reader: UsageReader
    @ObservationIgnored private var schedule = RefreshSchedule()
    @ObservationIgnored private var activity: ActivityMonitor?
    @ObservationIgnored private var statusHistory = StatusHistory()
    @ObservationIgnored private var monitored: [Provider] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var signInTasks: [Provider: Task<Void, Never>] = [:]
    /// Providers whose sign-in finished while a refresh was already running, drained once it ends.
    @ObservationIgnored private var pendingSignInRefreshes: Set<Provider> = []
    /// Scheduled reads wait while the Mac is offline or its displays sleep:
    /// a CLI cannot reach its server, or nobody looks at the limits.
    @ObservationIgnored private var isOffline = false
    @ObservationIgnored private var screensAsleep = false
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var statusPolling: Task<Void, Never>?
    @ObservationIgnored private let statusSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    /// How long after a wake the network gets to come back before a refresh.
    private static let wakeDelay: TimeInterval = 10
    /// How long after the network comes back to read what waited for it.
    private static let onlineDelay: TimeInterval = 3
    /// How old a reading must be for the popover to refresh it on opening.
    private static let popoverRefreshAge: TimeInterval = 60
    private static let statusPollInterval = Duration.seconds(5 * 60)

    init(reader: UsageReader, preferences: Preferences) {
        self.reader = reader
        self.preferences = preferences
    }

    func start() {
        activity = ActivityMonitor { [weak self] in self?.activityDetected($0) }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.timer?.cancel() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readAll(at: .now.addingTimeInterval(Self.wakeDelay)) }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensAsleep = true }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screensAsleep = false
                self?.scheduleNext()
            }
        }
        // The system's own view of the network: no request leaves the Mac.
        network.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasOffline = self.isOffline
                self.isOffline = path.status != .satisfied
                if wasOffline, !self.isOffline { self.schedule(at: .now.addingTimeInterval(Self.onlineDelay)) }
            }
        }
        network.start(queue: .main)
        refreshNow()
        followReadSettings()
        followOutageBadge()
    }

    /// The tools that need a step from the person, such as signing in.
    var toolsNeedingAttention: [ToolStatus] {
        tools.filter(\.needsAttention)
    }

    /// The outages of the tools turned on, while the person wants to see them.
    var visibleOutages: [ServiceStatus] {
        preferences.outageBadge ? outages.filter { !preferences.offTools.contains($0.provider) } : []
    }

    /// The config folders signed in to `account`.
    func folders(of account: AccountUsage) -> [ConfigFolder] {
        folders.filter { accountByFolder[$0.url]?.id == account.id }
    }

    func hide(_ account: AccountUsage) {
        preferences.hiddenFolderPaths.formUnion(folders(of: account).map(\.url.path))
        readings.removeAll { $0.id == account.id }
    }

    /// Shows the config folder at `url`, its tool turned on: a folder the
    /// app finds itself is shown again, another one is added. False when
    /// no Claude Code or Codex account is signed in there.
    func add(folder url: URL) -> Bool {
        guard let folder = ConfigFolder.picked(url, home: FileManager.default.homeDirectoryForCurrentUser) else { return false }
        if folder.isAdded, !preferences.addedFolderPaths.contains(folder.url.path) { preferences.addedFolderPaths.append(folder.url.path) }
        preferences.hiddenFolderPaths.remove(folder.url.path)
        preferences.offTools.remove(folder.provider)
        return true
    }

    func remove(addedPath path: String) {
        preferences.addedFolderPaths.removeAll { $0 == path }
        preferences.hiddenFolderPaths.remove(path)
    }

    /// Saves `url` (or its bundled binary if it is an app bundle) as the
    /// executable for `provider` and turns the tool on. False when the file is
    /// not an executable command.
    func setExecutable(_ url: URL, for provider: Provider) -> Bool {
        guard let valid = ProbeContext.validatedExecutable(url, for: provider) else { return false }
        preferences.customExecutablePaths[provider] = valid.path
        preferences.offTools.remove(provider)
        return true
    }

    func clearExecutable(for provider: Provider) {
        preferences.customExecutablePaths.removeValue(forKey: provider)
    }

    /// The added folders the last read did not find, such as one on a drive
    /// not connected, or one signed out since.
    var missingAddedPaths: [String] {
        preferences.addedFolderPaths.filter { path in !folders.contains { $0.url.path == path } }
    }

    /// Reads every tool, as the Refresh button asks.
    func refreshNow() {
        read(only: nil)
    }

    /// Reads, when the popover opens, tools read longer than `popoverRefreshAge`
    /// ago and any enabled tool currently missing its CLI.
    func refreshIfOld() {
        let old = schedule.olderThan(Self.popoverRefreshAge, off: preferences.offTools, at: .now)
        let missing = Set(tools.filter { $0.state == .missingCLI }.map(\.provider)).subtracting(preferences.offTools)
        let due = old.union(missing).subtracting(signingIn)
        if !due.isEmpty { read(only: due) }
    }

    func retry(_ provider: Provider) {
        read(only: [provider], includeNew: false)
    }

    /// Starts an explicit browser sign-in for `tool`, refreshing immediately on success.
    func startSignIn(_ tool: ToolStatus) {
        let provider = tool.provider
        guard !preferences.offTools.contains(provider), !signingIn.contains(provider), !tool.hasAmbiguousSignInFolders else { return }
        signInFailed.remove(provider)
        signingIn.insert(provider)
        signInTasks[provider] = Task { [weak self] in
            guard let self else { return }
            let ok = await self.reader.signIn(
                provider, folder: tool.signInFolder, executable: tool.executable, executables: self.preferences.customExecutableURLs)
            guard !Task.isCancelled else { return }
            self.signInTasks[provider] = nil
            if ok {
                self.signInFailed.remove(provider)
                if self.isRefreshing {
                    self.pendingSignInRefreshes.insert(provider)
                } else {
                    self.signingIn.remove(provider)
                    self.read(only: [provider], includeNew: true)
                }
            } else {
                self.signingIn.remove(provider)
                self.signInFailed.insert(provider)
            }
        }
    }

    func cancelSignIn(_ provider: Provider) {
        signInTasks[provider]?.cancel()
        signInTasks[provider] = nil
        pendingSignInRefreshes.remove(provider)
        signingIn.remove(provider)
    }

    private func read(only providers: Set<Provider>?, includeNew: Bool = true) {
        guard !isRefreshing else { return }
        isRefreshing = true
        timer?.cancel()
        reading = Task { await refresh(only: providers, includeNew: includeNew) }
    }

    /// A tool or folder switched on or off: stops a read of the old set,
    /// whose accounts and alerts must not show, and reads the new one.
    private func followReadSettings() {
        withObservationTracking {
            _ = (preferences.offTools, preferences.hiddenFolderPaths, preferences.addedFolderPaths, preferences.customExecutablePaths)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                for provider in self.preferences.offTools {
                    self.cancelSignIn(provider)
                    self.signInFailed.remove(provider)
                }
                self.reading?.cancel()
                // Let an accepted notification finish recording before the next
                // read decides whether to send it again.
                await self.reading?.value
                self.isRefreshing = false
                self.refreshNow()
                self.followReadSettings()
            }
        }
    }

    /// Reads the tools of `providers`, all when nil, and shows each
    /// account as soon as its CLI answers.
    private func refresh(only providers: Set<Provider>?, includeNew: Bool) async {
        let previous = accounts
        let snapshot = await reader.read(
            off: preferences.offTools, hidden: preferences.hiddenFolderPaths, added: preferences.addedFolderPaths.map { URL(filePath: $0) },
            executables: preferences.customExecutableURLs, only: providers, includeNew: includeNew
        ) {
            @MainActor [weak self] partial in
            // Checked on the main actor: a read stopped for a newer one shows nothing more.
            guard !Task.isCancelled else { return }
            self?.show(partial, previous: previous)
        }
        guard !Task.isCancelled else { return }
        show(snapshot, previous: previous)
        // A tool still reading would show as signed out, so the tools wait for every answer.
        tools = snapshot.tools
        for tool in tools where tool.state != .signedOut { signInFailed.remove(tool.provider) }
        let now = Date.now
        lastAttempt = now
        lastRefresh = readings.map(\.checkedAt).max()
        activity?.watch(snapshot.readFolders)
        updatePolling()
        let failed = Set(tools.filter(\.hasFailure).map(\.provider)).union(readings.filter { stale[$0.id] != nil }.map(\.provider))
        schedule.update(
            requested: providers ?? Set(Provider.allCases), off: preferences.offTools, accounts: readings,
            fresh: snapshot.readNow, failed: failed, at: now)
        for id in snapshot.signedOutIDs { UsageAlert.clear(accountID: id, sent: &preferences.sentAlerts) }
        await sendAlerts(previous: previous.filter { !snapshot.signedOutIDs.contains($0.id) }, readNow: snapshot.readNow)
        guard !Task.isCancelled else { return }
        isRefreshing = false
        let queued = pendingSignInRefreshes.subtracting(preferences.offTools)
        pendingSignInRefreshes.removeAll()
        if !queued.isEmpty {
            signingIn.subtract(queued)
            read(only: queued, includeNew: true)
        } else {
            scheduleNext()
        }
    }

    private func show(_ snapshot: UsageSnapshot, previous: [AccountUsage]) {
        readings = snapshot.accounts.keepingPendingResets(from: previous)
        stale = snapshot.stale
        folders = snapshot.folders
        accountByFolder = snapshot.accountByFolder
    }

    /// Waits for the soonest tool due.
    private func scheduleNext() {
        if let soonest = schedule.earliest { schedule(at: soonest) }
    }

    /// Reads every tool at `date`, as after a wake.
    private func readAll(at date: Date) {
        schedule.wake(at: date)
        schedule(at: date)
    }

    private func schedule(at date: Date) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            // Offline or with the displays asleep, the read waits for the network or a wake.
            guard !self.isOffline, !self.screensAsleep else { return }
            let due = self.schedule.due(at: .now)
            if due.isEmpty { self.scheduleNext() } else { self.read(only: due) }
        }
    }

    /// A CLI wrote a session log: read its tool at the active pace from now on.
    private func activityDetected(_ provider: Provider) {
        schedule.active(provider, at: .now)
        if !isRefreshing { scheduleNext() }
    }

    /// Re-evaluate the choices after each wait. Only accepted notifications
    /// suppress future attempts. Try each alert at most once per refresh.
    private func sendAlerts(previous: [AccountUsage], readNow: Set<AccountUsage.ID>) async {
        var attempted = Set<String>()
        var canPost = false
        while !Task.isCancelled {
            let current = accounts.filter { stale[$0.id] == nil }
            var sent = preferences.sentAlerts
            let due = UsageAlert.due(
                previous: previous, fresh: current.filter { readNow.contains($0.id) }, at: .now, settings: preferences.alertSettings, sent: &sent)
            if sent != preferences.sentAlerts { preferences.sentAlerts = sent }
            guard let alert = due.first(where: { !attempted.contains($0.id) }) else { return }
            if !canPost {
                guard await Notifier.isAuthorized() else { return }
                canPost = true
                continue
            }
            attempted.insert(alert.id)
            if await Notifier.post(alert) {
                UsageAlert.record(alert, at: .now, sent: &preferences.sentAlerts)
            }
        }
    }

    /// Polls the status pages while the badge is on.
    private func followOutageBadge() {
        withObservationTracking {
            // A tool turned on again gets its status at once.
            _ = (preferences.outageBadge, preferences.offTools, preferences.monitorAllTools)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followOutageBadge() }
        }
        updatePolling()
    }

    private func updatePolling() {
        let providers = Provider.allCases.filter { tool in
            preferences.outageBadge && tool.statusPage != nil && !preferences.offTools.contains(tool)
                && (preferences.monitorAllTools || readings.contains { $0.provider == tool } || tools.contains { $0.provider == tool && $0.hasFailure })
        }
        guard providers != monitored else { return }
        monitored = providers
        statusPolling?.cancel()
        outages.removeAll { !providers.contains($0.provider) }
        statusHistory.restrict(to: providers)
        guard !providers.isEmpty else { return }
        statusPolling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.fetchStatuses(providers)
                try? await Task.sleep(for: Self.statusPollInterval)
            }
        }
    }

    private func fetchStatuses(_ providers: [Provider]) async {
        let session = statusSession
        let statuses = await withTaskGroup(of: ServiceStatus?.self) { group in
            for provider in providers {
                group.addTask { (try? await ServiceStatus.fetch(provider, session: session)) ?? nil }
            }
            var statuses: [Provider: ServiceStatus] = [:]
            for await status in group { if let status { statuses[status.provider] = status } }
            return statuses
        }
        guard !Task.isCancelled else { return }
        outages = statusHistory.update(providers: providers, results: statuses, at: .now)
    }
}
