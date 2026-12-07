import AITokenUsageCore
import SwiftUI

/// The popover under the menu bar item: every account's limits in one tile.
struct PopoverView: View {
    let model: AppModel
    let openSettings: () -> Void

    /// How often the times and percents catch up with the clock.
    private static let tick: TimeInterval = 30
    /// The screen height the popover leaves for the menu bar and its own edges.
    private static let screenMargin: CGFloat = 160

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.tick)) { timeline in
            VStack(alignment: .leading, spacing: 8) {
                header
                ForEach(model.visibleOutages, id: \.provider) { OutageTile(status: $0) }
                accounts(now: timeline.date)
                if needsAttention {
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
                .foregroundStyle(Theme.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ViewThatFits(in: .vertical) {
                accountList(now: now)
                ScrollView { accountList(now: now) }.scrollIndicators(.automatic)
            }
            .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? 800) - Self.screenMargin)
        }
    }

    private func accountList(now: Date) -> some View {
        Tile(vertical: 4) {
            ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                if index > 0 { Theme.line.frame(height: 1) }
                AccountSection(
                    account: account, isStale: model.stale.contains(account.id), percentShown: model.preferences.percentShown, now: now)
            }
        }
    }

    private var emptyText: String {
        if model.lastRefresh == nil { return "Reading your accounts…" }
        if needsAttention { return "No limits to show yet. Each tool below needs a step first." }
        let names = Provider.allCases.map(\.displayName).formatted(.list(type: .and))
        return "No AI tool found. AI Token Usage shows the limits of \(names) once one is installed."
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
                    .foregroundStyle(Theme.secondaryInk)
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
    let percentShown: PercentShown
    let now: Date

    var body: some View {
        let groups = account.windowGroups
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
            ForEach(groups.ungrouped) { limit($0, label: $0.label) }
            ForEach(groups.groups, id: \.model) { group in
                Caption(text: group.model).lineLimit(1).truncationMode(.middle).padding(.top, 8)
                ForEach(group.windows) { limit($0, label: $0.period) }
            }
            ForEach(forecasts, id: \.window.id) { forecast in
                Text("At this pace, the \(forecast.window.phrase) runs out \(TimeText.reset(forecast.runsOutAt, now: now))")
                    .font(.system(size: 12)).foregroundStyle(Theme.warn).padding(.top, 4)
            }
            if let resets = account.freeResets.flatMap({ TimeText.freeResets($0, now: now) }) {
                Caption(text: resets).padding(.top, 4)
            }
            if let extra = account.extraUsagePercent {
                Caption(text: "Extra usage: \(Int(extra.rounded()))% of this month's budget spent").padding(.top, 4)
            }
            if isStale {
                Caption(text: "Not refreshed since \(account.checkedAt.formatted(date: .omitted, time: .shortened))").padding(.top, 4)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    /// The windows that run out before they reset at the pace so far.
    private var forecasts: [(window: UsageWindow, runsOutAt: Date)] {
        account.windows.compactMap { window in
            window.pace(at: now, measuredAt: account.checkedAt)?.runsOutAt.map { (window, $0) }
        }
    }

    private func limit(_ window: UsageWindow, label: String) -> some View {
        LimitRow(window: window, label: label, color: Theme.brand(account.provider), percentShown: percentShown, now: now)
    }
}

private struct LimitRow: View {
    let window: UsageWindow
    let label: String
    let color: Color
    let percentShown: PercentShown
    let now: Date

    private static let labelWidth: CGFloat = 70
    private static let percentWidth: CGFloat = 52
    private static let percentLeftWidth: CGFloat = 66
    /// Wide enough for a 12-hour time such as "Thu 12:38 PM".
    private static let resetWidth: CGFloat = 80

    var body: some View {
        let percent = window.percent(at: now)
        let isFull = percent >= 100
        let elapsed = window.pace(at: now)?.elapsed
        HStack(spacing: 8) {
            Text(label)
                .truncationMode(.middle)
                .foregroundStyle(Theme.secondaryInk)
                .frame(width: Self.labelWidth, alignment: .leading)
            Bar(
                fraction: percentShown.fraction(percent), tick: elapsed.map { percentShown.fraction($0 * 100) },
                color: isFull ? Theme.warn : color)
            Text(isFull ? "At limit" : "\(Int(percentShown.value(percent).rounded()))%\(percentShown == .left ? " left" : "")")
                .fontWeight(.semibold)
                .foregroundStyle(isFull ? Theme.warn : Theme.ink)
                .frame(width: percentShown == .left ? Self.percentLeftWidth : Self.percentWidth, alignment: .trailing)
            Text(window.resetsAt.map { $0 > now ? TimeText.reset($0, now: now) : "" } ?? "")
                .foregroundStyle(Theme.tertiaryInk)
                .frame(width: Self.resetWidth, alignment: .trailing)
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .padding(.top, 5)
    }
}

/// A thin bar with an optional tick where an even pace would be, so a fill
/// past it runs ahead. An empty one keeps a sliver, so it still reads as a bar.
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
                        Capsule().fill(Theme.tertiaryInk).frame(width: 1.5, height: 9).offset(x: geometry.size.width * tick - 0.75)
                    }
                }
        }
        .frame(height: 5)
    }
}

private struct Tag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.secondaryInk)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Theme.sunken, in: .capsule)
            .fixedSize()
    }
}

private struct Caption: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.tertiaryInk)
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
                .foregroundStyle(isHovered || configuration.isPressed ? Theme.ink : Theme.tertiaryInk)
                .frame(minHeight: 20)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
        }
    }
}
