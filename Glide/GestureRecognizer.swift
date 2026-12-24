import Foundation

/// Every number that decides what counts as a gesture. Distances are in hand sizes, where one hand
/// size is the distance from the wrist to the middle knuckle, so they hold at any distance from the
/// camera.
public enum GestureThresholds {
    /// Points the camera is less sure of than this are ignored.
    public static let minimumConfidence = 0.3
    /// Smaller hands, as a share of the image's height, cannot be measured reliably.
    public static let minimumHandSize = 0.02
    /// How long a measured hand size is reused while the wrist or knuckle is out of sight.
    public static let handSizeMemory: TimeInterval = 1

    // For `PinchStrictness.relaxed`; the others have their own.
    /// A pinch starts when thumb tip and index tip are closer than this...
    public static let pinchEngageDistance = 0.3
    /// ...and ends only when they are further apart than this, so that it does not flutter.
    public static let pinchReleaseDistance = 0.5
    /// How long a pinch must be held to grab.
    public static let holdTime: TimeInterval = 0.15

    /// A flick travels at least this many times further along one axis than along the other. How far
    /// it has to travel is set by `GestureSensitivity`.
    public static let flickAxisDominance = 1.5

    /// How long the hand may go unseen, such as in the blur of a flick, before it counts as lost.
    public static let lostHandGrace: TimeInterval = 0.25

    /// Wait for a short tracking dropout to clear before inferring an exit.
    public static let exitConfirmation: TimeInterval = 0.05
    /// Within this fraction of the frame, the edge itself is evidence of an exit.
    public static let edgeBand = 0.05
    /// Further inside, require at least this much outward motion in hand sizes...
    public static let exitMovement = 0.1
    /// ...over the last moments it was seen,
    public static let exitMovementWindow: TimeInterval = 0.12
    /// ...and its next step would have brought the pinch this close to the edge. By then part of the
    /// hand is outside the image...
    public static let exitEdgeDistance = 0.75
    /// ...but for a very large hand, never further from the edge than this share of the image's height.
    public static let exitEdgeLimit = 0.25
}

/// How far the hand has to travel during a grab to send the window.
public enum GestureSensitivity: String, CaseIterable, Sendable {
    case low, medium, high

    /// In hand sizes, from where the pinch began.
    public var flickDistance: Double {
        switch self {
        case .low: return 1.2
        case .medium: return 0.8
        case .high: return 0.5
        }
    }
}

/// How movement in the camera image maps to directions.
public struct GestureMapping: Equatable, Sendable {
    public var flipLeftRight: Bool
    public var flipUpDown: Bool

    /// With nothing flipped, directions are right for a camera facing the user.
    public init(flipLeftRight: Bool = false, flipUpDown: Bool = false) {
        self.flipLeftRight = flipLeftRight
        self.flipUpDown = flipUpDown
    }

    /// The direction of a movement in the image, taken along its longer axis.
    func direction(dx: Double, dy: Double) -> Direction {
        if abs(dx) > abs(dy) {
            // The user faces the camera, so their right is the left of the un-mirrored image.
            let right = (dx < 0) != flipLeftRight
            return right ? .right : .left
        }
        let up = (dy > 0) != flipUpDown
        return up ? .up : .down
    }
}

public enum GestureEvent: Equatable, Sendable {
    case handSeen
    case handLost
    case grabStarted
    case flick(Direction)
    case grabReleased
    /// An open hand made a fast stroke sideways.
    case swipe(SwipeDirection)
    /// The hand fanned out to wide open and stayed so.
    case spread
}

/// How the last pinch or grab ended.
public enum GrabEnding: Equatable, Sendable {
    case sent(Direction)
    /// The fingers opened before the pinch had been held for long enough to grab.
    case releasedTooEarly
    case notEnoughTravel
    /// Far enough, but not clearly along one axis.
    case diagonal
    /// The hand went out of sight, and not by moving out of the image.
    case handLost
    /// A carried window was let go of, by opening the fingers or by the hand going out of sight.
    case dropped
}

/// What a grab does with the window.
public enum MoveStyle: String, CaseIterable, Sendable {
    /// The window goes to the display the hand points at when the pinch ends.
    case carryAndDrop = "carry-and-drop"
    /// The window goes one display over in the direction of the hand's movement.
    case flick

    public var title: String {
        switch self {
        case .carryAndDrop: return "Carry and Drop"
        case .flick: return "Flick"
        }
    }
}

/// Turns a stream of hand frames into gestures: pinch and hold to grab, then either move to flick once
/// or carry until the pinch ends. Without a pinch, `SwipeTracker` finds swipes and `SpreadTracker` a hand that is
/// spread open.
public struct GestureRecognizer {
    public enum State: Equatable, Sendable {
        case noHand
        case handSeen
        /// Pinched, but not yet for long enough to grab.
        case pinching
        case grabbed
    }

    public var mapping: GestureMapping
    public var sensitivity: GestureSensitivity
    public var strictness: PinchStrictness
    public var moveStyle: MoveStyle {
        didSet { if moveStyle != oldValue { abandonPinch() } }
    }
    public var openHandSwipe: OpenHandSwipe {
        get { swipes.setting }
        set { swipes.setting = newValue }
    }
    public var swipeSensitivity: SwipeSensitivity {
        get { swipes.sensitivity }
        set { swipes.sensitivity = newValue }
    }
    /// An open hand is moving fast sideways, so it is not pointing. Never true with `openHandSwipe` off.
    public var isStroke: Bool { swipes.isStroke }
    /// Why the latest frame completed a stroke that did not count as a swipe, if it did.
    public var ignoredSwipe: IgnoredSwipe? { swipes.ignored }
    /// How many frames before the latest one the stroke started. For the frame of a swipe, that swipe's.
    public var strokeAge: Int { swipes.strokeAge }
    /// What made the swipe that the latest frame completed, if it did.
    public var swipeKind: SwipeKind? { swipes.kind }
    /// Why the movement that ended with the latest frame was not a swipe, if it looked like an attempt.
    public var swipeProblem: SwipeProblem? { swipes.problem }
    /// Which way that movement went, as a swipe would have counted it.
    public var swipeProblemDirection: SwipeDirection? {
        guard swipes.problem != nil, let sign = swipes.problemSign else { return nil }
        return mapping.direction(dx: sign, dy: 0) == .right ? .next : .previous
    }
    /// Whether the hand counts as open for a swipe. Nil without a hand.
    public var openness: HandOpenness? { swipes.openness }
    /// Why the latest frame ended a spread that did not count, if it did.
    public var spreadProblem: SpreadProblem? { spreads.problem }
    /// While the hand is wide open and that may yet count, or has just counted: how many frames ago it was last
    /// seen with the fingers together, which is where it was pointing.
    public var spreadAge: Int? { spreads.age }
    public private(set) var state = State.noHand
    /// The direction of the flick, from when it happens until the fingers are seen to open. Until
    /// then nothing can be grabbed again, even if the hand goes out of sight in between.
    public private(set) var sent: Direction?
    /// The fingers have to be seen to open before the next pinch counts, because the last one ended
    /// without that.
    public private(set) var mustOpen = false
    public private(set) var lastEnding: GrabEnding?
    /// Where the hand was in the latest frame, or nil if that frame had none that can be measured.
    public private(set) var position: HandPosition?

    private struct Sample {
        let time: TimeInterval
        /// In image heights.
        let x: Double
        let y: Double
        let handSize: Double
    }

    /// A movement in hand sizes.
    private struct Travel {
        var dx = 0.0
        var dy = 0.0

        init() {}

        init(from start: Sample, to end: Sample) {
            let size = (start.handSize + end.handSize) / 2
            dx = (end.x - start.x) / size
            dy = (end.y - start.y) / size
        }

        var isHorizontal: Bool { abs(dx) > abs(dy) }
        var longer: Double { max(abs(dx), abs(dy)) }
        var shorter: Double { min(abs(dx), abs(dy)) }
        var isAlongOneAxis: Bool { longer >= shorter * GestureThresholds.flickAxisDominance }
    }

    private var lastFrameTime = -TimeInterval.infinity
    private var lastHandTime = -TimeInterval.infinity
    /// The palm's length, which travel is measured in, and the size a pinch is measured in.
    private var lastPalmLength: (value: Double, time: TimeInterval)?
    private var lastHandSize: (value: Double, time: TimeInterval)?
    /// The first frame of the pinch. Travel is measured from here.
    private var anchor: Sample?
    /// The latest frames of the pinch: those in the exit movement window, and at least two.
    private var path: [Sample] = []
    /// From the anchor to the latest frame of the pinch.
    private var travel = Travel()
    private var swipes: SwipeTracker
    private var spreads = SpreadTracker()

    public init(
        mapping: GestureMapping = GestureMapping(), sensitivity: GestureSensitivity = .medium,
        strictness: PinchStrictness = .normal, moveStyle: MoveStyle = .carryAndDrop,
        openHandSwipe: OpenHandSwipe = .on, swipeSensitivity: SwipeSensitivity = .normal
    ) {
        self.mapping = mapping
        self.sensitivity = sensitivity
        self.strictness = strictness
        self.moveStyle = moveStyle
        swipes = SwipeTracker(setting: openHandSwipe, sensitivity: swipeSensitivity)
    }

    /// How much of a flick the hand has travelled, from 0 to 1. A diagonal movement does not reach 1.
    /// Always 0 when carrying.
    public var travelProgress: Double {
        guard moveStyle == .flick, state == .pinching || state == .grabbed else { return 0 }
        if sent != nil { return 1 }
        let distance = travel.longer / sensitivity.flickDistance
        guard !travel.isAlongOneAxis else { return min(distance, 1) }
        return min(distance, travel.longer / (travel.shorter * GestureThresholds.flickAxisDominance))
    }

    /// Takes the next frame. Frames that are not later than the previous one are ignored.
    public mutating func process(_ frame: HandFrame) -> [GestureEvent] {
        guard frame.time.isFinite, frame.time > lastFrameTime else { return [] }
        lastFrameTime = frame.time
        var events = processPinch(frame)
        var hand: PinchClassifier?
        if let seen = frame.hand, frame.aspectRatio.isFinite, frame.aspectRatio > 0 {
            hand = PinchClassifier(hand: seen, aspectRatio: frame.aspectRatio)
        }
        if let direction = swipes.process(
            hand, at: frame.time, state: state, mustOpen: mustOpen, mapping: mapping) {
            events.append(.swipe(direction))
        }
        // `mustOpen`: a hand that was lost during a grab may be back, still pinched.
        let isPinched = state == .pinching || state == .grabbed || mustOpen
        let isSwipe = events.contains { if case .swipe = $0 { true } else { false } }
        if spreads.process(hand, at: frame.time, isPinched: isPinched, isSwipe: isSwipe) {
            events.append(.spread)
        }
        return events
    }

    mutating func finishSwipeReport() -> SwipeProblem? {
        swipes.finish(at: lastFrameTime)
    }

    private mutating func processPinch(_ frame: HandFrame) -> [GestureEvent] {
        var events: [GestureEvent] = []

        let expired = state != .noHand && frame.time - lastHandTime > GestureThresholds.lostHandGrace
        if expired {
            lastHandSize = nil
            lastPalmLength = nil
        }
        let measurement = measure(frame)
        position = measurement.map { HandPosition(x: $0.0.x / frame.aspectRatio, y: $0.0.y) }
        // A dropped run of frames can take us straight past the grace period. Check the
        // last visible pinch for an exit before releasing the grab in that case.
        if measurement == nil, moveStyle == .flick, state == .grabbed, sent == nil,
           let direction = exitDirection(by: frame) {
            events.append(flick(direction))
        }
        if expired {
            if state == .grabbed { events.append(.grabReleased) }
            if state == .grabbed, moveStyle == .carryAndDrop {
                end(.dropped)
                mustOpen = true
            } else if state == .grabbed || state == .pinching {
                end(.handLost)
            }
            events.append(.handLost)
            state = .noHand
        }

        guard let (sample, pinch) = measurement else { return events }
        lastHandTime = frame.time
        if state == .noHand {
            state = .handSeen
            events.append(.handSeen)
        }

        let isOpen = pinch.distance >= strictness.releaseDistance
        let isTouching = pinch.distance < strictness.engageDistance
        if state == .handSeen {
            if isOpen {
                sent = nil
                mustOpen = false
            }
            guard sent == nil, !mustOpen, isTouching, pinch.isExtended else { return events }
            state = .pinching
            anchor = sample
            path = []
        } else if isOpen || (state == .pinching && pinch.isCurled) {
            if state == .grabbed { events.append(.grabReleased) }
            if state == .pinching {
                end(.releasedTooEarly)
            } else if moveStyle == .carryAndDrop {
                end(.dropped)
            } else {
                end(travel.longer < sensitivity.flickDistance ? .notEnoughTravel : .diagonal)
            }
            state = .handSeen
            sent = nil
            return events
        }

        follow(sample)
        // The allowance is for rounding in the times.
        // One misread image can start a pinch, so except in `relaxed` it has to be touching now as well.
        if state == .pinching, let anchor,
           frame.time - anchor.time >= GestureThresholds.holdTime - 1e-6,
           isTouching || strictness == .relaxed {
            state = .grabbed
            events.append(.grabStarted)
        }
        if moveStyle == .flick, state == .grabbed, sent == nil,
           travel.longer >= sensitivity.flickDistance, travel.isAlongOneAxis {
            events.append(flick(mapping.direction(dx: travel.dx, dy: travel.dy)))
        }
        return events
    }

    /// Lets go without an event. What was grabbed is for the owner of the recognizer to forget.
    private mutating func abandonPinch() {
        let isPinched = state == .pinching || state == .grabbed
        guard isPinched || sent != nil else { return }
        if isPinched { state = .handSeen }
        sent = nil
        mustOpen = true
    }

    /// Notes why a pinch or grab ended, unless it had already sent the window.
    private mutating func end(_ ending: GrabEnding) {
        if sent == nil { lastEnding = ending }
    }

    private mutating func flick(_ direction: Direction) -> GestureEvent {
        sent = direction
        lastEnding = .sent(direction)
        return .flick(direction)
    }

    private mutating func follow(_ sample: Sample) {
        path.append(sample)
        while path.count > 2,
              sample.time - path[0].time > GestureThresholds.exitMovementWindow {
            path.removeFirst()
        }
        travel = anchor.map { Travel(from: $0, to: sample) } ?? Travel()
    }

    /// Use the nearest edge when the pinch was already there. Otherwise require a clear
    /// outward path close enough to reach the edge in one more step.
    private func exitDirection(by frame: HandFrame) -> Direction? {
        guard let first = path.first, let last = path.last, path.count > 1,
              frame.aspectRatio.isFinite, frame.aspectRatio > 0,
              frame.time - last.time >= GestureThresholds.exitConfirmation
        else { return nil }

        let x = last.x / frame.aspectRatio
        let horizontal = min(x, 1 - x)
        let vertical = min(last.y, 1 - last.y)
        if min(horizontal, vertical) <= GestureThresholds.edgeBand {
            if horizontal < vertical { return mapping.direction(dx: x - 0.5, dy: 0) }
            if vertical < horizontal { return mapping.direction(dx: 0, dy: last.y - 0.5) }
        }

        let motion = Travel(from: first, to: last)
        guard motion.isAlongOneAxis, motion.longer >= GestureThresholds.exitMovement else {
            return nil
        }
        let previous = path[path.count - 2]
        let distance: Double
        let step: Double
        let span: Double
        if motion.isHorizontal {
            span = frame.aspectRatio
            distance = motion.dx > 0 ? span - last.x : last.x
            step = (last.x - previous.x) * (motion.dx > 0 ? 1 : -1)
        } else {
            span = 1
            distance = motion.dy > 0 ? 1 - last.y : last.y
            step = (last.y - previous.y) * (motion.dy > 0 ? 1 : -1)
        }
        // Even a large hand moving quickly must still be outside the middle of the frame.
        let margin = min(
            GestureThresholds.exitEdgeDistance * last.handSize, GestureThresholds.exitEdgeLimit)
        guard distance <= span * 0.3, distance - max(0, step) <= margin else { return nil }
        return mapping.direction(dx: motion.dx, dy: motion.dy)
    }

    /// What the shape of a hand says about a pinch.
    private struct Pinch {
        /// Between the tips of thumb and index finger, in hand sizes.
        let distance: Double
        let isExtended: Bool
        let isCurled: Bool
    }

    /// The pinch point and the shape of the hand, or nil if the frame has no hand that can be measured.
    private mutating func measure(_ frame: HandFrame) -> (Sample, Pinch)? {
        guard let hand = frame.hand, frame.aspectRatio.isFinite, frame.aspectRatio > 0 else {
            return nil
        }
        let shape = PinchClassifier(hand: hand, aspectRatio: frame.aspectRatio)
        let palmLength = shape.palmLength
        if let palmLength { lastPalmLength = (palmLength, frame.time) }
        if let size = strictness == .relaxed ? palmLength : shape.handSize {
            lastHandSize = (size, frame.time)
        }
        // Close to the camera the wrist is often outside the image, so during a pinch, the size it
        // began with stays good for as long as the pinch lasts.
        let isPinched = state == .pinching || state == .grabbed
        func isFresh(_ time: TimeInterval) -> Bool {
            isPinched || frame.time - time <= GestureThresholds.handSizeMemory
        }
        let side = frame.side
        let isSideAlone = side?.isAlone ?? false
        guard let gap = shape.gap ?? (isSideAlone ? side?.gap : nil), let size = lastHandSize, isFresh(size.time)
        else { return nil }
        let travelSize = lastPalmLength.flatMap { isFresh($0.time) ? $0.value : nil } ?? size.value

        // Without a fingertip, which only the second camera makes up for, the knuckle has to do.
        let place = shape.gap == nil ? (x: hand.middleKnuckle.x, y: hand.middleKnuckle.y) : (
            x: (hand.thumbTip.x + hand.indexTip.x) / 2, y: (hand.thumbTip.y + hand.indexTip.y) / 2)
        let sample = Sample(
            time: frame.time,
            x: place.x * frame.aspectRatio,
            y: place.y,
            handSize: travelSize)
        if let side, side.isAlone {
            return (sample, Pinch(distance: side.gap, isExtended: side.isExtended, isCurled: side.isCurled))
        }
        return (sample, Pinch(
            // Seen from one side, fingertips can be in line and look as if they touched.
            distance: max(gap / size.value, side?.gap ?? 0),
            isExtended: shape.isExtended(for: strictness, handSize: size.value),
            isCurled: shape.isCurled(for: strictness, handSize: size.value)))
    }
}
