import Foundation

/// Reads a Claude Code account's limits the way `/usage` shows them: it asks
/// the `claude` CLI over its control protocol. No prompt is sent, so no
/// model runs and no token is spent.
enum ClaudeProbe {
    /// No hooks, no MCP servers and no session file: the probe runs none of
    /// the person's hooks, starts no server and writes no transcript. Under
    /// an administrator's `managed-mcp.json`, Claude Code exits on
    /// `--strict-mcp-config`, and only the managed servers can start anyway.
    static func arguments(managedMCP: Bool) -> [String] {
        [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--settings", #"{"disableAllHooks":true}"#, "--no-session-persistence",
        ] + (managedMCP ? [] : ["--strict-mcp-config"])
    }
    static let managedMCPConfig = URL(filePath: "/Library/Application Support/ClaudeCode/managed-mcp.json")
    /// No claude.ai MCP servers, no IDE connection, and Claude Code's
    /// documented telemetry and error reporting opt-outs.
    static let environment = [
        "ENABLE_CLAUDEAI_MCP_SERVERS": "false", "CLAUDE_CODE_AUTO_CONNECT_IDE": "0", "CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL": "1",
        "DISABLE_TELEMETRY": "1", "DISABLE_ERROR_REPORTING": "1",
    ]
    static let input = [
        #"{"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}"#,
        #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
    ]

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        guard let account = folder.claudeAccount(home: context.home) else { throw ProbeError.notSignedIn }
        let managedMCP = FileManager.default.fileExists(atPath: managedMCPConfig.path)
        let command = try context.command(for: folder, arguments: arguments(managedMCP: managedMCP), extraEnvironment: environment, input: input)
        let usage = try await CLIProcess.answer(of: command, timeout: ProbeContext.timeout, parser: Reply())
        // The CLI loads its login after the app read the account: a switch in between gives another account's limits.
        guard folder.claudeAccount(home: context.home)?.id == account.id else { throw ProbeError.accountChanged }
        return try accountUsage(usage, account: account, folder: folder, checkedAt: .now)
    }

    /// The usage in the answer to the `usage` request.
    struct Reply: AnswerParser {
        func take(_ line: Data) throws -> Usage? {
            guard let message = try? JSONDecoder.snakeCase.decode(ControlResponse.self, from: line),
                message.type == "control_response", message.response.requestId == "usage"
            else { return nil }
            guard message.response.subtype == "success", let usage = message.response.response else { throw ProbeError.noLimits }
            return usage
        }
    }

    static func accountUsage(_ usage: Usage, account: ClaudeConfig.Account, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        let limits = (usage.rateLimits?.limits ?? []).compactMap(window)
        guard usage.rateLimitsAvailable == true, !limits.isEmpty else { throw ProbeError.noLimits }
        let grants = (usage.rateLimits?.cedarEmber).flatMap { $0.eligible == true ? $0.grants : nil } ?? []
        return AccountUsage(
            provider: .claude, accountID: account.id, name: account.emailAddress ?? folder.accountName, folderName: folder.displayName,
            plan: account.plan ?? usage.subscriptionType?.capitalized, windows: limits,
            freeResets: FreeResets(grants.filter { $0.paused != true }.map { .init(count: $0.resetsLeft ?? 0, endsAt: $0.endsAt?.date) }, at: checkedAt),
            extraUsage: usage.rateLimits.flatMap(extraUsage), checkedAt: checkedAt)
    }

    private static func window(_ limit: Usage.Limit) -> UsageWindow? {
        guard let percent = limit.percentPrecise ?? limit.percent, let kind = kind(of: limit.group) else { return nil }
        let model = limit.scope?.model?.displayName
        return UsageWindow(
            id: [limit.kind, model].compactMap(\.self).joined(separator: ":"), kind: kind, model: model, usedPercent: percent,
            resetsAt: limit.resetsAt?.date)
    }

    private static func kind(of group: String) -> UsageWindow.Kind? {
        switch group {
        case "session": .session
        case "weekly": .weekly
        case "monthly": .monthly
        default: nil
        }
    }

    struct ControlResponse: Decodable {
        struct Body: Decodable {
            let subtype: String
            let requestId: String
            let response: Usage?
        }

        let type: String
        let response: Body
    }

    /// The month's extra usage, while it is on: from `spend` in minor units
    /// of a currency, else as a share from `extra_usage` in credits.
    static func extraUsage(_ limits: Usage.RateLimits) -> ExtraUsage? {
        let fromSpend = limits.spend.flatMap { spend -> ExtraUsage? in
            guard spend.enabled == true, let used = spend.used, let limit = spend.limit, used.currency == limit.currency,
                used.exponent == limit.exponent, let share = percent(used.amountMinor, of: limit.amountMinor)
            else { return nil }
            // Amounts only from a currency code and a sane number of minor digits; the share alone otherwise.
            guard (0...4).contains(used.exponent), used.currency.wholeMatch(of: /[A-Z]{3}/) != nil else { return ExtraUsage(percent: share) }
            let amount = { (money: Usage.Spend.Money) in Decimal(money.amountMinor) / pow(10, money.exponent) }
            return ExtraUsage(percent: share, spent: amount(used), budget: amount(limit), currency: used.currency)
        }
        let fromCredits = limits.extraUsage.flatMap { extra -> ExtraUsage? in
            guard extra.isEnabled == true else { return nil }
            return (percent(extra.usedCredits, of: extra.monthlyLimit) ?? extra.utilization).map { ExtraUsage(percent: $0) }
        }
        return fromSpend ?? fromCredits
    }

    struct Usage: Decodable {
        struct RateLimits: Decodable {
            let limits: [Limit]?
            /// The free resets Anthropic granted.
            let cedarEmber: Grants?
            let spend: Spend?
            let extraUsage: ExtraUsage?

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
