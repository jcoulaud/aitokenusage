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

    /// The accounts with a limit used up or running out first, the rest in their usual order.
    private func accountList(now: Date) -> some View {
        let accounts = model.accounts.filter { $0.needsCare(at: now) } + model.accounts.filter { !$0.needsCare(at: now) }
        return Tile(vertical: 2) {
            ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                if index > 0 { Theme.line.frame(height: 1) }
                AccountSection(
                    account: account, isStale: model.stale.contains(account.id), percentShown: model.preferences.percentShown,
                    nearLimitPercent: Double(model.preferences.nearLimitPercent), now: now)
            }
        }
    }

    private var emptyText: String {
        if model.lastRefresh == nil { return "Reading your accounts…" }
        if needsAttention { return "No limits to show yet. Each tool below needs a step first." }
        let names = Provider.allCases.map(\.displayName).formatted(.list(type: .and))
        return "No AI tool found. AI Token Usage shows the limits of \(names) once one is installed."
    }

    /// The time of the last reading, which reads again when clicked; what
    /// the percents show; Settings; and Quit.
    private func footer(now: Date) -> some View {
        HStack(spacing: 14) {
            Button(action: model.refreshNow) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                    Text(model.isRefreshing ? "Updating…" : model.lastRefresh.map { "Updated \(TimeText.ago($0, now: now))" } ?? " ")
                }
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.isRefreshing)
            .keyboardShortcut("r")
            .help("Refresh now")
            Spacer()
            PercentSwitch(preferences: model.preferences)
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.system(size: 12, weight: .medium))
                    .overlay(alignment: .topTrailing) {
                        if needsAttention { Circle().fill(Theme.critical).frame(width: 6, height: 6).offset(x: 2, y: -1) }
                    }
            }
            .buttonStyle(QuietButtonStyle())
            .keyboardShortcut(",")
            .help(needsAttention ? "Settings: a tool needs a step" : "Settings")
            .accessibilityLabel(needsAttention ? "Settings. A tool needs a step" : "Settings")
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(QuietButtonStyle())
                .keyboardShortcut("q")
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

/// Whether the percents show the share used or the share left.
private struct PercentSwitch: View {
    let preferences: Preferences

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PercentShown.allCases, id: \.self) { option in
                let isOn = option == preferences.percentShown
                Button(option.rawValue.capitalized) { preferences.percentShown = option }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Theme.ink : Theme.tertiaryInk)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(isOn ? Theme.card : .clear, in: .capsule)
                    .contentShape(.capsule)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.sunken, in: .capsule)
        .help("Show the share of each limit used or left")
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
                    .foregroundStyle(status.severity == .major ? Theme.critical : Theme.warn)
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
    let nearLimitPercent: Double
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
                if let plan = account.plan {
                    Text(plan).font(.system(size: 11)).foregroundStyle(Theme.tertiaryInk).fixedSize()
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 22)
            .padding(.bottom, 2)
            ForEach(groups.ungrouped) { limit($0, label: $0.label) }
            ForEach(groups.groups, id: \.model) { group in
                if group.windows.allSatisfy({ $0.isUnused(at: now) }) {
                    Caption(text: "\(group.model) · not used yet").lineLimit(1).truncationMode(.middle).padding(.top, 6)
                } else {
                    Caption(text: group.model).lineLimit(1).truncationMode(.middle).padding(.top, 6)
                    ForEach(group.windows) { limit($0, label: $0.period) }
                }
            }
            if let resets = account.freeResets.flatMap({ TimeText.freeResets($0, now: now) }) {
                Caption(text: resets).padding(.top, 4)
            }
            if let extra = account.extraUsagePercent {
                Caption(text: "Extra usage: \(Int(extra.rounded()))% of this month's budget spent").padding(.top, 4)
            }
            if isStale {
                Caption(text: "Last read \(account.checkedAt.formatted(date: .omitted, time: .shortened))").padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func limit(_ window: UsageWindow, label: String) -> some View {
        LimitRow(
            window: window, label: label, pace: window.pace(at: now, measuredAt: account.checkedAt), percentShown: percentShown,
            nearLimitPercent: nearLimitPercent, now: now)
    }
}

/// A limit's label, bar, percent and reset time, with when it runs out under it.
private struct LimitRow: View {
    let window: UsageWindow
    let label: String
    let pace: Pace?
    let percentShown: PercentShown
    let nearLimitPercent: Double
    let now: Date

    private static let labelWidth: CGFloat = 70
    /// Wide enough for "100%".
    private static let percentWidth: CGFloat = 38
    private static let spacing: CGFloat = 8
    /// The pace tick hides this early in a window, where it would read as the bar's end.
    private static let tickStart = 0.03

    var body: some View {
        let percent = window.percent(at: now)
        let color = color(percent)
        let isUnused = Int(percent.rounded()) == 0
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Self.spacing) {
                Text(label)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.secondaryInk)
                    .frame(width: Self.labelWidth, alignment: .leading)
                Bar(fraction: percentShown.fraction(percent), tick: tick(percent), color: color ?? Theme.fill)
                Text("\(Int(percentShown.value(percent).rounded()))%")
                    .fontWeight(isUnused ? .regular : .semibold)
                    .foregroundStyle(color ?? (isUnused ? Theme.tertiaryInk : Theme.ink))
                    .frame(width: Self.percentWidth, alignment: .trailing)
                ZStack(alignment: .trailing) {
                    // The longest reset text sizes the column, so every row lines up.
                    ForEach(TimeText.resetSamples, id: \.self) { Text($0).hidden() }
                    Text(window.resetsAt.map { $0 > now ? TimeText.reset($0, now: now) : "" } ?? "")
                        .foregroundStyle(Theme.tertiaryInk)
                }
                .accessibilityElement(children: .combine)
            }
            if let runsOutAt = pace?.runsOutAt {
                Text("Runs out \(TimeText.reset(runsOutAt, now: now))")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warn)
                    .padding(.leading, Self.labelWidth + Self.spacing)
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .padding(.top, 5)
        .help(help(percent))
    }

    /// Red once used up, amber when near the limit or running out before the reset, else nil.
    private func color(_ percent: Double) -> Color? {
        if percent >= 100 { return Theme.critical }
        return percent >= nearLimitPercent || pace?.runsOutAt != nil ? Theme.warn : nil
    }

    /// Where an even pace would put the fill, shown only with use and once
    /// the window is under way. It means the opposite with the share left,
    /// so it shows only with the share used.
    private func tick(_ percent: Double) -> Double? {
        guard percentShown == .used, percent > 0, let elapsed = pace?.elapsed, elapsed >= Self.tickStart else { return nil }
        return elapsed
    }

    /// "38% of the 5-hour session gone, 25% used".
    private func help(_ percent: Double) -> String {
        let used = "\(Int(percent.rounded()))%"
        guard let elapsed = pace?.elapsed else { return "\(used) of the \(window.longPhrase) used" }
        return "\(Int((elapsed * 100).rounded()))% of the \(window.longPhrase) gone, \(used) used"
    }
}

/// A thin bar with an optional tick where an even pace would put the fill,
/// cut out of the fill so it shows on either side of it.
private struct Bar: View {
    let fraction: Double
    let tick: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(color)
                .frame(width: geometry.size.width * min(max(fraction, 0), 1))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.track, in: .capsule)
                .overlay(alignment: .leading) {
                    if let tick {
                        ZStack {
                            Capsule().fill(Theme.card).frame(width: 3.5, height: 11)
                            Capsule().fill(Theme.ink).frame(width: 1.5, height: 9)
                        }
                        .offset(x: geometry.size.width * tick - 1.75)
                    }
                }
        }
        .frame(height: 5)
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
