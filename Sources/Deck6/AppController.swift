import AppKit

final class AppController: NSObject, NSApplicationDelegate {
    /// Sent by a second copy of Deck6 to the running one, which then brings the widget over (§5.1).
    static let reopenNotification = NSNotification.Name("io.github.nicholas-sch.deck6.reopen")

    private var store: ConfigStore?
    private var widget: WidgetController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isAnotherCopyRunning() {
            // Only one copy runs. Hand over to it instead of quitting silently.
            DistributedNotificationCenter.default().postNotificationName(
                Self.reopenNotification, object: nil, userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return
        }
        let store = ConfigStore()
        store.load()
        self.store = store

        let widget = WidgetController(store: store)
        widget.start()
        self.widget = widget

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reopenRequested), name: Self.reopenNotification, object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    /// Opening Deck6 again (Finder, Spotlight, Launchpad, `open`) while it runs.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        widget?.bringToActiveSpace()
        return false
    }

    @objc private func reopenRequested() {
        widget?.bringToActiveSpace()
    }

    func applicationWillTerminate(_ notification: Notification) {
        widget?.syncConfig()
        store?.flush()
    }

    private func isAnotherCopyRunning() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let me = NSRunningApplication.current
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != me.processIdentifier }
    }
}
