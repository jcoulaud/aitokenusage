import Foundation

/// A provider's service status, from its public status page.
package struct ServiceStatus: Hashable, Sendable {
    package enum Severity: Sendable {
        case operational, maintenance, minor, major
    }

    package let provider: Provider
    package let severity: Severity
    /// Such as "Partial System Outage".
    package let summary: String

    package let page: URL

    /// Reads the status page's summary. It sends no cookie and no credential.
    /// Nil for a provider without a Statuspage page.
    package static func fetch(_ provider: Provider, session: URLSession) async throws -> ServiceStatus? {
        guard let page = provider.statusPage else { return nil }
        let (data, response) = try await session.data(from: page.appending(path: "api/v2/status.json"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try parse(data, provider: provider, page: page)
    }

    /// A Statuspage `status.json` answer.
    static func parse(_ data: Data, provider: Provider, page: URL) throws -> ServiceStatus {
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
        return ServiceStatus(provider: provider, severity: severity, summary: status.description, page: page)
    }
}
