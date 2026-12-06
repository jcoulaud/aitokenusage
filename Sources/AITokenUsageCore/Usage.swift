import Foundation

/// The AI coding tools whose plan limits the app reads.
public enum Provider: String, CaseIterable, Codable, Sendable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }
}

/// One limit of a plan, such as the 5-hour session or the weekly cap.
public struct UsageWindow: Hashable, Codable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case session, weekly, monthly
    }

    public let id: String
    public let kind: Kind
    public let label: String
    /// From 0 to 100.
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(id: String, kind: Kind, label: String, usedPercent: Double, resetsAt: Date?) {
        self.id = id
        self.kind = kind
        self.label = label
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }

    /// The percent used at `date`: 0 once the window has reset, since the
    /// CLIs report nothing new until the next use.
    public func percent(at date: Date) -> Double {
        if let resetsAt, resetsAt <= date { return 0 }
        return usedPercent
    }
}

/// The plan limits of one signed-in account.
public struct AccountUsage: Hashable, Codable, Sendable, Identifiable {
    /// Stable across refreshes: the provider and the provider's account id.
    public let id: String
    public let provider: Provider
    /// The account's email, or its config folder when the CLI names none.
    public let name: String
    public let plan: String?
    public let windows: [UsageWindow]
    public let checkedAt: Date

    public init(provider: Provider, accountID: String, name: String, plan: String?, windows: [UsageWindow], checkedAt: Date) {
        self.id = "\(provider.rawValue):\(accountID)"
        self.provider = provider
        self.name = name
        self.plan = plan
        self.windows = windows
        self.checkedAt = checkedAt
    }
}

/// The fullest window of an account.
public struct Gauge: Hashable, Sendable {
    public let account: AccountUsage
    public let window: UsageWindow
    public let percent: Double
}

extension Array where Element == AccountUsage {
    /// Each account's fullest window, the fullest first, so the menu bar
    /// shows the account closest to its limit.
    public func gauges(at date: Date) -> [Gauge] {
        compactMap { account in
            account.windows
                .map { Gauge(account: account, window: $0, percent: $0.percent(at: date)) }
                .max { $0.percent < $1.percent }
        }
        .sorted { $0.percent > $1.percent }
    }
}
