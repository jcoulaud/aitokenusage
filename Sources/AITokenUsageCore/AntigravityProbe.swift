import Foundation

/// Reads Google Antigravity's limits from `agy usage --json`, the usage
/// report of its CLI, which runs no model.
enum AntigravityProbe {
    static let arguments = ["usage", "--json"]
    /// The first version with `agy usage`. An older `agy` could take the
    /// request for a prompt, or start a sign-in, so it is never asked.
    static let minimumVersion = [1, 5, 22]
    static let versionTimeout = Duration.seconds(10)
    /// It starts a language server first, so it answers slower than the others.
    static let reportTimeout = Duration.seconds(60)

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        var command = try context.command(for: folder, arguments: ["--version"], extraEnvironment: ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"], input: [])
        // An expired login makes `agy` open a browser to sign in. A launcher
        // that fails stops that: the app never starts a sign-in.
        let launchers = try makeLaunchers(in: context.workingDirectory.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: launchers) }
        command.environment["BROWSER"] = launchers.appending(path: "open").path
        command.environment["PATH"] = ([launchers] + context.searchPath).map(\.path).joined(separator: ":")
        command.closesInput = true
        // The version read is the version asked, even if the link moves on.
        command.executable = command.executable.resolvingSymlinksInPath()
        try checkVersion(String(decoding: try await CLIProcess.output(of: command, timeout: versionTimeout), as: UTF8.self))
        command.arguments = arguments
        let output = try await CLIProcess.output(of: command, timeout: max(context.timeout, reportTimeout))
        return try accountUsage(output, folder: folder, checkedAt: .now)
    }

    /// Throws `ProbeError.tooOld` unless `text` names a version with the usage report.
    static func checkVersion(_ text: String) throws {
        let found = version(in: text)
        guard let found, !found.lexicographicallyPrecedes(minimumVersion) else {
            throw ProbeError.tooOld(found.map { $0.map(String.init).joined(separator: ".") } ?? "unknown")
        }
    }

    /// The first `major.minor.patch` in `text`.
    static func version(in text: String) -> [Int]? {
        guard let match = text.firstMatch(of: /(\d+)\.(\d+)\.(\d+)/) else { return nil }
        return [match.1, match.2, match.3].compactMap { Int($0) }
    }

    /// The report's buckets, each a window named after its group of models
    /// without the word "models", such as "Gemini" for "Gemini Models", since
    /// every group has limits of its own. A
    /// failed report counts as signed out only when it asks for a sign-in.
    static func accountUsage(_ output: Data, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        guard let report = try? JSONDecoder.snakeCase.decode(Report.self, from: output) else { throw ProbeError.noLimits }
        guard report.status == "SUCCESS" else {
            let text = String(decoding: output, as: UTF8.self).lowercased()
            throw ["sign in", "signed in", "log in", "login", "authenticat"].contains { text.contains($0) } ? ProbeError.notSignedIn : ProbeError.noLimits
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

    /// A new private folder in `parent` with an `open` that only fails.
    private static func makeLaunchers(in parent: URL) throws -> URL {
        var template = Array(parent.appending(path: "launchers.XXXXXX").path.utf8CString)
        guard let path = template.withUnsafeMutableBufferPointer({ buffer in mkdtemp(buffer.baseAddress).map { String(cString: $0) } }) else {
            throw CLIError.launchFailed(errno)
        }
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        let partial = folder.appending(path: "open.partial")
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: partial)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: partial.path)
        try FileManager.default.moveItem(at: partial, to: folder.appending(path: "open"))
        return folder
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
