import CoreServices
import Foundation

/// Watches the folders apps are installed in, and says when anything in them changes: an app dragged to the Trash,
/// deleted, removed by Homebrew or from Launchpad. It only says so; what's gone is worked out from the last look.
final class AppWatcher {
    private var stream: FSEventStreamRef?
    private let paths: [String]
    private let onChange: @MainActor () -> Void

    init(paths: [String], onChange: @escaping @MainActor () -> Void) {
        self.paths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        self.onChange = onChange
    }

    func start() {
        guard stream == nil, !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil,
                                           release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<AppWatcher>.fromOpaque(info).takeUnretainedValue()
            // The stream delivers on the main queue.
            MainActor.assumeIsolated { watcher.onChange() }
        }
        // Changes a couple of seconds apart come together, so an app moving out is one change.
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagIgnoreSelf)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    isolated deinit { stop() }
}
