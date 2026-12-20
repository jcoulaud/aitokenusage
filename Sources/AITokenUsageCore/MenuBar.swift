import Foundation

package enum MenuBarLayout: String, Sendable {
    case single, tool, account
}

/// The identity stays with a tool or account as its readings change.
package struct MenuBarItem: Identifiable, Sendable {
    package enum ID: Hashable, Sendable {
        case single
        case tool(Provider)
        case account(AccountUsage.ID)
    }

    package let id: ID
    package let gauges: [AccountGauge]
    package var tag: String?
}

extension Array where Element == AccountUsage {
    package func menuBarItems(
        at date: Date, layout: MenuBarLayout, pinned: AccountUsage.ID? = nil, hiddenTools: Set<Provider> = [], hiddenAccounts: Set<AccountUsage.ID> = []
    ) -> [MenuBarItem] {
        let ranked = gauges(at: date, pinned: layout == .single ? pinned : nil)
        let fallback = MenuBarItem(id: .single, gauges: [])
        let items: [MenuBarItem]
        switch layout {
        case .single:
            return [MenuBarItem(id: .single, gauges: [AccountGauge](ranked.prefix(2)))]
        case .tool:
            items = Provider.allCases.compactMap { provider in
                guard !hiddenTools.contains(provider), let gauge = ranked.first(where: { $0.account.provider == provider }) else { return nil }
                return MenuBarItem(id: .tool(provider), gauges: [gauge])
            }
        case .account:
            let groups = Dictionary(grouping: self, by: \.provider)
            let labels = groups.values.flatMap { group -> [(String, String)] in
                guard group.count > 1 else { return [] }
                // Use the same privacy-safe names as the stacked percentages.
                let tags = group.tags
                let initials = tags.map { String($0.prefix(1)) }
                let counts = Dictionary(grouping: initials, by: { $0 })
                return group.indices.map { i in
                    (group[i].id, counts[initials[i]]?.count == 1 ? initials[i] : tags[i])
                }
            }
            let tags = Dictionary(labels, uniquingKeysWith: { first, _ in first })
            items = compactMap { account in
                guard !hiddenAccounts.contains(account.id), let gauge = ranked.first(where: { $0.account.id == account.id }) else { return nil }
                return MenuBarItem(id: .account(account.id), gauges: [gauge], tag: tags[account.id])
            }
        }
        // Keep Settings reachable if the only selected account disappears.
        return items.isEmpty ? [fallback] : items
    }
}

/// Settings and the status items draw the same template, including warning signs.
package struct MenuBarDisplay: Identifiable, Equatable {
    package let id: MenuBarItem.ID
    package let provider: Provider?
    package let lines: [String]
    package let outer: Double
    package let inner: Double
    package let hasOutage: Bool
    package let needsAttention: Bool
    package let percentUsed: Double?
    package let summary: String
    package let ticks: Bool
}

/// One click target in the menu bar. Only account buttons open a specific account.
package struct MenuBarButton: Identifiable, Equatable {
    package enum ID: Hashable {
        case shared
        case account(AccountUsage.ID)
    }

    package let displays: [MenuBarDisplay]
    package var id: ID { focus.map(ID.account) ?? .shared }

    package var focus: AccountUsage.ID? {
        if case .account(let account) = displays.first?.id { return account }
        return nil
    }

    package var summary: String { displays.map(\.summary).filter { !$0.isEmpty }.joined(separator: "\n") }
    package var ticks: Bool { displays.contains(where: \.ticks) }
}

extension Array where Element == MenuBarDisplay {
    package var buttons: [MenuBarButton] {
        if case .tool = first?.id { return [MenuBarButton(displays: self)] }
        return map { MenuBarButton(displays: [$0]) }
    }
}

extension Array where Element == AccountUsage {
    package func menuBarDisplays(
        at now: Date, layout: MenuBarLayout, pinned: AccountUsage.ID? = nil, hiddenTools: Set<Provider> = [], hiddenAccounts: Set<AccountUsage.ID> = [],
        lineCount: Int = 1, showsToolIcon: Bool = false, percentShown: PercentShown = .used, hidesEmails: Bool = false,
        stale: [AccountUsage.ID: String] = [:], visibleOutages: [ServiceStatus] = [], attentionTools: [Provider] = [], availableUpdate: String? = nil
    ) -> [MenuBarDisplay] {
        let items = menuBarItems(at: now, layout: layout, pinned: pinned, hiddenTools: hiddenTools, hiddenAccounts: hiddenAccounts)
        let represented = Set(items.compactMap { $0.gauges.first?.account.provider })
        let labels = lineCount > 1 && layout == .single ? Dictionary(zip(map(\.id), tags)) { first, _ in first } : [:]
        return items.enumerated().map { index, item in
            let single = item.id == .single
            let count = Swift.max(0, lineCount)
            let told = [AccountGauge](item.gauges.prefix(Swift.max(1, count)))
            let first = told.first?.account
            let provider = single && !showsToolIcon ? nil : first?.provider
            let rings = first?.rings(at: now, shown: percentShown) ?? (0, 0)
            let uncertain = Set(
                told.compactMap { gauge in
                    gauge.account.freshnessNote(at: now, stale: stale[gauge.account.id] != nil) == nil ? nil : gauge.account.id
                })
            var lines = told.prefix(count).map { gauge in
                let tag = told.count > 1 ? labels[gauge.account.id] : item.tag
                return (tag.map { "\($0) " } ?? "") + (uncertain.contains(gauge.account.id) ? "≈" : "")
                    + gauge.menuBarText(at: now, shown: percentShown, includeModel: provider == nil)
            }
            if count == 0, let tag = item.tag { lines = [tag] }
            // A signed-out or hidden tool has no item to carry its warning.
            func reports(_ tool: Provider) -> Bool {
                single || provider == tool || (index == 0 && !represented.contains(tool))
            }
            let outages = visibleOutages.filter { reports($0.provider) }
            let attention = attentionTools.filter(reports).map(\.displayName)
            let update = index == 0 ? availableUpdate : nil
            return MenuBarDisplay(
                id: item.id, provider: provider, lines: lines, outer: rings.0, inner: rings.1,
                hasOutage: outages.contains { $0.severity != .unknown }, needsAttention: !uncertain.isEmpty || !attention.isEmpty || update != nil,
                percentUsed: told.map(\.percent).max(),
                summary: tooltip(
                    of: told, at: now, percentShown: percentShown, hidesEmails: hidesEmails, stale: stale, outages: outages, attention: attention,
                    update: update),
                ticks: !uncertain.isEmpty || told.contains { $0.backAt(now) != nil })
        }
    }

    private func tooltip(
        of gauges: [AccountGauge], at now: Date, percentShown: PercentShown, hidesEmails: Bool, stale: [AccountUsage.ID: String],
        outages: [ServiceStatus], attention: [String], update: String?
    ) -> String {
        let limits = gauges.map { gauge in
            let name = gauge.account.nameWithTool(hidingEmail: hidesEmails)
            let note = gauge.account.freshnessNote(at: now, stale: stale[gauge.account.id] != nil).map { ". \($0)" } ?? ""
            let limit = "\(name), \(gauge.window.phrase)"
            if let back = gauge.backAt(now) { return "\(limit) used up, back in \(TimeText.countdown(back, now: now))\(note)" }
            return "\(limit) \(percentShown.text(gauge.percent)) \(percentShown.rawValue)\(note)"
        }
        let reports = outages.map { "\($0.provider.displayName): \($0.summary)" }
        let step = attention.isEmpty ? nil : "\(attention.formatted(.list(type: .and))) \(attention.count == 1 ? "needs" : "need") a step in Settings"
        let version = update.map { "Version \($0) is available" }
        return (limits + reports + [step, version].compactMap(\.self)).joined(separator: ". ")
    }
}
