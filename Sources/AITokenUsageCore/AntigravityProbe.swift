import Foundation

/// Reads Google Antigravity's limits with `agy -p /usage --output-format
/// json`, the usage report of its CLI, which runs no model.
enum AntigravityProbe {
    static let arguments = ["-p", "/usage", "--output-format", "json"]
    /// It starts a language server first, so it answers slower than the others.
    static let timeout = Duration.seconds(60)

    static func read(_ folder: ConfigFolder, in context: ProbeContext) async throws -> AccountUsage {
        // An expired login makes `agy` open a browser to sign in. Launchers
        // that fail stop that: the app never starts a sign-in.
        let launchers = try launcherFolder(beside: context.workingDirectory)
        var command = try context.command(
            for: folder, arguments: arguments,
            extraEnvironment: [
                "AGY_CLI_DISABLE_AUTO_UPDATE": "true",
                "BROWSER": launchers.appending(path: "open").path,
                "PATH": ([launchers] + context.searchPath).map(\.path).joined(separator: ":"),
            ], input: [])
        command.closesInput = true
        let report = command
        let output = try await CLIProcess.withTimeout(max(context.timeout, timeout)) {
            var output = Data()
            for try await line in CLIProcess.lines(of: report) { output.append(line) }
            return output
        }
        return try accountUsage(output, folder: folder, checkedAt: .now)
    }

    /// The report's buckets, each a window named after its group of models,
    /// such as "Gemini Models", since every group has limits of its own.
    static func accountUsage(_ output: Data, folder: ConfigFolder, checkedAt: Date) throws -> AccountUsage {
        guard let report = try? JSONDecoder().decode(Report.self, from: output) else { throw ProbeError.noLimits }
        guard report.status == "SUCCESS" else { throw ProbeError.notSignedIn }
        let windows = (report.command?.data?.groups ?? []).flatMap { group in
            (group.buckets ?? []).compactMap { bucket -> UsageWindow? in
                guard bucket.disabled != true, let remaining = bucket.remainingFraction else { return nil }
                let (kind, duration): (UsageWindow.Kind, TimeInterval?) =
                    switch bucket.window {
                    case "weekly": (.weekly, nil)
                    case "monthly": (.monthly, nil)
                    case "daily": (.session, 24 * 3600)
                    default: (.session, bucket.window == "5h" ? 5 * 3600 : nil)
                    }
                return UsageWindow(
                    id: "\(group.name ?? ""):\(bucket.id ?? bucket.window ?? "")", kind: kind, model: group.name,
                    usedPercent: (1 - remaining) * 100, resetsAt: bucket.resetTime?.date, duration: duration)
            }
        }
        guard !windows.isEmpty else { throw ProbeError.noLimits }
        return AccountUsage(
            provider: .antigravity, accountID: folder.url.path, name: folder.displayName, folderName: folder.displayName, plan: nil,
            windows: windows, checkedAt: checkedAt)
    }

    /// A folder with `open` and `xdg-open` that only fail.
    private static func launcherFolder(beside workingDirectory: URL) throws -> URL {
        let folder = workingDirectory.deletingLastPathComponent().appending(path: "probe-launchers", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["open", "xdg-open"] {
            let file = folder.appending(path: name)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            try Data("#!/bin/sh\nexit 1\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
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

            enum CodingKeys: String, CodingKey {
                case id, window, disabled
                case remainingFraction = "remaining_fraction"
                case resetTime = "reset_time"
            }
        }

        let status: String?
        let command: Command?
    }
}
