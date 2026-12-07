import Foundation

/// Reads a Grok account's limits from `grok agent stdio`, the Agent Client
/// Protocol server of xAI's Grok CLI, with the login the CLI already holds:
/// it asks `_x.ai/account/usage`, or `_x.ai/billing` on builds without it.
/// Neither runs a model, and the probe never asks the CLI to sign in.
enum GrokProbe {
    static let arguments = ["agent", "stdio"]
    /// A probe must never update the CLI it reads.
    static let environment = ["GROK_DISABLE_AUTOUPDATER": "1"]

    /// The ids of the requests, which their answers carry.
    enum Request: Int {
        case initialize = 1, usage, billing
    }

    static let input = [
        #"{"jsonrpc":"2.0","id":\#(Request.initialize.rawValue),"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false}}}"#,
        #"{"jsonrpc":"2.0","id":\#(Request.usage.rawValue),"method":"_x.ai/account/usage","params":{}}"#,
        #"{"jsonrpc":"2.0","id":\#(Request.billing.rawValue),"method":"_x.ai/billing","params":{}}"#,
    ]

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        let command = try context.command(for: folder, arguments: arguments, extraEnvironment: environment, input: input)
        let reading = try await CLIProcess.answer(of: command, timeout: context.timeout, parser: Exchange())
        return try accountUsage(reading, folder: folder, checkedAt: .now)
    }

    enum Reading {
        case usage(PlanUsage)
        case billing(Billing)
    }

    /// The answers to the usage and billing requests, in either order. The
    /// billing answer counts only on a build without account usage.
    struct Exchange: AnswerParser {
        /// The Agent Client Protocol's "authentication required" error code.
        static let authenticationRequired = -32000
        private let decoder = JSONDecoder()
        private var usage: Result<Reading, ProbeError>?
        private var billing: Result<Reading, ProbeError>?
        private var isLegacy = false

        mutating func take(_ line: Data) throws -> Reading? {
            guard let response = try? decoder.decode(JSONRPCEnvelope.self, from: line) else { return nil }
            switch response.id.flatMap(Request.init) {
            case .usage:
                if let error = response.error, error.code == JSONRPCEnvelope.methodNotFound {
                    isLegacy = true
                } else {
                    usage = reply(response, line: line, Reading.usage)
                }
            case .billing:
                billing = reply(response, line: line, Reading.billing)
            case .initialize, nil:
                break
            }
            guard let result = isLegacy ? billing : usage else { return nil }
            return try result.get()
        }

        /// The reading in `line`, or why it holds none.
        private func reply<Value: Decodable>(_ response: JSONRPCEnvelope, line: Data, _ reading: (Value) -> Reading) -> Result<Reading, ProbeError> {
            if let error = response.error { return .failure(Self.failure(error)) }
            guard let value = (try? decoder.decode(JSONRPCResponse<Value>.self, from: line))?.result else { return .failure(.noLimits) }
            return .success(reading(value))
        }

        static func failure(_ error: JSONRPCEnvelope.Failure) -> ProbeError {
            let message = error.message.lowercased()
            return error.code == authenticationRequired || message.contains("authentication required") || message.contains("grok login")
                ? .notSignedIn : .noLimits
        }
    }

    static func accountUsage(_ reading: Reading, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        let (window, plan): (UsageWindow, String?) =
            switch reading {
            case .usage(let usage): (try window(of: usage), nil)
            case .billing(let billing): (try window(of: billing), billing.subscriptionTier.map(planName))
            }
        return AccountUsage(
            provider: .grok, accountID: folder.url.path, name: folder.displayName, folderName: folder.displayName,
            plan: plan, windows: [window], checkedAt: checkedAt)
    }

    /// The plan's window. An API-key login has no plan limits, so it counts
    /// as signed out of a plan.
    static func window(of plan: PlanUsage) throws -> UsageWindow {
        if plan.kind == "apiKey" { throw ProbeError.notSignedIn }
        guard plan.kind == "planUsage" || plan.kind == "ok", let usage = plan.usage else { throw ProbeError.noLimits }
        let onDemand = usage.onDemand ?? usage.payAsYouGo
        guard let used = usage.usedPercent ?? percent(onDemand?.usedCents, of: onDemand?.limitCents) else { throw ProbeError.noLimits }
        let kind: UsageWindow.Kind =
            switch usage.period?.lowercased() {
            case "weekly": .weekly
            case "daily": .session
            default: .monthly
            }
        let resetsAt = usage.resetsAtMs.flatMap { Timestamp.date(seconds: $0 / 1000) } ?? usage.resetsAt?.date
        return UsageWindow(id: "credits", kind: kind, usedPercent: used, resetsAt: resetsAt, duration: kind == .session ? 24 * 3600 : nil)
    }

    /// The credits of the current period, from the share grok.com shows or
    /// the on-demand spend against its cap.
    /// A billing without a current period counts the month's credits.
    static func window(of billing: Billing) throws -> UsageWindow {
        guard let config = billing.config,
            let used = config.creditUsagePercent ?? percent(config.used?.val, of: config.monthlyLimit?.val)
                ?? percent(config.onDemandUsed?.val, of: config.onDemandCap?.val)
        else { throw ProbeError.noLimits }
        let period = config.currentPeriod
        let end = period?.end?.date ?? config.billingPeriodEnd?.date
        var duration: TimeInterval?
        if let start = period?.start?.date, let end { duration = end.timeIntervalSince(start) }
        let isWeekly = period?.type?.contains("WEEK") == true || duration.map { $0 <= 8 * 24 * 3600 } == true
        let kind: UsageWindow.Kind = isWeekly ? .weekly : .monthly
        return UsageWindow(id: "credits", kind: kind, usedPercent: used, resetsAt: end, duration: duration)
    }

    /// "SuperGrok Heavy" from a tier such as `SUBSCRIPTION_TIER_SUPER_GROK_HEAVY`, or the tier as sent.
    static func planName(_ tier: String) -> String {
        guard tier.uppercased() == tier else { return tier }
        let words = tier.replacing("SUBSCRIPTION_TIER_", with: "").split(separator: "_").map { $0.capitalized }
        return words.joined(separator: " ").replacing("Super Grok", with: "SuperGrok")
    }

    /// The answer to `_x.ai/account/usage`; older builds put the usage
    /// fields at the top.
    struct PlanUsage: Decodable {
        struct Usage: Decodable {
            struct OnDemand: Decodable {
                let usedCents: Double?
                let limitCents: Double?
            }

            let period: String?
            let usedPercent: Double?
            let resetsAtMs: Double?
            let resetsAt: Timestamp?
            let onDemand: OnDemand?
            let payAsYouGo: OnDemand?
        }

        let kind: String
        let usage: Usage?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = try container.decode(String.self, forKey: .kind)
            usage = try container.decodeIfPresent(Usage.self, forKey: .usage) ?? (try? Usage(from: decoder))
        }

        enum CodingKeys: String, CodingKey { case kind, usage }
    }

    struct Billing: Decodable {
        struct Config: Decodable {
            struct Period: Decodable {
                let type: String?
                let start: Timestamp?
                let end: Timestamp?
            }

            struct Amount: Decodable {
                let val: Double?
            }

            let creditUsagePercent: Double?
            let used: Amount?
            let monthlyLimit: Amount?
            let currentPeriod: Period?
            let billingPeriodEnd: Timestamp?
            let onDemandCap: Amount?
            let onDemandUsed: Amount?
        }

        let config: Config?
        let subscriptionTier: String?

        enum CodingKeys: String, CodingKey {
            case config
            case subscriptionTier = "subscription_tier"
        }
    }
}
