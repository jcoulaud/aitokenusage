import Foundation

/// Where and how the CLIs run.
public struct ProbeContext: Sendable {
    public let home: URL
    /// The folders searched for the CLIs, which are also their PATH. An app
    /// started from Finder gets a short PATH, so these are fixed.
    public let searchPath: [URL]
    /// An empty folder, so no project settings or instructions apply to a probe.
    public let workingDirectory: URL
    public let userName: String
    public let appVersion: String
    public let timeout: Duration

    public init(home: URL, searchPath: [URL], workingDirectory: URL, userName: String, appVersion: String, timeout: Duration = .seconds(20)) {
        self.home = home
        self.searchPath = searchPath
        self.workingDirectory = workingDirectory
        self.userName = userName
        self.appVersion = appVersion
        self.timeout = timeout
    }

    /// The context of the person running the app.
    public static func current(appVersion: String) -> ProbeContext {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let workingDirectory = FileManager.default.temporaryDirectory.appending(path: "probe", directoryHint: .isDirectory)
        // Should this fail, the probes fail to start, and the accounts show as not refreshed.
        try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        return ProbeContext(
            home: home, searchPath: defaultSearchPath(home: home), workingDirectory: workingDirectory, userName: NSUserName(), appVersion: appVersion)
    }

    /// The usual install folders of the CLIs, and of the `node` that npm
    /// installs need: npm, Bun, Volta and Homebrew first, then the version
    /// managers mise, asdf, fnm and the newest Node of nvm. A shim comes
    /// after Homebrew, since it fails without a global version.
    static func defaultSearchPath(home: URL, fileManager: FileManager = .default) -> [URL] {
        let nvm = home.appending(path: ".nvm/versions/node", directoryHint: .isDirectory)
        let nvmVersions = ((try? fileManager.contentsOfDirectory(atPath: nvm.path)) ?? [])
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { "\(nvm.path)/\($0)/bin" }
        let installs = [".local/bin", ".claude/local", ".bun/bin", ".npm-global/bin", ".volta/bin"].map { home.appending(path: $0).path }
        let managers = [
            ".local/share/mise/shims", ".asdf/shims", ".local/share/fnm/aliases/default/bin", "Library/Application Support/fnm/aliases/default/bin",
        ].map { home.appending(path: $0).path }
        return (installs + ["/opt/homebrew/bin", "/usr/local/bin"] + managers + nvmVersions + ["/usr/bin", "/bin"])
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// The first executable named `name` on the search path.
    func executable(_ name: String) -> URL? {
        searchPath.lazy
            .map { $0.appending(path: name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The command that runs the provider's CLI in `folder`, with only the
    /// variables it needs.
    func command(for folder: ConfigFolder, arguments: [String], extraEnvironment: [String: String] = [:], input: [String]) throws -> CLICommand {
        guard let executable = executable(folder.provider.executableName) else { throw ProbeError.cliNotFound(folder.provider) }
        var environment = [
            "HOME": home.path,
            "PATH": searchPath.map(\.path).joined(separator: ":"),
            // Claude Code finds its Keychain item by the user name.
            "USER": userName,
        ].merging(extraEnvironment) { $1 }
        // The default folder gets no variable: with one set, Claude Code reads another Keychain item.
        if !folder.isDefault, let variable = folder.provider.folderVariable { environment[variable] = folder.url.path }
        return CLICommand(executable: executable, arguments: arguments, environment: environment, workingDirectory: workingDirectory, input: input)
    }
}

public enum ProbeError: Error, Equatable {
    case cliNotFound(Provider)
    case notSignedIn
    case noLimits
    /// The installed version, too old to read usage safely.
    case tooOld(String)
}
