import Foundation

/// The shape and place of a hand in one image. Points are in image heights.
struct OpenHandReading {
    struct Point {
        let x: Double
        let y: Double

        func distance(to other: Point) -> Double { hypot(x - other.x, y - other.y) }
    }

    let time: TimeInterval
    /// Counts the images.
    let image: Int
    let aspectRatio: Double
    let handSize: Double
    /// The hand size was measured with all of the palm in sight.
    let isFullSize: Bool
    // Nil for what cannot be seen. Fingers are the index, middle, ring and little finger.
    let wrist: Point?
    let knuckles: [Point?]
    let tips: [Point?]
    let reaches: [Double?]
    /// Between the tips of thumb and index finger, in hand sizes.
    let gap: Double?

    /// Where the whole hand is.
    var palm: Point? { knuckles[1] }

    /// Nothing can be said about a hand of which only the thumb is seen.
    var isEmpty: Bool { ([wrist] + knuckles + tips).allSatisfy { $0 == nil } }

    /// Where the hand is between the left and right edge of the image, from 0 to 1.
    private var across: Double? {
        (palm?.x ?? median(([wrist] + knuckles + tips).compactMap { $0?.x })).map { $0 / aspectRatio }
    }

    var isNearLeftEdge: Bool {
        across.map { SwipeThresholds.isAtLeast(1 - SwipeThresholds.exitZone, 1 - $0) } ?? false
    }
    var isNearRightEdge: Bool {
        across.map { SwipeThresholds.isAtLeast(1 - SwipeThresholds.exitZone, $0) } ?? false
    }

    /// How fast the palm went since an earlier image, in hand sizes a second. Nil if it cannot be measured.
    func palmSpeed(since earlier: OpenHandReading) -> Double? {
        let moves = zip([earlier.wrist] + earlier.knuckles, [wrist] + knuckles).compactMap { from, to in
            from.flatMap { from in to.map { from.distance(to: $0) } }
        }
        let size = (handSize + earlier.handSize) / 2
        return median(moves).map { $0 / size / (time - earlier.time) }
    }

    /// How far the wrist went since an earlier image, or the knuckles if they moved less, in hand sizes. Nil if
    /// neither can be measured.
    func baseDistance(from earlier: OpenHandReading) -> Double? {
        let size = (handSize + earlier.handSize) / 2
        let moves = zip(earlier.knuckles, knuckles).compactMap { from, to in
            from.flatMap { from in to.map { from.distance(to: $0) } }
        }
        let wristMove = earlier.wrist.flatMap { from in wrist.map { from.distance(to: $0) } }
        return [wristMove, median(moves)].compactMap { $0 }.min().map { $0 / size }
    }

    func openness(after wasOpen: Bool) -> HandOpenness {
        typealias Limits = SwipeThresholds
        let seen = reaches.compactMap { $0 }
        let long = seen.filter { Limits.isAtLeast(Limits.openReach, $0) }.count
        let isStraight = !seen.isEmpty
            && Limits.isAtLeast(
                wasOpen ? Limits.openReachToStay : Limits.openReach,
                seen.reduce(0, +) / Double(seen.count))
            && seen.allSatisfy { Limits.isAtLeast(Limits.openFingerReach, $0) }
        // Fingertips folded into the palm are nearer to the wrist than their knuckles. One short finger among
        // long ones is curled. Neither can be said of a hand that is seen from its front.
        let mayBeShort = isForeshortened
            || long == 0 && seen.allSatisfy { Limits.isAtLeast(Limits.unfoldedReach, $0) }
        let isSpread = mayBeShort && spread(of: tips).map {
            Limits.isAtLeast(wasOpen ? Limits.openSpreadToStay : Limits.openSpread, $0)
                && Limits.isAtLeast(Limits.openFan * knuckleSpread, $0)
        } ?? false
        let isExtended = isSpread || isStraight && !isForeshortened || isLong(after: wasOpen)
        if let gap, !Limits.isAtLeast(leastGap(wasOpen ? Limits.openGapToStay : Limits.openGap), gap),
           isExtended || long * 2 >= seen.count {
            return .notOpen(.thumbTooClose)
        }
        let tipsSeen = tips.compactMap { $0 }.count
        // Without the wrist, fingers folded into the palm look as long as straight ones.
        if !isExtended, isStraight, wrist == nil { return .notOpen(.unclear) }
        if !isExtended, !seen.isEmpty, tipsSeen >= Limits.openFingersSeen || !isForeshortened {
            return .notOpen(.fingersCurled)
        }
        guard gap != nil, tipsSeen >= Limits.openFingersSeen else { return .notOpen(.unclear) }
        return .open
    }

    /// From each fingertip that can be seen to its own knuckle, in hand sizes.
    private var fingerLengths: [Double] {
        zip(tips, knuckles).compactMap { tip, knuckle in
            tip.flatMap { tip in knuckle.map { tip.distance(to: $0) / handSize } }
        }
    }

    /// `limit` for the gap between thumb and index finger, for fingers as short as these look.
    private func leastGap(_ limit: Double) -> Double {
        let lengths = fingerLengths
        guard lengths.count >= SwipeThresholds.openFingersSeen, let middle = median(lengths) else { return limit }
        return max(limit * min(1, middle / SwipeThresholds.openLength), PinchStrictness.normal.engageDistance)
    }

    /// The fingers are straight, from how long they look.
    private func isLong(after wasOpen: Bool) -> Bool {
        typealias Limits = SwipeThresholds
        let lengths = fingerLengths
        guard lengths.count >= Limits.openFingersSeen, let middle = median(lengths) else { return false }
        return Limits.isAtLeast(wasOpen ? Limits.openLengthToStay : Limits.openLength, middle)
            && lengths.allSatisfy { Limits.isAtLeast(Limits.openFingerLength, $0) }
    }

    /// The hand points at the camera, or might.
    private var isForeshortened: Bool {
        guard let wrist,
              let length = (palm.map { [$0] } ?? knuckles.compactMap { $0 }).map(wrist.distance).max()
        else { return true }
        return length < SwipeThresholds.foreshortenedPalm * handSize
    }

    /// From index to little finger, in hand sizes. If one of them is hidden, estimated from the others.
    private func spread(
        of points: [Point?], atLeast count: Int = SwipeThresholds.openFingersSeen
    ) -> Double? {
        let seen = points.enumerated().compactMap { index, point in point.map { (index: index, point: $0) } }
        guard seen.count >= count, let first = seen.first, let last = seen.last else { return nil }
        return first.point.distance(to: last.point) / handSize * 3 / Double(last.index - first.index)
    }

    /// If the knuckles are hidden, that of a palm of the usual shape.
    private var knuckleSpread: Double {
        spread(of: knuckles, atLeast: 2) ?? 1 / PinchClassifier.palmLengthPerWidth
    }

    /// How far to the side of their knuckles the fingertips are, in hand sizes. Positive on the right of the image,
    /// and near zero if the fingers point up or at the camera. Nil with fewer than two whole fingers.
    var lean: Double? {
        let fingers = zip(tips, knuckles).compactMap { tip, knuckle in
            tip.flatMap { tip in knuckle.map { (tip: tip.x, knuckle: $0.x) } }
        }
        guard fingers.count >= 2, let tip = median(fingers.map(\.tip)),
              let knuckle = median(fingers.map(\.knuckle)) else { return nil }
        return (tip - knuckle) / handSize
    }

    /// How far the fingertips are from their knuckles in the middle, in hand sizes.
    fileprivate func fingerLength(comparedWith other: OpenHandReading) -> Double? {
        median((0..<4).compactMap { finger in
            guard let tip = tips[finger], let knuckle = knuckles[finger],
                  other.tips[finger] != nil, other.knuckles[finger] != nil else { return nil }
            return tip.distance(to: knuckle) / handSize
        })
    }
}

private func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
}

extension SwipeKind {
    private typealias Limits = SwipeThresholds

    var speed: Double { self == .wholeHand ? Limits.strokeSpeed : Limits.flickSpeed }
    var distance: Double { self == .wholeHand ? Limits.swipeDistance : Limits.flickDistance }
    var dominance: Double { self == .wholeHand ? Limits.swipeDominance : Limits.flickDominance }
    var attemptSpeed: Double { self == .wholeHand ? Limits.attemptSpeed : Limits.flickAttemptSpeed }
    var attemptDistance: Double {
        self == .wholeHand ? Limits.attemptDistance : Limits.flickAttemptDistance
    }
    /// How far a stroke that is cut short has to have gone to mean anything.
    var lostDistance: Double {
        self == .wholeHand ? Limits.exitDistance : Limits.flickDistance / 2
    }

    /// The movement between two images in hand sizes. Nil if it cannot be measured.
    func travel(from start: OpenHandReading, to end: OpenHandReading) -> (dx: Double, dy: Double)? {
        typealias Point = OpenHandReading.Point
        let size = (start.handSize + end.handSize) / 2
        func move(_ from: Point?, _ to: Point?) -> Point? {
            guard let from, let to else { return nil }
            return Point(x: (to.x - from.x) / size, y: (to.y - from.y) / size)
        }
        if self == .wholeHand { return move(start.palm, end.palm).map { ($0.x, $0.y) } }

        // The middle one of the fingers seen both times, so that one jumping fingertip does no harm.
        let tips = zip(start.tips, end.tips).compactMap(move)
        guard tips.count >= 2, let x = median(tips.map(\.x)), let y = median(tips.map(\.y)) else {
            return nil
        }
        // From the wrist or the knuckles, whichever stayed more in place. A flick from the wrist moves the
        // knuckles too, and the wrist is often hidden behind a hand that points at the camera.
        let knuckles = zip(start.knuckles, end.knuckles).compactMap(move)
        let middle = median(knuckles.map(\.x)).map {
            Point(x: $0, y: median(knuckles.map(\.y)) ?? 0)
        }
        guard let base = [move(start.wrist, end.wrist), middle].compactMap({ $0 })
            .min(by: { abs($0.x) < abs($1.x) }) else { return nil }
        let dx = x - base.x
        // The fingertips also have to go that way in the image. When the whole hand sets off, they lag
        // behind, which looks like a flick the other way.
        guard dx * x > 0 else { return (0, y - base.y) }
        return (abs(dx) < abs(x) ? dx : x, y - base.y)
    }

    /// The fingers are closing, which on a hand seen from the side looks like a flick.
    func isClosing(from start: OpenHandReading, to end: OpenHandReading, dx: Double) -> Bool {
        guard self == .flick, let before = start.fingerLength(comparedWith: end),
              let after = end.fingerLength(comparedWith: start) else { return false }
        return before - after >= abs(dx) * Limits.closingShare
    }
}

/// Follows one kind of movement and finds the strokes in it that are swipes. It is told whether the hand
/// is open and does not know about re-arming.
struct StrokeFinder {
    private typealias Limits = SwipeThresholds
    private typealias Reading = OpenHandReading

    struct Stroke {
        /// The last image before the movement became fast.
        let start: OpenHandReading
        /// Of the movement across the image.
        let sign: Double
        /// The latest image that a fast step led to.
        var end: OpenHandReading
        var steps = 1
        /// The hand was out of sight in one of its steps.
        var hasGap: Bool
        /// The part of its time that does not count for its speed.
        var waiting: TimeInterval
        /// Images since `end`.
        var slowImages = 0
        /// It has fired or been ignored.
        var isSpent = false

        /// The latest image, which may be after `end`.
        var latest: OpenHandReading?

        /// The fingertips have gone across to the other side, where fingers that only come back do not get.
        var isSlap: Bool {
            guard let from = start.lean, let to = latest?.lean else { return false }
            return from * sign <= 0 && Limits.isAtLeast(Limits.slapLean, to * sign)
        }
    }

    /// Any movement worth explaining, from when it began until the hand is slow or turns around.
    struct Movement {
        let start: OpenHandReading
        var end: OpenHandReading
        var steps = 1
        var hasGap = false
        /// The part of its time that does not count for its speed.
        var waiting: TimeInterval
        /// The hand was open at some point before it became fast.
        var wasReady: Bool
        /// It became fast while the hand was not open.
        var wasRefused = false
        /// Even a single fast step deserves an explanation, regardless of total distance.
        var reachedSpeed = false
        var blockedBy: SwipeProblem?
        /// The other measure of this same motion stopped first.
        var companionProblem: SwipeProblem?
        /// The farthest that a stroke in it went.
        var strokeTravel = 0.0
        /// It has been a swipe or been ignored.
        var isSettled = false
        var isReturn = false
        var followsReturn = false
    }

    let kind: SwipeKind
    private var stroke: Stroke?
    /// A stroke whose last steps were slow or went back, which may be a misread image.
    private var paused: Stroke?
    private(set) var movement: Movement?
    private var endedMovement: Movement?
    /// The latest image in which this kind of movement could be measured, and whether the hand was open then.
    private var previous: OpenHandReading?
    private var wasReady = false
    private var wasUnseen = false
    /// The movement going on began with a pinch or a hand that was not open, so it does not count even if
    /// the hand opens on the way.
    private var mustSlowDown = false
    /// Which way that movement went, if the hand was open when it began. It only came too soon after another one,
    /// so turning around ends it as well as slowing down does.
    private var openRefusalSign: Double?
    private var afterPinch: SwipeProblem?
    /// When the hand had slowed down after such a movement.
    private var freeSince = -TimeInterval.infinity

    init(kind: SwipeKind) { self.kind = kind }

    /// The stroke going on, once it is clear enough to hold the target.
    func freezingStroke(scale: Double) -> Stroke? {
        guard let stroke else { return nil }
        if kind == .wholeHand { return stroke }
        let travelled = kind.travel(from: stroke.start, to: stroke.end)?.dx ?? 0
        return abs(travelled) >= kind.distance * scale / 2 ? stroke : nil
    }

    /// A wrist turn can move the palm and fingertips for slightly different
    /// intervals. Wait for both to stop before explaining their shared steps.
    /// Intervals meeting only at a turning point are distinct strokes.
    mutating func deferProblem(_ reason: SwipeProblem, from ended: Movement) -> Bool {
        guard let current = movement, current.start.image < ended.end.image,
              ended.start.image < current.end.image else { return false }
        movement?.companionProblem = reason
        return true
    }

    /// Nothing that is going on now fires any more.
    mutating func settle(returning: Bool) {
        stroke?.isSpent = true
        paused?.isSpent = true
        movement?.isSettled = true
        movement?.isReturn = returning
        endedMovement = nil
    }

    /// The same for a return, which is known only when it is over. What has begun the other way goes on.
    mutating func settleReturn(_ sign: Double) {
        if stroke?.sign == sign { stroke?.isSpent = true }
        if paused?.sign == sign { paused?.isSpent = true }
        if let current = movement, let net = kind.travel(from: current.start, to: current.end), net.dx * sign < 0 {
            movement?.followsReturn = true
        } else {
            movement?.isSettled = true
            movement?.isReturn = true
        }
        endedMovement = nil
    }

    mutating func takeEndedMovement() -> Movement? {
        defer { endedMovement = nil }
        return endedMovement
    }

    /// This kind of movement has not been measured for longer than a stroke can bridge.
    func isOver(at time: TimeInterval) -> Bool {
        previous.map { time - $0.time > Limits.bridgeTime + 1e-12 } ?? false
    }

    /// Starts afresh if it is over. Returns the movement that cut short and where the hand was last.
    mutating func forget(at time: TimeInterval) -> (movement: Movement, last: OpenHandReading)? {
        guard let previous, isOver(at: time) else { return nil }
        let cut = movement
        self = StrokeFinder(kind: kind)
        return cut.map { ($0, previous) }
    }

    private mutating func block(_ reason: SwipeProblem) {
        stroke = nil
        paused = nil
        mustSlowDown = true
        openRefusalSign = nil
        afterPinch = reason
        if movement?.blockedBy == nil { movement?.blockedBy = reason }
    }

    /// Track the motion even during a pinch so a blocked stroke can still be explained.
    mutating func process(
        _ now: OpenHandReading, isReady: Bool, scale: Double, contact: SwipeProblem?, mayBeNoise: Bool
    ) -> Stroke? {
        guard let before = previous else {
            if let contact { block(contact) }
            // Alone, it says whether this kind of movement can be measured at all.
            if kind.travel(from: now, to: now) != nil {
                previous = now
                wasReady = isReady
            }
            return nil
        }
        guard let step = kind.travel(from: before, to: now) else {
            if let contact, !mayBeNoise || stroke == nil { block(contact) }
            wasUnseen = true
            return nil
        }
        let time = now.time - before.time
        let hasGap = wasUnseen || now.image - before.image > 1 || Limits.isAtLeast(Limits.gapTime, time)
        // While it was out of sight, the hand may have waited for part of the time.
        let waiting = max(0, time - Limits.gapCountedTime)
        let least = kind.speed * scale * (time - waiting)
        let isFast = Limits.isAtLeast(least, abs(step.dx))
        let couldStart = wasReady && Limits.isAtLeast(Limits.openTime, before.time - freeSince)
        // An accelerating first step can already show sideways motion before
        // reaching stroke speed. Keep the prior open reading for the next step.
        let movingFromOpen = mayBeNoise && couldStart && !mustSlowDown
            && abs(step.dx) > 1e-12
            && Limits.isAtLeast(abs(step.dy) * Limits.strokeStartDominance, abs(step.dx))
        defer {
            previous = now
            wasReady = isReady || movingFromOpen
            wasUnseen = false
        }

        follow(step, from: before, to: now, hasGap: hasGap, waiting: waiting, isFast: isFast)

        // Only an already open hand moving sideways or continuing a stroke
        // can get the benefit of the doubt. A stationary touch disarms the next step.
        if let contact {
            if !mayBeNoise || !(movingFromOpen || stroke != nil || paused != nil) {
                block(contact)
                return nil
            }
        }

        // A flick that sets off from the turning point of a movement that did not count is one of its own.
        if isFast, couldStart, let sign = openRefusalSign, step.dx * sign < 0 {
            mustSlowDown = false
            openRefusalSign = nil
        }

        // A step over a gap also belongs to the stroke if that is fast enough with it.
        if isFast || hasGap, resume(
            to: now, sign: step.dx > 0 ? 1 : -1, isFast: isFast, hasGap: hasGap, waiting: waiting,
            scale: scale) {
            // The stroke goes on.
        } else if isFast, !mustSlowDown,
                  Limits.isAtLeast(abs(step.dy) * Limits.strokeStartDominance, abs(step.dx)) {
            if couldStart || stroke != nil {
                pause()
                stroke = Stroke(
                    start: before, sign: step.dx > 0 ? 1 : -1, end: now, hasGap: hasGap, waiting: waiting)
            } else {
                pause()
                mustSlowDown = true
                openRefusalSign = wasReady ? step.dx : nil
                movement?.wasRefused = true
            }
        } else {
            pause()
            if mustSlowDown, !Limits.isAtLeast(least, hypot(step.dx, step.dy)) {
                mustSlowDown = false
                openRefusalSign = nil
                afterPinch = nil
                freeSince = now.time
            }
        }
        if let slow = paused {
            // The first image after a step always counts, however few images the camera gives.
            // Slower images also do no harm for as long as the hand is far enough along for all the time.
            var whole = slow
            whole.end = now
            whole.waiting += waiting
            if slow.slowImages > 0, now.time - slow.end.time > Limits.noiseTime + 1e-12,
               slow.isSpent || !isFastEnough(whole, scale: scale) { paused = nil }
            paused?.slowImages += 1
        }

        guard var candidate = stroke ?? paused else { return nil }
        guard let travelled = kind.travel(from: candidate.start, to: now) else { return nil }
        let farthest = max(movement?.strokeTravel ?? 0, abs(travelled.dx))
        movement?.strokeTravel = farthest
        let isConfirmed = candidate.steps >= Limits.swipeSteps
            || ((candidate.hasGap || kind == .flick) && candidate.slowImages > 0)
        candidate.slowImages = 0
        candidate.latest = now
        guard !candidate.isSpent, isConfirmed, travelled.dx * candidate.sign > 0,
              Limits.isAtLeast(kind.distance * scale, abs(travelled.dx)),
              Limits.isAtLeast(abs(travelled.dy) * kind.dominance, abs(travelled.dx)),
              isFastEnough(candidate, scale: scale),
              !kind.isClosing(from: candidate.start, to: now, dx: travelled.dx) else { return nil }
        return candidate
    }

    private mutating func pause() {
        if let stroke { paused = stroke }
        stroke = nil
    }

    /// Lengthens the stroke that a step belongs to, if there is one.
    private mutating func resume(
        to now: OpenHandReading, sign: Double, isFast: Bool, hasGap: Bool, waiting: TimeInterval, scale: Double
    ) -> Bool {
        for (candidate, isPaused) in [(stroke, false), (paused, true)] {
            guard var going = candidate, going.sign == sign else { continue }
            going.end = now
            going.steps += 1
            going.slowImages = 0
            going.hasGap = going.hasGap || hasGap
            going.waiting += waiting
            if isPaused || !isFast, !isFastEnough(going, scale: scale) { continue }
            stroke = going
            paused = nil
            return true
        }
        return false
    }

    /// On average, from its start to its last fast step.
    private func isFastEnough(_ stroke: Stroke, scale: Double) -> Bool {
        guard let travelled = kind.travel(from: stroke.start, to: stroke.end) else { return false }
        return Limits.isAtLeast(
            kind.speed * scale * (stroke.end.time - stroke.start.time - stroke.waiting),
            travelled.dx * stroke.sign)
    }

    /// The stroke with which the hand left the image, if it is time to say so.
    func exit(at time: TimeInterval, scale: Double) -> Stroke? {
        guard let last = previous, let candidate = stroke ?? paused, !candidate.isSpent,
              Limits.isAtLeast(Limits.exitWait, time - last.time),
              let travelled = kind.travel(from: candidate.start, to: last) else { return nil }
        guard candidate.sign > 0 ? last.isNearRightEdge : last.isNearLeftEdge,
              Limits.isAtLeast(Limits.exitDistance * scale, travelled.dx * candidate.sign),
              Limits.isAtLeast(abs(travelled.dy) * kind.dominance, abs(travelled.dx)),
              isFastEnough(candidate, scale: scale) else { return nil }
        return candidate
    }

    // MARK: Explaining

    private mutating func follow(
        _ step: (dx: Double, dy: Double), from before: OpenHandReading, to now: OpenHandReading, hasGap: Bool,
        waiting: TimeInterval, isFast: Bool
    ) {
        let isMoving = isFast || Limits.isAtLeast(
            kind.attemptSpeed * (now.time - before.time), hypot(step.dx, step.dy))
        if isMoving, var going = movement,
           let net = kind.travel(from: going.start, to: going.end), net.dx * step.dx + net.dy * step.dy > 0 {
            going.end = now
            going.steps += 1
            going.hasGap = going.hasGap || hasGap
            going.waiting += waiting
            if stroke == nil, !mustSlowDown { going.wasReady = going.wasReady || wasReady }
            movement = going
        } else if isMoving {
            endedMovement = movement
            movement = Movement(
                start: before, end: now, hasGap: hasGap, waiting: waiting, wasReady: wasReady,
                blockedBy: afterPinch, followsReturn: endedMovement?.isReturn == true)
        } else if let going = movement, now.time - going.end.time > Limits.noiseTime {
            endedMovement = going
            movement = nil
        }
        if isFast { movement?.reachedSpeed = true }
    }
}

extension StrokeFinder.Movement {
    /// Why it was not a swipe. Nil if it was one, or did not look like an attempt at one. `lost` is where the
    /// hand was last, if losing sight of it is what ended the movement.
    func problem(
        _ kind: SwipeKind, scale: Double, lost: OpenHandReading?, isRearmed: Bool
    ) -> SwipeProblem? {
        typealias Limits = SwipeThresholds
        let wasLost = lost != nil
        guard !isSettled, let net = kind.travel(from: start, to: end) else { return nil }
        let time = end.time - start.time
        let across = abs(net.dx)
        let isAcross = Limits.isAtLeast(abs(net.dy) * kind.dominance, across)
        let isLong = Limits.isAtLeast(kind.distance * scale, across)
        let isFast = Limits.isAtLeast(kind.speed * scale * (time - waiting), across)
        let least = kind.lostDistance * scale
        let isCutShort = wasLost && isAcross
            && (reachedSpeed || across >= least && (isFast || strokeTravel >= least))
        let isAttempt = reachedSpeed || isCutShort || Limits.isAtLeast(kind.attemptDistance, across)
            && Limits.isAtLeast(kind.attemptSpeed * time, across)

        guard isAttempt else {
            // Straight up or down, all of the hand moving as fast and far as in a swipe.
            let length = hypot(net.dx, net.dy)
            let isVertical = kind == .wholeHand && wasReady && isRearmed && steps > 1 && !isAcross
                && length >= kind.distance * scale && length >= kind.speed * scale * time
            return isVertical ? .mostlyVertical : nil
        }
        // Do not report slow repositioning during a grab as an attempted swipe.
        if let blockedBy { return reachedSpeed ? blockedBy : nil }
        guard reachedSpeed || steps > 1 || hasGap || wasLost else { return nil }
        // A single short correction as the fingers settle is part of the return.
        if followsReturn && steps == 1 && !isLong { return nil }
        // A single mostly vertical jump as the hand closes is not a sideways stroke.
        if steps == 1, across < abs(net.dy) * Limits.strokeStartDominance,
           end.openness(after: true) == .notOpen(.fingersCurled) { return nil }
        if kind.isClosing(from: start, to: end, dx: net.dx) {
            return reachedSpeed && isAcross ? .closing : nil
        }
        if !isRearmed { return .rearming }
        if wasRefused || !wasReady { return .handNotOpen }
        if !isAcross { return .mostlyVertical }
        // At the edge of the image, the hand has left it. That was then too short or too slow to count.
        if isCutShort, let lost, !lost.isNearLeftEdge, !lost.isNearRightEdge { return .lostInMiddle }
        if steps == 1 && !hasGap { return .tooShort }
        // Fast on the whole without a swipe in it: too little of it was one fast stroke.
        if isLong { return isFast && strokeTravel < kind.distance * scale ? .tooShort : .tooSlow }
        let isTooShort = isFast || strokeTravel >= across / 2
            || across / (kind.speed * scale * time) >= across / (kind.distance * scale)
        return isTooShort ? .tooShort : .tooSlow
    }
}
