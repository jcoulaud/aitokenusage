import AITokenUsageCore
import SwiftUI

/// The popover under the menu bar item: every account's limits in one tile.
struct PopoverView: View {
    let model: AppModel
    /// The height of the screen the popover opens on.
    let screen: PopoverScreen
    let openSettings: () -> Void
    let showUpdate: () -> Void
    /// The accounts showing their limits while each account shows as one line.
    @State private var expanded: Set<AccountUsage.ID> = []

    /// How often the times and percents catch up with the clock.
    private static let tick: TimeInterval = 30
    /// The screen height the popover leaves for the menu bar and its own edges.
    private static let screenMargin: CGFloat = 160

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.tick)) { timeline in
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .vertical) {
                    content(now: timeline.date)
                    ScrollView { content(now: timeline.date) }
                }
                .frame(maxHeight: max(100, screen.height - Self.screenMargin))
                footer(now: timeline.date)
            }
            .padding(16)
            .frame(width: 372)
            .background(Theme.background)
        }
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.visibleOutages, id: \.provider) { OutageTile(status: $0) }
            accounts(now: now)
            if needsAttention {
                Tile(vertical: 10) {
                    VStack(alignment: .leading, spacing: 8) { ToolsView(model: model, tools: model.toolsNeedingAttention, showsSwitches: false) }
                }
            }
            if let version = model.availableUpdate { UpdateTile(version: version, show: showUpdate) }
        }
    }

    private var needsAttention: Bool { !model.toolsNeedingAttention.isEmpty }

    @ViewBuilder private func accounts(now: Date) -> some View {
        if model.accounts.isEmpty {
            Tile {
                VStack(alignment: .leading, spacing: 6) {
                    Text(emptyText)
                    if model.lastAttempt != nil, !needsAttention {
                        Button("Open Settings", action: openSettings).buttonStyle(.link)
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            accountList(now: now)
        }
    }

    /// The accounts with a limit near or at its end, or running out, first; the rest in their usual order.
    private func accountList(now: Date) -> some View {
        let nearLimit = Double(model.preferences.nearLimitPercent)
        let accounts =
            model.accounts.filter { $0.needsCare(at: now, nearLimit: nearLimit) } + model.accounts.filter { !$0.needsCare(at: now, nearLimit: nearLimit) }
        let labelWidth = Self.labelWidth(model.accounts)
        let isCompact = model.preferences.compactPopover
        let fresh = model.accounts.filter { model.stale[$0.id] == nil }
        return Tile(vertical: 2) {
            ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                if index > 0 { Theme.line.frame(height: 1) }
                let actions = actions(for: account)
                // While a limit is used up, the account to use meanwhile.
                let room = account.windows.contains { $0.model == nil && $0.percent(at: now) >= 100 } ? fresh.withMostRoom(besides: account, at: now) : nil
                AccountSection(
                    account: account, name: account.shownName(hidingEmail: model.preferences.hidesEmails), staleReason: model.stale[account.id],
                    isPinned: account.id == model.preferences.pinnedAccountID, percentShown: model.preferences.percentShown,
                    resetTimes: model.preferences.resetTimes, nearLimitPercent: nearLimit, labelWidth: labelWidth,
                    room: room.map { gauge in
                        let hide = model.preferences.hidesEmails
                        let name =
                            gauge.account.provider == account.provider
                            ? gauge.account.shownName(hidingEmail: hide) : gauge.account.nameWithTool(hidingEmail: hide)
                        return UsageAlert.roomText(gauge, name: name)
                    },
                    isCollapsed: isCompact && !expanded.contains(account.id),
                    toggle: isCompact ? { expanded.formSymmetricDifference([account.id]) } : nil, actions: actions, now: now
                )
                .contextMenu { ForEach(actions) { Button($0.title, action: $0.perform) } }
            }
        }
    }

    /// What the person can do with an account, from its menu.
    private func actions(for account: AccountUsage) -> [AccountAction] {
        let preferences = model.preferences
        let isPinned = account.id == preferences.pinnedAccountID
        var actions = [
            AccountAction(id: .pin, title: isPinned ? "Unpin from Menu Bar" : "Pin to Menu Bar") { preferences.pinnedAccountID = isPinned ? nil : account.id },
            AccountAction(id: .copy, title: "Copy Limits") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    account.summary(at: .now, shown: preferences.percentShown, hidingEmail: preferences.hidesEmails, stale: model.stale[account.id] != nil),
                    forType: .string)
            },
        ]
        if account.provider.hasConfigFolders, let folder = model.folders(of: account).first {
            actions.append(AccountAction(id: .openFolder, title: "Open Config Folder") { NSWorkspace.shared.open(folder.url) })
            actions.append(AccountAction(id: .hide, title: "Hide Account") { model.hide(account) })
        }
        return actions
    }

    /// The width of the longest limit label, so every bar starts at one
    /// place and is as long as the labels allow.
    private static func labelWidth(_ accounts: [AccountUsage]) -> CGFloat {
        let labels = accounts.flatMap { account in
            let groups = account.windowGroups
            return groups.ungrouped.map(\.label) + groups.groups.flatMap { $0.windows.map(\.period) }
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: LimitRow.fontSize, weight: .regular)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(max(ceil(widest) + 2, 40), 110)
    }

    private var emptyText: String {
        if model.lastAttempt == nil { return "Reading your accounts…" }
        if model.tools.allSatisfy({ $0.state == .off }) { return "All tools are off. Turn one on in Settings › Tools." }
        if needsAttention { return "No limits to show yet. Each tool below needs a step first." }
        if model.tools.contains(where: { $0.state == .pending }) { return "New accounts will appear on the next refresh." }
        if model.tools.contains(where: { $0.state == .noPlan }) { return "This Codex API key has no plan limits. You can turn off Codex in Settings › Tools." }
        if model.tools.contains(where: { $0.state == .hidden }) { return "Every account is hidden. Show one again in Settings › Tools." }
        let names = Provider.allCases.map(\.displayName).formatted(.list(type: .and))
        return "No AI tool found. AI Token Usage shows the limits of \(names) once one is installed."
    }

    private func refreshText(now: Date) -> String {
        if model.isRefreshing { return "Updating…" }
        if !model.stale.isEmpty || model.tools.contains(where: \.hasFailure) { return "Refresh incomplete" }
        return model.lastRefresh.map { "Updated \(TimeText.ago($0, now: now))" } ?? "Refresh"
    }

    /// The time of the last reading, which reads again when clicked, and Settings.
    private func footer(now: Date) -> some View {
        HStack(spacing: 14) {
            Button(action: model.refreshNow) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                        .symbolEffect(.pulse, isActive: model.isRefreshing)
                    Text(refreshText(now: now))
                }
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.isRefreshing)
            .keyboardShortcut("r")
            .help("Refresh now")
            Spacer()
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
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        // Quit is in the item's right-click menu; its shortcut works here too.
        .background {
            Button("Quit AI Token Usage") { NSApp.terminate(nil) }.keyboardShortcut("q").opacity(0).frame(width: 0, height: 0)
                .allowsHitTesting(false).focusable(false).accessibilityHidden(true)
        }
    }
}

/// The height of the screen under the menu bar item, set before the popover opens.
@MainActor
@Observable
final class PopoverScreen {
    var height: CGFloat = 800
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
                Image(systemName: status.severity == .unknown ? "questionmark.circle" : "exclamationmark.triangle.fill")
                    .foregroundStyle(status.severity == .unknown ? Theme.tertiaryInk : status.severity == .major ? Theme.critical : Theme.warn)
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

/// The update a scheduled check found, and a button that opens it.
private struct UpdateTile: View {
    let version: String
    let show: () -> Void

    var body: some View {
        Tile(vertical: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.ink)
                Text("Version \(version) is available").foregroundStyle(Theme.secondaryInk)
                Spacer()
                Button("Update…", action: show).buttonStyle(.link).foregroundStyle(Theme.ink)
            }
            .font(.system(size: 12))
        }
    }
}

/// A command of an account's menu.
private struct AccountAction: Identifiable {
    enum Kind { case pin, copy, openFolder, hide }

    let id: Kind
    let title: String
    let perform: () -> Void
}

/// One account: its logo, name and plan, then a row for each limit.
private struct AccountSection: View {
    let account: AccountUsage
    /// The email, or the folder's name while emails are hidden.
    let name: String
    /// Why the last refresh failed, when the account shows an older reading.
    let staleReason: String?
    /// True for the account the menu bar shows first.
    let isPinned: Bool
    let percentShown: PercentShown
    let resetTimes: ResetTimes
    let nearLimitPercent: Double
    let labelWidth: CGFloat
    /// The account with room to use instead, while this one is used up.
    let room: String?
    /// True when only the account's line shows, with its fullest limit.
    let isCollapsed: Bool
    /// Shows or hides the limits; nil unless each account shows as one line.
    let toggle: (() -> Void)?
    let actions: [AccountAction]
    let now: Date
    private var freshness: String? {
        guard let note = account.freshnessNote(at: now, stale: staleReason != nil) else { return nil }
        return note + (staleReason.map { " · \($0)" } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                // The Menu stays out of the click that shows or hides the limits.
                if let toggle {
                    Button(action: toggle) { title.contentShape(.rect) }.buttonStyle(.plain)
                } else {
                    title
                }
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiaryInk)
                        .help("Shown first in the menu bar")
                        .accessibilityLabel("Pinned to the menu bar")
                }
                // Keep account actions visible for keyboard users.
                Menu {
                    ForEach(actions) { Button($0.title, action: $0.perform) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 13)).foregroundStyle(Theme.tertiaryInk)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Account actions")
                // VoiceOver reaches the same commands as actions of the whole account.
                .accessibilityHidden(true)
                if let toggle {
                    Button(action: toggle) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryInk)
                            .frame(width: 10, height: 22)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 22)
            .padding(.bottom, isCollapsed ? 0 : 2)
            if !isCollapsed { limits }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if let toggle { Button(isCollapsed ? "Show Limits" : "Hide Limits", action: toggle) }
            ForEach(actions) { Button($0.title, action: $0.perform) }
        }
    }

    /// The logo, name and plan, or the fullest limit while only this line shows.
    private var title: some View {
        HStack(spacing: 8) {
            ProviderMark(provider: account.provider)
            Text(name)
                .accessibilityLabel(account.nameWithTool(hidingEmail: !name.contains("@")))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            // One line leaves the room to the name; the plan shows with the limits.
            if !isCollapsed, let plan = account.plan {
                Text(plan).font(.system(size: 11)).foregroundStyle(Theme.tertiaryInk).fixedSize()
            }
            Spacer(minLength: 0)
            if isCollapsed, let gauge = [account].gauges(at: now).first {
                if let freshness {
                    Image(systemName: "clock.badge.exclamationmark")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryInk)
                        .help(freshness)
                        .accessibilityLabel(freshness)
                }
                Text("\(gauge.window.label) \(percentShown.text(gauge.percent))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(color(of: gauge.window) ?? Theme.secondaryInk)
                    .fixedSize()
            }
        }
    }

    /// A row for each limit, then what else the account tells.
    @ViewBuilder private var limits: some View {
        let groups = account.windowGroups
        Group {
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
            if let extra = account.extraUsage {
                Caption(text: extra.text()).padding(.top, 4)
            }
            if let room {
                Caption(text: room).lineLimit(1).truncationMode(.middle).padding(.top, 4)
            }
            if let freshness {
                Caption(text: freshness)
                    .lineLimit(2)
                    .padding(.top, 4)
                    .help("Read at \(account.checkedAt.formatted(date: .abbreviated, time: .shortened))")
            }
        }
    }

    /// Red once used up, amber when near the limit or running out before the reset, else nil.
    private func color(of window: UsageWindow) -> Color? {
        switch window.level(at: now, measuredAt: account.checkedAt, nearLimit: nearLimitPercent) {
        case .critical: Theme.critical
        case .warn: Theme.warn
        case .normal: nil
        }
    }

    private func limit(_ window: UsageWindow, label: String) -> some View {
        LimitRow(
            window: window, label: label, pace: window.pace(at: now, measuredAt: account.checkedAt), color: color(of: window), percentShown: percentShown,
            resetTimes: resetTimes, labelWidth: labelWidth, now: now)
    }
}

/// A limit's label, bar, percent and reset time, with when it runs out under it.
private struct LimitRow: View {
    let window: UsageWindow
    let label: String
    let pace: Pace?
    /// Red once used up, amber when near the limit or running out before the reset, else nil.
    let color: Color?
    let percentShown: PercentShown
    let resetTimes: ResetTimes
    let labelWidth: CGFloat
    let now: Date

    static let fontSize: CGFloat = 12
    /// Wide enough for "100%".
    private static let percentWidth: CGFloat = 38
    private static let spacing: CGFloat = 8
    /// The pace tick hides this close to a window's start or end, where it would read as an end of the bar.
    private static let tickStart = 0.03

    var body: some View {
        let percent = window.percent(at: now)
        let isUnused = percent == 0
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Self.spacing) {
                Text(label)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.secondaryInk)
                    .frame(width: labelWidth, alignment: .leading)
                Bar(fraction: percentShown.fraction(percent), tick: tick(percent), color: color ?? Theme.fill)
                Text(percentShown.text(percent))
                    .fontWeight(isUnused ? .regular : .semibold)
                    .foregroundStyle(color ?? (isUnused ? Theme.tertiaryInk : Theme.ink))
                    .frame(width: Self.percentWidth, alignment: .trailing)
                ZStack(alignment: .trailing) {
                    // The longest reset text sizes the column, so every row lines up.
                    ForEach(TimeText.resetSamples, id: \.self) { Text($0).hidden() }
                    // The note under a used-up limit already tells its reset.
                    Text(window.resetsAt.map { $0 > now && percent < 100 ? resetTimes.text($0, now: now) : "" } ?? "")
                        .foregroundStyle(Theme.tertiaryInk)
                }
                .accessibilityElement(children: .combine)
            }
            if let note = note(percent) {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(color ?? Theme.warn)
                    .padding(.leading, labelWidth + Self.spacing)
            }
        }
        .font(.system(size: Self.fontSize).monospacedDigit())
        .lineLimit(1)
        .padding(.top, 5)
        .help(help(percent))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([help(percent), note(percent)].compactMap(\.self).joined(separator: " "))
    }

    /// Under a used-up limit, when it comes back; under one running out
    /// before its reset, when it runs out.
    private func note(_ percent: Double) -> String? {
        let isClock = resetTimes == .clock
        if percent >= 100, let resetsAt = window.resetsAt, resetsAt > now {
            return isClock ? "Used up until \(TimeText.reset(resetsAt, now: now))" : "Back in \(TimeText.countdown(resetsAt, now: now))"
        }
        return pace?.runsOutAt.map { "At this pace, runs out \(isClock ? TimeText.reset($0, now: now) : "in \(TimeText.countdown($0, now: now))")" }
    }

    /// Where an even pace would put the fill, shown only with use and once
    /// the window is under way: the share gone by with the share used, the
    /// share still to come with the share left.
    private func tick(_ percent: Double) -> Double? {
        guard percent > 0, let elapsed = pace?.elapsed, elapsed >= Self.tickStart, elapsed <= 1 - Self.tickStart else { return nil }
        return percentShown == .used ? elapsed : 1 - elapsed
    }

    /// The use, what the tick marks, then the reset both as a time and as a
    /// countdown: "38% of the 5-hour session has passed, 25% used. The tick
    /// marks the time passed. Resets 23:59, in 2h 41m."
    private func help(_ percent: Double) -> String {
        let amount = percentShown.text(percent)
        let time = percentShown == .used ? "passed" : "remaining"
        let tickNote = tick(percent) == nil ? "" : ". The tick marks the time \(time)"
        let use =
            "\(window.longPhrase), \(amount) \(percentShown.rawValue)"
            + (pace.map {
                ". \(percentShown.text($0.elapsed * 100)) of the time \(time)\(tickNote)"
            } ?? "")
        guard let resetsAt = window.resetsAt, resetsAt > now else { return use }
        return "\(use). Resets \(TimeText.reset(resetsAt, now: now)), in \(TimeText.countdown(resetsAt, now: now))."
    }
}

/// A thin bar with an optional tick where an even pace would put the fill,
/// cut out of the fill so it shows on either side of it.
private struct Bar: View {
    let fraction: Double
    let tick: Double?
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            // The track clips the fill, so a sliver of use stays as thin as the bar.
            ZStack(alignment: .leading) {
                Theme.track
                Capsule().fill(color).frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
            .clipShape(.capsule)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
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
