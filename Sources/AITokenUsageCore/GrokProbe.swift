import Foundation

/// Reads a Grok account's credits from `grok agent stdio`, the Agent Client
/// Protocol server of xAI's Grok CLI, through its `_x.ai/billing` extension.
/// Reading the billing runs no model.
enum GrokProbe {
    static let arguments = ["agent", "stdio"]
    static let input = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false}}}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"_x.ai/billing","params":{}}"#,
    ]

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        let command = try context.command(for: folder, arguments: arguments, input: input)
        let answer = try await CLIProcess.withTimeout(context.timeout) {
            for try await line in CLIProcess.lines(of: command) {
                if let answer = try answer(in: line) { return answer }
            }
            throw CLIError.noAnswer
        }
        return try accountUsage(answer, folder: folder, checkedAt: .now)
    }

    /// The billing in the answer to request 2, nil for any other line.
    static func answer(in line: Data) throws -> Billing? {
        guard let response = try? JSONDecoder().decode(Response.self, from: line), response.id == 2 else { return nil }
        if let error = response.error {
            let message = error.message.lowercased()
            throw message.contains("authentication required") || message.contains("grok login") ? ProbeError.notSignedIn : ProbeError.noLimits
        }
        guard let result = response.result else { throw ProbeError.noLimits }
        return result
    }

    /// One window: the credits of the current period. A period without a
    /// percent is unused so far, as grok.com reads it.
    static func accountUsage(_ billing: Billing, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        guard let config = billing.config, let period = config.currentPeriod else { throw ProbeError.noLimits }
        let start = period.start?.date
        let end = period.end?.date ?? config.billingPeriodEnd?.date
        let duration = both(start, end).map { $1.timeIntervalSince($0) }
        let kind: UsageWindow.Kind =
            period.type?.contains("MONTH") == true || duration.map { $0 > 8 * 24 * 3600 } == true ? .monthly : .weekly
        let onDemand = both(config.onDemandUsed?.val, config.onDemandCap?.val).flatMap { $1 > 0 ? $0 / $1 * 100 : nil }
        let window = UsageWindow(
            id: "credits", kind: kind, usedPercent: config.creditUsagePercent ?? onDemand ?? 0, resetsAt: end, duration: duration)
        return AccountUsage(
            provider: .grok, accountID: folder.url.path, name: folder.displayName, folderName: folder.displayName,
            plan: billing.subscriptionTier.map(planName), windows: [window], checkedAt: checkedAt)
    }

    /// "SuperGrok Heavy" from a tier such as `SUBSCRIPTION_TIER_SUPER_GROK_HEAVY`, or the tier as sent.
    static func planName(_ tier: String) -> String {
        guard tier.uppercased() == tier else { return tier }
        let words = tier.replacing("SUBSCRIPTION_TIER_", with: "").split(separator: "_").map { $0.capitalized }
        return words.joined(separator: " ").replacing("Super Grok", with: "SuperGrok")
    }

    struct Response: Decodable {
        struct Failure: Decodable {
            let code: Int?
            let message: String
        }

        let id: Int?
        let result: Billing?
        let error: Failure?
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
