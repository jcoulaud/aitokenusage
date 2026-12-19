import Foundation
import os

/// Reads Google Antigravity's limits from `agy usage --json`, the usage
/// report of its CLI, which runs no model.
enum AntigravityProbe {
    static let arguments = ["usage", "--json"]
    /// The first version with `agy usage`. An older `agy` could take the
    /// request for a prompt, or start a sign-in, so it is never asked.
    static let minimumVersion = [1, 5, 22]
    /// The first version with standalone `agy login`.
    static let signInMinimumVersion = [1, 5, 28]
    static let versionTimeout = Duration.seconds(10)
    /// It starts a language server first, so it answers slower than the others.
    static let reportTimeout = Duration.seconds(60)

    /// The `agy` files whose version has the usage report, by path, until
    /// the file changes: an update replaces it.
    private static let checkedBinaries = OSAllocatedUnfairLock<[String: (signature: FileSignature, version: [Int])]>(initialState: [:])

    /// True when the cached version of `url` supports standalone `agy login`.
    static func supportsBrowserSignIn(at url: URL) -> Bool {
        let resolved = url.resolvingSymlinksInPath()
        guard let signature = FileSignature(of: resolved), let entry = checkedBinaries.withLock({ $0[resolved.path] }),
            entry.signature == signature
        else { return false }
        return !entry.version.lexicographicallyPrecedes(signInMinimumVersion)
    }

    static func read(_ folder: ConfigFolder, executable: ResolvedExecutable? = nil, in context: ProbeContext) async throws -> AccountUsage {
        var command = try context.command(
            for: folder, executable: executable, arguments: ["--version"], extraEnvironment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"], input: [])
        // An expired login makes `agy` open a browser to sign in. A launcher
        // that fails stops that: the app never starts a sign-in.
        let launchers = try makeLaunchers(in: context.workingDirectory.deletingLastPathComponent())
        command.environment["BROWSER"] = launchers.appending(path: "open").path
        command.environment["PATH"] = ([launchers.path] + [command.environment["PATH"]].compactMap(\.self)).joined(separator: ":")
        command.closesInput = true
        // The version read is the version asked, even if the link moves on.
        command.executable = command.executable.resolvingSymlinksInPath()
        let binary = command.executable.path
        let signature = FileSignature(of: command.executable)
        if signature == nil || checkedBinaries.withLock({ $0[binary]?.signature }) != signature {
            let parsed = try checkVersion(String(decoding: try await CLIProcess.output(of: command, timeout: versionTimeout), as: UTF8.self))
            if let signature { checkedBinaries.withLock { $0[binary] = (signature, parsed) } }
        }
        command.arguments = arguments
        let output = try await CLIProcess.output(of: command, timeout: reportTimeout)
        return try accountUsage(output, folder: folder, checkedAt: .now)
    }

    /// Throws `ProbeError.tooOld` unless `text` names a version with the usage report.
    @discardableResult
    static func checkVersion(_ text: String) throws -> [Int] {
        let found = version(in: text)
        guard let found, !found.lexicographicallyPrecedes(minimumVersion) else {
            throw ProbeError.tooOld(found.map { $0.map(String.init).joined(separator: ".") } ?? "unknown")
        }
        return found
    }

    /// The first `major.minor.patch` in `text`.
    static func version(in text: String) -> [Int]? {
        guard let match = text.firstMatch(of: /(\d+)\.(\d+)\.(\d+)/) else { return nil }
        return [match.1, match.2, match.3].compactMap { Int($0) }
    }

    /// The report's buckets, each a window named after its group of models.
    /// A failed report counts as signed out only when it asks for a sign-in.
    static func accountUsage(_ output: Data, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        guard let report = try? JSONDecoder.snakeCase.decode(Report.self, from: output) else { throw ProbeError.noLimits }
        guard report.status == "SUCCESS" else {
            let message = (try? JSONDecoder().decode(Failure.self, from: output))?.response.lowercased() ?? ""
            let request = /\b(?:not (?:signed|logged) in|(?:sign in|log in|login) (?:to continue|required)|please (?:sign in|log in))\b/
            if ["NOT_SIGNED_IN", "SIGNED_OUT", "LOGIN_REQUIRED"].contains(report.status) || message.contains(request) {
                throw ProbeError.notSignedIn
            }
            throw ProbeError.noLimits
        }
        let windows = (report.command?.data?.groups ?? []).flatMap { group in
            (group.buckets ?? []).compactMap { bucket -> UsageWindow? in
                guard bucket.disabled != true, let remaining = bucket.remainingFraction else { return nil }
                let (kind, duration): (UsageWindow.Kind, TimeInterval?) =
                    switch bucket.window {
                    case "weekly": (.weekly, nil)
                    case "monthly": (.monthly, nil)
                    case "daily": (.session, 24 * 3600)
                    default: (.session, nil)
                    }
                return UsageWindow(
                    id: "\(group.name ?? ""):\(bucket.id ?? bucket.window ?? "")", kind: kind, model: group.name.map(shortName),
                    usedPercent: (1 - remaining) * 100, resetsAt: bucket.resetTime?.date, duration: duration)
            }
        }
        guard !windows.isEmpty else { throw ProbeError.noLimits }
        return AccountUsage(
            provider: .antigravity, accountID: folder.url.path, name: folder.accountName, folderName: folder.displayName, plan: nil,
            windows: windows, checkedAt: checkedAt)
    }

    /// "Gemini" for "Gemini Models": the popover already says they are models.
    static func shortName(_ group: String) -> String {
        group.replacing(/(?i)\s+models$/, with: "")
    }

    static let launcher = Data("#!/bin/sh\nexit 1\n".utf8)

    /// The private folder in `parent` with an `open` that only fails, made
    /// once and again whenever the system emptied its temporary folder.
    static func makeLaunchers(in parent: URL) throws -> URL {
        let folder = parent.appending(path: "launchers", directoryHint: .isDirectory)
        let open = folder.appending(path: "open")
        if FileManager.default.isExecutableFile(atPath: open.path), FileManager.default.contents(atPath: open.path) == launcher { return folder }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let partial = folder.appending(path: "open.\(UUID().uuidString)")
        try launcher.write(to: partial)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: partial.path)
        // A rename over the old file, so a probe running meanwhile always finds one.
        guard rename(partial.path, open.path) == 0 else {
            try? FileManager.default.removeItem(at: partial)
            throw CLIError.launchFailed(errno)
        }
        return folder
    }

    private struct Failure: Decodable {
        let response: String
    }

    struct Report: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                let groups: [Group]?
            }

            let data: Payload?
        }

        struct Group: Decodable {
            let name: String?
            let buckets: [Bucket]?
        }

        struct Bucket: Decodable {
            let id: String?
            let window: String?
            let remainingFraction: Double?
            let resetTime: Timestamp?
            let disabled: Bool?
        }

        let status: String?
        let command: Command?
    }
}
