import AppKit
import ServiceManagement

/// Runs one widget: its window, folders, rotation timing and right-click menu.
final class WidgetController: NSObject, NSMenuDelegate {
    static let maxFolders = 6
    /// The gap the widget keeps from the usable screen edges: the menu bar's height (§5.5).
    static let safeMargin: CGFloat = 24
    /// Let go this close to a margin and the widget glides onto it (§5.5).
    static let snapDistance: CGFloat = 24
    /// The sizes (short side, pt), smallest first; 240 is the default. 364 = 2 × 170 + one margin,
    /// so widgets can line up with each other later. A display offers only those that fit (§5.4).
    static let sizes: [CGFloat] = [170, 240, 300, 364, 440]
    static let defaultSize: CGFloat = 240
    /// Fixed at every size, like Finder windows: resizing changes the sides, never the corners (§5.2).
    /// Corner radius: fixed at every size, a little less at the smallest so it doesn't look like a circle.
    static func cornerRadius(side: CGFloat) -> CGFloat { side <= sizes[0] ? 38 : 46 }
    static let autoChangeDuration: CFTimeInterval = 0.8
    /// How long an overdue image stays on screen after wake, unlock or launch before it changes.
    static let overdueDelay: TimeInterval = 1.5
    /// Adjust mode ends by itself after this long without input (§5.6).
    static let adjustTimeout: TimeInterval = 7

    private let store: ConfigStore
    private var widget = WidgetConfig.makeDefault()
    private var folders: [Folder] = []
    private var currentIndex = 0

    private let panel: WidgetPanel
    private let root: RootView
    private var view: WidgetView { root.widget }
    private var dots: PageDotsView { root.dots }
    private let loader = ImageLoader()

    /// Decoded images, keyed by "<folder-id>/<file name>". At rest: the visible folder's current,
    /// next and previous image, plus the current image of the folders above and below (§6.3).
    private var decoded: [String: CGImage] = [:]
    private var decoding: Set<String> = []
    /// Decoded images with see-through pixels: the widget's glass and shadow fade out behind them.
    private var transparent: Set<String> = []
    private var displayToken = 0

    private var rotationTimer: Timer?
    private let watcher = FolderWatcher()
    /// Folders that changed on disk while the stack was busy; refreshed once it's at rest (§6.5).
    private var pendingRefresh = Set<ObjectIdentifier>()
    private var systemAsleep = false
    private var displayAsleep = false
    private var screenLocked = false
    private var menuOpen = false
    /// Adjust mode (§5.6): scrolling and rotation pause while it's on.
    private var adjusting = false
    private var adjustTimeoutItem: DispatchWorkItem?
    private var outsideClickMonitor: Any?
    /// While dragging: where the pointer holds the widget, from its bottom-left corner.
    private var dragGrab: CGPoint?
    /// The backing scale and size the decoded images were made for (re-decode sharp when they change).
    private var decodedScale: CGFloat = 0
    private var decodedSide: CGFloat = 0
    /// While resizing: the corner that stays put (screen coordinates).
    private var resizeAnchor: CGPoint?
    /// While the widget glides to where it settles after a move or resize.
    private var settling = false
    /// The open menu's arrow row, refreshed when it moves a folder.
    private weak var moveRow: MoveRowView?
    /// Reduce Motion: how far the current trackpad gesture has moved (it steps on release).
    fileprivate var reducedTravel: CGFloat = 0

    init(store: ConfigStore) {
        self.store = store
        panel = WidgetPanel(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        root = RootView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        super.init()
        panel.contentView = root
        view.menuProvider = { [weak self] in self?.buildMenu() ?? NSMenu() }
        view.stack.dataSource = self
        view.stack.delegate = self
        view.scroll.delegate = self
        view.onAdjustInput = { [weak self] in self?.restartAdjustTimeout() }
        view.onLongPress = { [weak self] in self?.beginAdjust() }
        view.onDrag = { [weak self] phase in self?.drag(phase) }
        root.onResize = { [weak self] phase, corner in self?.resize(phase, corner) }
        root.onOutsideClick = { [weak self] in self?.endAdjust() }
    }

    private var currentFolder: Folder? {
        folders.indices.contains(currentIndex) ? folders[currentIndex] : nil
    }

    private var screenAvailable: Bool { !systemAsleep && !displayAsleep && !screenLocked }

    // MARK: - Lifecycle

    func start() {
        if let saved = store.config.widgets.first {
            widget = saved
        }
        folders = widget.folders.map { Folder(config: $0, bag: store.loadBag(id: $0.id)) }
        folders.forEach { $0.resolve() }
        currentIndex = folders.isEmpty ? 0 : min(max(widget.currentFolder, 0), folders.count - 1)

        placeWindow()
        syncConfig()   // saves the relative position for configs from before it existed
        observeSystem()
        catchUp()
        showWhenOnDesktop()
    }

    // MARK: - Spaces

    /// True while the widget waits for a regular desktop to appear on.
    private var waitingForDesktop = false

    /// The widget only ever lives on a regular desktop, never on a full-screen app's Space.
    /// If Deck6 starts while a full-screen app is in front, it waits for the next desktop.
    private func showWhenOnDesktop() {
        if Self.isFullScreenSpace(on: panel.screen ?? screenForWidget()) {
            waitingForDesktop = true
        } else {
            waitingForDesktop = false
            panel.orderFrontRegardless()
        }
    }

    @objc private func activeSpaceChanged() {
        endAdjust()
        guard waitingForDesktop else { return }
        // The window list catches up a moment after the switch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self, self.waitingForDesktop else { return }
            self.showWhenOnDesktop()
        }
    }

    /// macOS has no public API for this. A full-screen Space has the Dock's backdrop window
    /// (one level above the wallpaper) covering the whole display; regular desktops don't.
    /// Uses only window owner, level and bounds, so it needs no screen-recording permission.
    ///
    /// Fails safe (see CLAUDE.md › Known workarounds):
    /// - Window list unreadable, or no Dock window at the backdrop level (e.g. a future macOS
    ///   changes it): returns false, so the widget is placed normally.
    /// - The only wrong answer is a false positive (a desktop taken for full-screen): the widget
    ///   then waits for the next Space switch or the next "open again". No crash; it recovers.
    static func isFullScreenSpace(on screen: NSScreen) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let backdropLevel = Int(CGWindowLevelForKey(.desktopWindow)) + 1
        // Window bounds are in global coordinates with the origin at the main display's top-left.
        let mainHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        let target = CGRect(x: f.minX, y: mainHeight - f.maxY, width: f.width, height: f.height)
        for info in list {
            guard (info[kCGWindowOwnerName as String] as? String) == "Dock",
                  (info[kCGWindowLayer as String] as? Int) == backdropLevel,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            if bounds.contains(target) { return true }
        }
        return false
    }

    /// "Open Deck6 again": moves the widget to the desktop you're on and pulses it (§5.1).
    /// From a full-screen app's Space it does nothing: the widget stays on its desktop.
    func bringToActiveSpace() {
        if Self.isFullScreenSpace(on: panel.screen ?? screenForWidget()) { return }
        waitingForDesktop = false
        let normal = panel.collectionBehavior
        panel.collectionBehavior = normal.union(.moveToActiveSpace)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            self?.panel.collectionBehavior = normal
        }
        root.pulse()
    }

    /// Writes the in-memory state into the config (saved within a second).
    func syncConfig() {
        widget.folders = folders.map { $0.config }
        widget.currentFolder = currentIndex
        let snapshot = widget
        watcher.watch(folders.compactMap { $0.url?.path })
        store.update { config in
            if config.widgets.isEmpty {
                config.widgets = [snapshot]
            } else {
                config.widgets[0] = snapshot
            }
        }
    }

    private func persist(_ folder: Folder) {
        store.saveBag(folder.bag, id: folder.config.id)
        syncConfig()
    }

    // MARK: - Window placement (§5.4, §5.5)

    /// Places the window from the config. Returns true if the decoded images were dropped
    /// (new size or new backing scale), so the caller shows the current image again.
    ///
    /// The widget's own ("home") display is kept while it's missing: the widget stands in on the
    /// main display at the same relative position, and goes back when the home display returns.
    /// Only moving the widget yourself changes its home (§5.5).
    @discardableResult
    private func placeWindow() -> Bool {
        let home = homeScreen()
        let screen = home ?? NSScreen.main ?? NSScreen.screens[0]
        let usable = screen.visibleFrame
        let area = safeArea(screen)
        // One of the sizes: the saved one, or the closest that fits this display.
        let side = Self.nearestSize(to: CGFloat(widget.size ?? Double(Self.defaultSize)), fitting: Self.maxSide(on: screen))

        var frame: CGRect
        if home == nil, widget.display != nil, let rel = widget.relative {
            frame = CGRect(x: area.minX + CGFloat(rel.x) * max(0, area.width - side),
                           y: area.maxY - side - CGFloat(rel.y) * max(0, area.height - side),
                           width: side, height: side)
        } else {
            frame = CGRect(x: usable.minX + CGFloat(widget.origin.x), y: usable.maxY - CGFloat(widget.origin.y) - side,
                           width: side, height: side)
        }
        frame = clamped(frame, in: area).integral

        // The window adds transparent padding for the shadow; the page dots sit in it, on the right.
        panel.setFrame(ShadowView.windowFrame(around: frame), display: true)
        var dropped = false
        if side != decodedSide || panel.backingScaleFactor != decodedScale {
            decodedSide = side
            decodedScale = panel.backingScaleFactor
            decoded.removeAll()
            dropped = true
        }
        view.cornerRadius = Self.cornerRadius(side: side)
        root.layoutSubtreeIfNeeded()

        // Remember the placement only on the home display (or when there's no home yet), so a
        // stand-in placement never overwrites it.
        if home != nil || widget.display == nil {
            remember(frame, on: screen)
        }
        return dropped
    }

    /// Saves a frame as the widget's display, position (absolute and relative) and size.
    private func remember(_ frame: CGRect, on screen: NSScreen) {
        let usable = screen.visibleFrame
        let area = safeArea(screen)
        widget.display = Self.displayID(screen)
        widget.size = Double(frame.width)
        widget.origin = ConfigPoint(x: Double(frame.minX - usable.minX), y: Double(usable.maxY - frame.maxY))
        let roomX = area.width - frame.width, roomY = area.height - frame.height
        widget.relative = ConfigPoint(x: roomX > 0 ? Double((frame.minX - area.minX) / roomX) : 0,
                                      y: roomY > 0 ? Double((area.maxY - frame.maxY) / roomY) : 0)
    }

    /// The widget's own display, if it's connected.
    private func homeScreen() -> NSScreen? {
        guard let id = widget.display else { return nil }
        return NSScreen.screens.first(where: { Self.displayID($0) == id })
    }

    /// The size limit on a display: width ≤ 45% and height ≤ 56% of its usable area (§5.4).
    /// (56% lets the largest size fit a 13" MacBook with the Dock showing.)
    private static func maxSide(on screen: NSScreen) -> CGFloat {
        let usable = screen.visibleFrame
        return min(usable.width * 0.45, usable.height * 0.56)
    }

    /// Magnetic sizes while resizing: near a size the widget barely moves (6% of the pointer's
    /// movement), so it sticks; in between it follows the pointer (faster,
    /// to catch up). Continuous, so it never jumps. `sizes` are those that fit, smallest first.
    private static func magnetized(_ wanted: CGFloat, sizes: [CGFloat]) -> CGFloat {
        guard let first = sizes.first, let last = sizes.last else { return wanted }
        if wanted <= first { return first }
        if wanted >= last { return last }
        let k: CGFloat = 0.06
        for i in 0..<(sizes.count - 1) where wanted <= sizes[i + 1] {
            let a = sizes[i], g = sizes[i + 1] - a
            let r = min(24, g / 2.6)
            let d = wanted - a
            if d <= r { return a + d * k }
            if d >= g - r { return a + g - (g - d) * k }
            return a + k * r + (d - r) * (g - 2 * k * r) / (g - 2 * r)
        }
        return last
    }

    /// The size closest to `side` among those up to `limit` (Small if none fits).
    private static func nearestSize(to side: CGFloat, fitting limit: CGFloat) -> CGFloat {
        let allowed = sizes.filter { $0 <= limit }
        guard !allowed.isEmpty else { return sizes[0] }
        return allowed.min(by: { abs($0 - side) < abs($1 - side) }) ?? sizes[0]
    }

    private func screenForWidget() -> NSScreen {
        homeScreen() ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private static func displayID(_ screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    // MARK: - Showing images

    private var pixelSize: CGSize {
        let scale = panel.backingScaleFactor
        return CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
    }

    private func cacheKey(_ folder: Folder, _ name: String) -> String {
        "\(folder.config.id)/\(name)"
    }

    private func image(for folder: Folder, _ name: String, completion: @escaping (CGImage?) -> Void) {
        let key = cacheKey(folder, name)
        if let cached = decoded[key] {
            completion(cached)
            return
        }
        guard let url = folder.imageURL(name) else { completion(nil); return }
        decoding.insert(key)
        loader.load(url, pixelSize: pixelSize) { [weak self] image, clear in
            self?.decoding.remove(key)
            if clear { self?.transparent.insert(key) } else { self?.transparent.remove(key) }
            if let image = image { self?.decoded[key] = image }
            completion(image)
        }
    }

    /// Returns an image if it's decoded; otherwise starts decoding it and refreshes the stack's
    /// slots when it's ready.
    private func cachedOrRequest(_ folder: Folder, _ name: String?) -> CGImage? {
        guard folder.state == .ok, let name = name else { return nil }
        let key = cacheKey(folder, name)
        if let image = decoded[key] { return image }
        if !decoding.contains(key) {
            image(for: folder, name) { [weak self] image in
                if image != nil { self?.view.stack.reloadSlots() }
            }
        }
        return nil
    }

    private func neighborFolder(_ offset: Int) -> Folder? {
        guard folders.count >= 2 else { return nil }
        let n = folders.count
        return folders[((currentIndex + offset) % n + n) % n]
    }

    /// Keeps only what's needed decoded (§6.3): this folder's current, next and previous image
    /// and the current image of the folders above and below. Pre-decodes whatever is missing.
    private func trimCacheAndPreload() {
        guard !view.stack.isBusy else { return }
        guard let folder = currentFolder else {
            decoded.removeAll()
            return
        }
        var wanted: [(Folder, String)] = []
        if folder.state == .ok {
            for name in [folder.currentName, folder.peekNext, folder.peekPrevious].compactMap({ $0 }) {
                wanted.append((folder, name))
            }
        }
        for offset in [-1, 1] {
            if let other = neighborFolder(offset), other !== folder, other.state == .ok, let name = other.currentName {
                wanted.append((other, name))
            }
        }
        let keep = Set(wanted.map { cacheKey($0.0, $0.1) })
        decoded = decoded.filter { keep.contains($0.key) }
        transparent.formIntersection(keep)
        for (f, name) in wanted { _ = cachedOrRequest(f, name) }
    }

    /// VoiceOver reads the widget as "Deck6, Inspo, image 12 of 48" (§12).
    private func updateAccessibility() {
        var text = "Deck6"
        if let folder = currentFolder {
            text += ", \(folder.name)"
            if folder.state == .ok { text += ", image \(folder.positionInRound) of \(folder.imageCount)" }
        }
        view.setAccessibilityLabel(text)
    }

    /// Shows the visible folder's current image (or its state message) without animation.
    private func displayCurrent() {
        updateAccessibility()
        // Never interrupt a scroll or an image change; it calls back here when done.
        guard !view.stack.isBusy else { return }
        displayToken += 1
        let token = displayToken
        view.stack.centerFolder = currentIndex
        dots.setCount(folders.count)
        guard let folder = currentFolder else {
            decoded.removeAll()
            view.showWelcome()
            return
        }
        switch folder.state {
        case .missing:
            view.showMessage("“\(folder.name)” can't be found")
        case .empty:
            view.showMessage("No images in “\(folder.name)”")
        case .tooMany:
            view.showMessage("Too many images in “\(folder.name)” (max 10,000)")
        case .unreadable:
            view.showMessage("Couldn't open the images in “\(folder.name)”")
        case .ok:
            guard let name = folder.currentName else { return }
            image(for: folder, name) { [weak self] image in
                guard let self = self, token == self.displayToken else { return }
                if let image = image {
                    self.view.showImage(image, transparent: self.transparent.contains(self.cacheKey(folder, name)))
                    self.trimCacheAndPreload()
                } else {
                    _ = folder.markUnreadable(name)
                    self.persist(folder)
                    self.displayCurrent()
                }
            }
        }
    }

    /// Moves the visible folder to its next image with the image change animation (§7.3).
    private func advanceCurrent(duration: CFTimeInterval = WidgetController.autoChangeDuration) {
        guard let folder = currentFolder, !view.stack.isBusy else { return }
        folder.scan()
        guard folder.state == .ok, folder.imageCount > 1, let name = folder.advance() else {
            displayCurrent()
            scheduleTimer()
            return
        }
        folder.config.lastChanged = Date()
        persist(folder)
        updateAccessibility()
        showAdvanced(folder, name, attempts: 0, direction: 1, duration: duration)
        scheduleTimer()
    }

    /// Reduce Motion's Previous: one step back, crossfaded (the animated path is the stack's own).
    private func retreatCurrent() {
        guard let folder = currentFolder, !view.stack.isBusy, folder.state == .ok,
              let name = folder.retreat() else { return }
        folder.config.lastChanged = Date()
        persist(folder)
        showAdvanced(folder, name, attempts: 0, direction: -1)
        scheduleTimer()
    }

    private func showAdvanced(_ folder: Folder, _ name: String, attempts: Int,
                              direction: Int = 1, duration: CFTimeInterval = WidgetController.autoChangeDuration) {
        displayToken += 1
        let token = displayToken
        image(for: folder, name) { [weak self] image in
            guard let self = self, token == self.displayToken else { return }
            guard let image = image else {
                // Skip files that can't be opened (§9).
                let next = folder.markUnreadable(name)
                self.persist(folder)
                if let next = next, attempts < 20 {
                    self.showAdvanced(folder, next, attempts: attempts + 1)
                } else {
                    self.displayCurrent()
                }
                return
            }
            if self.view.stack.isHidden || !self.view.stack.hasImage || self.view.stack.isBusy {
                self.view.showImage(image, transparent: self.transparent.contains(self.cacheKey(folder, name)))
                self.trimCacheAndPreload()
                return
            }
            self.view.stack.stepImage(direction, to: image, duration: duration) { [weak self] in
                self?.trimCacheAndPreload()
                self?.scheduleTimer()
            }
        }
    }

    // MARK: - Rotation timing (§6.4)

    /// One wake-up for the moment the visible folder is due. No timer while the screen is off or locked,
    /// or when the interval is Never.
    private func scheduleTimer() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard screenAvailable, !adjusting, let folder = currentFolder, folder.state == .ok, folder.imageCount > 1,
              let seconds = folder.config.interval.seconds
        else { return }

        let now = Date()
        let last = folder.config.lastChanged ?? now
        // Already overdue (back from sleep or lock, or launch): change shortly, with the animation.
        let overdue = last.addingTimeInterval(seconds) <= now.addingTimeInterval(Self.overdueDelay)
        let due = overdue ? now.addingTimeInterval(Self.overdueDelay) : last.addingTimeInterval(seconds)
        let timer = Timer(fireAt: due, interval: 0, target: self, selector: #selector(rotationDue),
                          userInfo: nil, repeats: false)
        timer.tolerance = overdue ? 0.1 : min(seconds * 0.1, 60)
        RunLoop.main.add(timer, forMode: .common)
        rotationTimer = timer
    }

    @objc private func rotationDue() {
        rotationTimer = nil
        // Never change in front of an open menu or during an animation; both reschedule when done.
        guard screenAvailable, !menuOpen, !adjusting, !view.stack.isBusy else { return }
        guard let folder = currentFolder, let seconds = folder.config.interval.seconds else { return }
        let last = folder.config.lastChanged ?? Date()
        if Date().timeIntervalSince(last) >= seconds - 1 {
            advanceCurrent()
        } else {
            scheduleTimer()
        }
    }

    /// On launch, wake and unlock: every overdue folder moves forward exactly one image (§6.4).
    /// The visible folder isn't advanced here: it keeps yesterday's image on screen for a moment,
    /// then its overdue timer (see scheduleTimer) changes it with the image change animation.
    private func catchUp() {
        let now = Date()
        for (i, folder) in folders.enumerated() {
            folder.scan()
            defer { persist(folder) }
            guard let seconds = folder.config.interval.seconds else { continue }
            guard let last = folder.config.lastChanged, last <= now else {
                // New folder, or the clock jumped backwards.
                folder.config.lastChanged = now
                continue
            }
            if i != currentIndex, now.timeIntervalSince(last) >= seconds, folder.state == .ok, folder.imageCount > 1 {
                folder.advance()
                folder.config.lastChanged = now
            }
        }
        syncConfig()
        displayCurrent()
        scheduleTimer()
    }

    // MARK: - System events

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(displaysDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(displaysDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(activeSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // A drive coming back (or going away) re-finds its folders (§6.5).
        ws.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didMountNotification, object: nil)
        ws.addObserver(self, selector: #selector(volumesChanged), name: NSWorkspace.didUnmountNotification, object: nil)
        watcher.onChange = { [weak self] paths, rootChanged in self?.filesChanged(paths, rootChanged: rootChanged) }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenDidLock),
                        name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenDidUnlock),
                        name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
    }

    @objc private func systemWillSleep() { systemAsleep = true; endAdjust(); scheduleTimer() }
    @objc private func displaysDidSleep() { displayAsleep = true; endAdjust(); scheduleTimer() }
    @objc private func screenDidLock() { screenLocked = true; endAdjust(); scheduleTimer() }

    @objc private func systemDidWake() { systemAsleep = false; returnFromAway() }
    @objc private func displaysDidWake() { displayAsleep = false; returnFromAway() }
    @objc private func screenDidUnlock() { screenLocked = false; returnFromAway() }

    private func returnFromAway() {
        guard screenAvailable else { return }
        catchUp()
    }

    @objc private func screenParametersChanged() {
        endAdjust()
        placeWindow()
        syncConfig()
        displayCurrent()
    }

    // MARK: - Live folder updates (§6.5)

    @objc private func volumesChanged() {
        filesChanged([], rootChanged: true)
    }

    /// FSEvents reported changes (coalesced over ~1 s). Only the changed folders are re-read,
    /// file names only; a folder that moved or whose drive came and went is re-found first.
    private func filesChanged(_ paths: Set<String>, rootChanged: Bool) {
        var changed: [Folder] = []
        for folder in folders {
            if rootChanged {
                folder.resolve()
                changed.append(folder)
            } else if let url = folder.url, paths.contains(FolderWatcher.standardized(url.path)) {
                changed.append(folder)
            }
        }
        for folder in changed {
            if holdingChanges {
                pendingRefresh.insert(ObjectIdentifier(folder))
            } else {
                refresh(folder)
            }
        }
        syncConfig()   // re-watches if a folder's location changed
    }

    /// True during a scroll, an image change, or moving or resizing the widget: folder changes
    /// wait until it's done (§6.5).
    private var holdingChanges: Bool {
        view.stack.isBusy || settling || dragGrab != nil || resizeAnchor != nil
    }

    /// Refreshes the folders that changed while the widget was busy.
    private func refreshPending() {
        guard !pendingRefresh.isEmpty, !holdingChanges else { return }
        let waiting = folders.filter { pendingRefresh.contains(ObjectIdentifier($0)) }
        pendingRefresh.removeAll()
        DispatchQueue.main.async { [weak self] in waiting.forEach { self?.refresh($0) } }
    }

    /// Re-reads one folder. If it's on screen and its current image went away, the next one
    /// comes in with the image change animation; other changes show without one.
    private func refresh(_ folder: Folder) {
        let wasState = folder.state
        let currentChanged = folder.scan()
        persist(folder)
        guard folder === currentFolder else {
            trimCacheAndPreload()
            return
        }
        if currentChanged, wasState == .ok, folder.state == .ok, let name = folder.currentName {
            showAdvanced(folder, name, attempts: 0)
        } else if currentChanged || wasState != folder.state {
            displayCurrent()
        } else {
            trimCacheAndPreload()
        }
        scheduleTimer()
    }

    // MARK: - Menu (§8)

    private func buildMenu() -> NSMenu {
        // Right-clicking ends Adjust mode; the menu then opens as usual.
        endAdjust()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        if let folder = currentFolder {
            folder.scan()
            // The header: name, then the position in grey. Clicking it is Show in Finder (§8).
            let detail = folder.state == .ok ? "\(folder.positionInRound) of \(folder.imageCount)" : nil
            let headerItem = NSMenuItem()
            headerItem.view = HeaderRowView(name: folder.name, detail: detail) { [weak self] in
                guard let self = self, self.currentFolder?.state != .missing else { return }
                self.showInFinder()
            }
            menu.addItem(headerItem)
            menu.addItem(.separator())

            // Arrange and timing.
            if folders.count >= 2 {
                let row = MoveRowView(target: self, up: #selector(moveUp), down: #selector(moveDown))
                row.update(index: currentIndex, count: folders.count)
                let rowItem = NSMenuItem()
                rowItem.view = row
                menu.addItem(rowItem)
                moveRow = row
                menu.addItem(.separator())
            }
            if folder.state == .missing {
                menu.addItem(item("Locate “\(folder.name)”…", #selector(locateFolder)))
            } else {
                menu.addItem(intervalItem(for: folder))
            }
        }

        let add = item("Add Folder…", #selector(addFolder))
        if folders.count >= Self.maxFolders {
            add.isEnabled = false
            add.toolTip = "A widget holds up to \(Self.maxFolders) folders. Remove one to add another."
        }
        menu.addItem(add)
        // Remove sits on its own, away from everyday items.
        if let folder = currentFolder {
            menu.addItem(.separator())
            menu.addItem(item("Remove “\(folder.name)”", #selector(removeFolder)))
            if folders.count >= 2 {
                // Hidden alternate: holding Option turns Remove "…" into Remove All Folders.
                let all = item("Remove All Folders", #selector(removeAllFolders))
                all.keyEquivalentModifierMask = .option
                all.isAlternate = true
                menu.addItem(all)
            }
        }
        menu.addItem(.separator())
        menu.addItem(item("Adjust", #selector(beginAdjust)))
        // Hidden: holding Option turns Adjust into Demo, a short tour for screen recordings.
        let demo = item("Demo", #selector(startDemo))
        demo.keyEquivalentModifierMask = .option
        demo.isAlternate = true
        menu.addItem(demo)
        let login = item("Open at Login", #selector(toggleOpenAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("About Deck6", #selector(showAbout)))
        menu.addItem(item("Quit Deck6", #selector(quit)))
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func intervalItem(for folder: Folder) -> NSMenuItem {
        let parent = NSMenuItem(title: "Change Image", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for interval in RotationInterval.allCases {
            if interval == .never { sub.addItem(.separator()) }
            let it = item(interval.title, #selector(setInterval(_:)))
            it.representedObject = interval.rawValue
            it.state = folder.config.interval == interval ? .on : .off
            sub.addItem(it)
        }
        parent.submenu = sub
        return parent
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        // The dots stay up while the menu is open, so Move ↑ / Move ↓ have context.
        if folders.count >= 2 {
            dots.setCount(folders.count)
            dots.setProgress(CGFloat(currentIndex))
            dots.show()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        dots.hideSoon()
        // If a change came due while the menu was open, it happens now.
        DispatchQueue.main.async { [weak self] in self?.scheduleTimer() }
    }

    // MARK: - Demo

    /// The steps still to play; empty when no demo is running.
    private var demoSteps: [() -> Void] = []
    /// From Demo until its last step, including the timed parts that aren't steps.
    private var demoRunning = false

    /// A short scripted tour for screen recordings: swipes with finger dots (folders, then images),
    /// a spinning clock and an automatic change, then press and hold into Adjust mode and a corner
    /// drag down to the smallest size. It starts at a medium size. One-shot steps, alive only
    /// while it plays.
    @objc private func startDemo() {
        guard !demoRunning, let folder = currentFolder, folder.state == .ok else { return }
        demoRunning = true
        let overlay = root.demo
        let screen = panel.screen ?? screenForWidget()
        let fitting = Self.sizes.filter { $0 <= Self.maxSide(on: screen) }
        let startSide = fitting.count >= 3 ? fitting[2] : (fitting.last ?? Self.sizes[0])
        // Medium size to start, keeping the top-left corner where it is.
        let f = ShadowView.widgetRect(in: panel.frame)
        let original = f
        let medium = clamped(CGRect(x: f.minX, y: f.maxY - startSide, width: startSide, height: startSide),
                             in: safeArea(screen)).integral
        remember(medium, on: screen)
        if placeWindow() { displayCurrent() }
        syncConfig()

        var steps: [(CFTimeInterval, () -> Void)] = []
        let swipeTime: CFTimeInterval = 1.6
        func swipe(_ axis: DemoOverlayView.Axis, _ direction: Int) {
            steps.append((2.0, { [weak self] in
                guard let self = self, !self.adjusting, !self.menuOpen else { return }
                overlay.swipe(axis, direction: direction, duration: swipeTime)
                // The cards start moving with the fingers.
                DispatchQueue.main.asyncAfter(deadline: .now() + swipeTime * 0.4) {
                    if axis == .vertical { self.view.stack.stepFolder(direction) }
                    else { self.view.stack.stepImageByWheel(direction) }
                }
            }))
        }
        if folders.count >= 2 { swipe(.vertical, 1) }
        if folder.imageCount >= 2 { swipe(.horizontal, 1) }
        if folder.imageCount >= 2 || folders.count >= 2 {
            let clockTime: CFTimeInterval = 3.2
            // Each step's number is the wait until the next one. The hour hand ticks one notch at
            // 35% of the clock's time; the image changes a moment later.
            steps.append((clockTime * 0.6, { overlay.tickClock(duration: clockTime) }))
            steps.append((2.0, { [weak self] in self?.advanceCurrent() }))
        }

        // Press and hold (a little right of and below the middle) into Adjust mode, then lift.
        steps.append((2.0, { [weak self] in
            guard let self = self else { return }
            let w = self.view.frame
            overlay.pointerDown(at: CGPoint(x: w.minX + w.width * 0.6, y: w.minY + w.height * 0.4))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { if self.demoRunning { self.beginAdjust() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if self.demoRunning { overlay.pointerUp() } }
        }))
        // Grab the handle's corner and drag it in to the smallest size, let go; then grab the
        // widget and move it a little. Adjust mode ends shortly after.
        let smaller = Array(fitting.filter { $0 < startSide }.reversed())
        steps.append((0, { [weak self] in
            guard let self = self, self.adjusting else { self?.demoRunning = false; return }
            self.restartAdjustTimeout()
            self.root.pauseAdjust()
            overlay.pointerDown(at: self.demoCorner(side: ShadowView.widgetRect(in: self.panel.frame).width))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.demoDrag(smaller[...], on: screen) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        guard self.demoRunning else { return }
                        overlay.pointerUp()
                        self.settle(to: ShadowView.widgetRect(in: self.panel.frame), on: screen)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            self.demoMove(on: screen) {
                                // Adjust mode ends; a while later the widget goes back to where
                                // it was before the demo.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                    guard self.demoRunning else { return }
                                    self.demoRunning = false
                                    self.endAdjust()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                                        self.demoRestore(original, on: screen)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }))
        demoSteps = steps.map { $0.1 }
        // A few seconds first, to start the screen recording.
        var at: CFTimeInterval = 4
        for (gap, step) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                guard let self = self, self.demoRunning, !self.demoSteps.isEmpty else { return }
                self.demoSteps.removeFirst()
                step()
            }
            at += gap
        }
    }

    /// The demo's corner drag: one size at a time while the finger holds the corner, with a short
    /// stick at each size. Moves the window only; `settle` afterwards does the rest.
    private func demoDrag(_ sides: ArraySlice<CGFloat>, on screen: NSScreen, done: @escaping () -> Void) {
        guard demoRunning, adjusting, let side = sides.first else { done(); return }
        restartAdjustTimeout()
        let duration: CFTimeInterval = 0.35
        root.demo.pointerMove(to: demoCorner(side: side), duration: duration)
        settling = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.panel.animator().setFrame(ShadowView.windowFrame(around: self.demoResized(to: side)), display: true)
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.settling = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.demoDrag(sides.dropFirst(), on: screen, done: done)
            }
        })
    }

    /// The demo's move: the finger presses on the widget, drags it toward the screen's middle a
    /// little, and lets go. `settle` finishes it like a real drag.
    private func demoMove(on screen: NSScreen, done: @escaping () -> Void) {
        guard demoRunning, adjusting else { done(); return }
        restartAdjustTimeout()
        root.pauseAdjust()
        let f = ShadowView.widgetRect(in: panel.frame)
        let middle = safeArea(screen)
        let dx: CGFloat = f.midX < middle.midX ? 140 : -140
        let dy: CGFloat = f.midY < middle.midY ? 60 : -60
        let target = clamped(f.offsetBy(dx: dx, dy: dy), in: middle).integral
        let finger = CGPoint(x: ShadowView.insets.left + f.width * 0.6, y: ShadowView.insets.bottom + f.height * 0.4)
        root.demo.pointerDown(at: finger)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard self.demoRunning, self.adjusting else { done(); return }
            self.settling = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.7
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.panel.animator().setFrame(ShadowView.windowFrame(around: target), display: true)
            }, completionHandler: {
                self.settling = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    guard self.demoRunning else { done(); return }
                    self.root.demo.pointerUp()
                    self.settle(to: ShadowView.widgetRect(in: self.panel.frame), on: screen)
                    done()
                }
            })
        }
    }

    /// After the demo: back to the size and place it had before, unless the user is adjusting.
    private func demoRestore(_ frame: CGRect, on screen: NSScreen) {
        guard !adjusting, !demoRunning, !holdingChanges else { return }
        settling = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.6
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.panel.animator().setFrame(ShadowView.windowFrame(around: frame), display: true)
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            self.settling = false
            self.remember(frame, on: screen)
            if self.placeWindow() { self.displayCurrent() }
            self.syncConfig()
            self.refreshPending()
        })
    }

    /// The handle's corner, a little inside, in the window's own coordinates for a widget of `side`.
    private func demoCorner(side: CGFloat) -> CGPoint {
        let c = handleCorner()
        let left = c == .topLeft || c == .bottomLeft
        let bottom = c == .bottomLeft || c == .bottomRight
        let inset: CGFloat = 10
        let i = ShadowView.insets
        return CGPoint(x: i.left + (left ? inset : side - inset), y: i.bottom + (bottom ? inset : side - inset))
    }

    /// The widget at `side`, resized from the handle's corner (the opposite corner stays put).
    private func demoResized(to side: CGFloat) -> CGRect {
        let c = handleCorner()
        let left = c == .topLeft || c == .bottomLeft
        let bottom = c == .bottomLeft || c == .bottomRight
        let f = ShadowView.widgetRect(in: panel.frame)
        let a = CGPoint(x: left ? f.maxX : f.minX, y: bottom ? f.maxY : f.minY)
        return CGRect(x: left ? a.x - side : a.x, y: bottom ? a.y - side : a.y, width: side, height: side)
    }

    // MARK: - Adjust mode (§5.6)

    @objc private func beginAdjust() {
        guard !adjusting else { return }
        adjusting = true
        rotationTimer?.invalidate()
        rotationTimer = nil
        showHandle()
        // Clicks anywhere else end it. A global monitor sees only other apps' events and needs no permission.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.endAdjust()
        }
        restartAdjustTimeout()
    }

    /// Puts the handle on the corner facing the screen's middle, tinted from the image there.
    private func showHandle() {
        let corner = handleCorner()
        var tint: CGColor?
        if let folder = currentFolder, folder.state == .ok, let name = folder.currentName,
           let image = decoded[cacheKey(folder, name)] {
            tint = AdjustHandleView.cornerColor(of: image, corner: corner)
        }
        root.handle.tint = tint
        root.setAdjusting(true, handleAt: corner)
    }

    private func endAdjust() {
        guard adjusting else { return }
        // Adjust ended by a click elsewhere, a desktop switch etc. during the demo: the demo stops
        // cleanly instead of playing on half-way (its last step ends Adjust with no steps left).
        if demoRunning {
            demoRunning = false
            demoSteps.removeAll()
            root.demo.pointerUp()
        }
        if dragGrab != nil { finishDrag() }
        if let anchor = resizeAnchor { finishResize(anchor) }
        adjusting = false
        adjustTimeoutItem?.cancel()
        adjustTimeoutItem = nil
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        outsideClickMonitor = nil
        root.setAdjusting(false, handleAt: handleCorner())
        scheduleTimer()
    }

    /// One-shot, only while adjusting: restarted by each click or drag on the widget.
    private func restartAdjustTimeout() {
        guard adjusting else { return }
        adjustTimeoutItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.endAdjust() }
        adjustTimeoutItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.adjustTimeout, execute: item)
    }

    // MARK: - Moving (§5.5, §5.6)

    private func drag(_ phase: WidgetView.DragPhase) {
        guard adjusting, !settling, resizeAnchor == nil else { return }
        let mouse = NSEvent.mouseLocation
        switch phase {
        case .began:
            let frame = ShadowView.widgetRect(in: panel.frame)
            dragGrab = CGPoint(x: mouse.x - frame.minX, y: mouse.y - frame.minY)
        case .moved:
            guard let grab = dragGrab else { return }
            restartAdjustTimeout()
            // Follows the pointer live; held inside the safe margin of the display the pointer is on,
            // so it can cross to another display.
            let side = ShadowView.widgetRect(in: panel.frame).width
            let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? panel.screen ?? screenForWidget()
            let area = screen.visibleFrame.insetBy(dx: Self.safeMargin, dy: Self.safeMargin)
            let x = min(max(mouse.x - grab.x, area.minX), max(area.minX, area.maxX - side))
            let y = min(max(mouse.y - grab.y, area.minY), max(area.minY, area.maxY - side))
            let window = ShadowView.windowFrame(around: CGRect(x: x, y: y, width: side, height: side))
            panel.setFrameOrigin(window.origin)
        case .ended:
            if dragGrab != nil { finishDrag() }
            restartAdjustTimeout()
        }
    }

    private func finishDrag() {
        dragGrab = nil
        let frame = ShadowView.widgetRect(in: panel.frame)
        let screen = screen(containing: CGPoint(x: frame.midX, y: frame.midY))
        settle(to: magnetic(frame, in: safeArea(screen)), on: screen)
    }

    // MARK: - Resizing (§5.7)

    private func resize(_ phase: WidgetView.DragPhase, _ corner: WidgetCorner) {
        guard adjusting, !settling, dragGrab == nil else { return }
        restartAdjustTimeout()
        let left = corner == .topLeft || corner == .bottomLeft
        let bottom = corner == .bottomLeft || corner == .bottomRight
        switch phase {
        case .began:
            // The opposite corner stays fixed. The wiggle pauses while the size changes
            // (it turns around the widget's center, which moves).
            let f = ShadowView.widgetRect(in: panel.frame)
            resizeAnchor = CGPoint(x: left ? f.maxX : f.minX, y: bottom ? f.maxY : f.minY)
            root.pauseAdjust()
        case .moved:
            guard let a = resizeAnchor else { return }
            // Follows the pointer, sticking magnetically near each size; the opposite corner stays
            // put. Only sizes that fit (size limits, safe margin).
            let mouse = NSEvent.mouseLocation
            let wanted = (abs(mouse.x - a.x) + abs(mouse.y - a.y)) / 2
            let limit = maxResize(from: a, left: left, bottom: bottom)
            let fitting = Self.sizes.filter { $0 <= limit }
            let side = Self.magnetized(wanted, sizes: fitting.isEmpty ? [Self.sizes[0]] : fitting)
            let frame = CGRect(x: left ? a.x - side : a.x, y: bottom ? a.y - side : a.y, width: side, height: side)
            panel.setFrame(ShadowView.windowFrame(around: frame), display: true)
        case .ended:
            if let a = resizeAnchor { finishResize(a) }
        }
    }

    /// The largest side the widget can grow to from the fixed corner, toward the dragged one.
    private func maxResize(from a: CGPoint, left: Bool, bottom: Bool) -> CGFloat {
        let screen = panel.screen ?? screenForWidget()
        let area = safeArea(screen)
        let roomX = left ? a.x - area.minX : area.maxX - a.x
        let roomY = bottom ? a.y - area.minY : area.maxY - a.y
        return min(Self.sizes[Self.sizes.count - 1], Self.maxSide(on: screen), roomX, roomY)
    }

    /// On release: the size it's on (from the fixed corner), onto a margin if close.
    private func finishResize(_ a: CGPoint) {
        resizeAnchor = nil
        let f = ShadowView.widgetRect(in: panel.frame)
        let left = f.midX < a.x
        let bottom = f.midY < a.y
        let screen = panel.screen ?? screenForWidget()
        let side = Self.nearestSize(to: f.width, fitting: max(Self.sizes[0], maxResize(from: a, left: left, bottom: bottom)))
        var frame = CGRect(x: left ? a.x - side : a.x, y: bottom ? a.y - side : a.y, width: side, height: side)
        frame = magnetic(clamped(frame, in: safeArea(screen)), in: safeArea(screen))
        settle(to: frame, on: screen)
    }

    // MARK: - Settling (§5.5)

    private func screen(containing point: CGPoint) -> NSScreen {
        NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? panel.screen ?? screenForWidget()
    }

    /// The usable area minus the safe margin.
    private func safeArea(_ screen: NSScreen) -> CGRect {
        screen.visibleFrame.insetBy(dx: Self.safeMargin, dy: Self.safeMargin)
    }

    private func clamped(_ f: CGRect, in area: CGRect) -> CGRect {
        var r = f
        r.origin.x = min(max(f.minX, area.minX), max(area.minX, area.maxX - f.width))
        r.origin.y = min(max(f.minY, area.minY), max(area.minY, area.maxY - f.height))
        return r
    }

    /// Magnetic margins: within `snapDistance` of an edge of the safe area, the widget goes onto it.
    private func magnetic(_ f: CGRect, in area: CGRect) -> CGRect {
        var r = f
        if f.minX - area.minX < Self.snapDistance { r.origin.x = area.minX }
        else if area.maxX - f.maxX < Self.snapDistance { r.origin.x = area.maxX - f.width }
        if f.minY - area.minY < Self.snapDistance { r.origin.y = area.minY }
        else if area.maxY - f.maxY < Self.snapDistance { r.origin.y = area.maxY - f.height }
        return r
    }

    /// Glides the widget to its final frame, then remembers the display, position and size,
    /// re-decodes sharp at the new size and resumes the wiggle.
    private func settle(to frame: CGRect, on screen: NSScreen, duration: CFTimeInterval = 0.22) {
        let finish = { [weak self] in
            guard let self = self else { return }
            self.settling = false
            // Moving or resizing it yourself makes this display its home.
            self.remember(frame, on: screen)
            if self.placeWindow() { self.displayCurrent() }
            self.syncConfig()
            if self.adjusting {
                self.root.resumeAdjust()
                self.showHandle()
            }
            self.refreshPending()
        }
        let target = ShadowView.windowFrame(around: frame)
        if target == panel.frame || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finish()
            return
        }
        settling = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.panel.animator().setFrame(target, display: true)
        }, completionHandler: finish)
    }

    /// The handle sits on the corner that faces the middle of the screen.
    private func handleCorner() -> WidgetCorner {
        let usable = (panel.screen ?? screenForWidget()).visibleFrame
        let widgetFrame = ShadowView.widgetRect(in: panel.frame)
        let center = CGPoint(x: widgetFrame.midX, y: widgetFrame.midY)
        let right = center.x < usable.midX
        let top = center.y < usable.midY
        if top { return right ? .topRight : .topLeft }
        return right ? .bottomRight : .bottomLeft
    }

    // MARK: - Menu actions

    @objc private func showInFinder() {
        guard let folder = currentFolder else { return }
        if let imageURL = folder.currentImageURL, folder.state == .ok {
            NSWorkspace.shared.activateFileViewerSelecting([imageURL])
        } else if let url = folder.url {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func setInterval(_ sender: NSMenuItem) {
        guard let folder = currentFolder, let raw = sender.representedObject as? String,
              let interval = RotationInterval(rawValue: raw) else { return }
        folder.config.interval = interval
        if folder.config.lastChanged == nil { folder.config.lastChanged = Date() }
        persist(folder)
        scheduleTimer()
    }

    /// Adds one or more folders (⌘-click to pick several), up to the limit, right after the
    /// visible one. The same folder may be added more than once: each copy has its own shuffle
    /// and rotation interval (§6.1).
    @objc private func addFolder() {
        guard folders.count < Self.maxFolders else { return }
        let urls = chooseFolders(message: "Choose folders of images. Deck6 shows the images inside them.",
                                 prompt: "Add", multiple: true)
        guard !urls.isEmpty else { return }
        let hadFolders = !folders.isEmpty
        // In picking order, right after the visible folder.
        var index = hadFolders ? currentIndex + 1 : 0
        for url in urls.prefix(Self.maxFolders - folders.count) {
            let id = "f" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
            let config = FolderConfig(id: id, path: url.path,
                                      bookmark: (try? url.bookmarkData())?.base64EncodedString(),
                                      interval: .everyHour, currentImage: nil, lastChanged: Date())
            let folder = Folder(config: config, bag: nil)
            folder.resolve()
            folder.scan()
            folders.insert(folder, at: index)
            persist(folder)
            index += 1
        }
        let first = hadFolders ? currentIndex + 1 : 0
        // The widget scrolls to the (first) new folder, like a wheel step (§6.1). It shows it at
        // once when there's nothing on screen to scroll from.
        if hadFolders, view.stack.hasImage, !view.stack.isHidden, !view.stack.isBusy {
            syncConfig()
            scrollToAddedFolder(first)
        } else {
            currentIndex = first
            syncConfig()
            displayCurrent()
            scheduleTimer()
        }
    }

    /// Decodes the new folder's image first, so the step doesn't bounce off an empty card.
    private func scrollToAddedFolder(_ target: Int) {
        let step = { [weak self] in
            guard let self = self, self.folders.indices.contains(target),
                  target == (self.currentIndex + 1) % self.folders.count, !self.view.stack.isBusy
            else { return }
            self.view.stack.centerFolder = self.currentIndex
            self.view.stack.stepFolder(1)
        }
        let folder = folders[target]
        if folder.state == .ok, let name = folder.currentName {
            image(for: folder, name) { _ in step() }
        } else {
            step()
        }
    }

    @objc private func moveUp() { moveCurrent(by: -1) }
    @objc private func moveDown() { moveCurrent(by: 1) }

    /// Rearranges the stack (§6.1). The dots flash briefly to show the new position.
    private func moveCurrent(by offset: Int) {
        let target = currentIndex + offset
        guard folders.indices.contains(currentIndex), folders.indices.contains(target) else { return }
        folders.swapAt(currentIndex, target)
        currentIndex = target
        syncConfig()
        view.stack.centerFolder = currentIndex
        dots.setCount(folders.count)
        dots.setProgress(CGFloat(currentIndex))
        dots.show()
        if !menuOpen { dots.hideSoon() }
        moveRow?.update(index: currentIndex, count: folders.count)
        trimCacheAndPreload()
    }

    @objc private func removeFolder() {
        guard let folder = currentFolder else { return }
        store.deleteBag(id: folder.config.id)
        folders.remove(at: currentIndex)
        currentIndex = folders.isEmpty ? 0 : min(currentIndex, folders.count - 1)
        decoded.removeAll()
        syncConfig()
        displayCurrent()
        scheduleTimer()
    }

    /// Back to the first-launch state; the folders and their files are untouched.
    @objc private func removeAllFolders() {
        for folder in folders { store.deleteBag(id: folder.config.id) }
        folders.removeAll()
        currentIndex = 0
        decoded.removeAll()
        syncConfig()
        displayCurrent()
        scheduleTimer()
    }

    @objc private func locateFolder() {
        guard let folder = currentFolder,
              let url = chooseFolder(message: "Where is “\(folder.name)”? Choose the folder to show it again.",
                                     prompt: "Choose")
        else { return }
        folder.relocate(to: url)
        folder.scan()
        persist(folder)
        displayCurrent()
        scheduleTimer()
    }

    /// Starts Deck6 when you log in (`SMAppService`, no permission needed). macOS keeps the real
    /// setting (you can also change it in System Settings › Login Items); the config mirrors it.
    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSLog("Deck6: Open at Login failed: %@", error.localizedDescription)
        }
        // Turned off in System Settings before: macOS needs the switch flipped there.
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        let on = service.status == .enabled
        store.update { $0.openAtLogin = on }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// The standard About panel with a link to the project. Like the folder picker, Deck6
    /// activates only while it's open, then hands focus back.
    @objc private func showAbout() {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSMutableAttributedString(string: "Fully offline. Never changes your files.\n",
                                                attributes: [.font: NSFont.systemFont(ofSize: 11),
                                                             .foregroundColor: NSColor.secondaryLabelColor])
        let url = "https://github.com/nicholas-sch/Deck6"
        credits.append(NSAttributedString(string: "github.com/nicholas-sch/Deck6",
                                          attributes: [.font: NSFont.systemFont(ofSize: 11),
                                                       .link: URL(string: url) as Any]))
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        guard let about = NSApp.windows.first(where: { $0.isVisible && $0 !== panel && $0.canBecomeKey }) else { return }
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: about,
                                                       queue: .main) { _ in
            if let t = token { NotificationCenter.default.removeObserver(t) }
            if let previous = previous, previous != NSRunningApplication.current { previous.activate(options: []) }
        }
    }

    /// The standard folder picker. Deck6 activates only while it's open, then hands focus back.
    private func chooseFolder(message: String, prompt: String) -> URL? {
        chooseFolders(message: message, prompt: prompt, multiple: false).first
    }

    private func chooseFolders(message: String, prompt: String, multiple: Bool) -> [URL] {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)

        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.canCreateDirectories = true
        open.allowsMultipleSelection = multiple
        open.message = message
        open.prompt = prompt
        let usedKey = "folderPickerUsed"
        if !UserDefaults.standard.bool(forKey: usedKey) {
            open.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            UserDefaults.standard.set(true, forKey: usedKey)
        }
        let response = open.runModal()

        if let previous = previous, previous.processIdentifier != NSRunningApplication.current.processIdentifier {
            previous.activate(options: [])
        } else {
            NSApp.hide(nil)
            panel.orderFrontRegardless()
        }
        return response == .OK ? open.urls : []
    }
}

// MARK: - Stack data

extension WidgetController: StackViewDataSource {
    func stackFolderCount() -> Int { folders.count }

    func stackImage(folder index: Int) -> CGImage? {
        guard folders.indices.contains(index) else { return nil }
        let folder = folders[index]
        return cachedOrRequest(folder, folder.currentName)
    }

    func stackNeighborImage(_ direction: Int) -> CGImage? {
        guard let folder = currentFolder else { return nil }
        return cachedOrRequest(folder, direction > 0 ? folder.peekNext : folder.peekPrevious)
    }

    func stackPrefetch(_ direction: Int) {
        guard let folder = currentFolder else { return }
        _ = cachedOrRequest(folder, folder.peekTwo(direction))
    }

    func stackImageIsClear(_ image: CGImage) -> Bool {
        decoded.contains { $0.value === image && transparent.contains($0.key) }
    }

    func stackFolderHasImage(_ index: Int) -> Bool {
        folders.indices.contains(index) && folders[index].state == .ok
    }

    func stackCanStep(_ direction: Int) -> Bool {
        guard let folder = currentFolder, folder.state == .ok else { return false }
        return direction > 0 ? folder.imageCount >= 2 : folder.peekPrevious != nil
    }
}

// MARK: - Stack events

extension WidgetController: StackViewDelegate {
    func stackInteraction(_ active: Bool) {
        view.setMoving(active)
        if !active {
            refreshPending()
            displayCurrent()
            trimCacheAndPreload()
            scheduleTimer()
        }
    }

    func stackFolderProgress(_ position: CGFloat) {
        dots.setCount(folders.count)
        dots.setProgress(position)
        dots.show()
    }

    func stackSettled(onFolder index: Int) {
        trace("stackSettled \(index) (was \(currentIndex))")
        currentIndex = index
        syncConfig()
        updateAccessibility()
        dots.setProgress(CGFloat(index))
        dots.hideSoon()
    }

    /// A swipe committed: move the folder's deck and restart its clock (§6.4).
    func stackImageChanged(_ direction: Int) {
        guard let folder = currentFolder else { return }
        if direction > 0 { folder.advance() } else { folder.retreat() }
        folder.config.lastChanged = Date()
        persist(folder)
        updateAccessibility()
    }
}

// MARK: - Scrolling (§7.1)

extension WidgetController: ScrollInputDelegate {
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func scrollBegan(_ axis: ScrollAxis) -> Bool {
        // A scroll may catch the stack mid-animation (like the iPhone); the stack decides.
        guard !menuOpen, !adjusting else { return false }
        if axis == .vertical {
            guard folders.count >= 2 else { return false }
            // Only at rest: mid-landing, "hidden" would be judged by the wrong folder.
            if !view.stack.isBusy { catchUpHiddenFolders() }
            // Reduce Motion: no following; the release becomes one crossfaded step.
            if reduceMotion { reducedTravel = 0; return true }
            return view.stack.beginVertical()
        } else {
            guard let folder = currentFolder, folder.state == .ok, folder.imageCount >= 2 else { return false }
            if reduceMotion { reducedTravel = 0; return true }
            return view.stack.beginHorizontal()
        }
    }

    func scrollChanged(_ axis: ScrollAxis, by delta: CGFloat) {
        if reduceMotion { reducedTravel += delta; return }
        if axis == .vertical { view.stack.trackVertical(delta) } else { view.stack.trackHorizontal(delta) }
    }

    func scrollEnded(_ axis: ScrollAxis, velocity: CGFloat, average: CGFloat) {
        if reduceMotion {
            if abs(reducedTravel) > 40 { scrollStep(axis, direction: reducedTravel > 0 ? 1 : -1) }
            return
        }
        if axis == .vertical {
            view.stack.endVertical(velocity: velocity, average: average)
        } else {
            view.stack.endHorizontal(velocity: velocity, average: average)
        }
    }

    func scrollCatchAxis() -> ScrollAxis? {
        guard !menuOpen, !adjusting, !reduceMotion else { return nil }
        return view.stack.catchableAxis
    }

    func scrollStep(_ axis: ScrollAxis, direction: Int) {
        guard !menuOpen, !adjusting else { return }
        if axis == .vertical {
            guard folders.count >= 2 else { return }
            if !view.stack.isBusy { catchUpHiddenFolders() }
            view.stack.stepFolder(direction)
        } else if reduceMotion {
            if direction > 0 { advanceCurrent() } else { retreatCurrent() }
        } else {
            view.stack.stepImageByWheel(direction)
        }
    }

    /// Folders out of view follow the same clock: any that are overdue move on one image before
    /// they scroll into view, so nothing changes in front of you (§6.4).
    private func catchUpHiddenFolders() {
        let now = Date()
        for (i, folder) in folders.enumerated() where i != currentIndex {
            guard let seconds = folder.config.interval.seconds, folder.state == .ok, folder.imageCount > 1,
                  let last = folder.config.lastChanged, now.timeIntervalSince(last) >= seconds else { continue }
            folder.advance()
            folder.config.lastChanged = now
            persist(folder)
        }
    }
}
