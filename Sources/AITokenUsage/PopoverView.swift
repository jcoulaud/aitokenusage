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
                accounts(now: timeline.date)
                if !model.toolsNeedingAttention.isEmpty {
                    Tile(vertical: 10) {
                        VStack(alignment: .leading, spacing: 8) { ToolsView(model: model, tools: model.toolsNeedingAttention, showsSwitches: false) }
                    }
                }
                footer(now: timeline.date)
            }
            .padding(16)
            .frame(width: 372)
            .background(Theme.background)
        }
    }

    private var needsAttention: Bool { !model.toolsNeedingAttention.isEmpty }

    private var header: some View {
        HStack {
            Text("Plan use")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.ink)
            Spacer()
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                    .overlay(alignment: .topTrailing) {
                        if needsAttention { Circle().fill(.red).frame(width: 6, height: 6).offset(x: 2, y: -1) }
                    }
            }
            .buttonStyle(QuietButtonStyle())
            .keyboardShortcut(",")
            .help(needsAttention ? "Settings: a tool needs a step" : "Settings")
            .accessibilityLabel(needsAttention ? "Settings. A tool needs a step" : "Settings")
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    @ViewBuilder private func accounts(now: Date) -> some View {
        if model.accounts.isEmpty {
            Tile {
                VStack(alignment: .leading, spacing: 6) {
                    Text(emptyText)
                    if model.lastRefresh != nil, !needsAttention {
                        Button("Open Settings", action: openSettings).buttonStyle(.link)
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            // Scrolls only when the accounts would not fit on the screen.
            ViewThatFits(in: .vertical) {
                accountList(now: now)
                ScrollView { accountList(now: now) }.scrollIndicators(.automatic)
            }
            .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? 800) - 160)
        }
    }

    private func accountList(now: Date) -> some View {
        Tile(vertical: 4) {
            ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                if index > 0 { Theme.line.frame(height: 1) }
                AccountSection(
                    account: account, isStale: model.stale.contains(account.id), showsRemaining: model.preferences.showsRemaining, now: now)
            }
        }
    }

    private var emptyText: String {
        if model.lastRefresh == nil { return "Reading your accounts…" }
        if needsAttention { return "No limits to show yet. Each tool below needs a step first." }
        return "No AI tool found. AI Token Usage shows the limits of Claude Code, Codex, Grok and Antigravity once one is installed."
    }

    /// The time of the last reading, which reads again when clicked, and Quit.
    private func footer(now: Date) -> some View {
        HStack {
            Button(model.isRefreshing ? "Updating…" : model.lastRefresh.map { "Updated \(TimeText.ago($0, now: now))" } ?? " ", action: model.refreshNow)
                .buttonStyle(QuietButtonStyle())
                .disabled(model.isRefreshing)
                .keyboardShortcut("r")
                .help("Refresh now")
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(QuietButtonStyle())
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
    let showsRemaining: Bool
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
            // A model with one limit of its own shows as "Fable week"; one
            // with several gets its name above rows named by their period.
            ForEach(account.windows.filter { !grouped.contains($0.model ?? "") }) { limit($0, label: $0.label) }
            ForEach(grouped, id: \.self) { model in
                Quiet(text: model).lineLimit(1).truncationMode(.middle).padding(.top, 8)
                ForEach(account.windows.filter { $0.model == model }) { limit($0, label: $0.period) }
            }
            ForEach(account.windows.filter { $0.pace(at: now, measuredAt: account.checkedAt)?.runsOutAt != nil }) { window in
                if let runsOutAt = window.pace(at: now, measuredAt: account.checkedAt)?.runsOutAt {
                    Text("At this pace, the \(window.label.lowercased()) runs out \(TimeText.reset(runsOutAt, now: now))")
                        .font(.system(size: 12)).foregroundStyle(Theme.warn).padding(.top, 4)
                }
            }
            if let resets = account.freeResets.flatMap({ TimeText.freeResets($0, now: now) }) {
                Quiet(text: resets).padding(.top, 4)
            }
            if isStale {
                Quiet(text: "Not refreshed since \(account.checkedAt.formatted(date: .omitted, time: .shortened))").padding(.top, 4)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    /// The models with more than one limit of their own, in order.
    private var grouped: [String] {
        let models = account.windows.compactMap(\.model)
        return models.reduce(into: []) { grouped, model in
            if !grouped.contains(model), models.count(where: { $0 == model }) > 1 { grouped.append(model) }
        }
    }

    private func limit(_ window: UsageWindow, label: String) -> some View {
        LimitRow(window: window, label: label, color: Theme.brand(account.provider), showsRemaining: showsRemaining, now: now)
    }
}

private struct LimitRow: View {
    let window: UsageWindow
    let label: String
    let color: Color
    let showsRemaining: Bool
    let now: Date

    var body: some View {
        let percent = window.percent(at: now)
        let isFull = percent >= 100
        let shown = showsRemaining ? 100 - percent : percent
        let elapsed = window.pace(at: now)?.elapsed
        HStack(spacing: 8) {
            Text(label)
                .truncationMode(.middle)
                .foregroundStyle(Theme.ink2)
                .frame(width: 70, alignment: .leading)
            // The tick is where an even pace would be, so a fill past it runs ahead.
            Bar(fraction: shown / 100, tick: elapsed.map { showsRemaining ? 1 - $0 : $0 }, color: isFull ? Theme.warn : color)
            Text(isFull ? "At limit" : "\(Int(shown.rounded()))%\(showsRemaining ? " left" : "")")
                .fontWeight(.semibold)
                .foregroundStyle(isFull ? Theme.warn : Theme.ink)
                .frame(width: showsRemaining ? 66 : 52, alignment: .trailing)
            Text(window.resetsAt.map { $0 > now ? TimeText.reset($0, now: now) : "" } ?? "")
                .foregroundStyle(Theme.ink3)
                // Wide enough for a 12-hour time such as "Thu 12:38 PM".
                .frame(width: 80, alignment: .trailing)
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .padding(.top, 5)
    }
}

/// A thin bar with an optional tick. An empty one keeps a sliver, so it
/// still reads as a bar.
private struct Bar: View {
    let fraction: Double
    let tick: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(color)
                .frame(width: geometry.size.width * min(max(fraction, 0.012), 1))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.track, in: .capsule)
                .overlay(alignment: .leading) {
                    if let tick {
                        Capsule().fill(Theme.ink3).frame(width: 1.5, height: 9).offset(x: geometry.size.width * tick - 0.75)
                    }
                }
        }
        .frame(height: 5)
    }
}

/// A provider's logo on its tinted tile.
struct ProviderMark: View {
    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = logoName.flatMap(NSImage.init(named:)) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(nsImage: MenuBarIcon.markImage(provider)).resizable().scaledToFit().foregroundStyle(Theme.brand(provider))
            }
        }
        .frame(width: 13, height: 13)
        .frame(width: 22, height: 22)
        .background(Theme.markTile(provider), in: .rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }

    /// The bundled logo, nil for a provider drawn with its menu bar mark.
    private var logoName: String? {
        switch provider {
        case .claude: "claude"
        case .codex: colorScheme == .dark ? "codex-dark" : "codex-light"
        case .grok, .antigravity: nil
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

/// Gray text or symbol that darkens under the pointer, with no chrome.
private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButton(configuration: configuration)
    }

    private struct QuietButton: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered || configuration.isPressed ? Theme.ink : Theme.ink3)
                .frame(minHeight: 20)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
        }
    }
}
