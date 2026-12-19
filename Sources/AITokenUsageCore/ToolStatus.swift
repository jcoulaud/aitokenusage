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
        /// Discovered during a strict retry of another tool.
        case pending
        case noPlan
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
    /// The CLI executable resolved for this tool, when one was found.
    package let executable: ResolvedExecutable?
    /// The single visible folder targeted by sign-in, when one exists.
    package let signInFolder: ConfigFolder?
    /// True when several visible folders are signed out and browser sign-in
    /// cannot pick one unambiguously.
    package let hasAmbiguousSignInFolders: Bool
    /// True when the resolved CLI supports non-TTY browser sign-in.
    package let supportsBrowserSignIn: Bool
    /// True when a bundled desktop app (such as ChatGPT.app) exists without any
    /// config folder for this tool, so Settings offers Sign in without nagging in
    /// the popover or menu bar.
    package let suppressesAttention: Bool
    package var id: Provider { provider }

    package init(
        provider: Provider, state: State, executable: ResolvedExecutable? = nil, signInFolder: ConfigFolder? = nil,
        hasAmbiguousSignInFolders: Bool = false, supportsBrowserSignIn: Bool? = nil, suppressesAttention: Bool = false
    ) {
        self.provider = provider
        self.state = state
        self.executable = executable
        self.signInFolder = signInFolder
        self.hasAmbiguousSignInFolders = hasAmbiguousSignInFolders
        self.supportsBrowserSignIn = supportsBrowserSignIn ?? (provider != .antigravity)
        self.suppressesAttention = suppressesAttention
    }

    /// True when a read failed this time, so the app retries soon.
    package var hasFailure: Bool {
        switch state {
        case .failing, .ready(_, .some): true
        default: false
        }
    }
}

extension ToolStatus {
    /// The status of `provider` from what its folders' reads returned.
    static func from(
        _ provider: Provider, folders: [ConfigFolder], results: [URL: Result<AccountUsage, any Error>], accounts: Int, allHidden: Bool,
        executable: ResolvedExecutable?, hasApp: Bool, supportsBrowserSignIn: Bool? = nil
    ) -> ToolStatus {
        let isInstalled = executable != nil
        let errors = folders.enumerated().compactMap { index, folder -> (name: String, error: any Error)? in
            guard case .failure(let error) = results[folder.url] else { return nil }
            return (folder.summaryName(index: index + 1), error)
        }
        let state: State
        if allHidden {
            state = .hidden
        } else if folders.isEmpty {
            state = isInstalled ? .signedOut : .notInstalled
        } else if errors.contains(where: { ($0.error as? ProbeError) == .cliNotFound }) {
            state = !provider.hasConfigFolders && !hasApp ? .notInstalled : .missingCLI
        } else if let version = errors.lazy.compactMap({ if case ProbeError.tooOld(let version) = $0.error { version } else { nil } }).first {
            state = .tooOld(version: version)
        } else {
            let problem = errors.first { error in
                switch error.error {
                case ProbeError.notSignedIn, ProbeError.noPlan: false
                default: true
                }
            }
            if accounts > 0 {
                state = .ready(accounts: accounts, problem: problem.map { "\($0.name): \(Self.describe($0.error))" })
            } else if folders.contains(where: { results[$0.url] == nil }) {
                state = .pending
            } else if let problem {
                state = .failing(Self.describe(problem.error))
            } else {
                state = errors.contains { ($0.error as? ProbeError) == .noPlan } ? .noPlan : .signedOut
            }
        }
        let isPassiveChatGPTOnly =
            provider == .codex && state == .signedOut && folders.isEmpty && executable?.source == .bundled
            && executable?.url.path.contains("/ChatGPT.app/") == true
        return ToolStatus(
            provider: provider, state: state, executable: executable, signInFolder: folders.count == 1 ? folders.first : nil,
            hasAmbiguousSignInFolders: folders.count > 1, supportsBrowserSignIn: supportsBrowserSignIn, suppressesAttention: isPassiveChatGPTOnly)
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
package enum ToolAction: Equatable, Sendable {
    case signIn(fallbackCommand: String)
    case copy(String)
    case locate
    case open(URL, title: String)
    case retry

    package var title: String {
        switch self {
        case .signIn: "Sign in"
        case .copy: "Copy"
        case .locate: "Locate…"
        case .open(_, let title): title
        case .retry: "Retry"
        }
    }

    package var help: String {
        switch self {
        case .signIn: "Open your browser to sign in"
        case .copy(let command): "Copy “\(command)” to paste in Terminal"
        case .locate: "Choose the command on this Mac"
        case .open(let url, _): "Open \(url.host() ?? "the guide")"
        case .retry: "Read the limits again"
        }
    }
}

extension ToolStatus {
    /// Its state in a sentence, with commands in backticks.
    package var summary: String {
        switch state {
        case .off: "Off: its limits are not read."
        case .notInstalled: "The `\(provider.executableName)` command isn’t installed or couldn’t be found."
        case .signedOut:
            if hasAmbiguousSignInFolders {
                "Signed out. Sign in to the folder you want in Terminal."
            } else if supportsBrowserSignIn {
                if provider == .claude, executable?.source == .bundled {
                    "Claude Desktop and Claude Code use separate sign-ins. Continue in your browser once."
                } else {
                    "Signed out. Sign in once in your browser."
                }
            } else if (executable != nil && executable?.source != .searchPath) || signInFolder?.isDefault == false {
                "Signed out. Copy and run the sign-in command in Terminal."
            } else {
                "Signed out. Run `\(provider.signInCommand)` in Terminal."
            }
        case .pending: "Waiting for the next refresh."
        case .noPlan:
            switch provider {
            case .codex: "Codex uses an API key. Only ChatGPT logins have plan limits. You can turn off Codex here."
            case .claude: "Claude Code uses an API or third-party login with no plan limits. You can turn off Claude Code here."
            case .antigravity: "This account has no plan limits. You can turn off Antigravity here."
            }
        case .missingCLI: "Couldn’t find the `\(provider.executableName)` command. Choose it if it’s already installed."
        case .tooOld(let version):
            if let minimum = provider.minimumVersion {
                "Version \(version) can’t report usage. Update to \(minimum) or later."
            } else {
                "Version \(version) is too old to report its usage."
            }
        case .ready(let accounts, let problem):
            (accounts == 1 ? "1 account" : "\(accounts) accounts") + (problem.map { ". Couldn't read \($0)." } ?? "")
        case .failing(let reason): "Couldn't read its limits: \(reason)."
        case .hidden: "Every account is hidden."
        }
    }

    private var terminalSignInCommand: String {
        let executableURL = executable?.source == .searchPath ? nil : executable?.url
        return provider.signInCommand(for: executableURL, folder: signInFolder)
    }

    package var action: ToolAction? {
        switch state {
        case .notInstalled: .open(provider.installPage, title: "Setup Guide ↗")
        case .missingCLI: .locate
        case .tooOld: .open(provider.installPage, title: "Update Guide ↗")
        case .signedOut:
            supportsBrowserSignIn && !hasAmbiguousSignInFolders
                ? .signIn(fallbackCommand: terminalSignInCommand)
                : .copy(terminalSignInCommand)
        case .pending, .failing, .ready(_, .some): .retry
        case .off, .noPlan, .ready(_, .none), .hidden: nil
        }
    }

    /// Installed, or expected to be, and in need of a step from the person:
    /// worth a line where the limits show.
    package var needsAttention: Bool {
        if suppressesAttention { return false }
        return switch state {
        case .signedOut, .missingCLI, .tooOld, .failing, .ready(_, .some): true
        case .off, .notInstalled, .pending, .noPlan, .ready(_, .none), .hidden: false
        }
    }
}
