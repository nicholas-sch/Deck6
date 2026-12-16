import AppKit

/// The panel's content: the widget, inset by `ShadowView.insets` for its shadow,
/// with the page-dot gutter in the padding on its right (§7.5).
final class RootView: NSView {
    let widgetShadow = ShadowView(frame: .zero)
    let widget = WidgetView(frame: .zero)
    let dots = PageDotsView(frame: .zero)
    let handle = AdjustHandleView(frame: .zero)
    let demo = DemoOverlayView(frame: .zero)
    /// A click in the padding around the widget (it ends Adjust mode).
    var onOutsideClick: (() -> Void)?
    /// Dragging a corner in Adjust mode resizes (§5.7).
    var onResize: ((WidgetView.DragPhase, WidgetCorner) -> Void)?
    private var resizingCorner: WidgetCorner?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(widgetShadow)
        addSubview(widget)
        widget.shadowView = widgetShadow
        addSubview(handle)
        addSubview(dots)
        addSubview(demo)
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
        widgetShadow.needsLayout = true
        handle.frame = bounds
        handle.cornerRadius = widget.cornerRadius
        handle.needsLayout = true
        demo.frame = bounds
        demo.widgetRect = widget.frame
        demo.needsLayout = true
    }

    // MARK: Corners (§5.7)

    /// The corner grab zones, in Adjust mode only: each reaches a little past the rounded corner,
    /// so it's easy to hit, and in over the corner's curve.
    private func corner(at p: NSPoint) -> WidgetCorner? {
        guard widget.isAdjusting else { return nil }
        let w = widget.frame
        let outside: CGFloat = 14, inside: CGFloat = 34
        for c in [WidgetCorner.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let left = c == .topLeft || c == .bottomLeft
            let bottom = c == .bottomLeft || c == .bottomRight
            let dx = left ? p.x - w.minX : w.maxX - p.x   // inward is positive
            let dy = bottom ? p.y - w.minY : w.maxY - p.y
            if dx >= -outside, dx <= inside, dy >= -outside, dy <= inside { return c }
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if resizingCorner != nil || corner(at: convert(point, from: superview)) != nil { return self }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        if let c = corner(at: convert(event.locationInWindow, from: nil)) {
            resizingCorner = c
            onResize?(.began, c)
        } else {
            onOutsideClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let c = resizingCorner { onResize?(.moved, c) }
    }

    override func mouseUp(with event: NSEvent) {
        if let c = resizingCorner {
            resizingCorner = nil
            onResize?(.ended, c)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Stops the shrink and wiggle while the size changes; `resumeAdjust` starts them again.
    func pauseAdjust() {
        for view in [widgetShadow, widget, handle] as [NSView] {
            view.layer?.removeAnimation(forKey: "wiggle")
            view.layer?.removeAnimation(forKey: "adjust")
        }
    }

    func resumeAdjust() {
        guard widget.isAdjusting else { return }
        let start = CACurrentMediaTime()
        for view in [widgetShadow, widget, handle] as [NSView] {
            if let layer = view.layer { AdjustAnimation.apply(true, to: layer, center: widgetCenter(in: view), start: start) }
        }
    }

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
    /// Dragging in Adjust mode moves the widget (§5.6). The controller reads the pointer itself.
    var onDrag: ((DragPhase) -> Void)?
    enum DragPhase { case began, moved, ended }
    private var dragging = false
    /// Adjust mode (§5.6), set by `RootView.setAdjusting`.
    var isAdjusting = false
    /// The widget's drop shadow (in RootView): it fades out with the glass behind a transparent image.
    weak var shadowView: NSView?
    /// The glass and shadow are faded out (or fading) behind a transparent image at rest.
    private var backgroundCleared = false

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

        showWelcome()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Deck6")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The first-launch state shows a short guide under the main line (§9).
    private var welcome = false
    private static let welcomeTitle = "Right-click to add Folder"
    /// Groups of tips, most useful first; groups that don't fit are left out from the end.
    private static let welcomeTips = [["Swipe to browse", "Hold to adjust"]]

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
        glass.frame = bounds
        glass.layer?.cornerRadius = cornerRadius
        stack.frame = bounds
        stack.cornerRadius = cornerRadius
        let inset: CGFloat = 18
        let width = bounds.width - inset * 2
        if welcome {
            // As many tip groups as fit; a small widget shows the main line alone.
            message.maximumNumberOfLines = 0
            for groups in stride(from: Self.welcomeTips.count, through: 0, by: -1) {
                message.attributedStringValue = Self.welcomeText(groups: groups)
                let fit = message.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
                if fit.height <= bounds.height - inset * 2 { break }
            }
        }
        let size = message.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude))
        message.frame = NSRect(x: inset, y: (bounds.height - size.height) / 2,
                               width: width, height: size.height)
    }

    // MARK: States

    func showWelcome() {
        welcome = true
        showPane()
    }

    private static func welcomeText(groups: Int) -> NSAttributedString {
        let title = NSMutableParagraphStyle()
        title.alignment = .center
        let text = NSMutableAttributedString(string: welcomeTitle, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: title])
        for group in welcomeTips.prefix(groups) {
            for (i, line) in group.enumerated() {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.paragraphSpacingBefore = i == 0 ? 14 : 3   // a gap between groups
                text.append(NSAttributedString(string: "\n" + line, attributes: [
                    .font: NSFont.systemFont(ofSize: 13),
                    .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]))
            }
        }
        return text
    }

    func showMessage(_ text: String) {
        welcome = false
        message.maximumNumberOfLines = 4
        message.stringValue = text
        showPane()
    }

    private func showPane() {
        restoreBackground(animated: false)
        message.isHidden = false
        glass.isHidden = false
        stack.isHidden = true
        stack.showRest(nil)
        needsLayout = true
    }

    func showImage(_ image: CGImage, transparent: Bool = false) {
        message.isHidden = true
        stack.isHidden = false
        stack.showRest(image)
        if transparent {
            clearBackground()
        } else {
            restoreBackground(animated: false)
            // The image covers the glass completely at rest, so skip the blur work.
            glass.isHidden = true
        }
    }

    /// A transparent image sits right on the desktop: the glass and the widget's shadow fade out
    /// as soon as it lands (a short fade, so there's no hard cut). Core Animation only: a delayed opacity animation, no timer.
    private func clearBackground() {
        guard !backgroundCleared else { return }
        backgroundCleared = true
        glass.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self = self, self.backgroundCleared else { return }
            self.glass.isHidden = true   // nothing to blur once it's invisible
        }
        let start = CACurrentMediaTime()
        for view in [glass, shadowView].compactMap({ $0 }) {
            guard let layer = view.layer else { continue }
            let from = layer.presentation()?.opacity ?? layer.opacity
            layer.removeAnimation(forKey: "clear")
            view.alphaValue = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = 0
            fade.beginTime = start
            fade.duration = 0.15
            fade.fillMode = .backwards
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "clear")
        }
        CATransaction.commit()
    }

    /// Brings the glass and shadow back: quickly faded when a scroll starts, at once otherwise.
    private func restoreBackground(animated: Bool) {
        guard backgroundCleared else { return }
        backgroundCleared = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in [glass, shadowView].compactMap({ $0 }) {
            guard let layer = view.layer else { continue }
            let from = layer.presentation()?.opacity ?? layer.opacity
            layer.removeAnimation(forKey: "clear")
            view.alphaValue = 1
            if animated {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = from
                fade.toValue = 1
                fade.duration = 0.15
                layer.add(fade, forKey: "clear")
            }
        }
        CATransaction.commit()
    }

    /// While scrolling or changing images the glass shows around the shrunk cards.
    func setMoving(_ moving: Bool) {
        if moving {
            restoreBackground(animated: true)
            glass.isHidden = false
            message.isHidden = true
            stack.isHidden = false
        } else if !stack.hasImage {
            glass.isHidden = false
        }
    }

    // MARK: Input

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Hold enters Adjust mode; keep holding and move to drag straight away. Once the recognizer
    /// has begun it receives the drag events instead of `mouseDragged`, so it carries the drag.
    @objc private func pressed(_ recognizer: NSPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            if !isAdjusting { onLongPress?() } else { onAdjustInput?() }
        case .changed:
            dragMoved()
        case .ended, .cancelled, .failed:
            dragEnded()
        default:
            break
        }
    }

    private func dragMoved() {
        guard isAdjusting else { return }
        if !dragging {
            dragging = true
            onDrag?(.began)
        }
        onDrag?(.moved)
    }

    private func dragEnded() {
        if dragging {
            dragging = false
            onDrag?(.ended)
        }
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

    override func mouseDragged(with event: NSEvent) {
        // Outside Adjust mode, dragging does nothing (§7.1).
        dragMoved()
    }

    override func mouseUp(with event: NSEvent) {
        dragEnded()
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
