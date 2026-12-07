import AITokenUsageCore
import AppKit
import Observation

/// The app's state: the accounts, the outages, and when to refresh.
@MainActor
@Observable
final class AppModel {
    private(set) var accounts: [AccountUsage] = []
    private(set) var stale: Set<AccountUsage.ID> = []
    /// Every supported tool's status, from the last refresh.
    private(set) var tools: [ToolStatus] = []
    /// The AI tools on this Mac whose limits the app cannot show.
    private(set) var otherTools: [OtherTool] = []
    private(set) var outages: [ServiceStatus] = []
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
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

    init(reader: UsageReader, preferences: Preferences) {
        self.reader = reader
        self.preferences = preferences
    }

    func start() {
        activity = ActivityMonitor { [weak self] in self?.activityDetected() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Give the network a moment to come back.
            MainActor.assumeIsolated { self?.schedule(at: .now.addingTimeInterval(10)) }
        }
        refreshNow()
        followOutageBadge()
    }

    /// The accounts' fullest windows in menu bar order: the pinned account
    /// first, then the fullest. A pinned account that is not read yet, or
    /// signed out, leaves the fullest first.
    var menuBarGauges: [AccountGauge] {
        let gauges = accounts.gauges(at: .now)
        guard let pinned = gauges.firstIndex(where: { $0.account.id == preferences.pinnedAccountID }) else { return gauges }
        return [gauges[pinned]] + gauges.enumerated().filter { $0.offset != pinned }.map(\.element)
    }

    /// The tools that need a step from the person, such as signing in.
    var toolsNeedingAttention: [ToolStatus] {
        tools.filter(\.needsAttention)
    }

    /// The outages, while the person wants to see them.
    var visibleOutages: [ServiceStatus] {
        preferences.outageBadge ? outages : []
    }

    func refreshNow() {
        guard !isRefreshing else { return }
        isRefreshing = true
        nextRefresh = .distantFuture
        timer?.cancel()
        // Not tied to the timer, so a reschedule never cancels the probes under way.
        Task { await refresh() }
    }

    /// Refreshes when the popover opens on a reading over a minute old.
    func refreshIfOld() {
        if let lastRefresh, lastRefresh.timeIntervalSinceNow > -60 { return }
        refreshNow()
    }

    private func refresh() async {
        let snapshot = await reader.read(off: preferences.offTools)
        let previous = accounts
        accounts = snapshot.accounts
        stale = snapshot.stale
        tools = snapshot.tools
        otherTools = snapshot.otherTools
        failedRefreshes = tools.contains(where: \.hasFailure) || !stale.isEmpty ? failedRefreshes + 1 : 0
        let now = Date.now
        lastRefresh = now
        isRefreshing = false
        activity?.watch(snapshot.folders)
        var next = now.addingTimeInterval(policy.interval(lastActivity: lastActivity, failedRefreshes: failedRefreshes, now: now))
        // Refresh right after a nearly used limit resets, to tell at once.
        if preferences.resetAlerts, let reset = soonestNearLimitReset(after: now) { next = min(next, reset.addingTimeInterval(15)) }
        schedule(at: next)
        await sendAlerts(previous: previous)
    }

    private func soonestNearLimitReset(after now: Date) -> Date? {
        accounts.flatMap(\.windows)
            .filter { $0.usedPercent >= Double(preferences.nearLimitPercent) }
            .compactMap(\.resetsAt).filter { $0 > now }.min()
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
        // A stale reading may belong to an account the folder no longer uses.
        let current = accounts.filter { !stale.contains($0.id) }
        let threshold = Double(preferences.nearLimitPercent)
        var due: [UsageAlert] = []
        if preferences.nearLimitAlerts { due += UsageAlert.nearLimit(for: current, at: now, percent: threshold) }
        if preferences.resetAlerts { due += UsageAlert.reset(for: previous, at: now, percent: threshold) }
        if preferences.unusedQuotaAlerts {
            due += UsageAlert.unused(
                for: current, at: now, hoursBeforeReset: Double(preferences.alertHoursBeforeReset),
                maxUsedPercent: Double(preferences.alertMaxUsedPercent))
        }
        preferences.sentAlerts = preferences.sentAlerts.filter { $0.value > now }
        // Marked before posting, so a refresh during a permission prompt cannot post it again.
        for alert in due where preferences.sentAlerts[alert.id] == nil {
            preferences.sentAlerts[alert.id] = alert.expiresAt
            if await !Notifier.post(alert) { preferences.sentAlerts[alert.id] = nil }
        }
    }

    /// Polls the status pages every 5 minutes while the badge is on.
    private func followOutageBadge() {
        withObservationTracking {
            _ = preferences.outageBadge
        } onChange: { [weak self] in
            Task { @MainActor in self?.followOutageBadge() }
        }
        statusPolling?.cancel()
        outages = []
        guard preferences.outageBadge else { return }
        statusPolling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.fetchStatuses()
                try? await Task.sleep(for: .seconds(5 * 60))
            }
        }
    }

    private func fetchStatuses() async {
        let session = statusSession
        let statuses = await withTaskGroup(of: ServiceStatus?.self) { group in
            for provider in Provider.allCases {
                group.addTask { (try? await ServiceStatus.fetch(provider, session: session)) ?? nil }
            }
            var statuses: [ServiceStatus] = []
            for await status in group { if let status { statuses.append(status) } }
            return statuses
        }
        guard !Task.isCancelled else { return }
        outages = statuses.filter { $0.severity != .operational }.sorted { $0.provider.rawValue < $1.provider.rawValue }
    }
}
