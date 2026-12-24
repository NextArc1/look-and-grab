import Foundation

/// Every number that decides what counts as an open-hand swipe. Distances are in hand sizes, as measured
/// by `PinchClassifier.handSize`. There are two ways to swipe: the whole hand travels sideways, measured at
/// the middle knuckle, or the fingertips flick sideways while the palm stays roughly in place. "Reach" is
/// how many times as far from the wrist a fingertip is as its knuckle: about 1.8 for a straight finger, 1.2
/// to 1.45 for one curled halfway and 1 or less in a fist.
public enum SwipeThresholds {
    // Each limit for an open hand has a looser one to stay open, so that it does not flutter.
    /// The fingers that can be seen, other than the thumb, reach at least this far on average...
    public static let openReach = 1.45
    public static let openReachToStay = 1.4
    /// ...and each of them at least this far...
    public static let openFingerReach = 1.3
    /// ...or, for a hand pointing at the camera, whose fingers look short, the fingertips are spread at least
    /// this far from index to little finger. They come together in a closing hand.
    public static let openSpread = 0.7
    public static let openSpreadToStay = 0.6
    /// ...and at least this many times as far as their knuckles. Fingers that fold into the palm stay side by
    /// side, so their tips are no further apart than that.
    public static let openFan = 1.2
    /// ...or the fingertips are this far from their own knuckles, in hand sizes, with the middle one of the fingers
    /// that can be seen. A finger that is folded or half closed never looks that long, from wherever it is seen. A
    /// hand turned to the side after a flick does, although its fingertips then lie close together.
    public static let openLength = 0.7
    public static let openLengthToStay = 0.6
    /// ...and none of them is shorter than this.
    public static let openFingerLength = 0.4
    /// If the hand does not point at the camera, each of them also reaches at least as far as its knuckle.
    public static let unfoldedReach = 1.0
    /// A palm that looks shorter than this, from wrist to middle knuckle, points at the camera. Reach says
    /// nothing about such a hand.
    public static let foreshortenedPalm = 0.6
    /// At least this many of the four fingers can be seen...
    public static let openFingersSeen = 3
    /// ...and the tips of thumb and index finger are at least this far apart. If the fingers look shorter than
    /// `openLength`, because they point at the camera, so does this distance, and the limit is lower by as much. It
    /// is never less than the distance at which they touch.
    public static let openGap = 0.4
    public static let openGapToStay = 0.3

    /// A touch on a moving hand needs confirmation before it cancels a swipe.
    public static let toleratedTouchFrames = 1
    /// The hand has been open for at least this long when a stroke starts.
    public static let openTime: TimeInterval = 0.05
    /// Misread images are overlooked for this long: a moving hand that does not look open just before a stroke,
    /// and steps that are too slow in the middle of one.
    public static let noiseTime: TimeInterval = 0.07
    /// A palm slower than this, in hand sizes a second, is not blurred. If such a hand does not look open, no
    /// stroke starts from that image.
    public static let stillSpeed = 2.0
    /// The same for a hand whose fingers cannot be seen well enough to say whether it is open.
    public static let unclearTime: TimeInterval = 0.15

    // For the whole hand. Speeds and distances are at normal sensitivity; `SwipeSensitivity` scales them.
    /// A stroke goes sideways at least this fast on average, in hand sizes a second. It starts with a step from
    /// one image to the next that is as fast. Anything slower is pointing.
    public static let strokeSpeed = 8.0
    /// The step that starts a stroke goes at least this many times as far sideways as up or down.
    public static let strokeStartDominance = 1.0
    /// A stroke is a swipe once it has gone this far sideways...
    public static let swipeDistance = 1.6
    /// ...at least this many times as far as up or down...
    public static let swipeDominance = 2.0
    /// ...in at least this many fast steps. A single jump is more likely the camera changing to the other
    /// hand. After a gap in which the hand was not seen, one step and an image that confirms it are enough.
    public static let swipeSteps = 2

    // For the fingertips, measured from the palm.
    public static let flickSpeed = 4.0
    public static let flickDistance = 0.45
    /// Less than for the whole hand: fingers that swing round to point at the camera also go down in the image. At
    /// 1, the owner's hand coming back from a flick counts as well.
    public static let flickDominance = 1.25
    /// Inside the return window, a flick that takes the fingertips across to the other side of their knuckles, at
    /// least this far, is a slap of its own. Fingers that only come back stop near the middle.
    public static let slapLean = 0.55
    /// Fingertips that come this much closer to their knuckles, as a share of how far they swept, are closing.
    public static let closingShare = 0.6

    /// The longest time between two images of the hand that a stroke can bridge. With 30 images a second,
    /// that is about 0.25 seconds of missing ones.
    public static let bridgeTime: TimeInterval = 0.3
    /// Images this far apart have a gap between them even if none without a hand was reported.
    public static let gapTime: TimeInterval = 0.1
    /// A longer time between two images counts as this long for the speed, because the hand may not have moved
    /// for all of it. At `strokeSpeed` it goes `swipeDistance` in this time, so a hand that comes back into
    /// sight that far along was fast enough.
    public static let gapCountedTime: TimeInterval = 0.2

    /// A hand that is lost this close to the left or right edge, as a share of the image's width...
    public static let exitZone = 0.25
    /// ...after moving at least this far towards it as a stroke, and not seen again...
    public static let exitDistance = 0.6
    /// ...for this long, has swiped out of the image.
    public static let exitWait: TimeInterval = 0.2

    /// An opposite stroke that begins less than this long after a swipe is the hand returning, unless it is a slap.
    /// Counted from
    /// the image that completed the swipe to the last image before the hand became fast again.
    public static let returnWindow: TimeInterval = 0.6
    /// A stroke in either direction that begins at least this long after a swipe is a new one. The same
    /// moment, so that no stroke falls in between.
    public static let rearmTime: TimeInterval = returnWindow

    // What is worth explaining when it was not a swipe. Not scaled.
    public static let attemptSpeed = 3.0
    public static let attemptDistance = 0.8
    public static let flickAttemptSpeed = 2.0
    public static let flickAttemptDistance = 0.3

    /// How every limit above is compared. Decimal numbers are not exact in binary, so 0.76 - 0.16 can come out
    /// a hair under 0.6. The allowance covers that and is far too small for any real difference.
    static func isAtLeast(_ limit: Double, _ value: Double) -> Bool { value >= limit - 1e-12 }
}

/// How far and how fast the hand or its fingertips have to go for a swipe.
public enum SwipeSensitivity: String, CaseIterable, Sendable {
    case low, normal, high

    public var title: String { rawValue.capitalized }

    /// What the speeds and distances of a stroke are multiplied by.
    public var scale: Double {
        switch self {
        case .low: return 1.25
        case .normal: return 1
        case .high: return 0.625
        }
    }
}

/// Whether an open-hand swipe changes the window in front.
public enum OpenHandSwipe: String, CaseIterable, Sendable {
    case on, off

    public var title: String { rawValue.capitalized }
}

public enum SwipeDirection: String, Equatable, Sendable {
    /// Towards the user's right.
    case next
    /// Towards the user's left.
    case previous
}

/// Why a stroke that was otherwise a swipe did not count.
public enum IgnoredSwipe: Equatable, Sendable {
    /// It went the other way soon after a swipe.
    case returning
    /// It went the same way, too soon after a swipe.
    case tooSoon
}

/// Finds swipes in the shapes and places of a hand, one image at a time. Both kinds of movement are
/// followed side by side, and what follows a swipe of either kind is held back for both.
struct SwipeTracker {
    private typealias Limits = SwipeThresholds

    var setting: OpenHandSwipe {
        didSet { if setting != oldValue { forgetEverything() } }
    }
    var sensitivity: SwipeSensitivity {
        didSet { if sensitivity != oldValue { forgetEverything() } }
    }

    // About the latest image:
    /// Why it completed a stroke but no swipe.
    private(set) var ignored: IgnoredSwipe?
    /// Why the movement it ended was not a swipe, if that looked like an attempt at one.
    private(set) var problem: SwipeProblem?
    /// Which way across the image the movement with that problem went. Only for explaining it.
    private(set) var problemSign: Double?
    /// What made the swipe it completed.
    private(set) var kind: SwipeKind?
    /// Whether the hand is open. Nil without a hand.
    private(set) var openness: HandOpenness?
    /// An open hand is moving fast sideways, whether or not that has become a swipe.
    private(set) var isStroke = false
    /// How many images ago that stroke, or the one that completed a swipe, started.
    private(set) var strokeAge = 1

    private var image = 0
    private var whole = StrokeFinder(kind: .wholeHand)
    private var fingers = StrokeFinder(kind: .flick)
    /// The sign is of its movement across the image.
    private var lastSwipe: (time: TimeInterval, direction: SwipeDirection, sign: Double)?
    /// The latest image that showed a hand.
    private var lastTime = -TimeInterval.infinity
    /// How long the hand has been open: the first and the latest image of it.
    private var open: (since: TimeInterval, until: TimeInterval)?
    /// The latest image clearly shows a hand that is not open and not moving.
    private var isClosed = false
    private var latest: OpenHandReading?
    private var touchFrames = 0
    /// If the suspect frame itself completed a swipe, wait for separation before firing.
    private var pending: (stroke: StrokeFinder.Stroke, kind: SwipeKind)?
    /// A flick back soon after a swipe. Whether it is a slap or the hand returning shows only as it goes on.
    private var returning: StrokeFinder.Stroke?
    /// Measured with all of the palm in sight.
    private var fullSize: (value: Double, time: TimeInterval)?

    init(setting: OpenHandSwipe, sensitivity: SwipeSensitivity) {
        self.setting = setting
        self.sensitivity = sensitivity
    }

    private mutating func forgetEverything() {
        self = SwipeTracker(setting: setting, sensitivity: sensitivity)
    }

    /// Takes what one image shows, after `state` was updated for it. `hand` is nil if it shows none. Strokes
    /// outlast such images, as a fast hand is often blurred. `mustOpen` is the recognizer's.
    mutating func process(
        _ hand: PinchClassifier?, at time: TimeInterval, state: GestureRecognizer.State,
        mustOpen: Bool, mapping: GestureMapping
    ) -> SwipeDirection? {
        image += 1
        ignored = nil
        problem = nil
        problemSign = nil
        kind = nil
        let isPinched = state == .pinching || state == .grabbed
        defer { noteStroke(isPinching: isPinched) }
        var now = hand?.openHandReading(at: time, image: image, rememberedSize: fullSize?.value)
        if now?.isEmpty == true { now = nil }

        // Before the stroke is forgotten, because images can be missing just when it is time.
        var exited: SwipeDirection?
        if !isPinched, touchFrames == 0, now?.palm == nil || whole.isOver(at: time),
           let stroke = whole.exit(at: time, scale: sensitivity.scale) {
            exited = complete(stroke, .wholeHand, at: time, mapping: mapping)
        }
        endLostStrokes(at: time)
        if time - lastTime > Limits.bridgeTime + 1e-12 {
            open = nil
            openness = nil
            latest = nil
            pending = nil
            touchFrames = 0
            endReturn()
        }
        if let fullSize, time - fullSize.time > GestureThresholds.handSizeMemory { self.fullSize = nil }

        guard let now else {
            if isPinched { openness = .notOpen(.thumbTooClose) }
            if hand != nil, openness == nil { openness = .notOpen(.unclear) }
            return exited
        }
        lastTime = time
        if now.isFullSize { fullSize = (now.handSize, time) }
        let priorOpen = open
        noteShape(of: now, isPinched: isPinched, mustOpen: mustOpen)
        latest = now

        // Vision can put the thumb on the index tip even when the foreshortened
        // fingers cannot pass the pinch classifier's extension test.
        let touching = openness == .notOpen(.thumbTooClose)
            && (now.gap ?? .infinity) < PinchStrictness.normal.engageDistance
        let contact: SwipeProblem? = state == .grabbed ? .pinchActive
            : (isPinched || touching ? .thumbTouch : nil)
        touchFrames = contact == nil ? 0 : touchFrames + 1
        let mayBeNoise = contact == .thumbTouch && touchFrames <= Limits.toleratedTouchFrames
        // A single contact may briefly put the pinch recognizer into .pinching.
        // Preserve the open history through acceleration, but never report open
        // or start a new stroke on contact. Each finder blocks a stationary touch.
        if mayBeNoise { open = priorOpen }
        let isReady = !isClosed && contact == nil
            && open.map { Limits.isAtLeast(Limits.openTime, $0.until - $0.since) } ?? false
        let travelled = whole.process(
            now, isReady: isReady, scale: sensitivity.scale, contact: contact, mayBeNoise: mayBeNoise)
        let flicked = fingers.process(
            now, isReady: isReady, scale: sensitivity.scale, contact: contact, mayBeNoise: mayBeNoise)
        if contact == nil, let held = pending {
            pending = nil
            return complete(held.stroke, held.kind, at: time, mapping: mapping)
        }
        pending = nil
        if travelled == nil, let flicked, isReturning(flicked), !flicked.isSlap {
            returning = flicked
            return exited
        }
        if travelled == nil, flicked == nil, endReturn() { return exited }
        returning = nil
        if let stroke = travelled ?? flicked {
            let kind: SwipeKind = travelled == nil ? .flick : .wholeHand
            if contact == nil { return complete(stroke, kind, at: time, mapping: mapping) }
            pending = (stroke, kind)
        }
        explain(whole.takeEndedMovement(), whole.kind)
        explain(fingers.takeEndedMovement(), fingers.kind)
        return exited
    }

    /// Replay can end before the next still image or the end of the tracking grace period.
    /// Report unfinished movement without inventing a frame or a gesture.
    mutating func finish(at time: TimeInterval) -> SwipeProblem? {
        problem = nil
        endReturn()
        let lost = time > lastTime ? latest : nil
        explain(whole.movement, whole.kind, lost: lost, finishing: true)
        explain(fingers.movement, fingers.kind, lost: lost, finishing: true)
        return problem
    }

    private mutating func endLostStrokes(at time: TimeInterval) {
        let travelled = whole.forget(at: time), flicked = fingers.forget(at: time)
        explain(travelled?.movement, whole.kind, lost: travelled?.last)
        // The palm may still be in sight without the fingers.
        let isLost = time - lastTime > Limits.bridgeTime + 1e-12
        explain(flicked?.movement, fingers.kind, lost: isLost ? flicked?.last : nil)
    }

    private mutating func noteShape(of now: OpenHandReading, isPinched: Bool, mustOpen: Bool) {
        var shape = now.openness(after: open != nil)
        // A relaxed pinch lasts until the fingers are further apart than an open hand needs.
        if shape == .open, isPinched || mustOpen { shape = .notOpen(.thumbTooClose) }
        openness = shape
        isClosed = false
        guard !isPinched else {
            open = nil
            return
        }
        switch shape {
        case .open: open = (open?.since ?? now.time, now.time)
        case .notOpen(let reason):
            let speed = latest.flatMap { now.palmSpeed(since: $0) }
            isClosed = reason != .unclear && speed.map { !Limits.isAtLeast(Limits.stillSpeed, $0) } ?? false
            guard let last = open?.until else { break }
            if now.time - last > (reason == .unclear ? Limits.unclearTime : Limits.noiseTime) + 1e-12 {
                open = nil
            } else if reason == .unclear {
                openness = .open
            }
        }
    }

    private mutating func noteStroke(isPinching: Bool) {
        let freezing = [whole, fingers].compactMap { $0.freezingStroke(scale: sensitivity.scale) }
        isStroke = setting == .on && !isPinching && !freezing.isEmpty
        if kind == nil, let first = freezing.map(\.start.image).min() { strokeAge = image - first }
    }

    private mutating func complete(
        _ stroke: StrokeFinder.Stroke, _ kind: SwipeKind, at time: TimeInterval, mapping: GestureMapping
    ) -> SwipeDirection? {
        guard setting == .on else {
            settle()
            problem = .switchedOff
            problemSign = stroke.sign
            return nil
        }
        let direction: SwipeDirection =
            mapping.direction(dx: stroke.sign, dy: 0) == .right ? .next : .previous
        if let lastSwipe, !isRearmed(at: stroke.start.time) {
            let isBack = direction != lastSwipe.direction
            guard isBack, kind == .flick, stroke.isSlap else {
                ignore(stroke, isBack ? .returning : .tooSoon)
                return nil
            }
        }
        settle()
        lastSwipe = (time, direction, stroke.sign)
        problem = nil
        self.kind = kind
        strokeAge = image - stroke.start.image
        return direction
    }

    /// The flick back is over without having become a slap. The next one may have begun, and is not affected.
    @discardableResult
    private mutating func endReturn() -> Bool {
        guard let stroke = returning else { return false }
        returning = nil
        ignored = .returning
        problem = .rearming
        problemSign = stroke.sign
        whole.settleReturn(stroke.sign)
        fingers.settleReturn(stroke.sign)
        return true
    }

    private mutating func ignore(_ stroke: StrokeFinder.Stroke, _ reason: IgnoredSwipe) {
        ignored = reason
        problem = .rearming
        problemSign = stroke.sign
        settle()
    }

    private mutating func settle() {
        returning = nil
        whole.settle(returning: ignored == .returning)
        fingers.settle(returning: ignored == .returning)
    }

    private func isReturning(_ stroke: StrokeFinder.Stroke) -> Bool {
        setting == .on && !isRearmed(at: stroke.start.time) && lastSwipe?.sign == -stroke.sign
    }

    private func isRearmed(at time: TimeInterval) -> Bool {
        lastSwipe.map { Limits.isAtLeast(Limits.rearmTime, time - $0.time) } ?? true
    }

    private mutating func explain(
        _ movement: StrokeFinder.Movement?, _ kind: SwipeKind, lost: OpenHandReading? = nil,
        finishing: Bool = false
    ) {
        guard problem == nil, let movement, !movement.isSettled,
              let found = movement.problem(
                kind, scale: sensitivity.scale, lost: lost,
                isRearmed: isRearmed(at: movement.start.time)) ?? movement.companionProblem else { return }
        if !finishing {
            let deferred = kind == .wholeHand
                ? fingers.deferProblem(found, from: movement)
                : whole.deferProblem(found, from: movement)
            if deferred { return }
        }
        problem = setting == .off ? .switchedOff : found
        problemSign = kind.travel(from: movement.start, to: movement.end).map { $0.dx < 0 ? -1 : 1 }
    }
}
