import CoreServices
import Foundation

/// Watches the CLIs' session log folders with FSEvents, which tells when a
/// CLI is in use without reading a log.
@MainActor
final class ActivityMonitor {
    private let onActivity: @MainActor () -> Void
    private var stream: FSEventStreamRef?
    private var paths: [String] = []

    /// The monitor must outlive its stream: the app keeps it for its lifetime.
    init(onActivity: @escaping @MainActor () -> Void) {
        self.onActivity = onActivity
    }

    /// Watches the folders of `urls` that exist, replacing the last ones.
    func watch(_ urls: [URL]) {
        let paths = urls.map(\.path).filter { FileManager.default.fileExists(atPath: $0) }.sorted()
        guard paths != self.paths else { return }
        stop()
        self.paths = paths
        guard !paths.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<ActivityMonitor>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.onActivity() }
        }
        // Events come at most every 5 seconds: the app only needs to know the CLIs are busy.
        guard
            let stream = FSEventStreamCreate(
                nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 5,
                FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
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
