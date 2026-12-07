import AITokenUsageCore
import AppKit
import SwiftUI

/// Every supported tool with where it stands and the next step, and its
/// on/off switch when `showsSwitches`.
struct ToolsView: View {
    let model: AppModel
    var showsSwitches = true
    /// The states to list; all of them by default.
    var include: (ToolStatus) -> Bool = { _ in true }

    var body: some View {
        ForEach(model.tools.filter(include)) { tool in
            HStack(spacing: 10) {
                ProviderMark(provider: tool.provider)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.provider.displayName).font(.system(size: 13, weight: .semibold))
                    Text(.init(tool.summary)).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let action = tool.action { ActionButton(action: action, model: model) }
                if showsSwitches {
                    Toggle(tool.provider.displayName, isOn: isOn(tool.provider)).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func isOn(_ provider: Provider) -> Binding<Bool> {
        Binding {
            !model.preferences.offTools.contains(provider)
        } set: { isOn in
            if isOn { model.preferences.offTools.remove(provider) } else { model.preferences.offTools.insert(provider) }
            model.refreshNow()
        }
    }
}

/// What the person can do about a tool's state.
enum ToolAction: Equatable {
    case copy(String)
    case open(URL)
    case retry

    var title: String {
        switch self {
        case .copy: "Copy"
        case .open: "Install"
        case .retry: "Retry"
        }
    }
}

extension ToolStatus {
    /// Its state in a sentence, with commands in backticks.
    var summary: String {
        switch state {
        case .off: "Off: its limits are not read."
        case .notInstalled: "Not installed."
        case .signedOut: "Signed out. Run `\(provider.signInCommand)` in Terminal to sign in."
        case .missingCLI: "Found its settings folder, but not the `\(provider.executableName)` command."
        case .tooOld(let version): "Version \(version) can't report its usage. Install the latest version."
        case .ready(let accounts, let problem):
            (accounts == 1 ? "1 account" : "\(accounts) accounts") + (problem.map { ". Another couldn't be read: \($0)." } ?? "")
        case .failing(let reason): "Couldn't read its limits: \(reason)."
        }
    }

    var action: ToolAction? {
        switch state {
        case .notInstalled, .missingCLI, .tooOld: .open(provider.installPage)
        case .signedOut: .copy(provider.signInCommand)
        case .failing, .ready(_, .some): .retry
        case .off, .ready(_, .none): nil
        }
    }

    /// Installed, or expected to be: worth a line where the limits show.
    var needsAttention: Bool {
        switch state {
        case .signedOut, .missingCLI, .tooOld, .failing: true
        case .off, .notInstalled, .ready: false
        }
    }
}

private struct ActionButton: View {
    let action: ToolAction
    let model: AppModel
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : action.title) {
            switch action {
            case .copy(let text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            case .open(let url): NSWorkspace.shared.open(url)
            case .retry: model.refreshNow()
            }
        }
        .controlSize(.small)
        .help(action.help)
    }
}

extension ToolAction {
    fileprivate var help: String {
        switch self {
        case .copy(let command): "Copy “\(command)” to paste in Terminal"
        case .open(let url): "Open \(url.host() ?? "the install page")"
        case .retry: "Read the limits again"
        }
    }
}
