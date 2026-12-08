import Foundation

/// Where a supported tool stands on this Mac, which tells the person what
/// to do next.
package struct ToolStatus: Hashable, Sendable, Identifiable {
    package enum State: Hashable, Sendable {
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
        /// Signed in, with every config folder hidden in the settings.
        case hidden
    }

    package let provider: Provider
    package let state: State
    package var id: Provider { provider }

    /// True when a read failed this time, so the app retries soon.
    package var hasFailure: Bool {
        switch state {
        case .failing, .ready(_, .some): true
        default: false
        }
    }
}

/// An AI tool found on this Mac whose limits only its login can read, so
/// the app never shows them.
package enum OtherTool: String, CaseIterable, Sendable {
    case cursor = "cursor-agent"
    case gemini
    case opencode

    package var displayName: String {
        switch self {
        case .cursor: "Cursor"
        case .gemini: "Gemini CLI"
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
        _ provider: Provider, folders: [ConfigFolder], results: [URL: Result<AccountUsage, any Error>], accounts: Int, allHidden: Bool,
        isInstalled: Bool, hasApp: Bool
    ) -> ToolStatus {
        let errors = folders.compactMap { folder -> (any Error)? in
            if case .failure(let error) = results[folder.url] { return error }
            return nil
        }
        let state: State
        if allHidden {
            state = .hidden
        } else if folders.isEmpty {
            state = isInstalled ? .signedOut : .notInstalled
        } else if errors.contains(where: { ($0 as? ProbeError) == .cliNotFound }) {
            state = !provider.hasConfigFolders && !hasApp ? .notInstalled : .missingCLI
        } else if let version = errors.lazy.compactMap({ if case ProbeError.tooOld(let version) = $0 { version } else { nil } }).first {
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
        case ProbeError.accountChanged: "its account changed during the read"
        default: "it failed"
        }
    }
}

/// What the person can do about a tool's state.
package enum ToolAction {
    case copy(String)
    case open(URL)
    case retry

    package var title: String {
        switch self {
        case .copy: "Copy"
        case .open: "Install"
        case .retry: "Retry"
        }
    }

    package var help: String {
        switch self {
        case .copy(let command): "Copy “\(command)” to paste in Terminal"
        case .open(let url): "Open \(url.host() ?? "the install page")"
        case .retry: "Read the limits again"
        }
    }
}

extension ToolStatus {
    /// Its state in a sentence, with commands in backticks.
    package var summary: String {
        switch state {
        case .off: "Off: its limits are not read."
        case .notInstalled: "Not installed."
        case .signedOut: "Signed out. Run `\(provider.signInCommand)` in Terminal."
        case .missingCLI: "Found on this Mac, but not its `\(provider.executableName)` command."
        case .tooOld(let version): "Version \(version) is too old to report its usage."
        case .ready(let accounts, let problem):
            (accounts == 1 ? "1 account" : "\(accounts) accounts") + (problem.map { ". Another couldn't be read: \($0)." } ?? "")
        case .failing(let reason): "Couldn't read its limits: \(reason)."
        case .hidden: "Every account is hidden."
        }
    }

    package var action: ToolAction? {
        switch state {
        case .notInstalled, .missingCLI, .tooOld: .open(provider.installPage)
        case .signedOut: .copy(provider.signInCommand)
        case .failing, .ready(_, .some): .retry
        case .off, .ready(_, .none), .hidden: nil
        }
    }

    /// Installed, or expected to be, and in need of a step from the person:
    /// worth a line where the limits show.
    package var needsAttention: Bool {
        switch state {
        case .signedOut, .missingCLI, .tooOld, .failing: true
        case .off, .notInstalled, .ready, .hidden: false
        }
    }
}
