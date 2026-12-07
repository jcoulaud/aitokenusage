import AITokenUsageCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section("Menu bar") {
                Picker("Show", selection: $preferences.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                Picker("Account", selection: $preferences.pinnedAccountID) {
                    Text("The fullest").tag(String?.none)
                    ForEach(model.accounts) { Text("\($0.name) · \($0.provider.displayName)").tag(Optional($0.id)) }
                    if let pinned = preferences.pinnedAccountID, !model.accounts.contains(where: { $0.id == pinned }) {
                        Text("An account not read now").tag(Optional(pinned))
                    }
                }
                Picker("Percents", selection: $preferences.showsRemaining) {
                    Text("Used").tag(false)
                    Text("Left").tag(true)
                }
                .pickerStyle(.segmented)
                Toggle("Show a warning sign during a Claude or OpenAI outage", isOn: $preferences.outageBadge)
                Picker("Open with", selection: $preferences.shortcut) {
                    ForEach(GlobalShortcut.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                ToolsView(model: model)
            } header: {
                Text("Tools")
            } footer: {
                if !model.otherTools.isEmpty {
                    Text(
                        "Also on this Mac: \(model.otherTools.map(\.displayName).formatted(.list(type: .and))). "
                            + "The app can't show their limits without reading your login, which it never does."
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Notifications") {
                Toggle("Warn when a limit is almost used up", isOn: $preferences.nearLimitAlerts)
                Picker("At", selection: $preferences.nearLimitPercent) {
                    ForEach([75, 80, 90, 95], id: \.self) { Text("\($0)% used").tag($0) }
                }
                .disabled(!preferences.nearLimitAlerts && !preferences.resetAlerts)
                Toggle("Tell me when a limit used that much resets", isOn: $preferences.resetAlerts)
            }
            Section {
                Toggle("Warn before a weekly or monthly limit resets mostly unused", isOn: $preferences.unusedQuotaAlerts)
                Picker("When", selection: $preferences.alertHoursBeforeReset) {
                    ForEach([6, 12, 24], id: \.self) { Text("\($0) hours before the reset").tag($0) }
                }
                .disabled(!preferences.unusedQuotaAlerts)
                Picker("If less than", selection: $preferences.alertMaxUsedPercent) {
                    ForEach([25, 50, 75], id: \.self) { Text("\($0)% is used").tag($0) }
                }
                .disabled(!preferences.unusedQuotaAlerts)
            }
            Section {
                Toggle("Open at login", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, opens in
                        try? opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        opensAtLogin = SMAppService.mainApp.status == .enabled
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }
}
