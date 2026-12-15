import AppKit

/// Which corner of the widget the Adjust-mode handle sits on.
enum WidgetCorner { case topLeft, topRight, bottomLeft, bottomRight }

/// Adjust mode's shrink (97%) and wiggle (±1.2°), shared by the widget and its handle
/// so they move as one (§5.6). Core Animation only: transform.
enum AdjustAnimation {
    static let scale: CGFloat = 0.97
    static let angle: CGFloat = 1.2 * .pi / 180
    static let settle: CFTimeInterval = 0.2

    /// `center`: the widget's center in the layer's view coordinates (everything turns around it).
    static func apply(_ on: Bool, to layer: CALayer, center: CGPoint, start: CFTimeInterval) {
        layer.removeAnimation(forKey: "wiggle")
        layer.removeAnimation(forKey: "adjust")
        let shrunk = around(center, CATransform3DMakeScale(scale, scale, 1), layer)
        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: on ? CATransform3DIdentity : shrunk)
        anim.toValue = NSValue(caTransform3D: on ? shrunk : CATransform3DIdentity)
        anim.duration = settle
        anim.beginTime = start
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if on {
            // Holds the shrunk size; the wiggle plays on top (Reduce Motion: no wiggle).
            anim.fillMode = .forwards
            anim.isRemovedOnCompletion = false
        }
        layer.add(anim, forKey: "adjust")

        guard on, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let wiggle = CAKeyframeAnimation(keyPath: "transform")
        wiggle.values = [-angle, angle].map { a -> NSValue in
            let t = CATransform3DRotate(CATransform3DMakeScale(scale, scale, 1), a, 0, 0, 1)
            return NSValue(caTransform3D: around(center, t, layer))
        }
        wiggle.duration = 0.13
        wiggle.autoreverses = true
        wiggle.repeatCount = .infinity
        wiggle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        wiggle.beginTime = start + settle
        layer.add(wiggle, forKey: "wiggle")
    }

    /// A transform applied around a point (view coordinates), whatever the layer's anchor point.
    static func around(_ center: CGPoint, _ t: CATransform3D, _ layer: CALayer) -> CATransform3D {
        let b = layer.bounds
        let cx = center.x - b.width * layer.anchorPoint.x, cy = center.y - b.height * layer.anchorPoint.y
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-cx, -cy, 0), t),
                                   CATransform3DMakeTranslation(cx, cy, 0))
    }
}

/// The resize handle shown in Adjust mode: a short, thick bent pill on one corner, centered
/// on the widget's edge. Filled with a shade of the image's own color at that corner (sampled
/// once; a live blur flickered while wiggling), or the window-background gray with no image,
/// plus a hairline outline for contrast. Never takes clicks.
final class AdjustHandleView: NSView {
    var corner: WidgetCorner = .bottomRight { didSet { if corner != oldValue { needsLayout = true } } }
    var cornerRadius: CGFloat = 36 { didSet { if cornerRadius != oldValue { needsLayout = true } } }
    /// The image's color at this corner, so the handle belongs to the picture. Nil: system gray.
    var tint: CGColor? { didSet { updateColors() } }

    private let outline = CAShapeLayer()
    private static let thickness: CGFloat = 10
    /// The arc covers the middle of the corner, well short of where the rounding ends.
    private static let arcStart: CGFloat = 22 * .pi / 180
    private static let arcEnd: CGFloat = 68 * .pi / 180

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        outline.lineWidth = 1
        outline.shadowColor = NSColor.black.cgColor
        outline.shadowOpacity = 0.18
        outline.shadowRadius = 2
        outline.shadowOffset = .zero
        layer?.addSublayer(outline)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        if let tint = tint, let rgb = NSColor(cgColor: tint)?.usingColorSpace(.sRGB) {
            // A step lighter or darker than the image there: related to it, but still readable.
            let luma = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
            let light = luma > 0.5
            let shifted = light ? rgb.blended(withFraction: 0.3, of: .black) : rgb.blended(withFraction: 0.35, of: .white)
            outline.fillColor = (shifted ?? rgb).withAlphaComponent(0.92).cgColor
            outline.strokeColor = (light ? NSColor.black.withAlphaComponent(0.18)
                                         : NSColor.white.withAlphaComponent(0.3)).cgColor
            return
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        outline.strokeColor = (dark ? NSColor.white.withAlphaComponent(0.5)
                                    : NSColor.black.withAlphaComponent(0.28)).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            outline.fillColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    /// The average color of an image's corner as the widget shows it (aspect fill into a square).
    /// Runs once when Adjust mode starts (the image can't change while adjusting): a few pixels.
    static func cornerColor(of image: CGImage, corner: WidgetCorner) -> CGColor? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let side = min(w, h)
        let visible = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        let s = side * 0.18
        // CGImage cropping counts from the top-left.
        let left = corner == .topLeft || corner == .bottomLeft
        let top = corner == .topLeft || corner == .topRight
        let rect = CGRect(x: left ? visible.minX : visible.maxX - s,
                          y: top ? visible.minY : visible.maxY - s, width: s, height: s).integral
        guard let crop = image.cropping(to: rect),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 4, height: 4))
        let px = data.bindMemory(to: UInt8.self, capacity: 64)
        var r = 0, g = 0, b = 0
        for i in 0..<16 { r += Int(px[i * 4]); g += Int(px[i * 4 + 1]); b += Int(px[i * 4 + 2]) }
        return CGColor(srgbRed: CGFloat(r) / 4080, green: CGFloat(g) / 4080, blue: CGFloat(b) / 4080, alpha: 1)
    }

    override func layout() {
        super.layout()
        let shape = handleShape()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.frame = bounds
        outline.path = shape
        outline.shadowPath = shape
        CATransaction.commit()
    }

    /// The pill's outline as a filled shape, in this view's coordinates.
    private func handleShape() -> CGPath {
        let w = Self.thickness
        let r = cornerRadius
        // Centered on the corner's curve: half over the edge, half outside (in the window's padding).
        let ra = max(r, w)
        let c = CGPoint(x: r, y: r)   // drawn for the bottom-left corner, then mirrored

        let line = CGMutablePath()
        line.addArc(center: c, radius: ra, startAngle: .pi + Self.arcStart,
                    endAngle: .pi + Self.arcEnd, clockwise: false)
        let fill = line.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 1)

        // The view fills the window (macOS 13 views clip to their bounds); the widget is inset.
        let widget = ShadowView.widgetRect(in: bounds)
        let size = widget.size
        var t = CGAffineTransform.identity
        if corner == .topRight || corner == .bottomRight {
            t = t.translatedBy(x: size.width, y: 0).scaledBy(x: -1, y: 1)
        }
        if corner == .topLeft || corner == .topRight {
            t = CGAffineTransform(translationX: 0, y: size.height).scaledBy(x: 1, y: -1).concatenating(t)
        }
        t = t.concatenating(CGAffineTransform(translationX: widget.minX, y: widget.minY))
        return fill.copy(using: &t) ?? fill
    }
}
