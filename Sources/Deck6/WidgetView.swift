import AppKit

/// The panel's content: the widget plus the page-dot gutter on its right (§7.5).
/// The gutter is transparent, so clicks there fall through to the desktop.
final class RootView: NSView {
    let widget = WidgetView(frame: .zero)
    let dots = PageDotsView(frame: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(widget)
        addSubview(dots)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        let side = bounds.height
        widget.frame = NSRect(x: 0, y: 0, width: side, height: side)
        dots.frame = NSRect(x: side, y: 0, width: PageDotsView.gutter, height: side)
    }
}

/// The widget's content: glass background, the image stack and a message for empty states.
final class WidgetView: NSView {
    let glass = NSVisualEffectView()
    let stack = StackView(frame: .zero)
    let scroll = ScrollInterpreter()
    private let message = NSTextField(wrappingLabelWithString: "")

    /// Builds the right-click menu on demand.
    var menuProvider: (() -> NSMenu)?

    var cornerRadius: CGFloat = 20 {
        didSet { needsLayout = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous

        glass.material = .hudWindow   // chosen by eye from a side-by-side sampler (§5.2)
        glass.blendingMode = .behindWindow
        glass.state = .active   // the panel is never key, so .followsWindowActiveState would look flat
        glass.wantsLayer = true
        glass.layer?.masksToBounds = true
        glass.layer?.cornerCurve = .continuous
        addSubview(glass)

        addSubview(stack)

        message.alignment = .center
        message.font = .systemFont(ofSize: 13, weight: .medium)
        message.textColor = .secondaryLabelColor
        message.maximumNumberOfLines = 4
        message.isSelectable = false
        addSubview(message)

        showMessage("Right-click to add a folder")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
        glass.frame = bounds
        glass.layer?.cornerRadius = cornerRadius
        stack.frame = bounds
        stack.cornerRadius = cornerRadius
        let inset: CGFloat = 18
        let width = bounds.width - inset * 2
        let size = message.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
        message.frame = NSRect(x: inset, y: (bounds.height - size.height) / 2,
                               width: width, height: size.height)
    }

    // MARK: States

    func showMessage(_ text: String) {
        message.stringValue = text
        message.isHidden = false
        glass.isHidden = false
        stack.isHidden = true
        stack.showRest(nil)
        needsLayout = true
        window?.invalidateShadow()
    }

    func showImage(_ image: CGImage) {
        let wasHidden = stack.isHidden
        message.isHidden = true
        stack.isHidden = false
        stack.showRest(image)
        // The image covers the glass completely at rest, so skip the blur work.
        glass.isHidden = true
        if wasHidden { window?.invalidateShadow() }
    }

    /// While scrolling or changing images the glass shows around the shrunk cards.
    func setMoving(_ moving: Bool) {
        if moving {
            glass.isHidden = false
            message.isHidden = true
            stack.isHidden = false
        } else if !stack.hasImage {
            glass.isHidden = false
        }
    }

    /// A short "here I am" pulse when Deck6 is opened again.
    func pulse() {
        guard let layer = layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // Scale around the center: the view's layer is anchored at its bottom-left corner.
        let b = bounds
        let toCenter = CATransform3DMakeTranslation(b.midX, b.midY, 0)
        let back = CATransform3DMakeTranslation(-b.midX, -b.midY, 0)
        let grown = CATransform3DConcat(CATransform3DConcat(back, CATransform3DMakeScale(0.94, 0.94, 1)), toCenter)
        let anim = CAKeyframeAnimation(keyPath: "transform")
        anim.values = [CATransform3DIdentity, grown, CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        anim.keyTimes = [0, 0.4, 1]
        anim.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        anim.duration = 0.45
        layer.add(anim, forKey: "pulse")
    }

    // MARK: Input

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func scrollWheel(with event: NSEvent) {
        scroll.handle(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        popUpMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            popUpMenu(with: event)
        }
        // Clicks and double-clicks do nothing (§7.1). Moving arrives in M3.
    }

    /// Opens the menu beside the widget, vertically centered on it: on the right
    /// (past the page dots) where there's room, otherwise on the left (§8).
    private func popUpMenu(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        let gap: CGFloat = PageDotsView.gutter + 6
        // Vertically centered on the widget.
        var point = NSPoint(x: bounds.maxX + gap, y: bounds.midY + menu.size.height / 2)
        if let window = window, let screen = window.screen {
            let right = window.convertPoint(toScreen: convert(point, to: nil))
            if right.x + menu.size.width > screen.visibleFrame.maxX {
                point.x = bounds.minX - 6 - menu.size.width
            }
        }
        menu.popUp(positioning: nil, at: point, in: self)
    }
}
