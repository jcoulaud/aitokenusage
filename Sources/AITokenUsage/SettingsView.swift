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
                }
                Toggle("Show a warning sign during a Claude or OpenAI outage", isOn: $preferences.outageBadge)
            }
            Section("Notifications") {
                Toggle("Warn before a weekly limit resets mostly unused", isOn: $preferences.unusedQuotaAlerts)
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
