import AppKit
import QuartzCore

protocol StackViewDataSource: AnyObject {
    func stackFolderCount() -> Int
    /// A folder's current image, or nil if it isn't decoded yet or the folder has none.
    func stackImage(folder: Int) -> CGImage?
    /// The visible folder's next (+1) or previous (−1) image, if decoded.
    func stackNeighborImage(_ direction: Int) -> CGImage?
    func stackCanStep(_ direction: Int) -> Bool
    /// Whether a folder shows an image (false for empty or missing folders, which show a pane).
    func stackFolderHasImage(_ index: Int) -> Bool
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
    static let topScale: CGFloat = 0.86        // the image that moves
    static let underScale: CGFloat = 0.70      // the image waiting underneath
    static let columnSpacing: CGFloat = 0.92   // center-to-center distance between folders, × height
    static let maxQueuedSteps = 1              // mouse-wheel notches waiting to play (so it never runs ahead)
    // Landing on release (§7.2): finger speed in cards per second decides how far it goes.
    static let flickSpeed: CGFloat = 2.0       // slower than this: settle on the nearest card
    static let flickLength: CGFloat = 1.6      // a gesture shorter than this (in cards) is a flick: one card
    static let rollBoost: CGFloat = 2.5        // release this much faster than the gesture's average = "sent rolling"
    static let rollSpeed: CGFloat = 10         // …and at least this fast (cards/s): one extra card

    private enum Mode { case rest, trackingVertical, trackingHorizontal, animatingVertical, animatingHorizontal }
    private var mode = Mode.rest
    private var cards: [Card] = []
    private var v: CGFloat = 0      // vertical offset in pt; + moves toward the next folder (below)
    private var u: CGFloat = 0      // horizontal offset in pt; + moves toward the next image
    private var queuedSteps = 0
    private var gestureTravel: CGFloat = 0
    /// A folder slide is playing (as opposed to settling or growing back).
    private var sliding = false    // finger travel this gesture, in points
    /// An automatic change is playing; it has a completion to honor, so scrolls wait for it.
    private var autoChangeInFlight = false
    private var interruptible: Bool { !autoChangeInFlight }
    private var animationID = 0

    var isBusy: Bool { mode != .rest }
    var isTracking: Bool { mode == .trackingVertical || mode == .trackingHorizontal }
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
        card.place(center: center, size: size, radius: cornerRadius * scale, shadowOpacity: shadow)
    }

    private func restLayout() {
        place(cards[1], mid, 1)
        cards[1].z = 1
        cards[0].isHidden = true
        cards[2].isHidden = true
    }

    /// A folder card's size by its distance from the middle (in folder steps): 95% in the middle,
    /// shrinking to 80% half a step away, and staying there further out. So the folder you leave
    /// shrinks as you scroll and the one you scroll to grows, mirror images of each other.
    private func verticalScale(distance: CGFloat) -> CGFloat {
        let d = min(1, abs(distance) / 0.5)
        return Self.touchScale - (Self.touchScale - Self.stackScale) * d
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
    /// underneath from 70% to 86%, so at `travel` it sits exactly where card 1 started.
    /// `offset` < 0 (or `previousSide`): the previous image (card 0) comes in from the left over
    /// the current one, which shrinks from 86% to 70%.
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
        // An image change is playing: wait for it (snapping it to rest would look like a cut).
        guard mode == .rest else { return false }
        mode = .trackingVertical
        v = 0
        delegate?.stackInteraction(true)
        prepareVertical()
        animate(0.15, Self.easeOut, { verticalLayout(0) })
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        return true
    }

    /// Reads where the cards are on screen right now and continues tracking from there.
    private func catchVertical() {
        trace("catchVertical")
        let shown = cards[1].image.presentation()?.position.y ?? mid.y
        animationID += 1
        noAnim { for c in cards { c.removeAnimations() } }
        queuedSteps = 0
        sliding = false
        mode = .trackingVertical
        v = shown - mid.y
        rebaseVertical()
        noAnim {
            fillVerticalContents()
            verticalLayout(v)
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
    /// (cards from the center) moving at `velocity` cards per second.
    private func landing(position p: CGFloat, velocity: CGFloat, average: CGFloat, step: CGFloat) -> Int {
        let nearest = Int(p.rounded())
        guard abs(velocity) >= Self.flickSpeed else { return nearest }
        // The next card in the release's direction.
        let next = velocity > 0 ? Int(p.rounded(.down)) + 1 : Int(p.rounded(.up)) - 1
        // A flick, even a longish one, or a steady swipe: just the next card.
        let speedingUp = abs(velocity) > abs(average) * Self.rollBoost && abs(velocity) >= Self.rollSpeed
        guard gestureTravel / step >= Self.flickLength, speedingUp else { return next }
        // Dragged slowly, then let go with a flick: sent rolling, one card further.
        return next + (velocity > 0 ? 1 : -1)
    }

    private func prepareVertical() {
        noAnim {
            loadVerticalContents()
            let s = Self.stackScale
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
        while v > sp / 2 { centerFolder = folder(1); v -= sp; moved = true; noAnim { shiftVertical(1) } }
        while v < -sp / 2 { centerFolder = folder(-1); v += sp; moved = true; noAnim { shiftVertical(-1) } }
    }

    /// Fingers lifted at `velocity` pt/s: land at once (no lingering glide).
    func endVertical(velocity: CGFloat, average: CGFloat) {
        guard mode == .trackingVertical else { return }
        mode = .animatingVertical
        var target = landing(position: v / spacing, velocity: velocity / spacing,
                             average: average / spacing, step: spacing)
        // Never wrap all the way round: with few folders that would look like a jump.
        let n = dataSource?.stackFolderCount() ?? 1
        if abs(target) > n / 2 { target = target > 0 ? 1 : -1 }
        if target != 0, !verticalReady(target > 0 ? 1 : -1) { target = 0 }
        trace("endVertical v=\(v) vel=\(velocity) avg=\(average) travel=\(gestureTravel) target=\(target) center=\(centerFolder)")
        if target != 0 {
            let d = target > 0 ? 1 : -1
            queuedSteps = target - d
            slideFolder(d)
            return
        }
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        animate(0.22, Self.settle, { verticalLayout(0) }, then: { [weak self] in
            self?.finishVertical()
        })
    }

    private func finishVertical() {
        sliding = false
        trace("finishVertical center=\(centerFolder)")
        v = 0
        noAnim {
            cards[0].isHidden = true
            cards[2].isHidden = true
        }
        growToRest()
    }

    /// One mouse-wheel notch. Every notch counts: notches that arrive mid-animation queue up
    /// (up to 5) and play one after another, quicker the more are waiting, without growing
    /// in between (§7.2).
    func stepFolder(_ direction: Int) {
        guard (dataSource?.stackFolderCount() ?? 0) >= 2 else { return }
        if mode == .animatingVertical {
            if sliding {
                queuedSteps = max(-Self.maxQueuedSteps, min(Self.maxQueuedSteps, queuedSteps + direction))
            } else {
                // Settling or growing back: pick it up where it is and slide on at once.
                catchVertical()
                mode = .animatingVertical
                slideFolder(direction)
            }
            return
        }
        guard mode == .rest else { return }

        if reduceMotion {
            crossfade(to: dataSource?.stackImage(folder: folder(direction))) { [weak self] in
                guard let self = self else { return }
                self.centerFolder = self.folder(direction)
                self.delegate?.stackSettled(onFolder: self.centerFolder)
            }
            return
        }

        mode = .animatingVertical
        delegate?.stackInteraction(true)
        delegate?.stackFolderProgress(CGFloat(centerFolder))
        prepareVertical()
        sliding = true
        animate(0.12, Self.easeOut, { verticalLayout(0) }, then: { [weak self] in
            self?.slideFolder(direction)
        })
    }

    private func slideFolder(_ direction: Int) {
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
        trace("slideFolder \(direction) queued=\(queuedSteps) center=\(centerFolder)")
        let duration = stepDuration(0.24)
        animate(duration, queuedSteps == 0 ? Self.slide : Self.glide,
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
                self.slideFolder(d)
            } else {
                self.finishVertical()
            }
        })
    }

    // MARK: - Images (horizontal, §7.3)

    func beginHorizontal() -> Bool {
        gestureTravel = 0
        if mode == .animatingHorizontal, interruptible {
            catchHorizontal()
            return true
        }
        // A folder change is playing: wait for it.
        guard mode == .rest, hasImage, dataSource?.stackCanStep(1) == true else { return false }
        mode = .trackingHorizontal
        u = 0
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
        noAnim { for c in cards { c.removeAnimations() } }
        queuedSteps = 0
        mode = .trackingHorizontal
        u = max(-t, min(t, shown))
        noAnim {
            loadHorizontalContents()
            horizontalLayout(u, previousSide: u < 0)
        }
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
        noAnim {
            cards[1].contents = incoming
            loadHorizontalContents()
        }
    }

    /// Fingers lifted at `velocity` pt/s: land at once (no lingering glide).
    func endHorizontal(velocity: CGFloat, average: CGFloat) {
        guard mode == .trackingHorizontal else { return }
        let t = travel
        var target = landing(position: u / t, velocity: velocity / t, average: average / t, step: t)
        // Never reverse through the middle in one go; never past the history's end.
        if (u > 0 && target < 0) || (u < 0 && target > 0) { target = 0 }
        if target < 0, dataSource?.stackCanStep(-1) != true { target = 0 }
        if target != 0, !horizontalReady(target > 0 ? 1 : -1) { target = 0 }
        mode = .animatingHorizontal
        if abs(target) >= 2 {
            let d = target > 0 ? 1 : -1
            queuedSteps = target - d
            rollImage(d)
            return
        }
        animate(0.22, Self.settle, {
            horizontalLayout(CGFloat(target) * t, previousSide: u < 0 && target <= 0
                             && dataSource?.stackCanStep(-1) == true)
        }, then: { [weak self] in
            guard let self = self else { return }
            if target != 0 {
                self.u = CGFloat(target) * t
                self.rebaseHorizontal(target)
            }
            self.u = 0
            self.noAnim {
                self.horizontalLayout(0)
                self.cards[0].isHidden = true
                self.cards[2].isHidden = true
            }
            self.growToRest(0.22)
        })
    }

    /// One Shift + wheel notch: the same rolling image change, queued like folder steps.
    func stepImageByWheel(_ direction: Int) {
        if mode == .animatingHorizontal {
            queuedSteps = max(-Self.maxQueuedSteps, min(Self.maxQueuedSteps, queuedSteps + direction))
            return
        }
        guard mode == .rest, hasImage, dataSource?.stackCanStep(direction) == true else { return }
        mode = .animatingHorizontal
        delegate?.stackInteraction(true)
        noAnim {
            loadHorizontalContents()
            if direction > 0 {
                place(cards[2], mid, Self.underScale)
                cards[2].isHidden = false
            } else {
                place(cards[0], CGPoint(x: mid.x - travel, y: mid.y), Self.topScale, shadow: 0.3)
                cards[0].isHidden = false
            }
        }
        animate(0.12, Self.easeOut, { horizontalLayout(0, previousSide: direction < 0) }, then: { [weak self] in
            self?.rollImage(direction)
        })
    }

    private func rollImage(_ direction: Int) {
        guard dataSource?.stackCanStep(direction) == true, horizontalReady(direction) else {
            queuedSteps = 0
            noAnim {
                cards[0].isHidden = true
                cards[2].isHidden = true
            }
            growToRest()
            return
        }
        let duration = stepDuration(0.3)
        animate(duration, queuedSteps == 0 ? Self.slide : Self.glide,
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
