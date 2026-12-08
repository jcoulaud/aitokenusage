import AITokenUsageCore
import AppKit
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
    /// The chosen shortcut, when it could not be registered.
    var unavailableShortcut: GlobalShortcut?
    let preferences: Preferences

    @ObservationIgnored private let reader: UsageReader
    @ObservationIgnored private let policy = RefreshPolicy()
    @ObservationIgnored private var activity: ActivityMonitor?
    @ObservationIgnored private var lastActivity: Date?
    @ObservationIgnored private var failedRefreshes = 0
    @ObservationIgnored private var nextRefresh = Date.distantFuture
    @ObservationIgnored private var timer: Task<Void, Never>?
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
    /// How old a reading must be for the popover to refresh it on opening.
    private static let popoverRefreshAge: TimeInterval = 60
    /// How long after a reset to refresh, so the CLI reports the new window.
    private static let resetDelay: TimeInterval = 15
    private static let statusPollInterval = Duration.seconds(5 * 60)

    init(reader: UsageReader, preferences: Preferences) {
        self.reader = reader
        self.preferences = preferences
    }

    func start() {
        activity = ActivityMonitor { [weak self] in self?.activityDetected() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(at: .now.addingTimeInterval(Self.wakeDelay)) }
        }
        refreshNow()
        followOutageBadge()
    }

    /// The accounts' fullest windows in menu bar order.
    var menuBarGauges: [AccountGauge] {
        accounts.gauges(at: .now, pinned: preferences.pinnedAccountID)
    }

    /// The tools that need a step from the person, such as signing in.
    var toolsNeedingAttention: [ToolStatus] {
        tools.filter(\.needsAttention)
    }

    /// The outages of the tools turned on, while the person wants to see them.
    var visibleOutages: [ServiceStatus] {
        preferences.outageBadge ? outages.filter { !preferences.offTools.contains($0.provider) } : []
    }

    func hide(_ account: AccountUsage) {
        preferences.hiddenFolderPaths.formUnion(folders.filter { accountByFolder[$0.url]?.id == account.id }.map(\.url.path))
        accounts.removeAll { $0.id == account.id }
        refreshNow()
    }

    func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true
        nextRefresh = .distantFuture
        timer?.cancel()
        Task { await refresh() }
    }

    /// Refreshes when the popover opens on a reading older than `popoverRefreshAge`.
    func refreshIfOld() {
        if let lastRefresh, lastRefresh.timeIntervalSinceNow > -Self.popoverRefreshAge { return }
        refreshNow()
    }

    /// Reads every tool not turned off and every folder not hidden. A tool
    /// or folder switched during the read reads again, so its accounts and
    /// alerts never show from the old set.
    private func refresh() async {
        var off: Set<Provider>
        var hidden: Set<String>
        var snapshot: UsageSnapshot
        repeat {
            off = preferences.offTools
            hidden = preferences.hiddenFolderPaths
            snapshot = await reader.read(off: off, hidden: hidden)
        } while (off, hidden) != (preferences.offTools, preferences.hiddenFolderPaths)
        let previous = accounts
        accounts = snapshot.accounts
        stale = snapshot.stale
        tools = snapshot.tools
        folders = snapshot.folders
        accountByFolder = snapshot.accountByFolder
        otherTools = snapshot.otherTools
        failedRefreshes = tools.contains(where: \.hasFailure) || !stale.isEmpty ? failedRefreshes + 1 : 0
        let now = Date.now
        lastRefresh = now
        isRefreshing = false
        activity?.watch(snapshot.readFolders)
        var next = now.addingTimeInterval(policy.interval(lastActivity: lastActivity, failedRefreshes: failedRefreshes, now: now))
        if let reset = accounts.nextReset(after: now) { next = min(next, reset.addingTimeInterval(Self.resetDelay)) }
        schedule(at: next)
        await sendAlerts(previous: previous)
    }

    private func schedule(at date: Date) {
        nextRefresh = date
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.refreshNow()
        }
    }

    /// A CLI wrote a session log: refresh at the active pace from now on.
    private func activityDetected() {
        lastActivity = .now
        let soonest = max((lastRefresh ?? .distantPast).addingTimeInterval(policy.activeInterval), .now)
        if soonest < nextRefresh { schedule(at: soonest) }
    }

    /// Posts the alerts the person wants, each once. `previous` is the
    /// reading before this refresh, which still shows a window that reset.
    private func sendAlerts(previous: [AccountUsage]) async {
        let now = Date.now
        let freshAccounts = accounts.filter { stale[$0.id] == nil }
        let threshold = Double(preferences.nearLimitPercent)
        var due: [UsageAlert] = []
        if preferences.nearLimitAlerts { due += UsageAlert.nearLimit(for: freshAccounts, at: now, percent: threshold) }
        if preferences.resetAlerts { due += UsageAlert.reset(previous: previous, fresh: freshAccounts, at: now, percent: threshold) }
        if preferences.unusedQuotaAlerts {
            due += UsageAlert.unused(
                for: freshAccounts, at: now, hoursBeforeReset: Double(preferences.alertHoursBeforeReset),
                maxUsedPercent: Double(preferences.alertMaxUsedPercent))
        }
        preferences.sentAlerts = preferences.sentAlerts.filter { $0.value > now }
        for alert in due where preferences.sentAlerts[alert.id] == nil {
            preferences.sentAlerts[alert.id] = alert.expiresAt
            if await !Notifier.post(alert) { preferences.sentAlerts[alert.id] = nil }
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
