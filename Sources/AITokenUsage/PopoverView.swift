import AITokenUsageCore
import SwiftUI

/// The popover under the menu bar item: every account's limits in one tile.
struct PopoverView: View {
    let model: AppModel
    let openSettings: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            VStack(alignment: .leading, spacing: 8) {
                header
                ForEach(model.visibleOutages, id: \.provider) { OutageTile(status: $0) }
                ForEach(model.missingCLIs.sorted { $0.rawValue < $1.rawValue }, id: \.self) { provider in
                    Tile {
                        Text("\(provider.displayName) is signed in, but the `\(provider.executableName)` command was not found.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink2)
                    }
                }
                accounts(now: timeline.date)
                footer(now: timeline.date)
            }
            .padding(16)
            .frame(width: 372)
            .background(Theme.background)
        }
    }

    private var header: some View {
        HStack {
            Text("Plan use")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.ink)
            Spacer()
            Button("Settings", action: openSettings)
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(",")
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    @ViewBuilder private func accounts(now: Date) -> some View {
        if model.accounts.isEmpty {
            Tile {
                Text(model.lastRefresh == nil ? "Reading your accounts…" : "No signed-in Claude Code or Codex account on this Mac yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Tile(vertical: 4) {
                ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                    if index > 0 { Theme.line.frame(height: 1) }
                    AccountSection(account: account, isStale: model.stale.contains(account.id), now: now)
                }
            }
        }
    }

    /// The time of the last reading, which reads again when clicked, and Quit.
    private func footer(now: Date) -> some View {
        HStack {
            Button(action: model.refreshNow) {
                Text(model.isRefreshing ? "Updating…" : model.lastRefresh.map { "Updated \(TimeText.ago($0, now: now))" } ?? " ")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.ink3)
            }
            .buttonStyle(.plain)
            .disabled(model.isRefreshing)
            .keyboardShortcut("r")
            .help("Refresh now")
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut("q")
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

/// A rounded card with a hairline edge.
private struct Tile<Content: View>: View {
    var vertical: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line, lineWidth: 0.5))
    }
}

private struct OutageTile: View {
    let status: ServiceStatus

    var body: some View {
        Tile(vertical: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(status.severity == .major ? .red : .orange)
                Text("\(status.provider.displayName): \(status.summary)")
                    .foregroundStyle(Theme.ink2)
                Spacer()
                Link("Status ↗", destination: status.page)
                    .foregroundStyle(Theme.ink)
            }
            .font(.system(size: 12))
        }
    }
}

/// One account: its logo, name and plan, then a row for each limit.
private struct AccountSection: View {
    let account: AccountUsage
    let isStale: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ProviderMark(provider: account.provider)
                Text(account.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let plan = account.plan { Tag(text: plan) }
            }
            .frame(minHeight: 22)
            .padding(.bottom, 4)
            ForEach(account.windows) { LimitRow(window: $0, color: Theme.brand(account.provider), now: now) }
            if let resets = account.freeResets {
                Quiet(text: TimeText.freeResets(resets, now: now)).padding(.top, 4)
            }
            if isStale {
                Quiet(text: "Not refreshed since \(account.checkedAt.formatted(date: .omitted, time: .shortened))").padding(.top, 4)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct LimitRow: View {
    let window: UsageWindow
    let color: Color
    let now: Date

    var body: some View {
        let percent = window.percent(at: now)
        let isFull = percent >= 100
        HStack(spacing: 8) {
            Text(window.label)
                .foregroundStyle(Theme.ink2)
                .frame(width: 70, alignment: .leading)
            Bar(fraction: percent / 100, color: isFull ? Theme.warn : color)
            Text(isFull ? "At limit" : "\(Int(percent.rounded()))%")
                .fontWeight(.semibold)
                .foregroundStyle(isFull ? Theme.warn : Theme.ink)
                .frame(width: 58, alignment: .trailing)
            Text(window.resetsAt.map { $0 > now ? TimeText.reset($0, now: now) : "" } ?? "")
                .foregroundStyle(Theme.ink3)
                .frame(width: 64, alignment: .trailing)
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .padding(.top, 5)
    }
}

/// A thin bar. An empty one keeps a sliver, so it still reads as a bar.
private struct Bar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(color)
                .frame(width: geometry.size.width * min(max(fraction, 0.012), 1))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.track, in: .capsule)
        }
        .frame(height: 5)
    }
}

private struct ProviderMark: View {
    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = NSImage(named: logoName) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            }
        }
        .frame(width: 13, height: 13)
        .frame(width: 22, height: 22)
        .background(Theme.markTile(provider), in: .rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    private var logoName: String {
        switch provider {
        case .claude: "claude"
        case .codex: colorScheme == .dark ? "codex-dark" : "codex-light"
        }
    }
}

private struct Tag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.ink2)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Theme.sunken, in: .capsule)
            .fixedSize()
    }
}

private struct Quiet: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.ink3)
    }
}

private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(configuration.isPressed ? Theme.ink : Theme.ink2)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Theme.sunken, in: .capsule)
            .contentShape(.capsule)
    }
}
