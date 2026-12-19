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
