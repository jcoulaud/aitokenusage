import Foundation
import Testing

@testable import AITokenUsageCore

/// Measures a refresh against fake CLIs: three Claude folders, two of them
/// signed in to one account, with a large `.claude.json` each, which the
/// fake `claude` touches as it starts; a Codex folder; and an `agy` slower
/// than the others. Run with `make bench`; it prints the median of several reads.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AITU_BENCH"] == "1"), .serialized)
final class BenchTests {
    let home: URL
    let bin: URL
    static let reads = 5
    /// The size of each `.claude.json`, which a long project history reaches.
    static let configBytes = 20 << 20

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "bench-\(UUID().uuidString)", directoryHint: .isDirectory)
        bin = home.appending(path: "bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let padding = String(repeating: "x", count: 1000)
        let projects = (0..<(Self.configBytes / 1024)).map { #""/p/\#($0)":{"note":"\#(padding)"}"# }.joined(separator: ",")
        for (folder, account) in [(".claude", "user"), (".claude-copy", "user"), (".claude-work", "other")] {
            let url = home.appending(path: folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let json = #"{"projects":{\#(projects)},"oauthAccount":{"accountUuid":"\#(account)","organizationUuid":"org"}}"#
            try Data(json.utf8).write(to: folder == ".claude" ? home.appending(path: ".claude.json") : url.appending(path: ".claude.json"))
        }
        let codex = home.appending(path: ".codex", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try Data().write(to: codex.appending(path: "config.toml"))

        try script(
            "claude",
            """
            echo claude >> "$HOME/spawns"
            dir="${CLAUDE_CONFIG_DIR:-$HOME}"
            [ "$dir" = "$HOME" ] && touch "$HOME/.claude.json" || touch "$dir/.claude.json"
            sleep 0.3
            read init; read usage
            echo '\(ClaudeProbeTests.usageLine)'
            """)
        try script(
            "codex",
            """
            echo codex >> "$HOME/spawns"
            sleep 0.2
            echo '\(CodexProbeTests.accountLine)'
            echo '\(CodexProbeTests.limitsLine)'
            """)
        let report = #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.5}]}]}}}"#
        try script(
            "agy",
            """
            echo "agy $1" >> "$HOME/spawns"
            [ "$1" = "--version" ] && { echo "agy 1.5.22"; exit 0; }
            sleep 3
            printf '%s' '\(report)'
            """)
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private func script(_ name: String, _ body: String) throws {
        let file = bin.appending(path: name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func reader() -> UsageReader {
        UsageReader(
            context: ProbeContext(
                home: home, searchPath: [bin, URL(filePath: "/bin"), URL(filePath: "/usr/bin")], workingDirectory: home.appending(path: "work"),
                userName: "me", appVersion: "bench"))
    }

    /// The CPU time this process used so far, in milliseconds.
    private static func cpuMilliseconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let seconds = { (time: timeval) in Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return (seconds(usage.ru_utime) + seconds(usage.ru_stime)) * 1000
    }

    private func spawns() -> [String] {
        let text = (try? String(contentsOf: home.appending(path: "spawns"), encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: home.appending(path: "spawns"))
        return text.split(separator: "\n").map(String.init)
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    private static func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }

    @Test func refresh() async throws {
        let reader = reader()
        var wall: [Double] = []
        var firstClaude: [Double] = []
        var cpu: [Double] = []
        var counts: [[String: Int]] = []
        for _ in 0..<Self.reads {
            let clock = ContinuousClock.now
            let cpuStart = Self.cpuMilliseconds()
            let shown = Shown()
            let started = Date.now
            let snapshot = await reader.read { partial in
                // Only a reading taken by this read counts, not the last one shown meanwhile.
                if partial.accounts.contains(where: { $0.provider == .claude && $0.checkedAt >= started }) { await shown.mark(ContinuousClock.now - clock) }
            }
            let elapsed = ContinuousClock.now - clock
            cpu.append(Self.cpuMilliseconds() - cpuStart)
            wall.append(Self.milliseconds(elapsed))
            firstClaude.append(Self.milliseconds(await shown.first ?? elapsed))
            #expect(snapshot.accounts.count == 4)
            counts.append(spawns().reduce(into: [:]) { $0[$1, default: 0] += 1 })
        }
        let steady = counts.dropFirst().last ?? [:]
        let lines = [
            "reads: \(Self.reads), .claude.json: \(Self.configBytes >> 20) MB each",
            "wall ms per read (median): \(Int(Self.median(wall)))",
            "ms until Claude shows (median): \(Int(Self.median(firstClaude)))",
            "app CPU ms per read (median): \(Int(Self.median(cpu)))",
            "spawns on the first read: \(counts.first?.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ") ?? "")",
            "spawns on a later read: \(steady.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))",
        ]
        print(lines.map { "BENCH \($0)" }.joined(separator: "\n"))
    }
}

/// When a read first showed a fresh Claude account.
private actor Shown {
    var first: Duration?
    func mark(_ elapsed: Duration) { first = first ?? elapsed }
}
