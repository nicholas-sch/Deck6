import AppKit

/// The menu's "Move ↑ ↓" row (§8). A custom view, so clicking an arrow moves the folder and
/// keeps the menu open: a normal menu item always closes the menu.
final class MoveRowView: NSView {
    let up: NSButton
    let down: NSButton
    private let label: NSTextField

    init(target: AnyObject, up upAction: Selector, down downAction: Selector) {
        up = MoveRowView.arrow("↑", label: "Move Up", target: target, action: upAction)
        down = MoveRowView.arrow("↓", label: "Move Down", target: target, action: downAction)
        label = NSTextField(labelWithString: "Move")
        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = .labelColor
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        autoresizingMask = [.width]

        label.sizeToFit()
        label.frame.origin = CGPoint(x: 12, y: (bounds.height - label.frame.height) / 2)
        addSubview(label)

        let w: CGFloat = 64, h: CGFloat = 20, gap: CGFloat = 6, right: CGFloat = 12
        down.frame = NSRect(x: bounds.width - right - w, y: (bounds.height - h) / 2, width: w, height: h)
        up.frame = NSRect(x: down.frame.minX - gap - w, y: down.frame.minY, width: w, height: h)
        for b in [up, down] {
            b.autoresizingMask = [.minXMargin]
            addSubview(b)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Move")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Greys out the arrow that doesn't apply on the first or last folder.
    func update(index: Int, count: Int) {
        up.isEnabled = index > 0
        down.isEnabled = index < count - 1
    }

    private static func arrow(_ title: String, label: String, target: AnyObject, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.bezelStyle = .recessed
        b.controlSize = .small
        b.font = NSFont.menuFont(ofSize: 0)
        b.setAccessibilityLabel(label)
        return b
    }
}
