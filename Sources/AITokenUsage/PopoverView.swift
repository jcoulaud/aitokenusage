import AITokenUsageCore
import SwiftUI

/// The popover under the menu bar item, with one expandable card per tool.
struct PopoverView: View {
    let model: AppModel
    /// The height of the screen the popover opens on.
    let screen: PopoverScreen
    let openSettings: () -> Void
    let showUpdate: () -> Void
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
    @ViewBuilder private func accountList(now: Date) -> some View {
        let nearLimit = Double(model.preferences.nearLimitPercent)
        let visible = model.accounts
        let accounts = visible.filter { $0.needsCare(at: now, nearLimit: nearLimit) } + visible.filter { !$0.needsCare(at: now, nearLimit: nearLimit) }
        let labelWidth = Self.labelWidth(visible)
        let groups = accounts.byProvider(at: now, stale: model.stale)
        ForEach(groups.sorted { $0.provider == screen.provider && $1.provider != screen.provider }) { group in
            let isOpen = screen.expandedProviders.contains(group.provider)
            // A tool with one account opens straight to its limits.
            let isCompact = model.preferences.compactPopover && group.accounts.count > 1
            Tile(vertical: 2) {
                Button {
                    screen.expandedProviders.formSymmetricDifference([group.provider])
                } label: {
                    ProviderHeader(
                        group: group, isOpen: isOpen, shown: model.preferences.percentShown, nearLimit: nearLimit,
                        resetTimes: model.preferences.resetTimes, now: now)
                }
                .buttonStyle(.plain)
                .help(group.help)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .accessibilityHint(isOpen ? "Hide accounts" : "Show accounts")
                if isOpen {
                    ForEach(group.accounts.sorted { $0.id == screen.accountID && $1.id != screen.accountID }) { account in
                        Theme.line.frame(height: 1)
                        let actions = actions(for: account)
                        AccountSection(
                            account: account, name: account.shownName(hidingEmail: model.preferences.hidesEmails), staleReason: model.stale[account.id],
                            isPinned: model.preferences.menuBarLayout == .single && account.id == model.preferences.pinnedAccountID,
                            percentShown: model.preferences.percentShown,
                            resetTimes: model.preferences.resetTimes, showsPaceNotes: model.preferences.showsPaceNotes,
                            showsUsedUpNotes: model.preferences.showsUsedUpNotes, nearLimitPercent: nearLimit, labelWidth: labelWidth,
                            isCollapsed: isCompact && !screen.expanded.contains(account.id),
                            toggle: isCompact ? { screen.expanded.formSymmetricDifference([account.id]) } : nil, actions: actions, now: now
                        )
                        .contextMenu { ForEach(actions) { Button($0.title, action: $0.perform) } }
                    }
                }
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
        if preferences.menuBarLayout != .single { actions.removeAll { $0.id == .pin } }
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
        if let noPlan = model.tools.first(where: { $0.state == .noPlan }) {
            return noPlan.provider == .codex
                ? "This Codex API key has no plan limits. You can turn off Codex in Settings › Tools."
                : "\(noPlan.provider.displayName) uses a login without plan limits. You can turn off \(noPlan.provider.displayName) in Settings › Tools."
        }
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

/// The available height and the tool or account to open under the clicked icon.
@MainActor
@Observable
final class PopoverScreen {
    var height: CGFloat = 800
    var expandedProviders: Set<Provider> = []
    var expanded: Set<AccountUsage.ID> = []
    var provider: Provider?
    var accountID: AccountUsage.ID?

    func focus(_ id: MenuBarItem.ID, accounts: [AccountUsage]) {
        accountID = nil
        switch id {
        case .single:
            provider = nil
            return
        case .tool(let tool):
            provider = tool
        case .account(let key):
            accountID = key
            provider = accounts.first { $0.id == key }?.provider
        }
        if let provider { expandedProviders = [provider] }
        expanded = accountID.map { [$0] } ?? []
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

/// The whole header toggles the account list, including the bar and caption.
private struct ProviderHeader: View {
    let group: ProviderUsage
    let isOpen: Bool
    let shown: PercentShown
    let nearLimit: Double
    let resetTimes: ResetTimes
    let now: Date

    private var warningColor: Color? {
        guard group.usedPercent != nil else { return Theme.tertiaryInk }
        switch group.level(at: now, nearLimit: nearLimit) {
        case .critical: return Theme.critical
        case .warn: return Theme.warn
        case .normal: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProviderMark(provider: group.provider)
                Text(group.provider.displayName)
                Spacer(minLength: 0)
                Text(group.amount(shown: shown))
                    .foregroundStyle(warningColor ?? Theme.ink)
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryInk)
                    .frame(width: 11)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(Theme.ink)
            if let used = group.usedPercent {
                Bar(fraction: shown.fraction(used), tick: nil, color: warningColor ?? Theme.available)
            } else {
                Capsule().strokeBorder(Theme.tertiaryInk, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(height: 5)
            }
            HStack(spacing: 6) {
                Text(group.status)
                Spacer(minLength: 0)
                if let resets = group.resetText(at: now, countdown: resetTimes == .countdown) { Text(resets).fixedSize() }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Theme.secondaryInk)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct OutageTile: View {
    let status: ServiceStatus

    var body: some View {
        let message = "\(status.provider.displayName): \(status.summary)"
        Tile(vertical: 10) {
            HStack(spacing: 6) {
                Image(systemName: status.severity == .unknown ? "questionmark.circle" : "exclamationmark.triangle.fill")
                    .foregroundStyle(status.severity == .unknown ? Theme.tertiaryInk : status.severity == .major ? Theme.critical : Theme.warn)
                Text(message)
                    .foregroundStyle(Theme.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                    .help(message)
                Spacer(minLength: 4)
                Link("Status ↗", destination: status.page)
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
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
                Text("Version \(version) is available")
                    .foregroundStyle(Theme.secondaryInk)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Button("Update…", action: show)
                    .buttonStyle(.link)
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
            }
            .font(.system(size: 12))
        }
    }
}

/// A thin bar with an optional tick where an even pace would put the fill,
/// cut out of the fill so it shows on either side of it.
struct Bar: View {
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
