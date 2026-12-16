import AppKit
import QuartzCore

/// Demo mode's drawings (hidden: hold ⌥ in the menu, Adjust turns into Demo). Two soft white
/// finger dots that show a trackpad swipe, and a small clock whose hour hand ticks to show
/// time passing. Made for screen recordings; nothing here runs outside a demo. Core Animation only.
final class DemoOverlayView: NSView {
    enum Axis { case vertical, horizontal }

    /// Where the widget is, in this view's coordinates (set by RootView).
    var widgetRect: CGRect = .zero

    private let fingers = CALayer()
    /// One finger, for the press and hold and the corner drag.
    private let pointer = CALayer()
    private let clock = CALayer()
    private let minuteHand = CAShapeLayer()
    private let hourHand = CAShapeLayer()

    private static let dotSize: CGFloat = 38
    /// Two fingers resting naturally: side by side, a little apart, one slightly higher.
    private static let fingerOffsets = [CGPoint(x: -30, y: -8), CGPoint(x: 29, y: 11)]
    private static let swipeTravel: CGFloat = 80
    private static let clockSize: CGFloat = 46

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(fingers)
        layer?.addSublayer(clock)
        fingers.opacity = 0
        clock.opacity = 0
        clock.shadowColor = NSColor.black.cgColor
        clock.shadowOpacity = 0.35
        clock.shadowRadius = 3
        clock.shadowOffset = .zero
        for offset in Self.fingerOffsets {
            let dot = CALayer()
            dot.position = offset
            Self.styleDot(dot)
            fingers.addSublayer(dot)
        }
        Self.styleDot(pointer)
        pointer.opacity = 0
        layer?.addSublayer(pointer)
        buildClock()
    }

    private static func styleDot(_ dot: CALayer) {
        let s = Self.dotSize
        dot.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        dot.backgroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
        dot.cornerRadius = s / 2
        // A soft white glow (a fixed path, cheap to animate).
        dot.shadowColor = NSColor.white.cgColor
        dot.shadowOpacity = 0.8
        dot.shadowRadius = 8
        dot.shadowOffset = .zero
        dot.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
    }

    /// One finger lands at `point` and presses (it shrinks a little, like a fingertip pressing).
    func pointerDown(at point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointer.removeAllAnimations()
        pointer.position = point
        pointer.opacity = 1
        pointer.transform = CATransform3DMakeScale(0.85, 0.85, 1)
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.25
        let press = CABasicAnimation(keyPath: "transform")
        press.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        press.toValue = NSValue(caTransform3D: CATransform3DMakeScale(0.85, 0.85, 1))
        press.beginTime = CACurrentMediaTime() + 0.3
        press.duration = 0.15
        press.fillMode = .backwards
        pointer.add(fade, forKey: "fade")
        pointer.add(press, forKey: "press")
    }

    /// The pressed finger glides to `point` (dragging a corner).
    func pointerMove(to point: CGPoint, duration: CFTimeInterval) {
        let from = pointer.presentation()?.position ?? pointer.position
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointer.position = point
        CATransaction.commit()
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: from)
        move.toValue = NSValue(point: point)
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pointer.add(move, forKey: "move")
    }

    /// The finger lifts and fades away.
    func pointerUp() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointer.opacity = 0
        pointer.transform = CATransform3DIdentity
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.3
        pointer.add(fade, forKey: "fade")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func buildClock() {
        let s = Self.clockSize
        clock.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: 1.25, y: 1.25, width: s - 2.5, height: s - 2.5), transform: nil)
        ring.fillColor = NSColor.white.withAlphaComponent(0.15).cgColor
        ring.strokeColor = NSColor.white.cgColor
        ring.lineWidth = 3
        clock.addSublayer(ring)
        for (hand, length, width) in [(hourHand, s * 0.24, CGFloat(3.5)), (minuteHand, s * 0.36, CGFloat(2.5))] {
            // Drawn pointing up from the clock's center, which is also the layer's anchor.
            hand.bounds = clock.bounds
            hand.position = CGPoint(x: s / 2, y: s / 2)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: s / 2, y: s / 2))
            path.addLine(to: CGPoint(x: s / 2, y: s / 2 + length))
            hand.path = path
            hand.strokeColor = NSColor.white.cgColor
            hand.lineWidth = width
            hand.lineCap = .round
            clock.addSublayer(hand)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Beside the widget's right edge, vertically centered, inside the 56 pt shadow padding
        // (46 pt clock + its 3 pt shadow fits with room to spare).
        clock.position = CGPoint(x: widgetRect.maxX + 28, y: widgetRect.midY)
        CATransaction.commit()
    }

    /// The two fingers fade in and rest a moment, glide `direction` (+1: up / left, like the
    /// cards they move) in a quick flick and fade out, over `duration`. The flick runs from 40%
    /// to 48% (up and down) or 55% (sideways) of it.
    func swipe(_ axis: Axis, direction: Int, duration: CFTimeInterval) {
        let c = CGPoint(x: widgetRect.midX, y: widgetRect.midY)
        let half = Self.swipeTravel / 2 * CGFloat(direction)
        let start = axis == .vertical ? CGPoint(x: c.x, y: c.y - half) : CGPoint(x: c.x + half, y: c.y)
        let end = axis == .vertical ? CGPoint(x: c.x, y: c.y + half) : CGPoint(x: c.x - half, y: c.y)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fingers.position = end
        fingers.opacity = 0

        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = [start, start, end, end].map { NSValue(point: $0) }
        // Up and down flicks a little faster than sideways, like the stack they move.
        move.keyTimes = [0, 0.4, axis == .vertical ? 0.48 : 0.55, 1]
        move.timingFunctions = [.init(name: .linear), .init(name: .easeOut), .init(name: .linear)]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.25, 0.7, 1]
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = duration
        fingers.add(group, forKey: "swipe")
        CATransaction.commit()
    }

    /// The clock fades in at one o'clock, its hour hand ticks to two at 35% of `duration`,
    /// and it fades out.
    func tickClock(duration: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clock.opacity = 0
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.15, 0.8, 1]
        fade.duration = duration
        clock.add(fade, forKey: "fade")
        // A quick tick with a tiny overshoot. Clockwise is a negative angle in AppKit.
        let notch = -2 * CGFloat.pi / 12
        hourHand.removeAllAnimations()
        hourHand.transform = CATransform3DMakeRotation(notch, 0, 0, 1)
        let tick = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        tick.values = [notch, notch * 2.12, notch * 2]
        tick.keyTimes = [0, 0.7, 1]
        tick.beginTime = CACurrentMediaTime() + duration * 0.35
        tick.duration = 0.18
        tick.fillMode = .both
        tick.isRemovedOnCompletion = false
        hourHand.add(tick, forKey: "spin")
        minuteHand.removeAllAnimations()
        CATransaction.commit()
    }
}
