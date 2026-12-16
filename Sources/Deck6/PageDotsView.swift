import AppKit
import QuartzCore

/// A vertical column of dots just outside the widget's right edge, one per folder (§7.5).
/// Dots switch like lights: the current folder's dot is on, the rest are dim. Nothing slides.
/// Fades in when a vertical scroll starts and out 1 s after it ends.
final class PageDotsView: NSView {
    static let gutter: CGFloat = 14
    private static let dotSize: CGFloat = 6
    private static let pitch: CGFloat = 11
    /// Increase Contrast: dimmed dots stay more visible and the shadow is stronger (§12).
    private static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    private static var dimOpacity: Float { increaseContrast ? 0.6 : 0.35 }

    private let container = CALayer()
    private var dots: [CALayer] = []
    private var count = 0
    private var active = -1
    private var fadeTimer: Timer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        layer?.addSublayer(container)
        container.shadowColor = NSColor.black.cgColor
        container.shadowOpacity = 0.4
        container.shadowRadius = 1.5
        container.shadowOffset = .zero
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = bounds
        positionDots()
        CATransaction.commit()
    }

    func setCount(_ n: Int) {
        guard n != count else { return }
        count = n
        active = -1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dots.forEach { $0.removeFromSuperlayer() }
        dots = (0..<n).map { _ in
            let d = CALayer()
            d.backgroundColor = NSColor.white.cgColor
            d.cornerRadius = Self.dotSize / 2
            d.opacity = Self.dimOpacity
            container.addSublayer(d)
            return d
        }
        positionDots()
        CATransaction.commit()
    }

    private func positionDots() {
        let top = bounds.midY + CGFloat(count - 1) / 2 * Self.pitch
        for (i, d) in dots.enumerated() {
            d.bounds = CGRect(x: 0, y: 0, width: Self.dotSize, height: Self.dotSize)
            d.position = CGPoint(x: Self.gutter / 2 + 1, y: top - CGFloat(i) * Self.pitch)
        }
    }

    /// Lights the dot nearest to a (fractional) folder position, wrapping around.
    func setProgress(_ position: CGFloat) {
        guard count > 0 else { return }
        let index = ((Int(position.rounded()) % count) + count) % count
        guard index != active else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        if dots.indices.contains(active) { dots[active].opacity = Self.dimOpacity }
        dots[index].opacity = 1
        CATransaction.commit()
        active = index
    }

    func show() {
        fadeTimer?.invalidate()
        guard count >= 2 else { return }
        if alphaValue == 0 {
            // Picks up an Increase Contrast change while hidden.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.shadowOpacity = Self.increaseContrast ? 0.7 : 0.4
            for (i, d) in dots.enumerated() where i != active { d.opacity = Self.dimOpacity }
            CATransaction.commit()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            animator().alphaValue = 1
        }
    }

    /// Fades out 1 s from now (re-armed by each call).
    func hideSoon() {
        fadeTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: false) { [weak self] _ in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.3
                self?.animator().alphaValue = 0
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }
}
