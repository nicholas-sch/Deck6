import AppKit

/// The widget's window: borderless, on the desktop layer, never key (§5.1, Appendix A).
final class WidgetPanel: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // Deck6 draws its own (ShadowView)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        // One desktop only: no .canJoinAllSpaces. Stationary keeps it put in Mission Control
        // and Show Desktop; ignoresCycle keeps it out of ⌘-`.
        collectionBehavior = [.stationary, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
