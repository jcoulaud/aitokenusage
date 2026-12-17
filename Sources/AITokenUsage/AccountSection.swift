import AITokenUsageCore
import SwiftUI

/// A command of an account's menu.
struct AccountAction: Identifiable {
    enum Kind { case pin, copy, openFolder, hide }

    let id: Kind
    let title: String
    let perform: () -> Void
}

/// One account: its name and plan, then a row for each limit.
struct AccountSection: View {
    let account: AccountUsage
    /// The email, or the folder's name while emails are hidden.
    let name: String
    /// Why the last refresh failed, when the account shows an older reading.
    let staleReason: String?
    /// True for the account the menu bar shows first.
    let isPinned: Bool
    let percentShown: PercentShown
    let resetTimes: ResetTimes
    let showsPaceNotes: Bool
    let showsUsedUpNotes: Bool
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

    /// The name and plan, or the fullest limit while only this line shows.
    private var title: some View {
        HStack(spacing: 8) {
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
            resetTimes: resetTimes, showsPaceNotes: showsPaceNotes, showsUsedUpNotes: showsUsedUpNotes, labelWidth: labelWidth, now: now)
    }
}

/// A limit's label, bar, percent and reset time, with when it runs out under it.
struct LimitRow: View {
    let window: UsageWindow
    let label: String
    let pace: Pace?
    /// Red once used up, amber when near the limit or running out before the reset, else nil.
    let color: Color?
    let percentShown: PercentShown
    let resetTimes: ResetTimes
    let showsPaceNotes: Bool
    let showsUsedUpNotes: Bool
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
        let note = note(percent)
        let showsNote = percent >= 100 ? showsUsedUpNotes : showsPaceNotes
        // A hidden note stays a hover away, as it explains the color.
        let help = [help(percent), note].compactMap(\.self).joined(separator: " ")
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
                    Text(window.resetsAt.map { $0 > now && (percent < 100 || !showsUsedUpNotes) ? resetTimes.text($0, now: now) : "" } ?? "")
                        .foregroundStyle(Theme.tertiaryInk)
                }
                .accessibilityElement(children: .combine)
            }
            if showsNote, let note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(color ?? Theme.warn)
                    .padding(.leading, labelWidth + Self.spacing)
            }
        }
        .font(.system(size: Self.fontSize).monospacedDigit())
        .lineLimit(1)
        .padding(.top, 5)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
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

private struct Caption: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.tertiaryInk)
    }
}
