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
        guard let limits = answer else { throw ProbeError.noLimits }
        return try accountUsage(limits, account: account, folderName: folder.url.lastPathComponent, checkedAt: .now)
    }

    /// The answers to `account/read` and `account/rateLimits/read`, in either order.
    struct Answers {
        private var account: AccountResult?
        private var accountAnswered = false
        private var limits: RateLimitsResult?
        private var limitsAnswered = false

        /// Both answers, once both came. A failed `account/read` only costs the email.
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

    static func accountUsage(_ result: RateLimitsResult, account: AccountResult?, folderName: String, checkedAt: Date) throws -> AccountUsage {
        let snapshot = result.rateLimits
        let slots: [(id: String, window: RateLimitsResult.Window?)] = [("primary", snapshot?.primary), ("secondary", snapshot?.secondary)]
        let windows = slots.compactMap { slot in slot.window.map { window(id: slot.id, $0) } }
        guard !result.accountId.isEmpty, !windows.isEmpty else { throw ProbeError.noLimits }
        return AccountUsage(
            provider: .codex, accountID: result.accountId, name: account?.account?.email ?? folderName,
            plan: (snapshot?.planType ?? account?.account?.planType)?.capitalized, windows: windows, checkedAt: checkedAt)
    }

    /// A window named by its length: up to a day is the session, under 4 weeks weekly, longer monthly.
    private static func window(id: String, _ window: RateLimitsResult.Window) -> UsageWindow {
        let kind: UsageWindow.Kind = window.windowDurationMins <= 24 * 60 ? .session : window.windowDurationMins < 40_000 ? .weekly : .monthly
        return UsageWindow(
            id: id, kind: kind, label: kind.rawValue.capitalized, usedPercent: window.usedPercent,
            resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) })
    }

    struct ResponseID: Decodable {
        let id: Int?
    }

    struct Response<Result: Decodable>: Decodable {
        let result: Result?
    }

    struct AccountResult: Decodable {
        struct Account: Decodable {
            let email: String?
            let planType: String?
        }

        let account: Account?
    }

    struct RateLimitsResult: Decodable {
        struct Snapshot: Decodable {
            let primary: Window?
            let secondary: Window?
            let planType: String?
        }

        struct Window: Decodable {
            let usedPercent: Double
            let windowDurationMins: Double
            let resetsAt: Double?
        }

        let accountId: String
        let rateLimits: Snapshot?
    }
}
