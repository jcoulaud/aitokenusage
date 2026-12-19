import Foundation

/// The AI coding tools whose plan limits the app reads, and what the app
/// knows about each.
package enum Provider: String, CaseIterable, Sendable {
    case claude
    case codex
    case antigravity

    package var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    /// The command that runs the provider's CLI.
    package var executableName: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .antigravity: "agy"
        }
    }

    /// The name of the default config folder in the home folder, and the
    /// start of other accounts' folders; nil for a CLI without one.
    var folderPrefix: String? {
        switch self {
        case .claude: ".claude"
        case .codex: ".codex"
        case .antigravity: nil
        }
    }

    /// False for a CLI with one account, read through the home folder.
    package var hasConfigFolders: Bool { folderPrefix != nil }

    /// The variable that points the CLI at a config folder other than the default.
    var folderVariable: String? {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .antigravity: nil
        }
    }

    /// The folder its desktop app keeps in the home folder, which shows the
    /// tool is on this Mac even without its CLI.
    var appFolder: String? {
        switch self {
        case .claude, .codex: nil
        case .antigravity: ".gemini/antigravity"
        }
    }

    /// Arguments that start a non-TTY browser sign-in flow when the person clicks Sign in;
    /// nil for CLIs that sign in via Terminal instead.
    var signInArguments: [String]? {
        switch self {
        case .claude: ["auth", "login"]
        case .codex: ["login"]
        case .antigravity: nil
        }
    }

    /// The command that signs in to the CLI, run in Terminal.
    var signInCommand: String {
        switch self {
        case .claude: "claude auth login"
        case .codex: "codex login"
        case .antigravity: "agy"
        }
    }

    /// The command that signs in to `executable` in Terminal, with paths quoted for the shell.
    func signInCommand(for executable: URL?, folder: ConfigFolder? = nil) -> String {
        let base: String
        if let executable {
            let quoted = Self.shellQuoted(executable.path)
            base =
                switch self {
                case .claude: "\(quoted) auth login"
                case .codex: "\(quoted) login"
                case .antigravity: quoted
                }
        } else {
            base = signInCommand
        }
        if let folder, !folder.isDefault, let variable = folderVariable {
            return "\(variable)=\(Self.shellQuoted(folder.url.path)) \(base)"
        }
        return base
    }

    private static func shellQuoted(_ path: String) -> String {
        "'\(path.replacing("'", with: "'\\''"))'"
    }

    /// The Apple Developer Team ID that signs official bundled binaries.
    var vendorTeamID: String? {
        switch self {
        case .claude: "Q6L2SF6YDW"
        case .codex: "2DC432GLL2"
        case .antigravity: nil
        }
    }

    /// The earliest CLI version that can report usage, when older versions cannot.
    var minimumVersion: String? {
        switch self {
        case .claude, .codex: nil
        case .antigravity: AntigravityProbe.minimumVersion.map(String.init).joined(separator: ".")
        }
    }

    /// The official page that tells how to install or update the CLI.
    package var installPage: URL {
        switch self {
        case .claude: URL(string: "https://code.claude.com/docs/en/setup")!
        case .codex: URL(string: "https://developers.openai.com/codex/cli")!
        case .antigravity: URL(string: "https://antigravity.google/docs/cli")!
        }
    }

    /// The provider's Statuspage page, nil for those without one.
    package var statusPage: URL? {
        switch self {
        case .claude: URL(string: "https://status.claude.com")
        case .codex: URL(string: "https://status.openai.com")
        case .antigravity: nil
        }
    }
}
