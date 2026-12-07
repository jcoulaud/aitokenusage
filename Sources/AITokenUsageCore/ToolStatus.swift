import Foundation

/// Where a supported tool stands on this Mac, which tells the person what
/// to do next.
public struct ToolStatus: Hashable, Sendable, Identifiable {
    public enum State: Hashable, Sendable {
        /// Turned off in the settings, so its CLI never starts.
        case off
        case notInstalled
        /// Installed, with no signed-in account.
        case signedOut
        /// Signed-in config folders or its desktop app, but no CLI on the search path.
        case missingCLI
        /// A CLI too old to report usage without running a model.
        case tooOld(version: String)
        /// At least one account shows; `problem` tells why another could not be read.
        case ready(accounts: Int, problem: String?)
        /// No account could be read, for this reason.
        case failing(String)
    }

    public let provider: Provider
    public let state: State
    public var id: Provider { provider }

    /// True when a read failed this time, so the app retries soon.
    public var hasFailure: Bool {
        switch state {
        case .failing, .ready(_, .some): true
        default: false
        }
    }
}

/// An AI tool found on this Mac whose limits only its login can read, so
/// the app never shows them.
public enum OtherTool: String, CaseIterable, Sendable {
    case cursor = "cursor-agent"
    case gemini
    case openclaw
    case opencode

    public var displayName: String {
        switch self {
        case .cursor: "Cursor"
        case .gemini: "Gemini CLI"
        case .openclaw: "OpenClaw"
        case .opencode: "OpenCode"
        }
    }

    /// The tools whose CLI is on the search path.
    static func installed(in context: ProbeContext) -> [OtherTool] {
        allCases.filter { context.executable($0.rawValue) != nil }
    }
}

extension ToolStatus {
    /// The status of `provider` from what its folders' reads returned.
    static func from(
        _ provider: Provider, folders: [ConfigFolder], results: [URL: Result<AccountUsage, any Error>], accounts: Int, isInstalled: Bool,
        hasApp: Bool = false
    ) -> ToolStatus {
        let errors = folders.compactMap { folder -> (any Error)? in
            if case .failure(let error) = results[folder.url] { return error }
            return nil
        }
        let state: State
        if folders.isEmpty {
            state = isInstalled ? .signedOut : .notInstalled
        } else if errors.contains(where: { ($0 as? ProbeError) == .cliNotFound(provider) }) {
            // Without a folder of its own, only its desktop app shows the tool is here.
            state = provider.folderPrefix == nil && !hasApp ? .notInstalled : .missingCLI
        } else if case .tooOld(let version) = errors.lazy.compactMap({ $0 as? ProbeError }).first(where: { if case .tooOld = $0 { true } else { false } }) {
            state = .tooOld(version: version)
        } else {
            let problem = errors.first { ($0 as? ProbeError) != .notSignedIn }.map(Self.describe)
            state = accounts > 0 ? .ready(accounts: accounts, problem: problem) : problem.map(State.failing) ?? .signedOut
        }
        return ToolStatus(provider: provider, state: state)
    }

    /// A short reason for a failed read.
    static func describe(_ error: any Error) -> String {
        switch error {
        case CLIError.timedOut: "it did not answer in time"
        case CLIError.noAnswer: "it ended without an answer"
        case CLIError.outputTooLarge: "its answer was too long"
        case CLIError.launchFailed: "it could not start"
        case ProbeError.noLimits: "its answer had no limits"
        default: "it failed (\(error))"
        }
    }
}
