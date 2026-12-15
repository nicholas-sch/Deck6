import AppKit

/// The panel's content: the widget, inset by `ShadowView.insets` for its shadow,
/// with the page-dot gutter in the padding on its right (§7.5).
final class RootView: NSView {
    let widgetShadow = ShadowView(frame: .zero)
    let widget = WidgetView(frame: .zero)
    let dots = PageDotsView(frame: .zero)
    let handle = AdjustHandleView(frame: .zero)
    /// A click in the padding around the widget (it ends Adjust mode).
    var onOutsideClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(widgetShadow)
        addSubview(widget)
        addSubview(handle)
        addSubview(dots)
    }

    /// Adjust mode (§5.6): the widget and its handle shrink and wiggle together.
    func setAdjusting(_ on: Bool, handleAt corner: WidgetCorner) {
        handle.corner = corner
        guard on != widget.isAdjusting else { return }
        widget.isAdjusting = on
        handle.isHidden = !on
        let start = CACurrentMediaTime()
        for view in [widgetShadow, widget, handle] as [NSView] {
            if let layer = view.layer { AdjustAnimation.apply(on, to: layer, center: widgetCenter(in: view), start: start) }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        widget.frame = ShadowView.widgetRect(in: bounds)
        let w = widget.frame
        dots.frame = NSRect(x: w.maxX, y: w.minY, width: PageDotsView.gutter, height: w.height)
        // Both fill the window and draw at the widget's place (they reach past its edge); the window's
        // wiggle and pulse turn around the widget's center (see widgetCenter(in:)).
        widgetShadow.frame = bounds
        widgetShadow.cornerRadius = widget.cornerRadius
        handle.frame = bounds
        handle.cornerRadius = widget.cornerRadius
    }

    override func mouseDown(with event: NSEvent) { onOutsideClick?() }

    /// The widget's center in a subview's coordinates (the widget's own, or a window-sized layer's).
    private func widgetCenter(in view: NSView) -> CGPoint {
        view === widget ? CGPoint(x: widget.bounds.midX, y: widget.bounds.midY)
                        : CGPoint(x: widget.frame.midX, y: widget.frame.midY)
    }

    /// A short "here I am" pulse when Deck6 is opened again; the shadow pulses along.
    func pulse() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for view in [widgetShadow, widget] as [NSView] {
            guard let layer = view.layer else { continue }
            let anim = CAKeyframeAnimation(keyPath: "transform")
            anim.values = [CATransform3DIdentity, AdjustAnimation.around(widgetCenter(in: view), CATransform3DMakeScale(0.94, 0.94, 1), layer),
                           CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
            anim.keyTimes = [0, 0.4, 1]
            anim.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            anim.duration = 0.45
            layer.add(anim, forKey: "pulse")
        }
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
    /// Called on any click or drag in Adjust mode (restarts its timeout).
    var onAdjustInput: (() -> Void)?

    /// Press and hold enters Adjust mode (§5.6).
    var onLongPress: (() -> Void)?
    /// Adjust mode (§5.6), set by `RootView.setAdjusting`.
    var isAdjusting = false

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

        // AppKit's own press recognizer: no timer of ours, nothing runs unless the button is down.
        let press = NSPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.5
        press.allowableMovement = 4
        press.buttonMask = 0x1
        addGestureRecognizer(press)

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
    }

    func showImage(_ image: CGImage) {
        let wasHidden = stack.isHidden
        message.isHidden = true
        stack.isHidden = false
        stack.showRest(image)
        // The image covers the glass completely at rest, so skip the blur work.
        glass.isHidden = true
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

    // MARK: Input

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func pressed(_ recognizer: NSPressGestureRecognizer) {
        if recognizer.state == .began, !isAdjusting { onLongPress?() }
    }

    override func scrollWheel(with event: NSEvent) {
        scroll.handle(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        popUpMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            popUpMenu(with: event)
            return
        }
        if isAdjusting { onAdjustInput?() }
        // Outside Adjust mode, clicks and double-clicks do nothing (§7.1).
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
