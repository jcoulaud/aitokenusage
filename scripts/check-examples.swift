import Foundation

private struct Example: Decodable {
    let label: String?
    let limit: String?
    let used: Double
    let pace: Int
    let resets: String
    let warn: Bool
    let runsOut: String?
    let when: String?
    let title: String?
    let body: String?
}

@main
struct CheckExamples {
    static func main() throws {
        let decoder = JSONDecoder()
        let rows = try decoder.decode([String: [Example]].self, from: Data(contentsOf: URL(fileURLWithPath: "website/src/limits.json")))
        let moments = try decoder.decode([Example].self, from: Data(contentsOf: URL(fileURLWithPath: "website/src/notifications.json")))
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = .gmt
        clock.dateFormat = "yyyy-MM-dd h:mm a"
        func date(_ day: Int, _ time: String) throws -> Date {
            guard let value = clock.date(from: "2026-12-\(day) \(time)") else { throw CocoaError(.formatting) }
            return value
        }
        let now = try date(7, "9:41 PM")
        func window(_ sample: Example, at time: Date, reset: Date) -> UsageWindow {
            let weekly = (sample.label ?? sample.limit) == "Week"
            let limit = UsageWindow(
                id: "example", kind: weekly ? .weekly : .session, model: sample.label == "Gemini" ? "Gemini" : nil,
                usedPercent: sample.used, resetsAt: reset)
            let pace = limit.pace(at: time)
            precondition(pace.map { Int(($0.elapsed * 100).rounded()) } == sample.pace, "Wrong pace for \(sample.resets)")
            precondition((limit.level(at: time, measuredAt: time, nearLimit: 80) == .warn) == sample.warn, "Wrong warning for \(sample.resets)")
            if sample.label != nil {
                let forecast = pace?.runsOutAt.map { "At this pace, runs out " + formatted($0, weekly: weekly) }
                precondition(forecast == sample.runsOut, "Wrong forecast for \(sample.resets): \(String(describing: forecast))")
            }
            return limit
        }
        func formatted(_ time: Date, weekly: Bool) -> String {
            let formatter = DateFormatter()
            formatter.locale = clock.locale
            formatter.timeZone = .gmt
            formatter.dateFormat = weekly ? "EEE h:mm a" : "h:mm a"
            return formatter.string(from: time)
        }
        let deadlines = try [
            "claude": [date(7, "11:53 PM"), date(11, "7:17 AM")],
            "codex": [date(8, "1:50 AM"), date(9, "12:05 PM")],
            "antigravity": [date(8, "12:26 AM")],
        ]
        for (provider, dates) in deadlines {
            let samples = rows[provider] ?? []
            precondition(samples.count == dates.count, "Missing rows for \(provider)")
            for (sample, reset) in zip(samples, dates) {
                let limit = window(sample, at: now, reset: reset)
                precondition(sample.resets == formatted(reset, weekly: limit.kind == .weekly))
            }
        }

        let times = try [date(7, "9:52 PM"), date(7, "11:54 PM"), date(10, "7:20 PM")]
        let resets = try [date(7, "11:53 PM"), date(8, "4:53 AM"), date(11, "7:17 AM")]
        precondition(moments.count == times.count)
        let accounts = moments.enumerated().map { index, sample in
            let time = times[index]
            let reset = resets[index]
            let limit = window(sample, at: time, reset: reset)
            precondition(sample.resets == formatted(reset, weekly: limit.kind == .weekly))
            clock.dateFormat = "EEEE, h:mm a"
            precondition(sample.when == clock.string(from: time))
            return AccountUsage(
                provider: .claude, accountID: "example", name: "work", folderName: "Claude Code · work",
                plan: "Max 5x", windows: [limit], checkedAt: time)
        }
        let alerts = [
            UsageAlert.nearLimit(for: [accounts[0]], at: times[0], percent: 80),
            UsageAlert.reset(previous: [accounts[0]], fresh: [accounts[1]], at: times[1], percent: 80),
            UsageAlert.unused(for: [accounts[2]], at: times[2], hoursBeforeReset: 12, maxUsedPercent: 50),
        ]
        let readme = try String(contentsOfFile: "README.md", encoding: .utf8)
        for (sample, result) in zip(moments, alerts) {
            precondition(result.count == 1 && sample.title == result.first?.title && sample.body == result.first?.body, "Expected \(result)")
            guard let alert = result.first, let when = sample.when else { throw CocoaError(.formatting) }
            let row = "| \(when) | \(alert.title) | \(alert.body) |"
            precondition(readme.contains(row), "Missing example in README.md: \(row)")
        }
        print("Website and README examples match the core.")
    }
}
