import AITokenUsageCore
import CoreServices
import Foundation

/// Watches the CLIs' session log folders with FSEvents, which tells when a
/// CLI is in use without reading a log.
@MainActor
final class ActivityMonitor {
    private let onActivity: @MainActor () -> Void
    private var stream: FSEventStreamRef?
    private var folders: [ConfigFolder] = []
    /// The session log folders, with a trailing slash.
    private var logPrefixes: [String] = []
    /// How often events come at most, in seconds: the app only needs to know the CLIs are busy.
    private static let latency: CFTimeInterval = 5

    /// The monitor must outlive its stream: the app keeps it for its lifetime.
    init(onActivity: @escaping @MainActor () -> Void) {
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
        logPrefixes = watched.compactMap { $0.activityURL?.resolvingSymlinksInPath().path }.map { $0 + "/" }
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
                let touchesLogs = zip(paths, rescans).contains { path, rescan in
                    monitor.logPrefixes.contains { (path + "/").hasPrefix($0) || (rescan && $0.hasPrefix(path + "/")) }
                }
                if touchesLogs { monitor.onActivity() }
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
