import CoreServices
import Foundation

/// Tells when something in a folder changes, also deep inside.
final class FolderWatcher {
    private let onChange: ([String]) -> Void
    private var stream: FSEventStreamRef?

    init(_ folders: [String], onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
        stream = FSEventStreamCreate(
            nil,
            { _, info, _, paths, _, _ in
                guard let info, let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
                // The stream calls on the main queue, and it ends before the watcher does.
                MainActor.assumeIsolated { Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange(paths) }
            },
            &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, UInt32(flags)
        )
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    isolated deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
