import AITokenUsageCore
import AppKit
import SwiftUI

/// Each of `tools` with where it stands and the next step, and its on/off
/// switch when `showsSwitches`.
struct ToolsView: View {
    let model: AppModel
    let tools: [ToolStatus]
    var showsSwitches = true

    var body: some View {
        ForEach(tools) { tool in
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
