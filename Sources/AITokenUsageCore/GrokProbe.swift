import Foundation

/// Reads a Grok account's limits from `grok agent stdio`, the Agent Client
/// Protocol server of xAI's Grok CLI. It signs in with the CLI's cached
/// login, then asks `_x.ai/account/usage`, or `_x.ai/billing` on builds
/// without it. Neither runs a model.
enum GrokProbe {
    static let arguments = ["agent", "stdio"]
    static let input = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false}}}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"authenticate","params":{"methodId":"cached_token"}}"#,
        #"{"jsonrpc":"2.0","id":3,"method":"_x.ai/account/usage","params":{}}"#,
        #"{"jsonrpc":"2.0","id":4,"method":"_x.ai/billing","params":{}}"#,
    ]

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        let command = try context.command(for: folder, arguments: arguments, input: input)
        let reading = try await CLIProcess.withTimeout(context.timeout) {
            var exchange = Exchange()
            for try await line in CLIProcess.lines(of: command) {
                if let reading = try exchange.take(line) { return reading }
            }
            throw CLIError.noAnswer
        }
        return try accountUsage(reading, folder: folder, checkedAt: .now)
    }

    enum Reading {
        case usage(PlanUsage)
        case billing(Billing)
    }

    /// The CLI's answers, line by line, until one holds the reading.
    struct Exchange {
        /// JSON-RPC's "method not found": a build older than `_x.ai/account/usage`.
        static let methodNotFound = -32601
        private var isLegacy = false

        mutating func take(_ line: Data) throws -> Reading? {
            let decoder = JSONDecoder()
            guard let response = try? decoder.decode(Envelope.self, from: line), let id = response.id else { return nil }
            switch id {
            case 2:
                // A failed sign-in other than a missing login leaves the usage request to tell.
                if let error = response.error, Self.failure(error) == .notSignedIn { throw ProbeError.notSignedIn }
            case 3:
                if let error = response.error {
                    guard error.code == Self.methodNotFound else { throw Self.failure(error) }
                    isLegacy = true
                } else {
                    guard let usage = try? decoder.decode(Response<PlanUsage>.self, from: line).result else { throw ProbeError.noLimits }
                    return .usage(usage)
                }
            case 4 where isLegacy:
                if let error = response.error { throw Self.failure(error) }
                guard let billing = try? decoder.decode(Response<Billing>.self, from: line).result else { throw ProbeError.noLimits }
                return .billing(billing)
            default: break
            }
            return nil
        }

        /// -32000 is the protocol's "authentication required".
        static func failure(_ error: Failure) -> ProbeError {
            let message = error.message.lowercased()
            return error.code == -32000 || message.contains("authentication required") || message.contains("grok login")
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
    static func window(of reading: PlanUsage) throws -> UsageWindow {
        if reading.kind == "apiKey" { throw ProbeError.notSignedIn }
        guard reading.kind == "planUsage" || reading.kind == "ok", let usage = reading.usage else { throw ProbeError.noLimits }
        let onDemand = usage.onDemand ?? usage.payAsYouGo
        let onDemandPercent = both(onDemand?.usedCents, onDemand?.limitCents).flatMap { $1 > 0 ? $0 / $1 * 100 : nil }
        guard let percent = usage.usedPercent ?? onDemandPercent else { throw ProbeError.noLimits }
        let kind: UsageWindow.Kind =
            switch usage.period?.lowercased() {
            case "weekly": .weekly
            case "daily": .session
            default: .monthly
            }
        let resetsAt = usage.resetsAtMs.map { Date(timeIntervalSince1970: $0 / 1000) } ?? usage.resetsAt?.date
        return UsageWindow(id: "credits", kind: kind, usedPercent: percent, resetsAt: resetsAt, duration: kind == .session ? 24 * 3600 : nil)
    }

    /// The credits of the current period. A period without a percent is
    /// unused so far, as grok.com reads it.
    static func window(of billing: Billing) throws -> UsageWindow {
        guard let config = billing.config, let period = config.currentPeriod else { throw ProbeError.noLimits }
        let start = period.start?.date
        let end = period.end?.date ?? config.billingPeriodEnd?.date
        let duration = both(start, end).map { $1.timeIntervalSince($0) }
        let kind: UsageWindow.Kind =
            period.type?.contains("MONTH") == true || duration.map { $0 > 8 * 24 * 3600 } == true ? .monthly : .weekly
        let onDemand = both(config.onDemandUsed?.val, config.onDemandCap?.val).flatMap { $1 > 0 ? $0 / $1 * 100 : nil }
        return UsageWindow(id: "credits", kind: kind, usedPercent: config.creditUsagePercent ?? onDemand ?? 0, resetsAt: end, duration: duration)
    }

    /// "SuperGrok Heavy" from a tier such as `SUBSCRIPTION_TIER_SUPER_GROK_HEAVY`, or the tier as sent.
    static func planName(_ tier: String) -> String {
        guard tier.uppercased() == tier else { return tier }
        let words = tier.replacing("SUBSCRIPTION_TIER_", with: "").split(separator: "_").map { $0.capitalized }
        return words.joined(separator: " ").replacing("Super Grok", with: "SuperGrok")
    }

    struct Failure: Decodable {
        let code: Int?
        let message: String
    }

    struct Response<Result: Decodable>: Decodable {
        let result: Result?
    }

    /// A response's id and error, whatever its result.
    struct Envelope: Decodable {
        let id: Int?
        let error: Failure?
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

/// Both values, or nil when either is missing.
func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
