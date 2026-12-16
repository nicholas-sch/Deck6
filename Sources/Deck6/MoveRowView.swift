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

/// The menu's header (§8): the folder name, then "· 12 of 48" in grey, on one line. It
/// highlights like a menu item, and clicking it shows the folder in Finder.
final class HeaderRowView: NSView {
    private let name: String
    private let detail: String?
    private let action: () -> Void
    private let font = NSFont.menuFont(ofSize: 0)

    init(name: String, detail: String?, action: @escaping () -> Void) {
        self.name = name
        self.detail = detail
        self.action = action
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 22))
        autoresizingMask = [.width]
        frame.size.width = max(frame.width, min(text(highlighted: false).size().width, 320) + 12 + 24)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Show “\(name)” in Finder")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var highlighted: Bool { enclosingMenuItem?.isHighlighted ?? false }

    private func text(highlighted: Bool) -> NSAttributedString {
        let main: NSColor = highlighted ? .selectedMenuItemTextColor : .labelColor
        let dim: NSColor = highlighted ? NSColor.selectedMenuItemTextColor.withAlphaComponent(0.7) : .secondaryLabelColor
        let t = NSMutableAttributedString(string: name, attributes: [.font: font, .foregroundColor: main])
        if let detail = detail {
            t.append(NSAttributedString(string: " · " + detail, attributes: [.font: font, .foregroundColor: dim]))
        }
        return t
    }

    override func draw(_ dirtyRect: NSRect) {
        let lit = highlighted
        if lit {
            // Same look as a highlighted menu item: an accent-colored rounded selection.
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 4, yRadius: 4).fill()
        }
        let t = text(highlighted: lit)
        let size = t.size()
        let rect = NSRect(x: 14, y: (bounds.height - size.height) / 2,
                          width: min(size.width, bounds.width - 28), height: size.height)
        t.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // Acts on the press: inside a menu's tracking loop a custom view doesn't always get the
    // mouse-up of a first click, which made it feel like it needed a double click.
    override func mouseDown(with event: NSEvent) {
        enclosingMenuItem?.menu?.cancelTracking()
        DispatchQueue.main.async { [action] in action() }
    }

    override func accessibilityPerformPress() -> Bool {
        enclosingMenuItem?.menu?.cancelTracking()
        DispatchQueue.main.async { [action] in action() }
        return true
    }
}
