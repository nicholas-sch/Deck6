import AppKit

/// The widget's content: glass background, the card stack and a message for empty states.
final class WidgetView: NSView {
    let glass = NSVisualEffectView()
    let cards = CardStackView(frame: .zero)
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

        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active   // the panel is never key, so .followsWindowActiveState would look flat
        glass.wantsLayer = true
        glass.layer?.masksToBounds = true
        glass.layer?.cornerCurve = .continuous
        addSubview(glass)

        addSubview(cards)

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
        cards.frame = bounds
        cards.cornerRadius = cornerRadius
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
        cards.isHidden = true
        cards.show(nil)
        needsLayout = true
        window?.invalidateShadow()
    }

    func showImage(_ image: CGImage) {
        let wasHidden = cards.isHidden
        message.isHidden = true
        cards.isHidden = false
        cards.show(image)
        // The image covers the glass completely at rest, so skip the blur work.
        glass.isHidden = true
        if wasHidden { window?.invalidateShadow() }
    }

    /// Plays the "next" change. The glass shows around the shrunk images, then hides again.
    func playNext(_ image: CGImage, duration: CFTimeInterval, completion: @escaping () -> Void) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion { glass.isHidden = false }
        cards.playNext(image, duration: duration, reduceMotion: reduceMotion) { [weak self] in
            if self?.message.isHidden == true { self?.glass.isHidden = true }
            completion()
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

    override func rightMouseDown(with event: NSEvent) {
        popUpMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            popUpMenu(with: event)
        }
        // Clicks and double-clicks do nothing (§7.1). Moving arrives in M3.
    }

    private func popUpMenu(with event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
