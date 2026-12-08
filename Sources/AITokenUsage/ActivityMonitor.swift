import AITokenUsageCore
import CoreServices
import Foundation

/// Watches the CLIs' session log folders with FSEvents, which tells when a
/// CLI is in use without reading a log.
@MainActor
final class ActivityMonitor {
    private let onActivity: @MainActor (Provider) -> Void
    private var stream: FSEventStreamRef?
    private var folders: [ConfigFolder] = []
    /// The session log folders, with a trailing slash, and their tools.
    private var logPrefixes: [(path: String, provider: Provider)] = []
    /// How often events come at most, in seconds: the app only needs to know the CLIs are busy.
    private static let latency: CFTimeInterval = 5

    /// The monitor must outlive its stream: the app keeps it for its lifetime.
    init(onActivity: @escaping @MainActor (Provider) -> Void) {
        self.onActivity = onActivity
    }

    /// Watches the session logs of `folders`, replacing the last ones. It
    /// watches each config folder, so a log folder made later counts too,
    /// and keeps only the events under the log folders.
    func watch(_ folders: [ConfigFolder]) {
        guard folders != self.folders else { return }
        stop()
        self.folders = folders
        let watched = folders.filter { $0.activityURL != nil }
        logPrefixes = watched.compactMap { folder in folder.activityURL.map { ($0.resolvingSymlinksInPath().path + "/", folder.provider) } }
        let paths = watched.map { $0.url.resolvingSymlinksInPath().path }
        guard !paths.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let monitor = Unmanaged<ActivityMonitor>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            // FSEvents can fold many changes into one event on a parent folder, flagged to rescan it.
            let rescans = (0..<count).map { eventFlags[$0] & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 }
            MainActor.assumeIsolated {
                let active = Set(
                    zip(paths, rescans).flatMap { path, rescan in
                        monitor.logPrefixes.filter { (path + "/").hasPrefix($0.path) || (rescan && $0.path.hasPrefix(path + "/")) }.map(\.provider)
                    })
                active.forEach(monitor.onActivity)
            }
        }
        guard
            let stream = FSEventStreamCreate(
                nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency,
                FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes))
        else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
