import Foundation

/// Reads a Codex account's limits from `codex app-server`, the JSON-RPC
/// server the Codex apps use. Reading the account and its rate limits runs
/// no model.
enum CodexProbe {
    static let arguments = ["app-server"]

    static func input(appVersion: String) -> [String] {
        [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"aitokenusage","version":"\#(appVersion)"}}}"#,
            #"{"jsonrpc":"2.0","method":"initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"account/read","params":{}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"account/rateLimits/read"}"#,
        ]
    }

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        let command = try context.command(for: folder, arguments: arguments, input: input(appVersion: context.appVersion))
        let (account, answer) = try await CLIProcess.withTimeout(context.timeout) {
            var answers = Answers()
            for try await line in CLIProcess.lines(of: command) {
                answers.add(line)
                if let done = answers.result { return done }
            }
            throw CLIError.noAnswer
        }
        guard let limits = answer else { throw failure(account) }
        return try accountUsage(limits, account: account, folder: folder, checkedAt: .now)
    }

    /// The answers to `account/read` and `account/rateLimits/read`, in either order.
    struct Answers {
        private var account: AccountResult?
        private var accountAnswered = false
        private var limits: RateLimitsResult?
        private var limitsAnswered = false

        /// Both answers, once both came. A failed `account/read` only costs the plan's fallback.
        var result: (AccountResult?, RateLimitsResult?)? {
            accountAnswered && limitsAnswered ? (account, limits) : nil
        }

        mutating func add(_ line: Data) {
            switch (try? JSONDecoder().decode(ResponseID.self, from: line))?.id {
            case 2:
                accountAnswered = true
                account = (try? JSONDecoder().decode(Response<AccountResult>.self, from: line))?.result
            case 3:
                limitsAnswered = true
                limits = (try? JSONDecoder().decode(Response<RateLimitsResult>.self, from: line))?.result
            default:
                break
            }
        }
    }

    /// The account is named by its folder, as the Codex apps name it, since
    /// one email can hold several workspaces. Besides the plan's own limits,
    /// a model with limits of its own, such as a research preview, gets its
    /// windows named after it.
    static func accountUsage(_ result: RateLimitsResult, account: AccountResult?, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        let main = result.rateLimits
        let others = (result.rateLimitsByLimitId ?? [:])
            .filter { id, _ in main == nil || id != (main?.limitId ?? "codex") }
            .sorted { $0.key < $1.key }
        let windows = (main.map { windows($0, model: nil) } ?? []) + others.flatMap { id, snapshot in windows(snapshot, model: snapshot.limitName ?? id) }
        guard !windows.isEmpty else { throw failure(account) }
        // The detail rows can be missing or capped; the count is the balance.
        let credits = (result.rateLimitResetCredits?.credits ?? []).filter { $0.status == "available" }
        let undetailed = max((result.rateLimitResetCredits?.availableCount ?? 0) - credits.count, 0)
        return AccountUsage(
            provider: .codex, accountID: result.accountId ?? folder.url.path, name: folder.displayName, folderName: folder.displayName,
            plan: (main?.planType ?? account?.account?.planType)?.capitalized, windows: windows,
            freeResets: FreeResets(credits.map { (1, $0.expiresAt?.date) } + [(undetailed, nil)], at: checkedAt), checkedAt: checkedAt)
    }

    /// Signed out, `account/read` answers with no account and the limits
    /// fail. An API key login has no plan limits, so it counts as signed out.
    private static func failure(_ account: AccountResult?) -> ProbeError {
        guard let account else { return .noLimits }
        return account.account == nil || account.account?.type == "apiKey" ? .notSignedIn : .noLimits
    }

    /// A snapshot's windows, named by their length: up to a day is the
    /// session, under 4 weeks a week, longer a month. Without a length, the
    /// primary window is the session and the secondary the week.
    private static func windows(_ snapshot: RateLimitsResult.Snapshot, model: String?) -> [UsageWindow] {
        let slots: [(id: String, window: RateLimitsResult.Window?, kind: UsageWindow.Kind)] = [
            ("primary", snapshot.primary, .session), ("secondary", snapshot.secondary, .weekly),
        ]
        return slots.compactMap { slot -> UsageWindow? in
            guard let window = slot.window else { return nil }
            let kind: UsageWindow.Kind =
                window.windowDurationMins.map { $0 <= 24 * 60 ? .session : $0 < 40_000 ? .weekly : .monthly } ?? slot.kind
            return UsageWindow(
                id: [model, slot.id].compactMap(\.self).joined(separator: ":"), kind: kind, model: model, usedPercent: window.usedPercent,
                resetsAt: window.resetsAt?.date, duration: window.windowDurationMins.map { $0 * 60 })
        }
    }

    struct ResponseID: Decodable {
        let id: Int?
    }

    struct Response<Result: Decodable>: Decodable {
        let result: Result?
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
