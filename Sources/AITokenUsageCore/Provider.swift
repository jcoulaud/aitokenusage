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
    var executableName: String {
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

    /// The command that signs in to the CLI, run in Terminal.
    var signInCommand: String {
        switch self {
        case .claude: "claude /login"
        case .codex: "codex login"
        case .antigravity: "agy"
        }
    }

    /// The official page that tells how to install or update the CLI.
    var installPage: URL {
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
