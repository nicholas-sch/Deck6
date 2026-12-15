import AppKit

/// Runs one widget: its window, folders, rotation timing and right-click menu.
final class WidgetController: NSObject, NSMenuDelegate {
    static let maxFolders = 6
    static let safeMargin: CGFloat = 16
    static let minSide: CGFloat = 140
    static let autoChangeDuration: CFTimeInterval = 0.6

    private let store: ConfigStore
    private var widget = WidgetConfig.makeDefault()
    private var folders: [Folder] = []
    private var currentIndex = 0

    private let panel: WidgetPanel
    private let view: WidgetView
    private let loader = ImageLoader()

    /// Decoded images, keyed by "<folder-id>/<file name>". Holds the current and next image only.
    private var decoded: [String: CGImage] = [:]
    private var displayToken = 0

    private var rotationTimer: Timer?
    private var systemAsleep = false
    private var displayAsleep = false
    private var screenLocked = false
    private var menuOpen = false

    init(store: ConfigStore) {
        self.store = store
        panel = WidgetPanel(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        view = WidgetView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        super.init()
        panel.contentView = view
        view.menuProvider = { [weak self] in self?.buildMenu() ?? NSMenu() }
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
        view.pulse()
    }

    /// Writes the in-memory state into the config (saved within a second).
    func syncConfig() {
        widget.folders = folders.map { $0.config }
        widget.currentFolder = currentIndex
        let snapshot = widget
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

    private func placeWindow() {
        let screen = screenForWidget()
        let usable = screen.visibleFrame
        let maxSide = min(usable.width * 0.45, usable.height * 0.5)
        var side = CGFloat(widget.size ?? Double((usable.height * 0.30).rounded()))
        side = min(max(side, Self.minSide), maxSide).rounded()

        let m = Self.safeMargin
        let ox = min(max(CGFloat(widget.origin.x), m), max(m, usable.width - m - side))
        let oy = min(max(CGFloat(widget.origin.y), m), max(m, usable.height - m - side))
        let frame = NSRect(x: usable.minX + ox, y: usable.maxY - oy - side, width: side, height: side)

        if panel.frame.size != frame.size { decoded.removeAll() }
        panel.setFrame(frame, display: true)
        view.cornerRadius = min(max(side * 0.11, 18), 32)
        view.layoutSubtreeIfNeeded()
        panel.invalidateShadow()

        widget.display = Self.displayID(screen)
        widget.size = Double(side)
        widget.origin = ConfigPoint(x: Double(ox), y: Double(oy))
    }

    private func screenForWidget() -> NSScreen {
        if let id = widget.display, let match = NSScreen.screens.first(where: { Self.displayID($0) == id }) {
            return match
        }
        return NSScreen.main ?? NSScreen.screens[0]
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
        loader.load(url, pixelSize: pixelSize) { [weak self] image in
            if let image = image { self?.decoded[key] = image }
            completion(image)
        }
    }

    /// Keeps only the current and next image of the visible folder decoded, then pre-decodes the next.
    private func trimCacheAndPreload() {
        guard let folder = currentFolder, let current = folder.currentName else {
            decoded.removeAll()
            return
        }
        var keep: Set<String> = [cacheKey(folder, current)]
        if let next = folder.peekNext { keep.insert(cacheKey(folder, next)) }
        decoded = decoded.filter { keep.contains($0.key) }
        if let next = folder.peekNext, decoded[cacheKey(folder, next)] == nil {
            image(for: folder, next) { _ in }
        }
    }

    /// Shows the visible folder's current image (or its state message) without animation.
    private func displayCurrent() {
        displayToken += 1
        let token = displayToken
        guard let folder = currentFolder else {
            decoded.removeAll()
            view.showMessage("Right-click to add a folder")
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
                    self.view.showImage(image)
                    self.trimCacheAndPreload()
                } else {
                    _ = folder.markUnreadable(name)
                    self.persist(folder)
                    self.displayCurrent()
                }
            }
        }
    }

    /// Moves the visible folder to its next image with the card animation (§7.3).
    private func advanceCurrent() {
        guard let folder = currentFolder else { return }
        folder.scan()
        guard folder.state == .ok, folder.imageCount > 1, let name = folder.advance() else {
            displayCurrent()
            scheduleTimer()
            return
        }
        folder.config.lastChanged = Date()
        persist(folder)
        showAdvanced(folder, name, attempts: 0)
        scheduleTimer()
    }

    private func showAdvanced(_ folder: Folder, _ name: String, attempts: Int) {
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
            if self.view.cards.isHidden || !self.view.cards.hasImage {
                self.view.showImage(image)
                self.trimCacheAndPreload()
                return
            }
            self.view.playNext(image, duration: Self.autoChangeDuration) {
                [weak self] in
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
        guard screenAvailable, let folder = currentFolder, folder.state == .ok, folder.imageCount > 1,
              let seconds = folder.config.interval.seconds
        else { return }

        let now = Date()
        let last = folder.config.lastChanged ?? now
        let due = max(last.addingTimeInterval(seconds), now.addingTimeInterval(1))
        let timer = Timer(fireAt: due, interval: 0, target: self, selector: #selector(rotationDue),
                          userInfo: nil, repeats: false)
        timer.tolerance = min(seconds * 0.1, 60)
        RunLoop.main.add(timer, forMode: .common)
        rotationTimer = timer
    }

    @objc private func rotationDue() {
        rotationTimer = nil
        // Never change in front of an open menu or during an animation; both reschedule when done.
        guard screenAvailable, !menuOpen, !view.cards.isAnimating else { return }
        guard let folder = currentFolder, let seconds = folder.config.interval.seconds else { return }
        let last = folder.config.lastChanged ?? Date()
        if Date().timeIntervalSince(last) >= seconds - 1 {
            advanceCurrent()
        } else {
            scheduleTimer()
        }
    }

    /// On launch, wake and unlock: every overdue folder moves forward exactly one image (§6.4).
    private func catchUp() {
        let now = Date()
        for folder in folders {
            folder.scan()
            defer { persist(folder) }
            guard let seconds = folder.config.interval.seconds else { continue }
            guard let last = folder.config.lastChanged, last <= now else {
                // New folder, or the clock jumped backwards.
                folder.config.lastChanged = now
                continue
            }
            if now.timeIntervalSince(last) >= seconds, folder.state == .ok, folder.imageCount > 1 {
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

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenDidLock),
                        name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenDidUnlock),
                        name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
    }

    @objc private func systemWillSleep() { systemAsleep = true; scheduleTimer() }
    @objc private func displaysDidSleep() { displayAsleep = true; scheduleTimer() }
    @objc private func screenDidLock() { screenLocked = true; scheduleTimer() }

    @objc private func systemDidWake() { systemAsleep = false; returnFromAway() }
    @objc private func displaysDidWake() { displayAsleep = false; returnFromAway() }
    @objc private func screenDidUnlock() { screenLocked = false; returnFromAway() }

    private func returnFromAway() {
        guard screenAvailable else { return }
        catchUp()
    }

    @objc private func screenParametersChanged() {
        placeWindow()
        syncConfig()
        displayCurrent()
    }

    // MARK: - Menu (§8)

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        if let folder = currentFolder {
            folder.scan()
            let header: String
            if folder.state == .ok {
                header = "\(folder.name) · \(folder.positionInRound) of \(folder.imageCount)"
            } else {
                header = folder.name
            }
            let headerItem = NSMenuItem(title: header, action: nil, keyEquivalent: "")
            headerItem.isEnabled = false
            menu.addItem(headerItem)
            menu.addItem(.separator())

            if folder.state == .missing {
                menu.addItem(item("Locate “\(folder.name)”…", #selector(locateFolder)))
            } else {
                if folder.state == .ok, folder.imageCount >= 2 {
                    menu.addItem(item("Next Image", #selector(nextImage)))
                }
                menu.addItem(item("Show in Finder", #selector(showInFinder)))
                menu.addItem(intervalItem(for: folder))
            }
            menu.addItem(.separator())
        }

        let add = item("Add Folder…", #selector(addFolder))
        if folders.count >= Self.maxFolders {
            add.isEnabled = false
            add.toolTip = "A widget holds up to \(Self.maxFolders) folders. Remove one to add another."
        }
        menu.addItem(add)
        if let folder = currentFolder {
            menu.addItem(item("Remove “\(folder.name)”", #selector(removeFolder)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit Deck6", #selector(quit)))
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func intervalItem(for folder: Folder) -> NSMenuItem {
        let parent = NSMenuItem(title: "Rotation Interval", action: nil, keyEquivalent: "")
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
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        // If a change came due while the menu was open, it happens now.
        DispatchQueue.main.async { [weak self] in self?.scheduleTimer() }
    }

    // MARK: - Menu actions

    @objc private func nextImage() {
        menuOpen = false
        advanceCurrent()
    }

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

    @objc private func addFolder() {
        guard folders.count < Self.maxFolders,
              let url = chooseFolder(message: "Choose a folder of images. Deck6 shows the images inside it.",
                                     prompt: "Add Folder")
        else { return }

        if let existing = folders.firstIndex(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) {
            currentIndex = existing
        } else {
            let id = "f" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
            let config = FolderConfig(id: id, path: url.path,
                                      bookmark: (try? url.bookmarkData())?.base64EncodedString(),
                                      interval: .everyHour, currentImage: nil, lastChanged: Date())
            let folder = Folder(config: config, bag: nil)
            folder.resolve()
            folder.scan()
            let index = folders.isEmpty ? 0 : currentIndex + 1
            folders.insert(folder, at: index)
            currentIndex = index
            persist(folder)
        }
        syncConfig()
        displayCurrent()
        scheduleTimer()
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

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// The standard folder picker. Deck6 activates only while it's open, then hands focus back.
    private func chooseFolder(message: String, prompt: String) -> URL? {
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)

        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.canCreateDirectories = true
        open.allowsMultipleSelection = false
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
        return response == .OK ? open.url : nil
    }
}
