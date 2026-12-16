import AppKit

/// Debug tracing, off unless DECK6_TRACE is set (development only; writes to stderr).
let traceEnabled = ProcessInfo.processInfo.environment["DECK6_TRACE"] != nil
func trace(_ message: @autoclosure () -> String) {
    guard traceEnabled else { return }
    FileHandle.standardError.write((String(format: "%.3f ", ProcessInfo.processInfo.systemUptime) + message() + "\n").data(using: .utf8)!)
}

enum ScrollAxis {
    case vertical     // folders
    case horizontal   // images
}

protocol ScrollInputDelegate: AnyObject {
    /// A trackpad gesture locked to an axis. Return false to ignore the rest of it.
    func scrollBegan(_ axis: ScrollAxis) -> Bool
    /// Movement in points; positive moves toward the next folder / next image.
    func scrollChanged(_ axis: ScrollAxis, by delta: CGFloat)
    /// Fingers lifted, moving at `velocity` pt/s (same sign as the deltas); `average` is the
    /// whole gesture's mean speed, to tell a speeding-up release from a steady swipe.
    func scrollEnded(_ axis: ScrollAxis, velocity: CGFloat, average: CGFloat)
    /// One mouse-wheel notch: +1 next, −1 previous.
    func scrollStep(_ axis: ScrollAxis, direction: Int)
    /// The axis of an animation that a new gesture should grab at once (no start threshold),
    /// like touching a moving iPhone stack; nil when nothing is moving.
    func scrollCatchAxis() -> ScrollAxis?
}

/// Turns raw scroll events into folder and image gestures (§7.1, Appendix A › Input).
/// Trackpad: follows the fingers, locked to the axis it starts on. On release it reports the
/// finger speed and the stack picks the landing card at once; macOS's momentum glide is ignored,
/// so nothing hovers after you let go.
/// Mouse wheel: every notch is one step; the stack queues them.
final class ScrollInterpreter {
    static let verticalGain: CGFloat = 2.0
    static let horizontalGain: CGFloat = 2.4
    /// Finger speed is measured over this last stretch of the gesture.
    static let velocityWindow: TimeInterval = 0.08

    weak var delegate: ScrollInputDelegate?

    private var axis: ScrollAxis?
    private var ignoring = false
    private var pending = CGPoint.zero
    private var samples: [(time: TimeInterval, delta: CGFloat)] = []
    private var gestureStart: TimeInterval = 0
    private var gestureTotal: CGFloat = 0
    /// Movement before a gesture counts, so a tiny flick does nothing at all.
    static let startThreshold: CGFloat = 14
    /// …and while the stack is still moving.
    static let catchThreshold: CGFloat = 4

    func handle(_ event: NSEvent) {
        trace("ev precise=\(event.hasPreciseScrollingDeltas) phase=\(event.phase.rawValue) mom=\(event.momentumPhase.rawValue) dx=\(event.scrollingDeltaX) dy=\(event.scrollingDeltaY) t=\(String(format: "%.3f", event.timestamp))")
        if event.hasPreciseScrollingDeltas {
            handleTrackpad(event)
        } else {
            handleWheel(event)
        }
    }

    // MARK: Trackpad

    private func handleTrackpad(_ event: NSEvent) {
        // The system's glide after release is ignored: the stack has already settled.
        guard event.momentumPhase.isEmpty else { return }

        if event.phase.contains(.began) {
            reset()
            return
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            if let axis = axis, !ignoring {
                let span = max(event.timestamp - gestureStart, 1.0 / 60)
                delegate?.scrollEnded(axis, velocity: releaseVelocity(at: event.timestamp),
                                      average: gestureTotal / CGFloat(span))
            }
            reset()
            return
        }
        guard event.phase.contains(.changed), !ignoring else { return }

        // Content follows the fingers, honoring Natural scrolling: AppKit's deltas already say
        // which way the content moves (positive y = down, positive x = right).
        let dx = -event.scrollingDeltaX * Self.horizontalGain
        let dy = -event.scrollingDeltaY * Self.verticalGain

        guard let axis = axis else {
            pending.x += dx
            pending.y += dy
            // A moving stack is grabbed almost at once in its own direction (rapid flicks follow
            // each other); switching direction mid-landing takes the usual start distance, so a
            // sloppy flick's sideways drift doesn't switch.
            // The early grab also needs the movement to be clearly in that direction (2 : 1), so
            // the first wobble of a sideways swipe can't lock it into up and down.
            let ax = abs(pending.x), ay = abs(pending.y)
            let dominant: ScrollAxis = ax > ay ? .horizontal : .vertical
            let clear = dominant == .horizontal ? ax >= 2 * ay : ay >= 2 * ax
            let early = clear && delegate?.scrollCatchAxis() == dominant
            guard max(ax, ay) >= (early ? Self.catchThreshold : Self.startThreshold) else { return }
            let locked = dominant
            self.axis = locked
            if delegate?.scrollBegan(locked) == true {
                let d = locked == .vertical ? pending.y : pending.x
                gestureStart = event.timestamp
                gestureTotal = 0
                record(d, at: event.timestamp)
                delegate?.scrollChanged(locked, by: d)
            } else {
                // Not now (the stack is busy, or there's nothing to scroll to): try again on the
                // next movement, without letting the waiting turn into a jump.
                self.axis = nil
                let cap = Self.startThreshold
                pending.x = max(-cap, min(cap, pending.x))
                pending.y = max(-cap, min(cap, pending.y))
            }
            return
        }
        let d = axis == .vertical ? dy : dx
        record(d, at: event.timestamp)
        delegate?.scrollChanged(axis, by: d)
    }

    private func record(_ delta: CGFloat, at time: TimeInterval) {
        gestureTotal += delta
        samples.append((time, delta))
        samples.removeAll { time - $0.time > Self.velocityWindow * 2 }
    }

    /// Points per second over the last stretch; 0 if the fingers had come to rest. A very short
    /// flick may have a single movement in that stretch: it still counts.
    private func releaseVelocity(at time: TimeInterval) -> CGFloat {
        let recent = samples.filter { time - $0.time <= Self.velocityWindow }
        guard let first = recent.first else { return 0 }
        let span = max(time - first.time, 1.0 / 60)
        return recent.reduce(0) { $0 + $1.delta } / CGFloat(span)
    }

    private func reset() {
        axis = nil
        ignoring = false
        pending = .zero
        samples.removeAll()
    }

    // MARK: Mouse wheel

    private func handleWheel(_ event: NSEvent) {
        // Shift + wheel arrives as a horizontal delta.
        let dy = event.scrollingDeltaY
        let dx = event.scrollingDeltaX
        let stepAxis: ScrollAxis
        let raw: CGFloat
        if abs(dx) > abs(dy) {
            stepAxis = .horizontal
            raw = dx
        } else {
            stepAxis = .vertical
            raw = dy
        }
        guard raw != 0 else { return }
        // Wheel down (content up) = next. Every notch counts.
        delegate?.scrollStep(stepAxis, direction: raw < 0 ? 1 : -1)
    }
}
