import AppKit
import QuartzCore

/// The visible folder's image plus the one that replaces it (§7.3, image change animation).
/// "Next": the current image shrinks, slides off to the left, and the next image, waiting
/// underneath at a smaller size, grows to fill the widget. The glass shows in between.
final class CardStackView: NSView {
    private let bottomImage = CALayer()   // the incoming image during a change
    private let topShadow = CALayer()     // shadow only; follows the top image's geometry
    private let topImage = CALayer()      // the image you see at rest

    /// Sizes during a change, as a fraction of the widget (concentric corners).
    private static let outgoingScale: CGFloat = 0.90
    private static let incomingScale: CGFloat = 0.86

    var cornerRadius: CGFloat = 20 {
        didSet { needsLayout = true }
    }

    private(set) var isAnimating = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = layer!
        root.masksToBounds = true

        for image in [bottomImage, topImage] {
            image.contentsGravity = .resizeAspectFill
            image.masksToBounds = true
            image.cornerCurve = .continuous
        }
        topShadow.shadowColor = NSColor.black.cgColor
        topShadow.shadowOpacity = 0
        topShadow.shadowRadius = 12
        topShadow.shadowOffset = CGSize(width: 0, height: -3)

        root.addSublayer(bottomImage)
        root.addSublayer(topShadow)
        root.addSublayer(topImage)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        guard !isAnimating else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resetGeometry()
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for l in [bottomImage, topShadow, topImage] { l.contentsScale = scale }
    }

    var hasImage: Bool { topImage.contents != nil }

    /// Every layer back to filling the widget. Call with actions disabled.
    private func resetGeometry() {
        let b = bounds
        let center = CGPoint(x: b.midX, y: b.midY)
        for l in [bottomImage, topShadow, topImage] {
            l.bounds = CGRect(origin: .zero, size: b.size)
            l.position = center
        }
        bottomImage.cornerRadius = cornerRadius
        topImage.cornerRadius = cornerRadius
        topShadow.shadowOpacity = 0
    }

    /// A rect of `scale` × the widget, centered, and its concentric corner radius
    /// (inner radius = outer radius − gap).
    private func shrunk(_ scale: CGFloat) -> (bounds: CGRect, radius: CGFloat) {
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let gap = (bounds.width - size.width) / 2
        return (CGRect(origin: .zero, size: size), max(cornerRadius - gap, 6))
    }

    /// Shows an image at once, with no animation.
    func show(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [bottomImage, topShadow, topImage] { l.removeAllAnimations() }
        isAnimating = false
        resetGeometry()
        topImage.opacity = 1
        topImage.contents = image
        bottomImage.contents = nil
        CATransaction.commit()
    }

    /// Plays "next": the current image shrinks and slides off to the left, then `image`
    /// grows from underneath to fill the widget.
    func playNext(_ image: CGImage, duration: CFTimeInterval, reduceMotion: Bool,
                  completion: @escaping () -> Void) {
        guard hasImage else {
            show(image)
            completion()
            return
        }
        isAnimating = true

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            self?.show(image)
            completion()
        }

        if reduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bottomImage.contents = image
            CATransaction.commit()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.3
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            topImage.add(fade, forKey: "fade")
        } else {
            addNextAnimations(image, duration: duration)
        }
        CATransaction.commit()
    }

    private func addNextAnimations(_ image: CGImage, duration: CFTimeInterval) {
        let b = bounds
        let full = CGRect(origin: .zero, size: b.size)
        let center = CGPoint(x: b.midX, y: b.midY)
        let out = shrunk(Self.outgoingScale)
        let inc = shrunk(Self.incomingScale)
        let offLeft = CGPoint(x: -out.bounds.width / 2 - 16, y: center.y)

        let easeOut = CAMediaTimingFunction(name: .easeOut)
        let linear = CAMediaTimingFunction(name: .linear)
        let slide = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.6, 1)
        let settle = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)

        // Final state as model values, so nothing jumps when the animations end.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bottomImage.contents = image
        topImage.position = offLeft
        topShadow.position = offLeft
        topImage.bounds = out.bounds
        topShadow.bounds = out.bounds
        topImage.cornerRadius = out.radius
        topShadow.shadowPath = CGPath(roundedRect: out.bounds, cornerWidth: out.radius,
                                      cornerHeight: out.radius, transform: nil)
        CATransaction.commit()

        // 1. 0–30%: the current image shrinks (concentric corners). 2. 20–75%: it slides off left.
        let shrinkTimes: [NSNumber] = [0, 0.3, 1]
        let topBounds = keyframes("bounds", [NSValue(rect: full), NSValue(rect: out.bounds), NSValue(rect: out.bounds)],
                                  shrinkTimes, [easeOut, linear])
        let topPosition = keyframes("position", [NSValue(point: center), NSValue(point: center),
                                                 NSValue(point: offLeft), NSValue(point: offLeft)],
                                    [0, 0.2, 0.75, 1], [linear, slide, linear])
        let topRadius = keyframes("cornerRadius", [cornerRadius, out.radius, out.radius].map { NSNumber(value: Double($0)) },
                                  shrinkTimes, [easeOut, linear])
        let shadow = keyframes("shadowOpacity", [0, 0.3, 0.3].map { NSNumber(value: $0) },
                               shrinkTimes, [easeOut, linear])

        // 3. 65–100%: the next image, waiting smaller underneath, grows to fill the widget.
        let growTimes: [NSNumber] = [0, 0.65, 1]
        let bottomBounds = keyframes("bounds", [NSValue(rect: inc.bounds), NSValue(rect: inc.bounds), NSValue(rect: full)],
                                     growTimes, [linear, settle])
        let bottomRadius = keyframes("cornerRadius", [inc.radius, inc.radius, cornerRadius].map { NSNumber(value: Double($0)) },
                                     growTimes, [linear, settle])

        topImage.add(group([topBounds, topPosition, topRadius], duration), forKey: "next")
        topShadow.add(group([topBounds, topPosition, shadow], duration), forKey: "next")
        bottomImage.add(group([bottomBounds, bottomRadius], duration), forKey: "next")
    }

    private func keyframes(_ keyPath: String, _ values: [Any], _ times: [NSNumber],
                           _ timing: [CAMediaTimingFunction]) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: keyPath)
        a.values = values
        a.keyTimes = times
        a.timingFunctions = timing
        return a
    }

    private func group(_ animations: [CAAnimation], _ duration: CFTimeInterval) -> CAAnimationGroup {
        let g = CAAnimationGroup()
        g.animations = animations
        g.duration = duration
        return g
    }
}
