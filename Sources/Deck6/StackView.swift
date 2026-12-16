import AppKit
import QuartzCore

protocol StackViewDataSource: AnyObject {
    func stackFolderCount() -> Int
    /// A folder's current image, or nil if it isn't decoded yet or the folder has none.
    func stackImage(folder: Int) -> CGImage?
    /// The visible folder's next (+1) or previous (−1) image, if decoded.
    func stackNeighborImage(_ direction: Int) -> CGImage?
    func stackCanStep(_ direction: Int) -> Bool
    /// Starts decoding the visible folder's image two steps away (+2 / −2), if it isn't yet.
    func stackPrefetch(_ direction: Int)
    /// Whether a folder shows an image (false for empty or missing folders, which show a pane).
    func stackFolderHasImage(_ index: Int) -> Bool
    /// Whether a decoded image has see-through pixels (its card then casts no square shadow).
    func stackImageIsClear(_ image: CGImage) -> Bool
}

protocol StackViewDelegate: AnyObject {
    /// A scroll or image change started (true) or the widget is back at rest (false).
    func stackInteraction(_ active: Bool)
    /// Fractional folder position, for the page dots.
    func stackFolderProgress(_ position: CGFloat)
    /// The stack came to rest on a folder after a vertical change.
    func stackSettled(onFolder index: Int)
    /// The visible folder moved one image: next (+1) or previous (−1). Called once per image
    /// passed while scrolling through, before the next one comes into view.
    func stackImageChanged(_ direction: Int)
}

/// One image card: a shadow layer under a clipped, rounded image layer.
private final class Card {
    let shadow = CALayer()
    let image = CALayer()

    init(parent: CALayer) {
        image.contentsGravity = .resizeAspectFill
        image.masksToBounds = true
        image.cornerCurve = .continuous
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowOpacity = 0
        shadow.shadowRadius = 12
        shadow.shadowOffset = CGSize(width: 0, height: -3)
        parent.addSublayer(shadow)
        parent.addSublayer(image)
    }

    /// Set inside a no-animation transaction.
    var contents: CGImage? {
        didSet {
            image.contents = contents
            // An empty slot (not decoded yet, or a folder without images) reads as a faint pane.
            image.backgroundColor = contents == nil ? NSColor.white.withAlphaComponent(0.12).cgColor : nil
        }
    }

    var isHidden: Bool {
        get { image.isHidden }
        set { image.isHidden = newValue; shadow.isHidden = newValue }
    }

    var z: CGFloat {
        get { image.zPosition }
        set { shadow.zPosition = newValue; image.zPosition = newValue + 0.5 }
    }

    func place(center: CGPoint, size: CGSize, radius: CGFloat, shadowOpacity: Float) {
        let b = CGRect(origin: .zero, size: size)
        for l in [shadow, image] {
            l.bounds = b
            l.position = center
        }
        image.cornerRadius = radius
        shadow.shadowPath = CGPath(roundedRect: b, cornerWidth: radius, cornerHeight: radius, transform: nil)
        shadow.shadowOpacity = shadowOpacity
    }

    func removeAnimations() {
        shadow.removeAllAnimations()
        image.removeAllAnimations()
    }

    /// Where the card is placed (the end of any animation running on it).
    struct Frame { var position: CGPoint; var size: CGSize; var radius: CGFloat }
    var frame: Frame { Frame(position: image.position, size: image.bounds.size, radius: image.cornerRadius) }

    /// Glides from `from` into wherever it's placed now. Additive, so placing it again while it
    /// glides (the fingers moving) carries on smoothly underneath instead of cutting the glide.
    func glide(from: Frame, duration: CFTimeInterval, timing: CAMediaTimingFunction) {
        let to = frame
        func add(_ layer: CALayer, _ key: String, _ offset: Any, _ zero: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.isAdditive = true
            a.fromValue = offset
            a.toValue = zero
            a.duration = duration
            a.timingFunction = timing
            layer.add(a, forKey: "glide." + key)
        }
        let dp = CGPoint(x: from.position.x - to.position.x, y: from.position.y - to.position.y)
        let ds = CGSize(width: from.size.width - to.size.width, height: from.size.height - to.size.height)
        for l in [shadow, image] {
            add(l, "position", NSValue(point: dp), NSValue(point: .zero))
            add(l, "bounds.size", NSValue(size: ds), NSValue(size: .zero))
        }
        add(image, "cornerRadius", from.radius - to.radius, CGFloat(0))
    }

    func fadeIn(_ duration: CFTimeInterval) {
        for l in [shadow, image] {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0
            a.toValue = l.opacity
            a.duration = duration
            l.add(a, forKey: "fadeIn")
        }
    }

    /// A copy of the card (as it is now) carries on to `end` while fading out, then goes away.
    /// For the cards left behind when a swipe switches direction mid-landing.
    func fadeAway(to end: Frame, in parent: CALayer, duration: CFTimeInterval, above: Bool) {
        let s = CALayer()
        let i = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (copy, original) in [(s, shadow), (i, image)] {
            copy.bounds = original.bounds
            copy.position = original.position
            // The live cards sit at 1–2.5.
            copy.zPosition = (above ? 10 : -10) + (original === image ? 0.5 : 0)
            copy.opacity = original.opacity
            copy.contentsScale = original.contentsScale
        }
        s.shadowColor = shadow.shadowColor
        s.shadowOpacity = shadow.shadowOpacity
        s.shadowRadius = shadow.shadowRadius
        s.shadowOffset = shadow.shadowOffset
        s.shadowPath = shadow.shadowPath
        i.contents = image.contents
        i.contentsGravity = image.contentsGravity
        i.backgroundColor = image.backgroundColor
        i.masksToBounds = true
        i.cornerCurve = .continuous
        i.cornerRadius = image.cornerRadius
        parent.addSublayer(s)
        parent.addSublayer(i)
        CATransaction.commit()
        CATransaction.flush()
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        CATransaction.setCompletionBlock {
            s.removeFromSuperlayer()
            i.removeFromSuperlayer()
        }
        let b = CGRect(origin: .zero, size: end.size)
        for l in [s, i] {
            l.position = end.position
            l.bounds = b
            l.opacity = 0
        }
        i.cornerRadius = end.radius
        CATransaction.commit()
    }

    /// Stops wherever it is on screen right now (set inside a no-animation transaction).
    func freeze() {
        for l in [shadow, image] {
            if let p = l.presentation() {
                l.bounds = p.bounds
                l.position = p.position
            }
        }
        if let p = image.presentation() { image.cornerRadius = p.cornerRadius }
        if let p = shadow.presentation() {
            shadow.shadowPath = p.shadowPath
            shadow.shadowOpacity = p.shadowOpacity
        }
        removeAnimations()
    }
}

/// The widget's images: the folder stack (§7.4) and the image change (§7.3).
/// Three cards. Vertically they're the folders above, current and below; horizontally the
/// previous, current and next image of the visible folder. At rest only the current card shows.
///
/// Both directions roll: when a neighbor reaches the middle, it becomes the current card and the
/// next neighbor is loaded, so you can scroll through any number of folders or images.
final class StackView: NSView {
    weak var dataSource: StackViewDataSource?
    weak var delegate: StackViewDelegate?

    /// The folder the stack is centered on. The controller sets it at rest; scrolling moves it.
    var centerFolder = 0

    var cornerRadius: CGFloat = 20 {
        didSet { needsLayout = true }
    }

    // Sizes as a fraction of the widget. Corners scale with the cards.
    static let touchScale: CGFloat = 0.95      // the current folder as soon as a scroll starts
    static let stackScale: CGFloat = 0.80      // folders halfway between two positions
    static let farScale: CGFloat = 0.55        // folders a whole step away (above and below)
    static let topScale: CGFloat = 0.86        // the image that moves
    static let underScale: CGFloat = 0.60      // the image waiting underneath
    static let columnSpacing: CGFloat = 0.92   // center-to-center distance between folders, × height
    /// A wheel notch plays as a flick this fast (cards/s): a landing of about 0.22 s.
    static let wheelSpeed: CGFloat = 20
    /// Wheel notches closer together than this are a fast spin: each changes at once, no animation.
    static let fastNotch: CFTimeInterval = 0.2
    /// Once spinning fast, notches stay instant until a pause this long (no animation flashes).
    static let fastPause: CFTimeInterval = 0.35
    /// How long a sideways step waits for its image to finish decoding before giving up.
    static let decodeWait: TimeInterval = 0.5
    // Landing on release (§7.2): any flick moves one card, like the iPhone stack.
    static let flickSpeed: CGFloat = 0.6       // slower than this (cards/s): settle on the nearest card

    private enum Mode { case rest, trackingVertical, trackingHorizontal, animatingVertical, animatingHorizontal }
    private var mode = Mode.rest
    private var cards: [Card] = []
    private var v: CGFloat = 0      // vertical offset in pt; + moves toward the next folder (below)
    private var u: CGFloat = 0      // horizontal offset in pt; + moves toward the next image
    private var queuedSteps = 0
    /// Where the running animation is heading, in cards from the center (0 at rest or settling).
    private var heading = 0
    /// For the gesture in progress: where the stack was heading when it began, in cards from the
    /// current center. A short flick lands one card past it, so each flick counts, even mid-landing.
    private var origin = 0
    /// A sideways step waiting for its image to decode (+1 / −1; 0 when none), and its token.
    private var pendingRoll = 0
    private var waitToken = 0
    private var lastNotch: CFTimeInterval = 0
    /// Shift + wheel steps: where the current one is, and one step lined up behind it.
    private enum WheelPhase { case none, sliding, growing }
    private var wheelPhase = WheelPhase.none
    private var wheelQueued = 0
    private var spinning = false

    /// True if this wheel notch belongs to a fast spin.
    private func fastNotchNow() -> Bool {
        let now = CACurrentMediaTime()
        let gap = now - lastNotch
        lastNotch = now
        spinning = gap < (spinning ? Self.fastPause : Self.fastNotch)
        return spinning
    }
    /// Shift + wheel lands with a gentler start than a flick, so the image visibly slides.
    private static let wheelSlide = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.25, 1)
    private var gestureTravel: CGFloat = 0
    /// A folder slide is playing (as opposed to settling or growing back).
    private var sliding = false    // finger travel this gesture, in points
    /// An automatic change is playing; it has a completion to honor, so scrolls wait for it.
    private var autoChangeInFlight = false
    private var interruptible: Bool { !autoChangeInFlight }
    private var animationID = 0

    var isBusy: Bool { mode != .rest }
    /// The axis of the animation playing now, if a new gesture may grab it.
    var catchableAxis: ScrollAxis? {
        if mode == .animatingVertical { return .vertical }
        if mode == .animatingHorizontal, interruptible { return .horizontal }
        return nil
    }
    var isTracking: Bool { mode == .trackingVertical || mode == .trackingHorizontal }
    /// The folder a folder change is landing on, while one plays; nil otherwise. A sideways
    /// swipe then catches the landing and changes that folder's images.
    var verticalLandingFolder: Int? { mode == .animatingVertical ? folder(verticalLandingStep) : nil }
    /// Where a folder change will come to rest, steps queued after this one included.
    var verticalDestination: Int? { mode == .animatingVertical ? folder(sliding ? heading : 0) : nil }
    /// Where a landing is heading, in cards from the center: ±1 while sliding, 0 while settling
    /// or growing back. (Steps queued after it are dropped when a swipe switches direction.)
    private var verticalLandingStep: Int { sliding ? (heading > 0 ? 1 : -1) : 0 }
    private var horizontalLandingStep: Int { heading > 0 ? 1 : (heading < 0 ? -1 : 0) }
    var hasImage: Bool { cards[1].contents != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = layer!
        root.masksToBounds = true
        cards = [Card(parent: root), Card(parent: root), Card(parent: root)]
        noAnim {
            cards[0].isHidden = true
            cards[2].isHidden = true
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        if mode == .rest { noAnim { restLayout() } }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for c in cards { c.image.contentsScale = scale; c.shadow.contentsScale = scale }
    }

    // MARK: - Geometry

    private var mid: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var spacing: CGFloat { bounds.height * Self.columnSpacing }
    /// How far the moving image travels to be fully off the left edge.
    private var travel: CGFloat { bounds.width / 2 + bounds.width * Self.topScale / 2 + 16 }

    private func place(_ card: Card, _ center: CGPoint, _ scale: CGFloat, shadow: Float = 0) {
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        // The shadow is a rounded square: under a transparent image it would show through.
        let clear = shadow > 0 && card.contents.map { dataSource?.stackImageIsClear($0) ?? false } == true
        card.place(center: center, size: size, radius: cornerRadius * scale, shadowOpacity: clear ? 0 : shadow)
    }

    private func restLayout() {
        place(cards[1], mid, 1)
        cards[1].z = 1
        cards[0].isHidden = true
        cards[2].isHidden = true
    }

    /// A folder card's size by its distance from the middle (in folder steps): 95% in the middle,
    /// 80% half a step away and 55% a whole step away (and further out). So the folder you leave
    /// shrinks as you scroll and the one you scroll to grows, mirror images of each other.
    private func verticalScale(distance: CGFloat) -> CGFloat {
        let d = abs(distance)
        if d <= 0.5 { return Self.touchScale - (Self.touchScale - Self.stackScale) * d / 0.5 }
        return Self.stackScale - (Self.stackScale - Self.farScale) * min(1, (d - 0.5) / 0.5)
    }

    private func verticalLayout(_ offset: CGFloat) {
        let sp = spacing
        let steps = offset / sp
        place(cards[0], CGPoint(x: mid.x, y: mid.y + offset + sp), verticalScale(distance: steps + 1))
        place(cards[1], CGPoint(x: mid.x, y: mid.y + offset), verticalScale(distance: steps))
        place(cards[2], CGPoint(x: mid.x, y: mid.y + offset - sp), verticalScale(distance: steps - 1))
        for c in cards {
            c.z = 1
            c.isHidden = false
        }
    }

    /// `offset` ≥ 0: the current image (card 1) slides left while the next one (card 2) grows
    /// underneath from 60% to 86%, so at `travel` it sits exactly where card 1 started.
    /// `offset` < 0 (or `previousSide`): the previous image (card 0) comes in from the left over
    /// the current one, which shrinks from 86% to 60%.
    private func horizontalLayout(_ offset: CGFloat, previousSide: Bool = false) {
        let t = travel
        let progress = min(1, abs(offset) / t)
        let grow = Self.topScale - Self.underScale
        if offset > 0 || (offset == 0 && !previousSide) {
            place(cards[1], CGPoint(x: mid.x - offset, y: mid.y), Self.topScale, shadow: offset > 0 ? 0.3 : 0)
            cards[1].z = 2
            place(cards[2], mid, Self.underScale + grow * progress)
            cards[2].z = 1
            cards[2].isHidden = false
            cards[0].isHidden = true
        } else {
            place(cards[0], CGPoint(x: mid.x - t - offset, y: mid.y), Self.topScale, shadow: 0.3)
            cards[0].z = 2
            cards[0].isHidden = false
            place(cards[1], mid, Self.topScale - grow * progress)
            cards[1].z = 1
            cards[2].isHidden = true
        }
    }

    // MARK: - Transactions

    private func noAnim(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func animate(_ duration: CFTimeInterval, _ timing: CAMediaTimingFunction,
                         _ body: () -> Void, then completion: (() -> Void)? = nil) {
        let id = animationID
        // Core Animation starts an implicit animation from what's on screen. Instant placements
        // made just before (in `noAnim`, this same turn) aren't on screen until the transaction
        // commits, so without this a card would start from where it was last shown, e.g. a
        // previous image sliding in from above after a folder change instead of from the left.
        CATransaction.flush()
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(timing)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self = self, self.animationID == id else { return }
            completion?()
        }
        body()
        CATransaction.commit()
    }

    private static let easeOut = CAMediaTimingFunction(name: .easeOut)
    private static let slide = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.6, 1)
    private static let glide = CAMediaTimingFunction(name: .linear)
    /// Settles with barely any overshoot feel: fast start, long soft landing.
    private static let settle = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// How long a landing takes, so it carries on at the fingers' speed: the settle curve starts
    /// at about 4.5× its average speed. A hard flick lands a little quicker; never a pause.
    private func landingDuration(remaining: CGFloat, velocity: CGFloat) -> CFTimeInterval {
        guard abs(velocity) > 1 else { return 0.26 }
        return CFTimeInterval(min(max(4.5 * remaining / abs(velocity), 0.18), 0.3))
    }

    /// Per-step time while wheel notches are queued: quicker the more are waiting.
    private func stepDuration(_ base: CFTimeInterval) -> CFTimeInterval {
        base
    }

    // MARK: - Rest

    /// Shows an image (or an empty glass pane) at once, cancelling anything in flight.
    func showRest(_ image: CGImage?) {
        trace("showRest mode=\(mode)")
        animationID += 1
        noAnim {
            for c in cards { c.removeAnimations() }
            cards[1].image.opacity = 1
            mode = .rest
            sliding = false
            v = 0
            u = 0
            queuedSteps = 0
            heading = 0
            pendingRoll = 0
            wheelPhase = .none
            wheelQueued = 0
            autoChangeInFlight = false
            cards[1].contents = image
            cards[0].contents = nil
            cards[2].contents = nil
            restLayout()
        }
    }

    /// The current card grows back to fill the widget, then everything is at rest.
    private func growToRest(_ duration: CFTimeInterval = 0.2, completion: (() -> Void)? = nil) {
        animate(duration, Self.settle, {
            place(cards[1], mid, 1)
            cards[1].z = 2
        }, then: { [weak self] in
            guard let self = self else { return }
            self.noAnim { self.restLayout() }
            let wasVertical = self.mode == .animatingVertical
            self.mode = .rest
            if wasVertical { self.delegate?.stackSettled(onFolder: self.centerFolder) }
            self.delegate?.stackInteraction(false)
            completion?()
        })
    }

    /// Refreshes the slots after images finish decoding.
    func reloadSlots() {
        trace("reloadSlots mode=\(mode)")
        switch mode {
        case .trackingVertical, .animatingVertical:
            noAnim { fillVerticalContents() }
        case .trackingHorizontal, .animatingHorizontal:
            noAnim { loadHorizontalContents() }
            // A step that was waiting for this image goes now.
            if pendingRoll != 0, mode == .animatingHorizontal, horizontalReady(pendingRoll) {
                let d = pendingRoll
                pendingRoll = 0
                rollImage(d, duration: 0.22)
            }
        case .rest:
            break
        }
    }

    private func folder(_ offset: Int) -> Int {
        let n = max(dataSource?.stackFolderCount() ?? 1, 1)
        return ((centerFolder + offset) % n + n) % n
    }

    /// Fresh start from rest: the neighbors are loaded (or left empty until decoded).
    private func loadVerticalContents() {
        guard let ds = dataSource else { return }
        cards[0].contents = ds.stackImage(folder: folder(-1))
        if let current = ds.stackImage(folder: folder(0)) { cards[1].contents = current }
        cards[2].contents = ds.stackImage(folder: folder(1))
    }

    /// Fills only empty slots (an image finished decoding). Never replaces what's on screen.
    private func fillVerticalContents() {
        guard let ds = dataSource else { return }
        for (slot, offset) in [(0, -1), (1, 0), (2, 1)] where cards[slot].contents == nil {
            if let image = ds.stackImage(folder: folder(offset)) { cards[slot].contents = image }
        }
    }

    /// The center moved one folder: the images move with their cards, so the picture on screen
    /// stays exactly the same; only the newly exposed slot is loaded.
    private func shiftVertical(_ direction: Int) {
        let ds = dataSource
        if direction > 0 {
            cards[0].contents = cards[1].contents
            cards[1].contents = cards[2].contents
            cards[2].contents = ds?.stackImage(folder: folder(1))
        } else {
            cards[2].contents = cards[1].contents
            cards[1].contents = cards[0].contents
            cards[0].contents = ds?.stackImage(folder: folder(-1))
        }
    }

    /// Whether the folder above (−1) or below (+1) can be shown: its image is decoded, or it
    /// has no image to wait for. Scrolling resists a folder that isn't ready (§7.2).
    private func verticalReady(_ direction: Int) -> Bool {
        let slot = direction > 0 ? 2 : 0
        if cards[slot].contents != nil { return true }
        if let image = dataSource?.stackImage(folder: folder(direction)) {
            noAnim { cards[slot].contents = image }
            return true
        }
        return dataSource?.stackFolderHasImage(folder(direction)) == false
    }

    /// How far a not-yet-ready neighbor lets itself be pulled, × spacing.
    static let resistLimit: CGFloat = 0.1

    /// Whether the next (+1) or previous (−1) image is decoded, filling its slot if it just was.
    private func horizontalReady(_ direction: Int) -> Bool {
        let slot = direction > 0 ? 2 : 0
        if cards[slot].contents != nil { return true }
        if let image = dataSource?.stackNeighborImage(direction) {
            noAnim { cards[slot].contents = image }
            return true
        }
        return false
    }

    private func loadHorizontalContents() {
        guard let ds = dataSource else { return }
        if let current = ds.stackImage(folder: centerFolder) { cards[1].contents = current }
        cards[0].contents = ds.stackNeighborImage(-1)
        cards[2].contents = ds.stackNeighborImage(1)
    }

    // MARK: - Folders (vertical, §7.2, §7.4)

    /// Starts following the fingers. Returns false if there's nothing to scroll to.
    func beginVertical() -> Bool {
        trace("beginVertical mode=\(mode) center=\(centerFolder) v=\(v)")
        guard (dataSource?.stackFolderCount() ?? 0) >= 2 else { return false }
        gestureTravel = 0
        if mode == .animatingVertical {
            // Caught mid-settle or mid-step: carry on from exactly where it is on screen.
            catchVertical()
            return true
        }
        if mode == .animatingHorizontal { return catchImageChangeVertically() }
        guard mode == .rest else { return false }
        mode = .trackingVertical
        v = 0
        origin = 0
        heading = 0
        delegate?.stackInteraction(true)
        prepareVertical()
        animate(0.18, Self.easeOut, { verticalLayout(0) })
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        return true
    }

    /// Reads where the cards are on screen right now and continues tracking from there.
    private func catchVertical() {
        trace("catchVertical")
        let shown = cards[1].image.presentation()?.position.y ?? mid.y
        animationID += 1
        // Picked up exactly where it is (position and size), then eased into the tracking layout.
        noAnim { for c in cards { c.freeze() } }
        queuedSteps = 0
        sliding = false
        mode = .trackingVertical
        v = shown - mid.y
        origin = heading
        let before = centerFolder
        rebaseVertical()
        noAnim { fillVerticalContents() }
        if centerFolder != before {
            // The images moved to other cards: lay out at once so the picture stays identical.
            noAnim { verticalLayout(v) }
        } else {
            // Same cards: ease their sizes into the tracking layout.
            animate(0.1, Self.easeOut, { verticalLayout(v) })
        }
        delegate?.stackFolderProgress(CGFloat(centerFolder) + v / spacing)
    }

    /// Applies a finger movement, except toward a neighbor that isn't ready: then it follows
    /// at a quarter of the speed and only a little way, like the end of a list.
    private func resisted(_ delta: CGFloat, offset: CGFloat, step: CGFloat,
                          ready: (Int) -> Bool) -> CGFloat {
        let toward = offset + delta
        guard toward != 0 else { return delta }
        let direction = toward > 0 ? 1 : -1
        guard (delta > 0) == (direction > 0), !ready(direction) else { return delta }
        let limit = step * Self.resistLimit
        let next = offset + delta * 0.25
        return direction > 0 ? min(next, max(offset, limit)) - offset
                             : max(next, min(offset, -limit)) - offset
    }

    /// Where to land, in cards relative to the center, when the fingers lift at `position`
    /// (cards from the center) moving at `velocity` cards per second. Stopped before letting go:
    /// the nearest card. A short flick: one card past where the stack was heading, so rapid
    /// flicks each count. A longer drag: the next card in the release's direction.
    private func landing(position p: CGFloat, velocity: CGFloat, step: CGFloat) -> Int {
        guard abs(velocity) >= Self.flickSpeed else { return Int(p.rounded()) }
        let d = velocity > 0 ? 1 : -1
        let target = gestureTravel < step * 0.5 ? origin + d
                                                : (d > 0 ? Int(p.rounded(.down)) + 1 : Int(p.rounded(.up)) - 1)
        return max(-2, min(2, target))
    }

    private func prepareVertical() {
        noAnim {
            loadVerticalContents()
            let s = Self.farScale
            place(cards[0], CGPoint(x: mid.x, y: mid.y + spacing), s)
            place(cards[2], CGPoint(x: mid.x, y: mid.y - spacing), s)
            cards[0].z = 1
            cards[2].z = 1
            cards[0].isHidden = false
            cards[2].isHidden = false
        }
    }

    func trackVertical(_ delta: CGFloat) {
        guard mode == .trackingVertical else { return }
        gestureTravel += abs(delta)
        v += resisted(delta, offset: v, step: spacing, ready: verticalReady)
        rebaseVertical()
        noAnim { verticalLayout(v) }
        delegate?.stackFolderProgress(CGFloat(centerFolder) + v / spacing)
    }

    /// Keeps the offset within half a folder by moving the center along, so the stack rolls
    /// through any number of folders (wrapping around). The center is always the nearest folder.
    private func rebaseVertical() {
        let sp = spacing
        var moved = false
        defer { if moved { trace("rebase -> center=\(centerFolder) v=\(v)") } }
        while v > sp / 2 { centerFolder = folder(1); v -= sp; origin -= 1; moved = true; noAnim { shiftVertical(1) } }
        while v < -sp / 2 { centerFolder = folder(-1); v += sp; origin += 1; moved = true; noAnim { shiftVertical(-1) } }
    }

    /// Fingers lifted at `velocity` pt/s: land at once (no lingering glide).
    func endVertical(velocity: CGFloat, average: CGFloat) {
        guard mode == .trackingVertical else { return }
        mode = .animatingVertical
        var target = landing(position: v / spacing, velocity: velocity / spacing, step: spacing)
        // Never wrap all the way round: with few folders that would look like a jump.
        let n = dataSource?.stackFolderCount() ?? 1
        if abs(target) > n / 2 { target = target > 0 ? 1 : -1 }
        if target != 0, !verticalReady(target > 0 ? 1 : -1) { target = 0 }
        trace("endVertical v=\(v) vel=\(velocity) avg=\(average) travel=\(gestureTravel) target=\(target) center=\(centerFolder)")
        if target != 0 {
            let d = target > 0 ? 1 : -1
            queuedSteps = target - d
            // Carries on at the fingers' speed, with the same soft landing as images.
            let remaining = abs(CGFloat(d) * spacing - v)
            slideFolder(d, duration: landingDuration(remaining: remaining, velocity: velocity), timing: Self.settle)
            return
        }
        heading = 0
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        animate(0.22, Self.settle, { verticalLayout(0) }, then: { [weak self] in
            self?.finishVertical()
        })
    }

    private func finishVertical() {
        sliding = false
        heading = 0
        trace("finishVertical center=\(centerFolder)")
        v = 0
        noAnim {
            cards[0].isHidden = true
            cards[2].isHidden = true
        }
        growToRest(0.26)
    }

    /// One mouse-wheel notch: plays exactly like a flick (one folder further than where the stack
    /// is heading), so notches during a slide carry on from there at once, nothing queues up and
    /// it stops with the wheel (§7.2).
    func stepFolder(_ direction: Int) {
        guard (dataSource?.stackFolderCount() ?? 0) >= 2 else { return }
        if reduceMotion {
            guard mode == .rest else { return }
            crossfade(to: dataSource?.stackImage(folder: folder(direction))) { [weak self] in
                guard let self = self else { return }
                self.centerFolder = self.folder(direction)
                self.delegate?.stackSettled(onFolder: self.centerFolder)
            }
            return
        }
        let fast = fastNotchNow()
        if fast { jumpFolder(direction); return }
        guard beginVertical() else { return }
        endVertical(velocity: CGFloat(direction) * Self.wheelSpeed * spacing, average: 0)
    }

    /// A fast wheel spin: the folder changes at once, no animation (it couldn't keep up).
    /// It goes one past where a running slide was heading; a folder whose image isn't decoded
    /// yet skips the notch.
    private func jumpFolder(_ direction: Int) {
        guard mode == .rest || mode == .animatingVertical else { return }
        let target = folder((mode == .animatingVertical ? heading : 0) + direction)
        // Never skip a notch: if the folder's image isn't decoded yet, the shown picture stays
        // until it is (the controller swaps it in), so the wheel never waits for decoding.
        let ready = dataSource?.stackFolderHasImage(target) == true ? dataSource?.stackImage(folder: target) : nil
        showRest(ready ?? cards[1].contents)
        centerFolder = target
        delegate?.stackFolderProgress(CGFloat(target))
        delegate?.stackSettled(onFolder: target)
        delegate?.stackInteraction(false)
    }

    private func slideFolder(_ direction: Int, duration landing: CFTimeInterval? = nil,
                             timing: CAMediaTimingFunction? = nil) {
        guard verticalReady(direction) else {
            // Not decoded yet: nudge toward it and spring back instead of showing an empty card.
            trace("slideFolder \(direction) bounced: not ready")
            queuedSteps = 0
            sliding = false
            let nudge = CGFloat(direction) * spacing * Self.resistLimit
            animate(0.12, Self.easeOut, { verticalLayout(nudge) }, then: { [weak self] in
                guard let self = self else { return }
                self.animate(0.2, Self.settle, { self.verticalLayout(0) }, then: { self.finishVertical() })
            })
            return
        }
        sliding = true
        heading = direction + queuedSteps
        trace("slideFolder \(direction) queued=\(queuedSteps) center=\(centerFolder)")
        let duration = landing ?? stepDuration(0.24)
        animate(duration, timing ?? (queuedSteps == 0 ? Self.slide : Self.glide),
                { verticalLayout(CGFloat(direction) * spacing) }, then: { [weak self] in
            guard let self = self else { return }
            self.centerFolder = self.folder(direction)
            self.v = 0
            self.noAnim {
                self.shiftVertical(direction)
                self.verticalLayout(0)
            }
            self.delegate?.stackFolderProgress(CGFloat(self.centerFolder))
            if self.queuedSteps != 0 {
                let d = self.queuedSteps > 0 ? 1 : -1
                self.queuedSteps -= d
                self.slideFolder(d, duration: 0.22, timing: self.queuedSteps == 0 ? Self.settle : Self.glide)
            } else {
                self.finishVertical()
            }
        })
    }

    // MARK: - Switching direction mid-landing

    /// A swipe in the other direction caught a landing: the card it was landing on stays exactly
    /// where it is on screen and becomes the current card (it then glides into the new swipe);
    /// the others carry on where they were going while fading out. No cut, no waiting.
    private func switchDirection(keeping slot: Int) {
        animationID += 1
        let ends = cards.map { $0.frame }   // where each card was heading
        noAnim { for c in cards { c.freeze() } }
        if let root = layer {
            let keptZ = cards[slot].z
            for (i, c) in cards.enumerated() where i != slot && !c.isHidden {
                // A card that was over the kept one stays over it as it leaves; one that was
                // under it (or level) stays underneath, so it never flashes on top.
                c.fadeAway(to: ends[i], in: root, duration: 0.2, above: c.z > keptZ)
            }
        }
        if slot == 2 { cards = [cards[1], cards[2], cards[0]] }
        if slot == 0 { cards = [cards[2], cards[0], cards[1]] }
        noAnim {
            cards[0].isHidden = true
            cards[2].isHidden = true
        }
        queuedSteps = 0
        sliding = false
        wheelPhase = .none
        wheelQueued = 0
        heading = 0
        origin = 0
        u = 0
        v = 0
    }

    /// A sideways swipe during a folder change: lands on that folder at once and changes its images.
    private func catchFolderChangeSideways() -> Bool {
        let d = verticalLandingStep
        guard cards[1 + d].contents != nil else { return false }
        trace("catchFolderChangeSideways d=\(d) center=\(centerFolder)")
        switchDirection(keeping: 1 + d)
        centerFolder = folder(d)
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        delegate?.stackSettled(onFolder: centerFolder)
        mode = .trackingHorizontal
        let from = cards[1].frame
        noAnim {
            loadHorizontalContents()
            horizontalLayout(0)
        }
        cards[1].glide(from: from, duration: 0.24, timing: Self.settle)
        cards[2].fadeIn(0.24)
        return true
    }

    /// An up or down swipe during an image change: the image it was landing on stays and the
    /// folders roll from there.
    private func catchImageChangeVertically() -> Bool {
        guard interruptible, pendingRoll == 0 else { return false }
        let d = horizontalLandingStep
        guard cards[1 + d].contents != nil else { return false }
        trace("catchImageChangeVertically d=\(d)")
        switchDirection(keeping: 1 + d)
        if d != 0 { delegate?.stackImageChanged(d) }
        mode = .trackingVertical
        let from = cards[1].frame
        prepareVertical()
        noAnim { verticalLayout(0) }
        cards[1].glide(from: from, duration: 0.24, timing: Self.settle)
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        return true
    }

    // MARK: - Images (horizontal, §7.3)

    func beginHorizontal() -> Bool {
        gestureTravel = 0
        if mode == .animatingHorizontal, interruptible {
            catchHorizontal()
            return true
        }
        if mode == .animatingVertical { return catchFolderChangeSideways() }
        guard mode == .rest, hasImage, dataSource?.stackCanStep(1) == true else { return false }
        mode = .trackingHorizontal
        u = 0
        origin = 0
        heading = 0
        delegate?.stackInteraction(true)
        noAnim {
            loadHorizontalContents()
            place(cards[2], mid, Self.underScale)
            cards[2].isHidden = false
            cards[2].z = 1
            cards[1].z = 2
        }
        animate(0.15, Self.easeOut, { horizontalLayout(0) })
        return true
    }

    /// Reads where the moving image is on screen right now and continues tracking from there.
    private func catchHorizontal() {
        let t = travel
        var shown: CGFloat = 0
        if !cards[0].isHidden, cards[0].z > cards[1].z, let p = cards[0].image.presentation() {
            shown = (mid.x - t) - p.position.x          // previous image coming in from the left
        } else if let p = cards[1].image.presentation() {
            shown = mid.x - p.position.x               // current image sliding off (0 while growing)
        }
        animationID += 1
        noAnim { for c in cards { c.freeze() } }
        queuedSteps = 0
        wheelPhase = .none
        wheelQueued = 0
        mode = .trackingHorizontal
        u = max(-t, min(t, shown))
        origin = heading
        pendingRoll = 0
        noAnim { loadHorizontalContents() }
        animate(0.1, Self.easeOut, { horizontalLayout(u, previousSide: u < 0) })
    }

    func trackHorizontal(_ delta: CGFloat) {
        guard mode == .trackingHorizontal else { return }
        gestureTravel += abs(delta)
        let t = travel
        // An image that isn't decoded yet resists, like the end of a list (the history's end
        // keeps its own reluctant pull below).
        u += resisted(delta, offset: u, step: t, ready: { [unowned self] d in
            self.dataSource?.stackCanStep(d) != true || self.horizontalReady(d)
        })
        let canNext = dataSource?.stackCanStep(1) == true
        let canPrevious = dataSource?.stackCanStep(-1) == true
        // Roll on: each image passed becomes the current one and the next neighbor loads.
        while u >= t, canNext, horizontalReady(1) { rebaseHorizontal(1) }
        while u <= -t, dataSource?.stackCanStep(-1) == true, horizontalReady(-1) { rebaseHorizontal(-1) }
        u = max(-t, min(t, u))
        noAnim {
            if u >= 0 {
                horizontalLayout(min(u, t))
            } else if canPrevious || dataSource?.stackCanStep(-1) == true {
                horizontalLayout(max(u, -t))
            } else {
                // Nothing further back: the image follows reluctantly and bounces back on release.
                cards[0].isHidden = true
                cards[2].isHidden = true
                let pull = min(abs(u) * 0.25, bounds.width * 0.12)
                place(cards[1], CGPoint(x: mid.x + pull, y: mid.y), Self.topScale)
            }
        }
    }

    /// Commits one image change and shifts the cards along, keeping the picture identical.
    private func rebaseHorizontal(_ direction: Int) {
        let incoming = direction > 0 ? cards[2].contents : cards[0].contents
        delegate?.stackImageChanged(direction)
        u -= CGFloat(direction) * travel
        origin -= direction
        noAnim {
            cards[1].contents = incoming
            loadHorizontalContents()
        }
    }

    /// Fingers lifted at `velocity` pt/s: land at once (no lingering glide).
    func endHorizontal(velocity: CGFloat, average: CGFloat, wheel: Bool = false) {
        guard mode == .trackingHorizontal else { return }
        let t = travel
        var target = landing(position: u / t, velocity: velocity / t, step: t)
        // Never reverse through the middle in one go; never past the history's end.
        if (u > 0 && target < 0) || (u < 0 && target > 0) { target = 0 }
        if target < 0, dataSource?.stackCanStep(-1) != true { target = 0 }
        mode = .animatingHorizontal
        if target != 0, !horizontalReady(target > 0 ? 1 : -1) {
            // Rapid flicks can outrun decoding: hold for the image instead of bouncing back.
            let d = target > 0 ? 1 : -1
            waitThenRoll(d, queued: target - d)
            return
        }
        heading = target
        let curve = wheel ? Self.wheelSlide : Self.settle
        func duration(_ remaining: CGFloat) -> CFTimeInterval {
            wheel ? 0.3 : landingDuration(remaining: remaining, velocity: velocity)
        }
        if abs(target) >= 2 {
            let d = target > 0 ? 1 : -1
            queuedSteps = target - d
            rollImage(d, duration: duration(abs(CGFloat(d) * t - u)))
            return
        }
        let remaining = abs(CGFloat(target) * t - u)
        animate(target == 0 ? 0.22 : duration(remaining), target == 0 ? Self.settle : curve, {
            horizontalLayout(CGFloat(target) * t, previousSide: u < 0 && target <= 0
                             && dataSource?.stackCanStep(-1) == true)
        }, then: { [weak self] in
            guard let self = self else { return }
            if target != 0 {
                self.u = CGFloat(target) * t
                self.rebaseHorizontal(target)
            }
            self.u = 0
            self.heading = 0
            self.noAnim {
                self.horizontalLayout(0)
                self.cards[0].isHidden = true
                self.cards[2].isHidden = true
            }
            self.growToRest(0.22)
        })
    }

    /// One Shift + wheel notch: plays like a sideways flick, the same way as folder notches.
    func stepImageByWheel(_ direction: Int) {
        if fastNotchNow() { jumpImage(direction); return }
        guard dataSource?.stackCanStep(direction) == true else { return }
        if mode == .rest {
            wheelSlide(direction)
            return
        }
        switch wheelPhase {
        case .sliding:
            // Lined up: plays the moment this slide lands (never caught half-done, which stalled).
            wheelQueued = max(-1, min(1, wheelQueued + direction))
            return
        case .growing:
            // Growing back after a wheel step: the next slide starts at once, from where it is.
            animationID += 1
            wheelSlide(direction)
            return
        case .none:
            break
        }
        // Mid trackpad landing or image change: caught where it is and carried on, like a flick.
        guard beginHorizontal() else { return }
        endHorizontal(velocity: CGFloat(direction) * Self.wheelSpeed * travel, average: 0, wheel: true)
    }

    /// One wheel step from rest, both ways in one motion: forward, the image slides off to the
    /// left while the next grows underneath; back, the previous image slides in from the left
    /// over the current one (the same as the trackpad). Not decoded yet: it changes at once.
    private func wheelSlide(_ direction: Int, duration: CFTimeInterval = 0.32) {
        guard hasImage, let image = dataSource?.stackNeighborImage(direction) else {
            wheelPhase = .none
            wheelQueued = 0
            jumpImage(direction)
            return
        }
        wheelPhase = .sliding
        // The wheel may well turn on: get the image after this one ready while this one slides.
        dataSource?.stackPrefetch(direction)
        let t = travel
        mode = .animatingHorizontal
        heading = direction
        u = 0
        delegate?.stackInteraction(true)
        noAnim {
            loadHorizontalContents()
            if direction > 0 {
                cards[2].contents = image
                place(cards[2], mid, Self.underScale)
                cards[2].z = 1
                cards[2].isHidden = false
                cards[0].isHidden = true
            } else {
                cards[0].contents = image
                place(cards[0], CGPoint(x: mid.x - t, y: mid.y), Self.topScale, shadow: 0.3)
                cards[0].z = 2
                cards[0].isHidden = false
                cards[2].isHidden = true
            }
            cards[1].z = direction > 0 ? 2 : 1
        }
        animate(duration, Self.wheelSlide, {
            horizontalLayout(CGFloat(direction) * t, previousSide: direction < 0)
        }, then: { [weak self] in
            guard let self = self else { return }
            self.u = CGFloat(direction) * t
            self.rebaseHorizontal(direction)
            self.u = 0
            self.heading = 0
            self.noAnim {
                self.horizontalLayout(0)
                self.cards[0].isHidden = true
                self.cards[2].isHidden = true
            }
            if self.wheelQueued != 0, self.dataSource?.stackCanStep(self.wheelQueued) == true {
                let d = self.wheelQueued
                self.wheelQueued = 0
                self.wheelSlide(d, duration: 0.26)
                return
            }
            self.wheelQueued = 0
            self.wheelPhase = .growing
            self.growToRest(0.22, completion: { self.wheelPhase = .none })
        })
    }

    /// A fast wheel spin: the image changes at once, no animation (it couldn't keep up).
    /// An image still landing is committed first; a neighbor that isn't decoded skips the notch.
    private func jumpImage(_ direction: Int) {
        guard mode == .rest || (mode == .animatingHorizontal && interruptible) else { return }
        var image = cards[1].contents
        if mode == .animatingHorizontal, heading != 0 {
            // Commit the step that was landing first.
            let d = heading > 0 ? 1 : -1
            if let landing = d > 0 ? cards[2].contents : cards[0].contents { image = landing }
            delegate?.stackImageChanged(d)
        }
        // Then this notch's step. Not decoded yet: the shown picture stays until it is.
        if dataSource?.stackCanStep(direction) == true {
            let next = dataSource?.stackNeighborImage(direction)
            delegate?.stackImageChanged(direction)
            image = next ?? image
        }
        showRest(image)
        delegate?.stackInteraction(false)
    }

    /// Holds the current image (shrunk, as during a swipe) until the step's image is decoded,
    /// then rolls on; gives up after `decodeWait` and settles back.
    private func waitThenRoll(_ direction: Int, queued: Int) {
        pendingRoll = direction
        queuedSteps = queued
        heading = direction + queued
        waitToken += 1
        let token = waitToken
        let slot = direction > 0 ? 2 : 0
        noAnim {
            if direction > 0 {
                place(cards[2], mid, Self.underScale)
            } else {
                place(cards[0], CGPoint(x: mid.x - travel, y: mid.y), Self.topScale, shadow: 0.3)
            }
        }
        animate(0.15, Self.easeOut, { horizontalLayout(0, previousSide: direction < 0) })
        noAnim { if cards[slot].contents == nil { cards[slot].isHidden = true } }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.decodeWait) { [weak self] in
            guard let self = self, self.waitToken == token, self.pendingRoll != 0,
                  self.mode == .animatingHorizontal else { return }
            self.pendingRoll = 0
            self.queuedSteps = 0
            self.heading = 0
            self.noAnim {
                self.cards[0].isHidden = true
                self.cards[2].isHidden = true
            }
            self.growToRest(0.22)
        }
    }

    private func rollImage(_ direction: Int, duration first: CFTimeInterval? = nil) {
        if dataSource?.stackCanStep(direction) == true, !horizontalReady(direction) {
            waitThenRoll(direction, queued: queuedSteps)
            return
        }
        guard dataSource?.stackCanStep(direction) == true else {
            queuedSteps = 0
            heading = 0
            noAnim {
                cards[0].isHidden = true
                cards[2].isHidden = true
            }
            growToRest()
            return
        }
        heading = direction + queuedSteps
        animate(first ?? 0.22, queuedSteps == 0 ? Self.settle : (first == nil ? Self.glide : Self.settle),
                { horizontalLayout(CGFloat(direction) * travel, previousSide: direction < 0) }, then: { [weak self] in
            guard let self = self else { return }
            self.u = CGFloat(direction) * self.travel
            self.rebaseHorizontal(direction)
            self.u = 0
            if self.queuedSteps != 0 {
                let d = self.queuedSteps > 0 ? 1 : -1
                self.queuedSteps -= d
                self.noAnim { self.horizontalLayout(0, previousSide: d < 0) }
                self.rollImage(d)
            } else {
                self.heading = 0
                self.noAnim {
                    self.horizontalLayout(0)
                    self.cards[0].isHidden = true
                    self.cards[2].isHidden = true
                }
                self.growToRest(0.22)
            }
        })
    }

    /// The automatic change: plays one whole change to an already-decoded `image`.
    func stepImage(_ direction: Int, to image: CGImage, duration: CFTimeInterval,
                   completion: @escaping () -> Void) {
        guard mode == .rest, hasImage else {
            showRest(image)
            completion()
            return
        }
        if reduceMotion {
            crossfade(to: image, completion: completion)
            return
        }
        mode = .animatingHorizontal
        autoChangeInFlight = true
        delegate?.stackInteraction(true)
        let incoming = direction > 0 ? cards[2] : cards[0]
        noAnim {
            incoming.contents = image
            if direction > 0 {
                place(cards[2], mid, Self.underScale)
                cards[2].isHidden = false
            } else {
                place(cards[0], CGPoint(x: mid.x - travel, y: mid.y), Self.topScale, shadow: 0.3)
                cards[0].isHidden = false
            }
        }
        // 1. shrink  2. slide (the next one grows underneath)  3. grow to fill
        animate(duration * 0.25, Self.easeOut, { horizontalLayout(0, previousSide: direction < 0) }, then: { [weak self] in
            guard let self = self else { return }
            self.animate(duration * 0.45, Self.slide, {
                self.horizontalLayout(CGFloat(direction) * self.travel, previousSide: direction < 0)
            }, then: {
                self.noAnim {
                    self.cards[1].contents = image
                    self.horizontalLayout(0)
                    self.cards[0].isHidden = true
                    self.cards[2].isHidden = true
                }
                self.growToRest(duration * 0.30, completion: {
                    self.autoChangeInFlight = false
                    completion()
                })
            })
        })
    }

    /// Reduce Motion: a plain crossfade instead of slides and springs.
    private func crossfade(to image: CGImage?, completion: @escaping () -> Void) {
        mode = .animatingHorizontal
        noAnim {
            cards[2].contents = image
            cards[2].isHidden = false
            place(cards[2], mid, 1)
            cards[2].z = 1
            cards[1].z = 2
        }
        animate(0.3, Self.easeOut, { cards[1].image.opacity = 0 }, then: { [weak self] in
            self?.showRest(image)
            completion()
        })
    }
}
