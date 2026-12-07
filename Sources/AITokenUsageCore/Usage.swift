import Foundation

/// The AI coding tools whose plan limits the app reads.
public enum Provider: String, CaseIterable, Codable, Sendable {
    case claude
    case codex
    case grok
    case antigravity

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .grok: "Grok"
        case .antigravity: "Antigravity"
        }
    }

    /// The command that runs the provider's CLI.
    public var executableName: String { self == .antigravity ? "agy" : rawValue }

    /// The folder its desktop app keeps in the home folder, which shows the
    /// tool is on this Mac even without its CLI.
    var appFolder: String? { self == .antigravity ? ".gemini/antigravity" : nil }
}

/// One limit of a plan, such as the 5-hour session or the weekly cap.
public struct UsageWindow: Hashable, Codable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case session, weekly, monthly

        var usualDuration: TimeInterval? {
            switch self {
            case .session: 5 * 3600
            case .weekly: 7 * 24 * 3600
            case .monthly: nil
            }
        }

        var name: String {
            switch self {
            case .session: "session"
            case .weekly: "week"
            case .monthly: "month"
            }
        }
    }

    public let id: String
    public let kind: Kind
    /// The model a limit of its own applies to, such as "Fable"; nil for the plan's limits.
    public let model: String?
    /// Such as "Session" or "Week".
    public var period: String { kind.name.capitalized }
    /// Such as "Session", "Week", or "Fable week" for one model's limit.
    public var label: String { model.map { "\($0) \(kind.name)" } ?? period }
    /// From 0 to 100.
    public let usedPercent: Double
    public let resetsAt: Date?
    /// The window's length: 5 hours for a session and a week for a week,
    /// unless the CLI says otherwise.
    public let duration: TimeInterval?

    public init(id: String, kind: Kind, model: String? = nil, usedPercent: Double, resetsAt: Date?, duration: TimeInterval? = nil) {
        self.id = id
        self.kind = kind
        self.model = model
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
        self.duration = duration ?? kind.usualDuration
    }

    /// How far into the window `date` is, and when the limit runs out if use
    /// goes on at the pace it had at `measuredAt`, when the percent was read.
    /// Nil without a reset time and length.
    public func pace(at date: Date, measuredAt: Date? = nil) -> Pace? {
        guard let resetsAt, let duration, duration > 0, resetsAt > date else { return nil }
        let start = resetsAt.addingTimeInterval(-duration)
        let elapsed = min(max(date.timeIntervalSince(start) / duration, 0), 1)
        // Too early in the window, a forecast is noise.
        guard elapsed >= 0.1, usedPercent > 0, usedPercent < 100 else { return Pace(elapsed: elapsed, runsOutAt: nil) }
        let runsOutAt = start.addingTimeInterval((measuredAt ?? date).timeIntervalSince(start) * 100 / usedPercent)
        return Pace(elapsed: elapsed, runsOutAt: runsOutAt < resetsAt ? runsOutAt : nil)
    }

    /// The percent used at `date`: 0 once the window has reset, since the
    /// CLIs report nothing new until the next use.
    public func percent(at date: Date) -> Double {
        if let resetsAt, resetsAt <= date { return 0 }
        return usedPercent
    }
}

/// Where a window stands against an even pace.
public struct Pace: Hashable, Sendable {
    /// The share of the window gone by, from 0 to 1.
    public let elapsed: Double
    /// When the limit runs out at the pace so far, if that is before it resets.
    public let runsOutAt: Date?
}

/// Limit resets the provider granted, which the person can spend to empty a limit early.
public struct FreeResets: Hashable, Codable, Sendable {
    struct Grant: Hashable, Codable, Sendable {
        let count: Int
        let endsAt: Date?
    }

    private let grants: [Grant]

    /// The resets of `grants`, each with its count and expiry, or nil when none is left.
    init?(_ grants: [(count: Int, endsAt: Date?)], at now: Date) {
        self.grants = grants.map { Grant(count: $0.count, endsAt: $0.endsAt) }
        guard left(at: now) != nil else { return nil }
    }

    /// The resets not expired at `date`, and when the first of them expires,
    /// or nil when none is left. A reading kept after a failed refresh loses
    /// its grants as they expire.
    public func left(at date: Date) -> (count: Int, firstEndsAt: Date?)? {
        let live = grants.filter { $0.count > 0 && ($0.endsAt.map { $0 > date } ?? true) }
        guard !live.isEmpty else { return nil }
        return (live.reduce(0) { $0 + $1.count }, live.compactMap(\.endsAt).min())
    }
}

/// The plan limits of one signed-in account.
public struct AccountUsage: Hashable, Codable, Sendable, Identifiable {
    /// Stable across refreshes: the provider and the provider's account id.
    public let id: String
    public let provider: Provider
    /// The account's email, or its config folder's name.
    public let name: String
    /// Its config folder's name, such as "Claude Code · work", which names
    /// it where an email must not show.
    public let folderName: String
    public let plan: String?
    public let windows: [UsageWindow]
    public let freeResets: FreeResets?
    public let checkedAt: Date

    public init(
        provider: Provider, accountID: String, name: String, folderName: String, plan: String?, windows: [UsageWindow], freeResets: FreeResets? = nil,
        checkedAt: Date
    ) {
        self.id = "\(provider.rawValue):\(accountID)"
        self.provider = provider
        self.name = name
        self.folderName = folderName
        self.plan = plan
        self.windows = windows
        self.freeResets = freeResets
        self.checkedAt = checkedAt
    }
}

/// The fullest window of an account.
public struct AccountGauge: Hashable, Sendable {
    public let account: AccountUsage
    public let window: UsageWindow
    public let percent: Double
}

extension Array where Element == AccountUsage {
    /// Each account's fullest window, the fullest first, so the menu bar
    /// shows the account closest to its limit.
    public func gauges(at date: Date) -> [AccountGauge] {
        compactMap { account in
            account.windows
                .map { AccountGauge(account: account, window: $0, percent: $0.percent(at: date)) }
                .max { $0.percent < $1.percent }
        }
        .sorted { $0.percent > $1.percent }
    }
}

/// A time the CLIs send either as ISO 8601 text, such as
/// `2026-12-06T22:59:59.844851+00:00`, or as seconds since 1970.
struct Timestamp: Decodable {
    let date: Date?

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let seconds = try? container.decode(Double.self) {
            date = Date(timeIntervalSince1970: seconds)
        } else if let text = try? container.decode(String.self) {
            // The fraction is dropped: no window resets to the microsecond.
            date = try? Date(text.replacing(/\.\d+/, with: "", maxReplacements: 1), strategy: .iso8601)
        } else {
            date = nil
        }
    }
}

extension Provider {
    /// The command that signs in to the CLI, run in Terminal.
    public var signInCommand: String {
        switch self {
        case .claude: "claude /login"
        case .codex: "codex login"
        case .grok: "grok login"
        case .antigravity: "agy"
        }
    }

    /// The official page that tells how to install or update the CLI.
    public var installPage: URL {
        switch self {
        case .claude: URL(string: "https://code.claude.com/docs/en/setup")!
        case .codex: URL(string: "https://developers.openai.com/codex/cli")!
        case .grok: URL(string: "https://grok.com/build")!
        case .antigravity: URL(string: "https://antigravity.google/docs/cli")!
        }
    }
}
