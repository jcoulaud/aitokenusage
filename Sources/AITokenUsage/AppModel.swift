import AITokenUsageCore
import AppKit
import Network
import Observation

/// The app's state: the accounts, the outages, and when to refresh.
@MainActor
@Observable
final class AppModel {
    private(set) var accounts: [AccountUsage] = []
    /// The accounts showing their last reading, with why the refresh failed.
    private(set) var stale: [AccountUsage.ID: String] = [:]
    /// Every supported tool's status, from the last refresh.
    private(set) var tools: [ToolStatus] = []
    private(set) var folders: [ConfigFolder] = []
    private(set) var accountByFolder: [URL: AccountUsage] = [:]
    /// The AI tools on this Mac whose limits the app cannot show.
    private(set) var otherTools: [OtherTool] = []
    private(set) var outages: [ServiceStatus] = []
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
    /// The version a scheduled check found, until the person installs or skips it.
    var availableUpdate: String?
    /// The chosen shortcut, when it could not be registered.
    var unavailableShortcut: GlobalShortcut?
    /// True while Settings records a new shortcut, which turns the current one off.
    var recordsShortcut = false
    let preferences: Preferences

    @ObservationIgnored private let reader: UsageReader
    @ObservationIgnored private let policy = RefreshPolicy()
    @ObservationIgnored private var history = UsageHistory()
    @ObservationIgnored private var activity: ActivityMonitor?
    @ObservationIgnored private var lastRead: [Provider: Date] = [:]
    @ObservationIgnored private var lastActivity: [Provider: Date] = [:]
    @ObservationIgnored private var failedRefreshes: [Provider: Int] = [:]
    /// When each tool not turned off is due for its next read.
    @ObservationIgnored private var nextRead: [Provider: Date] = [:]
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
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
        accounts.removeAll { $0.id == account.id }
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

    /// The added folders the last read did not find, such as one on a drive
    /// not connected, or one signed out since.
    var missingAddedPaths: [String] {
        preferences.addedFolderPaths.filter { path in !folders.contains { $0.url.path == path } }
    }

    /// Reads every tool, as the Refresh button asks.
    func refreshNow() {
        read(only: nil)
    }

    /// Reads, when the popover opens, the tools read longer than `popoverRefreshAge` ago.
    func refreshIfOld() {
        let old = Set(
            Provider.allCases.filter {
                !preferences.offTools.contains($0) && lastRead[$0].map { $0.timeIntervalSinceNow < -Self.popoverRefreshAge } ?? true
            })
        if !old.isEmpty { read(only: old) }
    }

    private func read(only providers: Set<Provider>?) {
        guard !isRefreshing else { return }
        isRefreshing = true
        timer?.cancel()
        reading = Task { await refresh(only: providers) }
    }

    /// A tool or folder switched on or off: stops a read of the old set,
    /// whose accounts and alerts must not show, and reads the new one.
    private func followReadSettings() {
        withObservationTracking {
            _ = (preferences.offTools, preferences.hiddenFolderPaths, preferences.addedFolderPaths)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.reading?.cancel()
                self.isRefreshing = false
                self.refreshNow()
                self.followReadSettings()
            }
        }
    }

    /// Reads the tools of `providers`, all when nil, and shows each
    /// account as soon as its CLI answers.
    private func refresh(only providers: Set<Provider>?) async {
        let previous = accounts
        let snapshot = await reader.read(
            off: preferences.offTools, hidden: preferences.hiddenFolderPaths, added: preferences.addedFolderPaths.map { URL(filePath: $0) }, only: providers
        ) {
            @MainActor [weak self] partial in
            // Checked on the main actor: a read stopped for a newer one shows nothing more.
            guard !Task.isCancelled else { return }
            self?.show(partial)
        }
        guard !Task.isCancelled else { return }
        show(snapshot)
        // A tool still reading would show as signed out, so the tools wait for every answer.
        tools = snapshot.tools
        otherTools = snapshot.otherTools
        let now = Date.now
        for provider in providers ?? Set(Provider.allCases) {
            lastRead[provider] = now
            let failed = tools.contains { $0.provider == provider && $0.hasFailure } || accounts.contains { $0.provider == provider && stale[$0.id] != nil }
            failedRefreshes[provider] = failed ? failedRefreshes[provider, default: 0] + 1 : 0
        }
        lastRefresh = now
        isRefreshing = false
        activity?.watch(snapshot.readFolders)
        let read = providers ?? Set(Provider.allCases)
        let kept = nextRead
        nextRead = [:]
        for provider in Provider.allCases where !preferences.offTools.contains(provider) {
            // A tool this read skipped keeps its time, which may be a reset read now due,
            // unless an account it found just now resets sooner.
            let own = accounts.filter { $0.provider == provider && (read.contains(provider) || snapshot.readNow.contains($0.id)) }
            let next = policy.next(
                lastRead: lastRead[provider] ?? now, lastActivity: lastActivity[provider], failedRefreshes: failedRefreshes[provider, default: 0],
                reset: own.nextReset(after: now), now: now)
            nextRead[provider] = read.contains(provider) ? next : min(kept[provider] ?? next, next)
        }
        scheduleNext()
        await sendAlerts(previous: previous, readNow: snapshot.readNow)
    }

    private func show(_ snapshot: UsageSnapshot) {
        accounts = history.record(snapshot.accounts)
        stale = snapshot.stale
        folders = snapshot.folders
        accountByFolder = snapshot.accountByFolder
    }

    /// Waits for the soonest tool due.
    private func scheduleNext() {
        if let soonest = nextRead.values.min() { schedule(at: soonest) }
    }

    /// Reads every tool at `date`, as after a wake.
    private func readAll(at date: Date) {
        for provider in nextRead.keys { nextRead[provider] = date }
        schedule(at: date)
    }

    private func schedule(at date: Date) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            // Offline or with the displays asleep, the read waits for the network or a wake.
            guard !self.isOffline, !self.screensAsleep else { return }
            let due = self.policy.due(self.nextRead, at: .now)
            if due.isEmpty { self.scheduleNext() } else { self.read(only: due) }
        }
    }

    /// A CLI wrote a session log: read its tool at the active pace from now on.
    private func activityDetected(_ provider: Provider) {
        lastActivity[provider] = .now
        guard let due = nextRead[provider] else { return }
        let soonest = max((lastRead[provider] ?? .distantPast).addingTimeInterval(policy.activeInterval), .now)
        guard soonest < due else { return }
        nextRead[provider] = soonest
        if !isRefreshing { scheduleNext() }
    }

    /// Posts the alerts the person wants, each once, for the accounts this
    /// refresh read. `previous` is the reading before this refresh, which
    /// still shows a window that reset.
    private func sendAlerts(previous: [AccountUsage], readNow: Set<AccountUsage.ID>) async {
        let now = Date.now
        let freshAccounts = accounts.filter { stale[$0.id] == nil && readNow.contains($0.id) }
        let threshold = Double(preferences.nearLimitPercent)
        var due: [UsageAlert] = []
        let scope = preferences.alertScope
        if preferences.nearLimitAlerts {
            due += UsageAlert.nearLimit(for: freshAccounts, at: now, percent: threshold, scope: scope, others: accounts.filter { stale[$0.id] == nil })
        }
        if preferences.resetAlerts { due += UsageAlert.reset(previous: previous, fresh: freshAccounts, at: now, percent: threshold, scope: scope) }
        if preferences.extraUsageAlerts { due += UsageAlert.extraUsage(for: freshAccounts, at: now, percent: threshold) }
        if preferences.paceAlerts { due += UsageAlert.fastPace(for: freshAccounts, at: now) }
        if preferences.unusedQuotaAlerts {
            due += UsageAlert.unused(
                for: freshAccounts, at: now, hoursBeforeReset: Double(preferences.alertHoursBeforeReset),
                maxUsedPercent: Double(preferences.alertMaxUsedPercent))
            due += UsageAlert.freeResets(for: freshAccounts, at: now, hoursBefore: Double(preferences.alertHoursBeforeReset))
        }
        preferences.sentAlerts = preferences.sentAlerts.filter { $0.value > now }
        for alert in due where preferences.sentAlerts[alert.id] == nil {
            preferences.sentAlerts[alert.id] = alert.expiresAt
            if await Notifier.post(alert) {
                for covered in alert.covers { preferences.sentAlerts[covered] = alert.expiresAt }
            } else {
                preferences.sentAlerts[alert.id] = nil
            }
        }
    }

    /// Polls the status pages while the badge is on.
    private func followOutageBadge() {
        withObservationTracking {
            // A tool turned on again gets its status at once.
            _ = (preferences.outageBadge, preferences.offTools)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followOutageBadge() }
        }
        statusPolling?.cancel()
        guard preferences.outageBadge else {
            outages = []
            return
        }
        statusPolling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.fetchStatuses()
                try? await Task.sleep(for: Self.statusPollInterval)
            }
        }
    }

    private func fetchStatuses() async {
        let session = statusSession
        let providers = Provider.allCases.filter { !preferences.offTools.contains($0) }
        let statuses = await withTaskGroup(of: ServiceStatus?.self) { group in
            for provider in providers {
                group.addTask { (try? await ServiceStatus.fetch(provider, session: session)) ?? nil }
            }
            var statuses: [Provider: ServiceStatus] = [:]
            for await status in group { if let status { statuses[status.provider] = status } }
            return statuses
        }
        guard !Task.isCancelled else { return }
        outages = providers.compactMap { statuses[$0] }.filter { $0.severity != .operational }
    }
}
