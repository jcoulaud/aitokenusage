import Foundation

/// A time the CLIs send either as ISO 8601 text, such as
/// `2026-12-06T22:59:59.844851+00:00`, or as seconds since 1970. A time
/// outside 1970 to 2100 reads as unknown.
struct Timestamp: Decodable {
    let date: Date?

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let seconds = try? container.decode(Double.self) {
            date = Self.date(seconds: seconds)
        } else if let text = try? container.decode(String.self) {
            // The fraction is dropped: no window resets to the microsecond.
            date = (try? Date(text.replacing(/\.\d+/, with: "", maxReplacements: 1), strategy: .iso8601)).flatMap {
                Self.date(seconds: $0.timeIntervalSince1970)
            }
        } else {
            date = nil
        }
    }

    /// The last time a CLI can mean: 2100-01-01.
    private static let latest: TimeInterval = 4_102_444_800

    /// The date `seconds` after 1970, nil at or before 1970 and after 2100.
    static func date(seconds: Double) -> Date? {
        seconds > 0 && seconds <= latest ? Date(timeIntervalSince1970: seconds) : nil
    }
}

/// `used` as a percent of `limit`, nil without both or with no limit.
func percent(_ used: Double?, of limit: Double?) -> Double? {
    guard let used, let limit, limit > 0 else { return nil }
    return used / limit * 100
}

/// A JSON-RPC 2.0 response: its id, and its result or error.
struct JSONRPCResponse<Result: Decodable>: Decodable {
    struct Failure: Decodable {
        let code: Int?
        let message: String
    }

    let id: Int?
    let result: Result?
    let error: Failure?

    /// The JSON-RPC 2.0 error code for a method the server does not have.
    static var methodNotFound: Int { -32601 }
}

/// A response's id and error alone, whatever its result.
typealias JSONRPCEnvelope = JSONRPCResponse<Ignored>

/// A value read for its presence alone.
struct Ignored: Decodable {
    init(from decoder: any Decoder) throws {}
}

extension JSONDecoder {
    /// A decoder for the CLIs' snake_case keys.
    static let snakeCase: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}
