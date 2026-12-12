import Foundation

/// The notification choices in effect when an alert is about to be sent.
package struct AlertSettings: Equatable, Sendable {
    package var nearLimit: Bool
    package var reset: Bool
    package var extraUsage: Bool
    package var pace: Bool
    package var unused: Bool
    package var freeResets: Bool
    package var percent: Double
    package var scope: UsageAlert.Scope
    package var hoursBeforeReset: Double
    package var maxUsedPercent: Double

    package init(
        nearLimit: Bool, reset: Bool, extraUsage: Bool, pace: Bool, unused: Bool, freeResets: Bool, percent: Double,
        scope: UsageAlert.Scope, hoursBeforeReset: Double, maxUsedPercent: Double
    ) {
        self.nearLimit = nearLimit
        self.reset = reset
        self.extraUsage = extraUsage
        self.pace = pace
        self.unused = unused
        self.freeResets = freeResets
        self.percent = percent
        self.scope = scope
        self.hoursBeforeReset = hoursBeforeReset
        self.maxUsedPercent = maxUsedPercent
    }
}

extension UsageAlert {
    /// Returns unsent alerts for successful readings and updates the remembered deadlines without claiming delivery.
    package static func due(
        previous: [AccountUsage], fresh: [AccountUsage], others: [AccountUsage], at now: Date, settings: AlertSettings, sent: inout [String: Date]
    ) -> [UsageAlert] {
        reconcile(fresh, previous: previous, at: now, threshold: settings.percent, sent: &sent)
        var alerts: [UsageAlert] = []
        if settings.nearLimit {
            alerts += nearLimit(for: fresh, at: now, percent: settings.percent, scope: settings.scope, others: others)
        }
        if settings.reset {
            alerts += reset(previous: previous, fresh: fresh, at: now, percent: settings.percent, scope: settings.scope, warnsNearLimit: settings.nearLimit)
        }
        if settings.extraUsage { alerts += extraUsage(for: fresh, at: now, percent: settings.percent) }
        if settings.pace { alerts += fastPace(for: fresh, at: now) }
        if settings.unused {
            alerts += unused(for: fresh, at: now, hoursBeforeReset: settings.hoursBeforeReset, maxUsedPercent: settings.maxUsedPercent)
        }
        if settings.freeResets { alerts += freeResets(for: fresh, at: now, hoursBefore: settings.hoursBeforeReset) }
        var seen = Set(sent.keys)
        return alerts.filter { alert in
            guard seen.insert(alert.id).inserted else { return false }
            if alert.id.hasSuffix("|reset"), let old = sent.keys.first(where: { sameDeadline($0, alert.id) }) {
                sent[alert.id] = sent.removeValue(forKey: old)
                return false
            }
            return true
        }
    }

    /// Remembers an accepted notification and any earlier steps it replaces.
    package static func record(_ alert: UsageAlert, sent: inout [String: Date]) {
        // After a relaunch, a covered warning may be the only source of the deadline.
        let expiry = alert.expiresAt == .distantFuture ? alert.covers.compactMap { sent[$0] }.min() ?? .distantFuture : alert.expiresAt
        sent[alert.id] = expiry
        for covered in alert.covers { sent[covered] = expiry }
    }

    /// Forgets a previous login that shared this account ID.
    package static func clear(accountID: String, sent: inout [String: Date]) {
        sent = sent.filter { !$0.key.hasPrefix("\(accountID)|") }
    }

    private static func reconcile(_ fresh: [AccountUsage], previous: [AccountUsage], at now: Date, threshold: Double, sent: inout [String: Date]) {
        sent = sent.filter { key, expiry in
            // Undated warnings rearm on a drop in usage or a new dated window.
            if expiry > now || key.hasSuffix("|0|near") || key.hasSuffix("|0|full") { return true }
            return expiry.timeIntervalSince(now) > -UsageWindow.resetDrift && ["|near", "|full", "|pace", "|unused"].contains(where: key.hasSuffix)
        }
        for account in fresh {
            for window in account.windows {
                let prefix = "\(account.id)|\(window.id)|"
                for (key, expiry) in sent where key.hasPrefix(prefix) {
                    let parts = key.dropFirst(prefix.count).split(separator: "|", omittingEmptySubsequences: false)
                    guard parts.count == 2, Double(parts[0]) != nil else { continue }
                    let kind = String(parts[1])
                    guard ["near", "full", "pace", "unused"].contains(kind) else { continue }
                    let target = id(account, window, kind: kind)
                    if expiry == .distantFuture || window.resetsAt == nil {
                        guard kind == "near" || kind == "full" else { continue }
                        sent[key] = nil
                        // Moving the threshold alone does not start another window.
                        let prior = previous.first { $0.id == account.id }?.windows.first { $0.id == window.id }
                        let usageFell = prior.map { window.usedPercent < $0.usedPercent } ?? true
                        let above = window.percent(at: now) >= (kind == "full" ? 100 : threshold)
                        if above || !usageFell {
                            // A temporary omission must not erase a known expiry.
                            sent[target] = window.resetsAt ?? expiry
                        }
                    } else if key != target, let deadline = window.resetsAt, abs(deadline.timeIntervalSince(expiry)) <= UsageWindow.resetDrift {
                        sent[key] = nil
                        sent[target] = deadline
                    } else if window.resetsAt != nil && parts[0] == "0" {
                        // This was an undated reading from a different window.
                        sent[key] = nil
                    }
                }
            }
        }
    }

    private static func sameDeadline(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.split(separator: "|", omittingEmptySubsequences: false)
        let b = rhs.split(separator: "|", omittingEmptySubsequences: false)
        guard a.count >= 3, a.last == b.last, a.dropLast(2) == b.dropLast(2),
            let old = Double(a[a.count - 2]), let new = Double(b[b.count - 2])
        else { return false }
        return abs(old - new) <= UsageWindow.resetDrift
    }
}
