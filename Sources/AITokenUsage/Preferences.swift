import AITokenUsageCore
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

/// The person's choices, kept in the app's defaults.
@MainActor
@Observable
final class Preferences {
    var menuBarStyle: MenuBarStyle { didSet { defaults.set(menuBarStyle.rawValue, forKey: Key.menuBarStyle) } }
    /// The account the menu bar shows first; nil shows the fullest.
    var pinnedAccountID: String? { didSet { defaults.set(pinnedAccountID, forKey: Key.pinnedAccountID) } }
    var outageBadge: Bool { didSet { defaults.set(outageBadge, forKey: Key.outageBadge) } }
    var percentShown: PercentShown { didSet { defaults.set(percentShown == .left, forKey: Key.showsRemaining) } }
    var shortcut: GlobalShortcut { didSet { defaults.set(shortcut.rawValue, forKey: Key.shortcut) } }
    var nearLimitAlerts: Bool { didSet { defaults.set(nearLimitAlerts, forKey: Key.nearLimitAlerts) } }
    /// The percent used that counts as near the limit, for its alert and the reset alert.
    var nearLimitPercent: Int { didSet { defaults.set(nearLimitPercent, forKey: Key.nearLimitPercent) } }
    var resetAlerts: Bool { didSet { defaults.set(resetAlerts, forKey: Key.resetAlerts) } }
    /// The tools turned off, whose CLIs never start.
    var offTools: Set<Provider> { didSet { defaults.set(offTools.map(\.rawValue).sorted(), forKey: Key.offTools) } }
    var hiddenFolderPaths: Set<String> { didSet { defaults.set(hiddenFolderPaths.sorted(), forKey: Key.hiddenFolderPaths) } }
    var unusedQuotaAlerts: Bool { didSet { defaults.set(unusedQuotaAlerts, forKey: Key.unusedQuotaAlerts) } }
    var alertHoursBeforeReset: Int { didSet { defaults.set(alertHoursBeforeReset, forKey: Key.alertHoursBeforeReset) } }
    var alertMaxUsedPercent: Int { didSet { defaults.set(alertMaxUsedPercent, forKey: Key.alertMaxUsedPercent) } }
    /// The alerts already shown, by id, until the reset they warned about.
    @ObservationIgnored var sentAlerts: [String: Date] { didSet { defaults.set(sentAlerts, forKey: Key.sentAlerts) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.menuBarStyle: MenuBarStyle.fullest.rawValue,
            Key.outageBadge: true,
            Key.nearLimitAlerts: true,
            Key.nearLimitPercent: 80,
            Key.resetAlerts: true,
            Key.unusedQuotaAlerts: true,
            Key.alertHoursBeforeReset: 12,
            Key.alertMaxUsedPercent: 50,
        ])
        menuBarStyle = defaults.string(forKey: Key.menuBarStyle).flatMap(MenuBarStyle.init) ?? .fullest
        pinnedAccountID = defaults.string(forKey: Key.pinnedAccountID)
        outageBadge = defaults.bool(forKey: Key.outageBadge)
        percentShown = defaults.bool(forKey: Key.showsRemaining) ? .left : .used
        shortcut = defaults.string(forKey: Key.shortcut).flatMap(GlobalShortcut.init) ?? .off
        nearLimitAlerts = defaults.bool(forKey: Key.nearLimitAlerts)
        nearLimitPercent = defaults.integer(forKey: Key.nearLimitPercent)
        resetAlerts = defaults.bool(forKey: Key.resetAlerts)
        offTools = Set((defaults.stringArray(forKey: Key.offTools) ?? []).compactMap(Provider.init))
        hiddenFolderPaths = Set(defaults.stringArray(forKey: Key.hiddenFolderPaths) ?? [])
        unusedQuotaAlerts = defaults.bool(forKey: Key.unusedQuotaAlerts)
        alertHoursBeforeReset = defaults.integer(forKey: Key.alertHoursBeforeReset)
        alertMaxUsedPercent = defaults.integer(forKey: Key.alertMaxUsedPercent)
        sentAlerts = defaults.dictionary(forKey: Key.sentAlerts) as? [String: Date] ?? [:]
    }

    private enum Key {
        static let menuBarStyle = "menuBarStyle"
        static let pinnedAccountID = "pinnedAccountID"
        static let outageBadge = "outageBadge"
        static let showsRemaining = "showsRemaining"
        static let shortcut = "shortcut"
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
