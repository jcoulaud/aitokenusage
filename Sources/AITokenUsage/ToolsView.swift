import AITokenUsageCore
import AppKit
import SwiftUI

/// Each of `tools` with where it stands and the next step, and its on/off
/// switch and its folders' switches when `showsSwitches`.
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
                if let action = tool.action { ActionButton(action: action, model: model, provider: tool.provider) }
                if showsSwitches {
                    Toggle(tool.provider.displayName, isOn: isOn(tool.provider)).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
            .padding(.vertical, 2)
            if showsSwitches { folderRows(tool.provider) }
        }
    }

    @ViewBuilder private func folderRows(_ provider: Provider) -> some View {
        ForEach(switchedFolders(provider), id: \.url) { folder in
            let path = model.preferences.visiblePath(folder.shortPath, fallback: "\(provider.displayName) folder \(index(of: folder))")
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(path).font(.system(size: 12))
                    if let id = model.accountByFolder[folder.url]?.id, let account = model.accounts.first(where: { $0.id == id }) {
                        Text(account.shownName(hidingEmail: model.preferences.hidesEmails)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if folder.isAdded {
                    Button("Remove \(path)", systemImage: "minus.circle") { model.remove(addedPath: folder.url.path) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Stop reading this folder")
                }
                Toggle(path, isOn: isShown(folder)).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            .padding(.leading, 28)
        }
    }

    private func index(of folder: ConfigFolder) -> Int {
        (model.folders.filter { $0.provider == folder.provider }.firstIndex(of: folder) ?? 0) + 1
    }

    /// The provider's folders when it has more than one, a hidden one or an added one, else none.
    private func switchedFolders(_ provider: Provider) -> [ConfigFolder] {
        let folders = model.folders.filter { $0.provider == provider }
        let hidden = model.preferences.hiddenFolderPaths
        return folders.count > 1 || folders.contains { hidden.contains($0.url.path) || $0.isAdded } ? folders : []
    }

    private func isShown(_ folder: ConfigFolder) -> Binding<Bool> {
        Binding {
            !model.preferences.hiddenFolderPaths.contains(folder.url.path)
        } set: { isShown in
            if isShown {
                model.preferences.hiddenFolderPaths.remove(folder.url.path)
            } else {
                model.preferences.hiddenFolderPaths.insert(folder.url.path)
            }
        }
    }

    private func isOn(_ provider: Provider) -> Binding<Bool> {
        Binding {
            !model.preferences.offTools.contains(provider)
        } set: { isOn in
            if isOn { model.preferences.offTools.remove(provider) } else { model.preferences.offTools.insert(provider) }
        }
    }
}

private struct ActionButton: View {
    let action: ToolAction
    let model: AppModel
    let provider: Provider
    private var busy: Bool {
        if case .retry = action { return model.isRefreshing }
        return false
    }

    /// When the command was copied, until the button reads Copy again.
    @State private var copiedAt: Date?

    var body: some View {
        Button {
            switch action {
            case .copy(let text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copiedAt = .now
            case .open(let url): NSWorkspace.shared.open(url)
            case .retry: model.retry(provider)
            }
        } label: {
            if case .copy = action, copiedAt != nil { Label("Copied", systemImage: "checkmark") } else { Text(busy ? "Refreshing…" : action.title) }
        }
        .controlSize(.small)
        .disabled(busy)
        .help(action.help)
        // The button reads Copy again, for the next time.
        .task(id: copiedAt) {
            guard copiedAt != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copiedAt = nil
        }
    }
}
