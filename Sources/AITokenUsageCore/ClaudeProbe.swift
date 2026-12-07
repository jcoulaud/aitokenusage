import Foundation

/// Reads a Claude Code account's limits the way `/usage` shows them: it asks
/// the `claude` CLI over its control protocol. No prompt is sent, so no
/// model runs and no token is spent.
enum ClaudeProbe {
    /// No hooks, no MCP servers and no session file: the probe runs none of
    /// the person's hooks, starts no server, writes no transcript, and
    /// answers in about 2 seconds. Under an administrator's
    /// `managed-mcp.json`, Claude Code exits on `--strict-mcp-config`, and
    /// only the managed servers can start anyway.
    static func arguments(managedMCP: Bool) -> [String] {
        [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--settings", #"{"disableAllHooks":true}"#, "--no-session-persistence",
        ] + (managedMCP ? [] : ["--strict-mcp-config"])
    }
    static let managedMCPConfig = URL(filePath: "/Library/Application Support/ClaudeCode/managed-mcp.json")
    static let environment = ["ENABLE_CLAUDEAI_MCP_SERVERS": "false", "CLAUDE_CODE_AUTO_CONNECT_IDE": "0", "CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL": "1"]
    static let input = [
        #"{"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}"#,
        #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
    ]

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        guard let account = folder.claudeAccount(home: context.home) else { throw ProbeError.notSignedIn }
        let managedMCP = FileManager.default.fileExists(atPath: managedMCPConfig.path)
        let command = try context.command(for: folder, arguments: arguments(managedMCP: managedMCP), extraEnvironment: environment, input: input)
        let usage = try await CLIProcess.withTimeout(context.timeout) {
            for try await line in CLIProcess.lines(of: command) {
                if let usage = try answer(in: line) { return usage }
            }
            throw CLIError.noAnswer
        }
        return try accountUsage(usage, account: account, folder: folder, checkedAt: .now)
    }

    /// The usage in the answer to the `usage` request, nil for any other line.
    static func answer(in line: Data) throws -> Usage? {
        guard let message = try? decoder.decode(ControlResponse.self, from: line),
            message.type == "control_response", message.response.requestId == "usage"
        else { return nil }
        guard message.response.subtype == "success", let usage = message.response.response else { throw ProbeError.noLimits }
        return usage
    }

    static func accountUsage(_ usage: Usage, account: ClaudeConfig.Account, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        let limits = (usage.rateLimits?.limits ?? []).compactMap(window)
        guard usage.rateLimitsAvailable == true, !limits.isEmpty else { throw ProbeError.noLimits }
        let windows = limits + [usage.rateLimits.flatMap(extraUsage)].compactMap(\.self)
        let grants = (usage.rateLimits?.cedarEmber).flatMap { $0.eligible == true ? $0.grants : nil } ?? []
        return AccountUsage(
            provider: .claude, accountID: account.id, name: account.emailAddress ?? folder.displayName, folderName: folder.displayName,
            plan: account.plan ?? usage.subscriptionType?.capitalized, windows: windows,
            freeResets: FreeResets(grants.filter { $0.paused != true }.map { ($0.resetsLeft ?? 0, $0.endsAt?.date) }, at: checkedAt),
            checkedAt: checkedAt)
    }

    private static func window(_ limit: Usage.Limit) -> UsageWindow? {
        guard let percent = limit.percentPrecise ?? limit.percent, let kind = UsageWindow.Kind(rawValue: limit.group) else { return nil }
        let model = limit.scope?.model?.displayName
        return UsageWindow(
            id: [limit.kind, model].compactMap(\.self).joined(separator: ":"), kind: kind, model: model, usedPercent: percent,
            resetsAt: limit.resetsAt?.date)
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

    /// The month's extra usage, paid past the plan's limits, while it is on:
    /// from `spend` in minor units, else from `extra_usage` in credits.
    static func extraUsage(_ limits: Usage.RateLimits) -> UsageWindow? {
        let fromSpend = limits.spend.flatMap { spend -> Double? in
            guard spend.enabled == true, let used = spend.used, let limit = spend.limit, used.currency == limit.currency,
                used.exponent == limit.exponent, limit.amountMinor > 0
            else { return nil }
            return used.amountMinor / limit.amountMinor * 100
        }
        let fromCredits = limits.extraUsage.flatMap { extra -> Double? in
            guard extra.isEnabled == true else { return nil }
            return both(extra.usedCredits, extra.monthlyLimit).flatMap { $1 > 0 ? $0 / $1 * 100 : nil } ?? extra.utilization
        }
        return (fromSpend ?? fromCredits).map {
            UsageWindow(id: "extra_usage", kind: .monthly, model: "Extra usage", usedPercent: $0, resetsAt: nil)
        }
    }

    struct Usage: Decodable {
        struct RateLimits: Decodable {
            let limits: [Limit]?
            /// The free resets Anthropic granted.
            let cedarEmber: Grants?
            let spend: Spend?
            let extraUsage: ExtraUsage?

            /// Extra usage is optional: a change to its shape leaves the limits readable.
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                limits = try container.decodeIfPresent([Limit].self, forKey: .limits)
                cedarEmber = try container.decodeIfPresent(Grants.self, forKey: .cedarEmber)
                spend = try? container.decodeIfPresent(Spend.self, forKey: .spend)
                extraUsage = try? container.decodeIfPresent(ExtraUsage.self, forKey: .extraUsage)
            }

            enum CodingKeys: String, CodingKey { case limits, cedarEmber, spend, extraUsage }
        }

        struct Spend: Decodable {
            struct Money: Decodable {
                let amountMinor: Double
                let currency: String
                let exponent: Int
            }

            let enabled: Bool?
            let used: Money?
            let limit: Money?
        }

        struct ExtraUsage: Decodable {
            let isEnabled: Bool?
            let usedCredits: Double?
            let monthlyLimit: Double?
            let utilization: Double?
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
            let resetsAt: Timestamp?
            let scope: Scope?
        }

        struct Grants: Decodable {
            struct Grant: Decodable {
                let resetsLeft: Int?
                let endsAt: Timestamp?
                let paused: Bool?
            }

            let eligible: Bool?
            let grants: [Grant]?
        }

        let subscriptionType: String?
        let rateLimitsAvailable: Bool?
        let rateLimits: RateLimits?
    }
}
