import CoreServices
import Foundation

/// Watches the widget's folders with one FSEvents stream (§6.5). FSEvents coalesces changes
/// for ~1 s itself, so a burst of copied files arrives as one callback. No polling.
final class FolderWatcher {
    /// Called on the main queue with the changed folders' paths (standardized, no trailing
    /// slash) and whether a watched folder itself was moved, renamed or deleted.
    var onChange: ((Set<String>, Bool) -> Void)?

    private var stream: FSEventStreamRef?
    private var paths: [String] = []

    deinit { stop() }

    /// Starts watching these folders (a no-op if they're the ones already watched).
    func watch(_ newPaths: [String]) {
        let sorted = Array(Set(newPaths.map(Self.standardized))).sorted()
        guard sorted != paths else { return }
        stop()
        paths = sorted
        guard !sorted.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, flags, _ in
            guard let info = info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            var changed = Set<String>()
            var rootChanged = false
            for i in 0..<min(count, list.count) {
                changed.insert(FolderWatcher.standardized(list[i]))
                let f = flags[i]
                if f & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0
                    || f & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                    rootChanged = true
                }
            }
            watcher.onChange?(changed, rootChanged)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(nil, callback, &context, sorted as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
        paths = []
    }

    /// Canonical form for comparing paths (FSEvents reports resolved paths with a trailing slash).
    static func standardized(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
