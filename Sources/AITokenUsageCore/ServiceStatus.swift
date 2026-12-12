import Foundation

/// A provider's service status, from its public status page.
package struct ServiceStatus: Hashable, Sendable {
    package enum Severity: Sendable {
        case operational, maintenance, minor, major, unknown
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

/// A missing poll is not a recovery. Show the previous incident for at most
/// two missed polls, then report that the provider's status is unknown.
package struct StatusHistory: Sendable {
    private var last: [Provider: (status: ServiceStatus, date: Date)] = [:]
    package init() {}

    package mutating func restrict(to providers: [Provider]) {
        last = last.filter { providers.contains($0.key) }
    }

    package mutating func update(providers: [Provider], results: [Provider: ServiceStatus], at now: Date) -> [ServiceStatus] {
        return providers.compactMap { provider in
            guard let page = provider.statusPage else { return nil }
            if let status = results[provider] {
                last[provider] = (status, now)
                return status.severity == .operational ? nil : status
            }
            if let cached = last[provider], now.timeIntervalSince(cached.date) <= 11 * 60 {
                guard cached.status.severity != .operational else { return nil }
                return ServiceStatus(
                    provider: provider, severity: cached.status.severity,
                    summary: "\(cached.status.summary) (last checked \(TimeText.ago(cached.date, now: now)))", page: page)
            }
            return ServiceStatus(provider: provider, severity: .unknown, summary: "Status unavailable", page: page)
        }
    }
}
