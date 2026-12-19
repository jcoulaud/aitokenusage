import Foundation

/// Reads a Codex account's limits from `codex app-server`, the JSON-RPC
/// server the Codex apps use. Reading the account and its rate limits runs
/// no model.
enum CodexProbe {
    static let arguments = ["app-server"]

    /// The ids of the requests, which their answers carry.
    enum Request: Int {
        case initialize = 1, account, rateLimits
    }

    static func input(appVersion: String) -> [String] {
        [
            #"{"jsonrpc":"2.0","id":\#(Request.initialize.rawValue),"method":"initialize","params":{"clientInfo":{"name":"aitokenusage","version":"\#(appVersion)"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":\#(Request.account.rawValue),"method":"account/read","params":{}}"#,
            #"{"jsonrpc":"2.0","id":\#(Request.rateLimits.rawValue),"method":"account/rateLimits/read"}"#,
        ]
    }

    static func read(_ folder: ConfigFolder, executable: ResolvedExecutable? = nil, in context: ProbeContext) async throws -> AccountUsage {
        let command = try context.command(for: folder, executable: executable, arguments: arguments, input: input(appVersion: context.appVersion))
        let (account, answer) = try await CLIProcess.answer(of: command, timeout: ProbeContext.timeout, parser: Replies())
        guard let limits = answer else { throw failure(account) }
        return try accountUsage(limits, account: account, folder: folder, checkedAt: .now)
    }

    /// The answers to `account/read` and `account/rateLimits/read`, in either
    /// order. A failed `account/read` only costs the plan's fallback.
    struct Replies: AnswerParser {
        private let decoder = JSONDecoder()
        private var account: AccountResult??
        private var limits: RateLimitsResult??

        mutating func take(_ line: Data) -> (AccountResult?, RateLimitsResult?)? {
            switch (try? decoder.decode(JSONRPCEnvelope.self, from: line))?.id.flatMap(Request.init) {
            case .account: account = .some((try? decoder.decode(JSONRPCResponse<AccountResult>.self, from: line))?.result)
            case .rateLimits: limits = .some((try? decoder.decode(JSONRPCResponse<RateLimitsResult>.self, from: line))?.result)
            case .initialize, nil: break
            }
            guard let account, let limits else { return nil }
            return (account, limits)
        }
    }

    /// The account is named by its folder, as the Codex apps name it, since
    /// one email can hold several workspaces. Besides the plan's own limits,
    /// a model with limits of its own, such as a research preview, gets its
    /// windows named after it.
    static func accountUsage(_ result: RateLimitsResult, account: AccountResult?, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        if account?.account?.type == "apiKey" { throw ProbeError.noPlan }
        // A reply with only the list holds the plan's own limits under "codex".
        let main = result.rateLimits ?? result.rateLimitsByLimitId?["codex"]
        let others = (result.rateLimitsByLimitId ?? [:])
            .filter { id, _ in id != (main?.limitId ?? "codex") }
            .sorted { $0.key < $1.key }
        let limits = (main.map { windows($0, model: nil) } ?? []) + others.flatMap { id, snapshot in windows(snapshot, model: snapshot.limitName ?? id) }
        guard !limits.isEmpty else { throw failure(account) }
        // The detail rows can be missing or capped; the count is the balance.
        let credits = (result.rateLimitResetCredits?.credits ?? []).filter { $0.status == "available" }
        let undetailed = max(credits.count, result.rateLimitResetCredits?.availableCount ?? 0) - credits.count
        return AccountUsage(
            provider: .codex, accountID: result.accountId.flatMap { $0.isEmpty ? nil : $0 } ?? folder.url.path, name: folder.accountName,
            folderName: folder.displayName,
            plan: (main?.planType ?? account?.account?.planType)?.capitalized, windows: limits,
            freeResets: FreeResets(credits.map { .init(count: 1, endsAt: $0.expiresAt?.date) } + [.init(count: undetailed, endsAt: nil)], at: checkedAt),
            checkedAt: checkedAt)
    }

    private static func failure(_ account: AccountResult?) -> ProbeError {
        guard let account else { return .noLimits }
        guard let login = account.account else { return .notSignedIn }
        return login.type == "apiKey" ? .noPlan : .noLimits
    }

    /// The longest window, in minutes, that counts as a session.
    static let longestSession: Double = 24 * 60
    /// The shortest window, in minutes, that counts as a month: just under 28 days.
    static let shortestMonth: Double = 40_000

    /// A snapshot's windows, named by their length. Without a length, the
    /// primary window is the session and the secondary the week.
    private static func windows(_ snapshot: RateLimitsResult.Snapshot, model: String?) -> [UsageWindow] {
        let slots: [(id: String, window: RateLimitsResult.Window?, kind: UsageWindow.Kind)] = [
            ("primary", snapshot.primary, .session), ("secondary", snapshot.secondary, .weekly),
        ]
        return slots.compactMap { slot -> UsageWindow? in
            guard let window = slot.window else { return nil }
            let kind: UsageWindow.Kind =
                window.windowDurationMins.map { $0 <= longestSession ? .session : $0 < shortestMonth ? .weekly : .monthly } ?? slot.kind
            return UsageWindow(
                id: [model, slot.id].compactMap(\.self).joined(separator: ":"), kind: kind, model: model, usedPercent: window.usedPercent,
                resetsAt: window.resetsAt?.date, duration: window.windowDurationMins.map { $0 * 60 })
        }
    }

    struct AccountResult: Decodable {
        struct Account: Decodable {
            /// `chatgpt` or `apiKey`.
            let type: String?
            let planType: String?
        }

        let account: Account?
    }

    struct RateLimitsResult: Decodable {
        struct Snapshot: Decodable {
            let limitId: String?
            let limitName: String?
            let primary: Window?
            let secondary: Window?
            let planType: String?
        }

        struct Window: Decodable {
            let usedPercent: Double
            let windowDurationMins: Double?
            let resetsAt: Timestamp?
        }

        struct ResetCredits: Decodable {
            struct Credit: Decodable {
                let status: String?
                let expiresAt: Timestamp?
            }

            let availableCount: Int?
            let credits: [Credit]?
        }

        let accountId: String?
        let rateLimits: Snapshot?
        /// Every limit by its id, the plan's own as `codex`.
        let rateLimitsByLimitId: [String: Snapshot]?
        let rateLimitResetCredits: ResetCredits?
    }
}

extension CodexProbe.AccountResult {
    private enum CodingKeys: CodingKey { case account }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        account = try values.decode(Account?.self, forKey: .account)
    }
}

extension CodexProbe.RateLimitsResult {
    private enum CodingKeys: CodingKey {
        case accountId, rateLimits, rateLimitsByLimitId, rateLimitResetCredits
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        accountId = try values.decodeIfPresent(String.self, forKey: .accountId)
        rateLimits = try values.decodeIfPresent(Snapshot.self, forKey: .rateLimits)
        rateLimitsByLimitId = try values.decodeIfPresent([String: Snapshot].self, forKey: .rateLimitsByLimitId)
        rateLimitResetCredits = try? values.decode(ResetCredits.self, forKey: .rateLimitResetCredits)
    }
}
