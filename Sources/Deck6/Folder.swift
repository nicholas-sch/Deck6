import Foundation

enum FolderState: Equatable {
    case ok
    case empty
    case tooMany
    case missing
    case unreadable   // has files, but none of them could be opened
}

/// One folder on a widget: where it is, which images it has and the shuffled order (§6).
final class Folder {
    static let maxImages = 10_000
    static let maxFileSize = 100 * 1024 * 1024
    static let historyLimit = 50
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "webp", "avif", "tif", "tiff", "bmp",
    ]

    var config: FolderConfig
    private(set) var url: URL?
    private(set) var state: FolderState = .missing
    private(set) var bag: ShuffleBag
    /// Images that failed to decode this session; skipped until the app restarts.
    private var unreadable: Set<String> = []
    /// The next round's order, made early when the current round is on its last image, so the
    /// next image is always known in advance (for pre-decoding and the swipe preview).
    private var nextRound: [String]?

    init(config: FolderConfig, bag: ShuffleBag?) {
        self.config = config
        self.bag = bag ?? ShuffleBag()
    }

    var name: String {
        (url?.lastPathComponent ?? (config.path as NSString).lastPathComponent)
    }

    var imageCount: Int { bag.order.count }
    var currentName: String? { bag.current }
    var positionInRound: Int { bag.position + 1 }

    var currentImageURL: URL? {
        guard let url = url, let name = currentName else { return nil }
        return url.appendingPathComponent(name)
    }

    func imageURL(_ name: String) -> URL? {
        url?.appendingPathComponent(name)
    }

    /// The image `advance()` will show next, if it's already known (for pre-decoding).
    var peekNext: String? {
        guard !bag.order.isEmpty else { return nil }
        let i = bag.position + 1
        if bag.order.indices.contains(i) { return bag.order[i] }
        if nextRound == nil { nextRound = Self.newRound(from: bag.order, avoidingFirst: bag.current) }
        return nextRound?.first
    }

    /// The image `retreat()` would go back to: the last one shown (up to 50 back); with no
    /// history (a new folder, or past the 50), the one before in the shuffled order, wrapping
    /// around, so Previous never runs out either.
    var peekPrevious: String? { Self.previous(in: bag) }

    private static func previous(in bag: ShuffleBag) -> String? {
        if let last = bag.history.last { return last }
        let n = bag.order.count
        guard n >= 2 else { return nil }
        return bag.order[(bag.position - 1 + n) % n]
    }

    /// One step back: the previous image goes right before the current one, so Next returns
    /// to where you were.
    private static func stepBack(_ bag: inout ShuffleBag) -> Bool {
        guard let previous = Self.previous(in: bag) else { return false }
        if !bag.history.isEmpty { bag.history.removeLast() }
        if let i = bag.order.firstIndex(of: previous) {
            bag.order.remove(at: i)
            if i < bag.position { bag.position -= 1 }
        }
        bag.order.insert(previous, at: bag.position)
        return true
    }

    /// Best guess at the image two steps away (+2 / −2), for decoding ahead while a step
    /// plays; nil across a round's end (a wrong or missing guess only costs a decode).
    func peekTwo(_ direction: Int) -> String? {
        let n = bag.order.count
        guard n >= 3 else { return nil }
        if direction > 0 {
            let i = bag.position + 2
            return bag.order.indices.contains(i) ? bag.order[i] : nil
        }
        var after = bag
        guard Self.stepBack(&after) else { return nil }
        return Self.previous(in: after)
    }

    // MARK: Location

    /// Resolves the bookmark (falling back to the path) so renamed or moved folders keep working.
    func resolve() {
        var resolved: URL?
        if let b64 = config.bookmark, let data = Data(base64Encoded: b64) {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: data, options: [.withoutUI],
                                relativeTo: nil, bookmarkDataIsStale: &stale) {
                resolved = u
                if stale, let fresh = try? u.bookmarkData() {
                    config.bookmark = fresh.base64EncodedString()
                }
            }
        }
        // Deleted (moved to the Trash) counts as gone: keep watching where it was, so putting it
        // back brings it back. The bookmark still finds it there.
        if let u = resolved, u.pathComponents.contains(".Trash") {
            resolved = nil
        }
        if resolved == nil {
            resolved = URL(fileURLWithPath: config.path, isDirectory: true)
        }
        if let u = resolved {
            config.path = u.path
        }
        url = resolved
    }

    func relocate(to newURL: URL) {
        url = newURL
        config.path = newURL.path
        config.bookmark = (try? newURL.bookmarkData())?.base64EncodedString()
    }

    // MARK: Scanning

    /// Reads the file names (only names, never the images) and reconciles the shuffle bag.
    /// Returns true if the current image changed.
    @discardableResult
    func scan() -> Bool {
        let before = currentName
        guard let url = url else { state = .missing; return before != nil }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            state = .missing
            return false
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]
        ) else {
            state = .missing
            return false
        }

        var names = Set<String>()
        for item in items {
            guard Self.imageExtensions.contains(item.pathExtension.lowercased()) else { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            if let size = values?.fileSize, size > Self.maxFileSize { continue }
            names.insert(item.lastPathComponent)
        }
        names.subtract(unreadable)

        if names.count > Self.maxImages {
            state = .tooMany
            return false
        }
        if names.isEmpty {
            bag = ShuffleBag(order: [], position: 0, history: bag.history)
            state = unreadable.isEmpty ? .empty : .unreadable
            return before != nil
        }

        reconcile(with: names)
        state = .ok
        return currentName != before
    }

    private func reconcile(with names: Set<String>) {
        if bag.order.isEmpty {
            // Fresh deck. Start on the saved current image if it's still there.
            var order = Array(names).shuffled()
            if let saved = config.currentImage, let i = order.firstIndex(of: saved) {
                order.swapAt(0, i)
            }
            bag.order = order
            bag.position = 0
        } else {
            let oldPosition = min(bag.position, bag.order.count)
            let keptBefore = bag.order[0..<oldPosition].filter { names.contains($0) }.count
            var order = bag.order.filter { names.contains($0) }
            // If the current image was deleted, `keptBefore` now points at the one after it.
            var position = keptBefore

            // New images join the current round at a random spot ahead.
            let known = Set(order)
            for newName in names.subtracting(known).shuffled() {
                let lower = min(position + 1, order.count)
                order.insert(newName, at: Int.random(in: lower...order.count))
            }
            if position >= order.count {
                order = Self.newRound(from: order, avoidingFirst: bag.history.last)
                position = 0
            }
            bag.order = order
            bag.position = position
        }
        bag.history.removeAll { !names.contains($0) }
        if let round = nextRound, Set(round) != names { nextRound = nil }
        config.currentImage = bag.current
    }

    // MARK: Shuffle

    /// Moves to the next image in the shuffled deck, reshuffling at the end of a round.
    /// Returns the new current image name.
    @discardableResult
    func advance() -> String? {
        guard !bag.order.isEmpty else { return nil }
        let previous = bag.current
        if let previous = previous {
            bag.history.append(previous)
            if bag.history.count > Self.historyLimit {
                bag.history.removeFirst(bag.history.count - Self.historyLimit)
            }
        }
        bag.position += 1
        if bag.position >= bag.order.count {
            bag.order = nextRound ?? Self.newRound(from: bag.order, avoidingFirst: previous)
            bag.position = 0
            nextRound = nil
        }
        config.currentImage = bag.current
        return bag.current
    }

    /// Steps back to the last image shown (§7.3 Previous). Returns it, or nil if there's none.
    @discardableResult
    func retreat() -> String? {
        guard Self.stepBack(&bag) else { return nil }
        config.currentImage = bag.current
        return bag.current
    }

    /// Drops an image that can't be opened. Returns the new current image, if any.
    func markUnreadable(_ name: String) -> String? {
        unreadable.insert(name)
        nextRound = nil
        guard let i = bag.order.firstIndex(of: name) else { return bag.current }
        bag.order.remove(at: i)
        if i < bag.position { bag.position -= 1 }
        if bag.order.isEmpty {
            state = .unreadable
            bag.position = 0
        } else if bag.position >= bag.order.count {
            bag.order = Self.newRound(from: bag.order, avoidingFirst: bag.history.last)
            bag.position = 0
        }
        config.currentImage = bag.current
        return bag.current
    }

    /// Fisher–Yates shuffle; the first card is never the one just shown.
    private static func newRound(from names: [String], avoidingFirst last: String?) -> [String] {
        var order = names.shuffled()
        if order.count > 1, let last = last, order[0] == last {
            order.swapAt(0, Int.random(in: 1..<order.count))
        }
        return order
    }
}
