import Foundation

/// Reads a Claude Code account's limits the way `/usage` shows them: it asks
/// the `claude` CLI over its control protocol. No prompt is sent, so no
/// model runs and no token is spent.
enum ClaudeProbe {
    /// No hooks, no MCP servers and no session file: the probe runs none of
    /// the person's hooks, starts no server, writes no transcript, and
    /// answers in about 2 seconds.
    static let arguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--settings", #"{"disableAllHooks":true}"#, "--strict-mcp-config", "--no-session-persistence",
    ]
    static let environment = ["ENABLE_CLAUDEAI_MCP_SERVERS": "false", "CLAUDE_CODE_AUTO_CONNECT_IDE": "0", "CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL": "1"]
    static let input = [
        #"{"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}"#,
        #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
    ]

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        guard let account = folder.claudeAccount(home: context.home) else { throw ProbeError.notSignedIn }
        let command = try context.command(for: folder, arguments: arguments, extraEnvironment: environment, input: input)
        let usage = try await CLIProcess.withTimeout(context.timeout) {
            for try await line in CLIProcess.lines(of: command) {
                if let usage = try answer(in: line) { return usage }
            }
            throw CLIError.noAnswer
        }
        return try accountUsage(usage, accountID: account.accountUuid, name: account.emailAddress ?? folder.url.lastPathComponent, checkedAt: .now)
    }

    /// The usage in the answer to the `usage` request, nil for any other line.
    static func answer(in line: Data) throws -> Usage? {
        guard let message = try? decoder.decode(ControlResponse.self, from: line),
            message.type == "control_response", message.response.requestId == "usage"
        else { return nil }
        guard message.response.subtype == "success", let usage = message.response.response else { throw ProbeError.noLimits }
        return usage
    }

    static func accountUsage(_ usage: Usage, accountID: String, name: String, checkedAt: Date) throws -> AccountUsage {
        let windows = (usage.rateLimits?.limits ?? []).compactMap(window)
        guard usage.rateLimitsAvailable == true, !windows.isEmpty else { throw ProbeError.noLimits }
        return AccountUsage(
            provider: .claude, accountID: accountID, name: name, plan: usage.subscriptionType?.capitalized, windows: windows, checkedAt: checkedAt)
    }

    private static func window(_ limit: Usage.Limit) -> UsageWindow? {
        guard let percent = limit.percentPrecise ?? limit.percent, let kind = UsageWindow.Kind(rawValue: limit.group) else { return nil }
        let model = limit.scope?.model?.displayName
        let label = kind.rawValue.capitalized + (model.map { " · \($0)" } ?? "")
        return UsageWindow(
            id: [limit.kind, model].compactMap(\.self).joined(separator: ":"), kind: kind, label: label, usedPercent: percent,
            resetsAt: limit.resetsAt.flatMap(Date.init(iso8601:)))
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    struct ControlResponse: Decodable {
        struct Body: Decodable {
            let subtype: String
            let requestId: String
            let response: Usage?
        }

        let type: String
        let response: Body
    }

    struct Usage: Decodable {
        struct RateLimits: Decodable {
            let limits: [Limit]?
        }

        struct Limit: Decodable {
            struct Scope: Decodable {
                struct Model: Decodable {
                    let displayName: String?
                }

                let model: Model?
            }

            let kind: String
            let group: String
            let percent: Double?
            let percentPrecise: Double?
            let resetsAt: String?
            let scope: Scope?
        }

        let subscriptionType: String?
        let rateLimitsAvailable: Bool?
        let rateLimits: RateLimits?
    }
}

extension Date {
    /// A date such as `2026-12-06T22:59:59.844851+00:00`. The fraction is
    /// dropped: no window resets to the microsecond.
    init?(iso8601 text: String) {
        let whole = text.replacing(/\.\d+/, with: "", maxReplacements: 1)
        guard let date = try? Date(whole, strategy: .iso8601) else { return nil }
        self = date
    }
}
