import AITokenUsageCore
import Carbon.HIToolbox
import Foundation
import Observation

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case icon
    case fullest
    case twoFullest

    var id: Self { self }

    /// How many percents the menu bar shows beside the icon.
    var shownLimits: Int {
        switch self {
        case .icon: 0
        case .fullest: 1
        case .twoFullest: 2
        }
    }

    var title: String {
        switch self {
        case .icon: "Icon only"
        case .fullest: "Fullest limit"
        case .twoFullest: "Two fullest accounts"
        }
    }
}

/// How the popover tells when a limit resets.
enum ResetTimes: String, CaseIterable, Identifiable {
    /// "23:59", "Thu 08:38".
    case clock
    /// "2h 41m", "3d 4h".
    case countdown

    var id: Self { self }

    var title: String {
        switch self {
        case .clock: "Clock time"
        case .countdown: "Countdown"
        }
    }

    func text(_ date: Date, now: Date) -> String {
        self == .clock ? TimeText.reset(date, now: now) : TimeText.countdown(date, now: now)
    }
}

/// The person's choices, kept in the app's defaults.
@MainActor
@Observable
final class Preferences {
    var menuBarLayout: MenuBarLayout { didSet { defaults.set(menuBarLayout.rawValue, forKey: Key.menuBarLayout) } }
    var showsToolIcon: Bool { didSet { defaults.set(showsToolIcon, forKey: Key.showsToolIcon) } }
    var menuBarIconsOnly: Bool { didSet { defaults.set(menuBarIconsOnly, forKey: Key.menuBarIconsOnly) } }
    var hiddenMenuTools: Set<Provider> { didSet { defaults.set(hiddenMenuTools.map(\.rawValue), forKey: Key.hiddenMenuTools) } }
    var hiddenMenuAccounts: Set<String> { didSet { defaults.set(Array(hiddenMenuAccounts), forKey: Key.hiddenMenuAccounts) } }
    var menuBarStyle: MenuBarStyle { didSet { defaults.set(menuBarStyle.rawValue, forKey: Key.menuBarStyle) } }
    /// The account the menu bar shows first; nil shows the fullest.
    var pinnedAccountID: String? { didSet { defaults.set(pinnedAccountID, forKey: Key.pinnedAccountID) } }
    var monitorAllTools: Bool { didSet { defaults.set(monitorAllTools, forKey: Key.monitorAllTools) } }
    var aliases: [String: String] { didSet { defaults.set(aliases, forKey: Key.aliases) } }
    var freeResetAlerts: Bool { didSet { defaults.set(freeResetAlerts, forKey: Key.freeResetAlerts) } }
    var outageBadge: Bool { didSet { defaults.set(outageBadge, forKey: Key.outageBadge) } }
    var percentShown: PercentShown { didSet { defaults.set(percentShown == .left, forKey: Key.showsRemaining) } }
    /// The shortcut that opens the popover from any app; nil for none.
    var shortcut: GlobalShortcut? {
        didSet {
            defaults.set(shortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.globalShortcut)
            defaults.removeObject(forKey: Key.shortcut)
        }
    }
    /// Colors the menu bar item orange near a limit and red once one is used up.
    var tintsMenuBar: Bool { didSet { defaults.set(tintsMenuBar, forKey: Key.tintsMenuBar) } }
    var resetTimes: ResetTimes { didSet { defaults.set(resetTimes.rawValue, forKey: Key.resetTimes) } }
    /// Shows each account as one line, with its limits a click away.
    var compactPopover: Bool { didSet { defaults.set(compactPopover, forKey: Key.compactPopover) } }
    /// Shows, under a limit that runs out before its reset at the pace so far, when.
    var showsPaceNotes: Bool { didSet { defaults.set(showsPaceNotes, forKey: Key.showsPaceNotes) } }
    /// Shows, under a used-up limit, when it comes back.
    var showsUsedUpNotes: Bool { didSet { defaults.set(showsUsedUpNotes, forKey: Key.showsUsedUpNotes) } }
    /// Shows config folder names instead of emails, as on a shared screen.
    var hidesEmails: Bool { didSet { defaults.set(hidesEmails, forKey: Key.hidesEmails) } }
    var nearLimitAlerts: Bool { didSet { defaults.set(nearLimitAlerts, forKey: Key.nearLimitAlerts) } }
    /// The percent used that counts as near the limit, for its alert and the reset alert.
    var nearLimitPercent: Int { didSet { defaults.set(nearLimitPercent, forKey: Key.nearLimitPercent) } }
    var resetAlerts: Bool { didSet { defaults.set(resetAlerts, forKey: Key.resetAlerts) } }
    /// The limits the near-limit and reset alerts are for.
    var alertScope: UsageAlert.Scope { didSet { defaults.set(alertScope.rawValue, forKey: Key.alertScope) } }
    var extraUsageAlerts: Bool { didSet { defaults.set(extraUsageAlerts, forKey: Key.extraUsageAlerts) } }
    /// Warns when a week runs out a day or more before it resets.
    var paceAlerts: Bool { didSet { defaults.set(paceAlerts, forKey: Key.paceAlerts) } }
    /// The tools turned off, whose CLIs never start.
    var offTools: Set<Provider> { didSet { defaults.set(offTools.map(\.rawValue).sorted(), forKey: Key.offTools) } }
    var hiddenFolderPaths: Set<String> { didSet { defaults.set(hiddenFolderPaths.sorted(), forKey: Key.hiddenFolderPaths) } }
    /// The config folders the person added, outside the ones the app finds in the home folder.
    var addedFolderPaths: [String] { didSet { defaults.set(addedFolderPaths, forKey: Key.addedFolderPaths) } }
    /// Explicit CLI executable paths chosen by the person, per provider.
    var customExecutablePaths: [Provider: String] {
        didSet { defaults.set(Dictionary(uniqueKeysWithValues: customExecutablePaths.map { ($0.key.rawValue, $0.value) }), forKey: Key.customExecutablePaths) }
    }
    var unusedQuotaAlerts: Bool { didSet { defaults.set(unusedQuotaAlerts, forKey: Key.unusedQuotaAlerts) } }
    var alertHoursBeforeReset: Int { didSet { defaults.set(alertHoursBeforeReset, forKey: Key.alertHoursBeforeReset) } }
    var alertMaxUsedPercent: Int { didSet { defaults.set(alertMaxUsedPercent, forKey: Key.alertMaxUsedPercent) } }
    /// The alerts already shown, by id, until the reset they warned about.
    @ObservationIgnored var sentAlerts: [String: Date] { didSet { defaults.set(sentAlerts, forKey: Key.sentAlerts) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, isFirstLaunch: Bool = true) {
        self.defaults = defaults
        // Older versions used the same switch for both reminders.
        let previousUnusedChoice = defaults.object(forKey: Key.unusedQuotaAlerts) as? Bool
        if defaults.object(forKey: Key.freeResetAlerts) == nil {
            // Preserve the old default on upgrade. New installations opt in.
            if !isFirstLaunch && previousUnusedChoice == nil {
                defaults.set(true, forKey: Key.unusedQuotaAlerts)
            }
            defaults.set(previousUnusedChoice ?? true, forKey: Key.freeResetAlerts)
        }
        defaults.register(defaults: [
            Key.menuBarStyle: MenuBarStyle.fullest.rawValue,
            Key.outageBadge: true,
            Key.showsPaceNotes: true,
            Key.showsUsedUpNotes: true,
            Key.nearLimitAlerts: true,
            Key.nearLimitPercent: 80,
            Key.resetAlerts: true,
            Key.extraUsageAlerts: true,
            Key.alertHoursBeforeReset: 12,
            Key.alertMaxUsedPercent: 50,
        ])
        menuBarLayout = defaults.string(forKey: Key.menuBarLayout).flatMap(MenuBarLayout.init) ?? .single
        showsToolIcon = defaults.bool(forKey: Key.showsToolIcon)
        menuBarIconsOnly = defaults.bool(forKey: Key.menuBarIconsOnly)
        hiddenMenuTools = Set((defaults.stringArray(forKey: Key.hiddenMenuTools) ?? []).compactMap(Provider.init))
        hiddenMenuAccounts = Set(defaults.stringArray(forKey: Key.hiddenMenuAccounts) ?? [])
        menuBarStyle = defaults.string(forKey: Key.menuBarStyle).flatMap(MenuBarStyle.init) ?? .fullest
        pinnedAccountID = defaults.string(forKey: Key.pinnedAccountID)
        monitorAllTools = defaults.bool(forKey: Key.monitorAllTools)
        aliases = defaults.dictionary(forKey: Key.aliases) as? [String: String] ?? [:]
        freeResetAlerts = defaults.bool(forKey: Key.freeResetAlerts)
        outageBadge = defaults.bool(forKey: Key.outageBadge)
        percentShown = defaults.bool(forKey: Key.showsRemaining) ? .left : .used
        shortcut = Self.shortcut(in: defaults)
        tintsMenuBar = defaults.bool(forKey: Key.tintsMenuBar)
        resetTimes = defaults.string(forKey: Key.resetTimes).flatMap(ResetTimes.init) ?? .clock
        compactPopover = defaults.bool(forKey: Key.compactPopover)
        showsPaceNotes = defaults.bool(forKey: Key.showsPaceNotes)
        showsUsedUpNotes = defaults.bool(forKey: Key.showsUsedUpNotes)
        hidesEmails = defaults.bool(forKey: Key.hidesEmails)
        nearLimitAlerts = defaults.bool(forKey: Key.nearLimitAlerts)
        nearLimitPercent = defaults.integer(forKey: Key.nearLimitPercent)
        resetAlerts = defaults.bool(forKey: Key.resetAlerts)
        alertScope = defaults.string(forKey: Key.alertScope).flatMap(UsageAlert.Scope.init) ?? .all
        extraUsageAlerts = defaults.bool(forKey: Key.extraUsageAlerts)
        paceAlerts = defaults.bool(forKey: Key.paceAlerts)
        offTools = Set((defaults.stringArray(forKey: Key.offTools) ?? []).compactMap(Provider.init))
        hiddenFolderPaths = Set(defaults.stringArray(forKey: Key.hiddenFolderPaths) ?? [])
        addedFolderPaths = defaults.stringArray(forKey: Key.addedFolderPaths) ?? []
        let rawExecutables = defaults.dictionary(forKey: Key.customExecutablePaths) as? [String: String] ?? [:]
        customExecutablePaths = rawExecutables.reduce(into: [:]) { result, pair in
            if let provider = Provider(rawValue: pair.key), !pair.value.isEmpty { result[provider] = pair.value }
        }
        unusedQuotaAlerts = defaults.bool(forKey: Key.unusedQuotaAlerts)
        alertHoursBeforeReset = defaults.integer(forKey: Key.alertHoursBeforeReset)
        alertMaxUsedPercent = defaults.integer(forKey: Key.alertMaxUsedPercent)
        sentAlerts = defaults.dictionary(forKey: Key.sentAlerts) as? [String: Date] ?? [:]
    }

    var customExecutableURLs: [Provider: URL] {
        customExecutablePaths.mapValues { URL(filePath: $0) }
    }

    func visiblePath(_ path: String, fallback: String) -> String {
        hidesEmails && path.contains("@") ? fallback : path
    }

    var alertSettings: AlertSettings {
        AlertSettings(
            nearLimit: nearLimitAlerts, reset: resetAlerts, extraUsage: extraUsageAlerts, pace: paceAlerts,
            unused: unusedQuotaAlerts, freeResets: freeResetAlerts, percent: Double(nearLimitPercent), scope: alertScope,
            hoursBeforeReset: Double(alertHoursBeforeReset), maxUsedPercent: Double(alertMaxUsedPercent))
    }

    /// The saved shortcut, or the preset an earlier version saved by name.
    private static func shortcut(in defaults: UserDefaults) -> GlobalShortcut? {
        if let data = defaults.data(forKey: Key.globalShortcut) { return try? JSONDecoder().decode(GlobalShortcut.self, from: data) }
        return switch defaults.string(forKey: Key.shortcut) {
        case "controlOptionU": .controlOptionU
        case "controlOptionCommandU":
            GlobalShortcut(keyCode: GlobalShortcut.controlOptionU.keyCode, modifiers: UInt32(controlKey | optionKey | cmdKey), key: "U")
        default: nil
        }
    }

    private enum Key {
        static let menuBarLayout = "menuBarLayout"
        static let showsToolIcon = "showsToolIcon"
        static let menuBarIconsOnly = "menuBarIconsOnly"
        static let hiddenMenuTools = "hiddenMenuTools"
        static let hiddenMenuAccounts = "hiddenMenuAccounts"
        static let menuBarStyle = "menuBarStyle"
        static let pinnedAccountID = "pinnedAccountID"
        static let monitorAllTools = "monitorAllTools"
        static let aliases = "aliases"
        static let freeResetAlerts = "freeResetAlerts"
        static let outageBadge = "outageBadge"
        static let showsRemaining = "showsRemaining"
        /// The preset an earlier version saved by name.
        static let shortcut = "shortcut"
        static let globalShortcut = "globalShortcut"
        static let tintsMenuBar = "tintsMenuBar"
        static let addedFolderPaths = "addedFolderPaths"
        static let customExecutablePaths = "customExecutablePaths"
        static let resetTimes = "resetTimes"
        static let compactPopover = "compactPopover"
        static let showsPaceNotes = "showsPaceNotes"
        static let showsUsedUpNotes = "showsUsedUpNotes"
        static let hidesEmails = "hidesEmails"
        static let alertScope = "alertScope"
        static let extraUsageAlerts = "extraUsageAlerts"
        static let paceAlerts = "paceAlerts"
        static let nearLimitAlerts = "nearLimitAlerts"
        static let nearLimitPercent = "nearLimitPercent"
        static let resetAlerts = "resetAlerts"
        static let offTools = "offTools"
        static let hiddenFolderPaths = "hiddenFolderPaths"
        static let unusedQuotaAlerts = "unusedQuotaAlerts"
        static let alertHoursBeforeReset = "alertHoursBeforeReset"
        static let alertMaxUsedPercent = "alertMaxUsedPercent"
        static let sentAlerts = "sentAlerts"
    }
}
