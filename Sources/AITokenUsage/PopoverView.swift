import AITokenUsageCore
import SwiftUI

/// The popover under the menu bar item: every account's limits.
struct PopoverView: View {
    let model: AppModel
    let openSettings: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            VStack(alignment: .leading, spacing: 12) {
                header(now: timeline.date)
                ForEach(model.outages, id: \.provider) { OutageRow(status: $0) }
                if model.accounts.isEmpty {
                    emptyState
                } else {
                    ForEach(model.accounts) { account in
                        AccountCard(account: account, isStale: model.stale.contains(account.id), now: timeline.date)
                    }
                }
                Divider()
                HStack {
                    Button("Settings…", action: openSettings)
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                }
                .buttonStyle(.borderless)
            }
            .padding(14)
            .frame(width: 320)
        }
    }

    private func header(now: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Token Usage").font(.headline)
                Text(model.lastRefresh.map { "Updated \($0.formatted(.relative(presentation: .named, unitsStyle: .wide)))" } ?? "Reading your accounts…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Button("Refresh", systemImage: "arrow.clockwise", action: model.refreshNow)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut("r")
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if model.lastRefresh != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("No signed-in account found").font(.subheadline.weight(.semibold))
                Text("Sign in with `claude` or `codex` in Terminal. Accounts in folders such as `~/.claude-work` or `~/.codex_personal` show too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct OutageRow: View {
    let status: ServiceStatus

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(status.severity == .major ? .red : .orange)
            Text("\(status.provider.displayName): \(status.summary)")
            Spacer()
            Link("Status", destination: status.page)
        }
        .font(.caption)
    }
}

private struct AccountCard: View {
    let account: AccountUsage
    let isStale: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(account.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text([account.provider.displayName, account.plan].compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(account.windows) { WindowRow(window: $0, now: now) }
            if isStale {
                Text("Couldn't refresh. Showing the reading from \(account.checkedAt.formatted(date: .omitted, time: .shortened)).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }
}

private struct WindowRow: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        let percent = window.percent(at: now)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(window.label)
                Spacer()
                Text("\(Int(percent.rounded()))%").monospacedDigit().fontWeight(.medium)
            }
            .font(.caption)
            ProgressView(value: percent, total: 100)
                .tint(percent >= 90 ? .red : percent >= 75 ? .orange : .accentColor)
            if let resetsAt = window.resetsAt {
                Text(
                    resetsAt > now
                        ? "Resets in \(Duration.seconds(resetsAt.timeIntervalSince(now)).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)))"
                        : "Reset"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }
}
