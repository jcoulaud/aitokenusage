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
            let isSigningIn = model.signingIn.contains(tool.provider)
            let failedSignIn = model.signInFailed.contains(tool.provider)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ProviderMark(provider: tool.provider)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.provider.displayName).font(.system(size: 13, weight: .semibold))
                        Text(.init(summary(for: tool, isSigningIn: isSigningIn, failedSignIn: failedSignIn)))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if isSigningIn {
                        Button("Cancel") { model.cancelSignIn(tool.provider) }.controlSize(.small)
                    } else if let action = effectiveAction(for: tool, failedSignIn: failedSignIn) {
                        ActionButton(action: action, model: model, provider: tool.provider) { locateExecutable(for: tool.provider) }
                    }
                    if showsSwitches {
                        Toggle(tool.provider.displayName, isOn: isOn(tool.provider)).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
                if showsSwitches {
                    executableRow(tool)
                }
            }
            .padding(.vertical, 2)
            if showsSwitches {
                folderRows(tool.provider)
            }
        }
    }

    private func summary(for tool: ToolStatus, isSigningIn: Bool, failedSignIn: Bool) -> String {
        if isSigningIn { return "Waiting for browser sign-in…" }
        if failedSignIn, case .signIn = tool.action {
            return "Browser sign-in didn’t finish. Copy and run the command in Terminal."
        }
        return tool.summary
    }

    private func effectiveAction(for tool: ToolStatus, failedSignIn: Bool) -> ToolAction? {
        guard failedSignIn, case .signIn(let fallback) = tool.action else { return tool.action }
        return .copy(fallback)
    }

    @ViewBuilder private func executableRow(_ tool: ToolStatus) -> some View {
        let provider = tool.provider
        if let customPath = model.preferences.customExecutablePaths[provider] {
            let shown = model.preferences.visiblePath(
                (customPath as NSString).abbreviatingWithTildeInPath, fallback: "Custom \(provider.executableName) command")
            HStack(spacing: 8) {
                Text(shown).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if tool.action != .locate {
                    Button("Locate…") { locateExecutable(for: provider) }.controlSize(.mini)
                }
                Button("Use Automatic") { model.clearExecutable(for: provider) }.controlSize(.mini)
            }
            .padding(.leading, 28)
        } else if tool.state == .missingCLI {
            HStack(spacing: 8) {
                Button("Setup Guide ↗") { NSWorkspace.shared.open(provider.installPage) }
                    .buttonStyle(.link).font(.system(size: 11))
                Spacer()
            }
            .padding(.leading, 28)
        } else if tool.state != .off {
            HStack(spacing: 8) {
                if let resolved = tool.executable {
                    let shown = model.preferences.visiblePath(
                        (resolved.url.path as NSString).abbreviatingWithTildeInPath, fallback: provider.executableName)
                    Text(shown).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button("Locate…") { locateExecutable(for: provider) }.controlSize(.mini)
                } else {
                    Button("Locate…") { locateExecutable(for: provider) }.controlSize(.mini)
                    Spacer()
                }
            }
            .padding(.leading, 28)
        }
    }

    private func locateExecutable(for provider: Provider) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.resolvesAliases = true
        panel.prompt = "Choose"
        panel.message = "Choose the \(provider.executableName) command."
        NSApp.activate()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            guard !model.setExecutable(url, for: provider) else { return }
            let alert = NSAlert()
            alert.messageText = "Couldn’t use that file"
            alert.informativeText = "Choose an executable \(provider.executableName) command."
            alert.addButton(withTitle: "OK")
            alert.window.level = .floating
            alert.runModal()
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
    let locate: () -> Void
    private var busy: Bool {
        if case .retry = action { return model.isRefreshing }
        return false
    }

    /// When the command was copied, until the button reads Copy again.
    @State private var copiedAt: Date?

    private var helpText: String {
        if case .copy(let command) = action, model.preferences.hidesEmails, command.contains("@") {
            return "Copy the sign-in command to paste in Terminal"
        }
        return action.help
    }

    var body: some View {
        Button {
            switch action {
            case .signIn: model.startSignIn(provider)
            case .copy(let text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copiedAt = .now
            case .locate: locate()
            case .open(let url, _): NSWorkspace.shared.open(url)
            case .retry: model.retry(provider)
            }
        } label: {
            if case .copy = action, copiedAt != nil { Label("Copied", systemImage: "checkmark") } else { Text(busy ? "Refreshing…" : action.title) }
        }
        .controlSize(.small)
        .disabled(busy)
        .help(helpText)
        // The button reads Copy again, for the next time.
        .task(id: copiedAt) {
            guard copiedAt != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copiedAt = nil
        }
    }
}
