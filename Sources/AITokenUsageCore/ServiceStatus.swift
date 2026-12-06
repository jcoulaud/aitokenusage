import Foundation

/// A provider's service status, from its public status page.
public struct ServiceStatus: Hashable, Sendable {
    public enum Severity: Int, Comparable, Sendable {
        case operational, maintenance, minor, major

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public let provider: Provider
    public let severity: Severity
    /// Such as "Partial System Outage".
    public let summary: String

    public var page: URL { provider.statusPage }

    /// Reads the status page's summary. It sends no cookie and no credential.
    public static func fetch(_ provider: Provider, session: URLSession) async throws -> ServiceStatus {
        let (data, response) = try await session.data(from: provider.statusPage.appending(path: "api/v2/status.json"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try parse(data, provider: provider)
    }

    /// A Statuspage `status.json` answer.
    static func parse(_ data: Data, provider: Provider) throws -> ServiceStatus {
        struct Answer: Decodable {
            struct Status: Decodable {
                let indicator: String
                let description: String
            }

            let status: Status
        }
        let status = try JSONDecoder().decode(Answer.self, from: data).status
        let severity: Severity =
            switch status.indicator {
            case "none": .operational
            case "maintenance": .maintenance
            case "major", "critical": .major
            default: .minor
            }
        return ServiceStatus(provider: provider, severity: severity, summary: status.description)
    }
}

extension Provider {
    public var statusPage: URL {
        switch self {
        case .claude: URL(string: "https://status.claude.com")!
        case .codex: URL(string: "https://status.openai.com")!
        }
    }
}
