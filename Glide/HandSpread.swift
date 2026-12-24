import Foundation

/// Every number that decides what counts as spreading the hand open. Distances are in hand sizes, as measured by
/// `PinchClassifier.handSize`. "Gap" is the mean distance between neighbouring fingertips, thumb included: about
/// 0.2 in a fist, 0.35 with the fingers together, 0.5 in a relaxed open hand and 0.8 in the owner's widest. "Fan" is
/// how many times as far apart the tips of index and little finger are as their knuckles. Tilting the hand towards
/// the camera shortens neither.
public enum SpreadThresholds {
    // A hand that is not spread, from which a spread starts: either of these.
    public static let togetherFan = 1.28
    public static let togetherGap = 0.4
    /// It has been like that, and roughly in one place, for this long.
    public static let togetherTime: TimeInterval = 0.1

    // A wide-open hand: all of these. Each has a looser limit to stay wide, so that it does not flutter.
    public static let wideGap = 0.52
    public static let wideGapToStay = 0.47
    public static let wideFan = 1.35
    public static let wideFanToStay = 1.3
    /// The gap, in distances between the knuckles of index and little finger. A hand that points at the camera looks
    /// smaller than it is, and an ordinary open one then seems wide, but those knuckles stay as far apart.
    public static let wideSpan = 0.78
    public static let wideSpanToStay = 0.7
    /// Between the tips of index and little finger.
    public static let wideReach = 1.0
    public static let wideReachToStay = 0.9
    /// The gap, or the distance between the tips of index and little finger, has grown to at least this many times
    /// what it was before: the least in the last `fanTime` in which the hand was not spread, because the fingers have
    /// begun to fan out by the last image of that. A thumb that lies beside the palm is far from the index fingertip
    /// all along, and then the gap grows little.
    public static let growth = 1.4

    /// From the last image of the hand that was not spread to the first of the wide one, at most.
    public static let fanTime: TimeInterval = 0.8
    /// How long the hand stays wide.
    public static let wideTime: TimeInterval = 0.25
    /// The wrist or the knuckles, whichever moved less, stay within this distance all along.
    public static let stillDistance = 0.5
    /// Between two spreads that count. The animation takes about a second.
    public static let rearmTime: TimeInterval = 1.5
    /// A spread does not begin sooner than this after a pinch.
    public static let pinchWait: TimeInterval = 1.2

    /// Images that show something else, or too little, are overlooked for this long.
    public static let noiseTime: TimeInterval = 0.1
    /// A hand that cannot be measured for longer than this is a new one.
    public static let lostTime: TimeInterval = 0.25
    /// Fingers that fanned out and stopped short got at least this far, if that is worth explaining.
    public static let attemptGap = 0.42
    /// A hand is wide for at least this long before it is worth explaining why that was not enough.
    public static let attemptTime: TimeInterval = 0.06

    /// As for swipes, with an allowance only for rounding.
    static func isAtLeast(_ limit: Double, _ value: Double) -> Bool { SwipeThresholds.isAtLeast(limit, value) }
}

/// Why a hand that spread open was not counted.
public enum SpreadProblem: CaseIterable, Equatable, Sendable {
    /// It was not seen with the fingers together for long enough first.
    case alreadyOpen
    case notWideEnough
    case notHeld
    case handMoved
    case tooSlow
    case tooSoon
    /// A pinch was going on just before.
    case afterPinch
    /// The same movement was a swipe.
    case swiped
    case lost
}

/// Finds the moment at which a hand has fanned out to wide open, one image at a time.
struct SpreadTracker {
    private typealias Limits = SpreadThresholds

    private struct Reading {
        let hand: OpenHandReading
        let gap: Double
        let fan: Double
        let reach: Double
        let span: Double

        var time: TimeInterval { hand.time }
        var isTogether: Bool { fan <= Limits.togetherFan || gap <= Limits.togetherGap }

        /// Nil if too little of the hand is seen to say how far it is spread: the thumb, the index and little
        /// finger with their knuckles, and one of the two between them.
        init?(_ hand: OpenHandReading) {
            guard hand.isFullSize, let thumbGap = hand.gap, let index = hand.tips[0], let little = hand.tips[3],
                  let from = hand.knuckles[0], let to = hand.knuckles[3], from.distance(to: to) > 0 else { return nil }
            let tips = hand.tips.compactMap { $0 }
            guard tips.count >= 3 else { return nil }
            self.hand = hand
            // Past a hidden finger, the straight line between its neighbours is hardly shorter.
            let across = zip(tips, tips.dropFirst()).map { $0.distance(to: $1) / hand.handSize }.reduce(0, +)
            gap = (thumbGap + across) / 4
            fan = index.distance(to: little) / from.distance(to: to)
            reach = index.distance(to: little) / hand.handSize
            span = gap * hand.handSize / from.distance(to: to)
        }

        func isWide(after wasWide: Bool) -> Bool {
            Limits.isAtLeast(wasWide ? Limits.wideGapToStay : Limits.wideGap, gap)
                && Limits.isAtLeast(wasWide ? Limits.wideFanToStay : Limits.wideFan, fan)
                && Limits.isAtLeast(wasWide ? Limits.wideSpanToStay : Limits.wideSpan, span)
                && Limits.isAtLeast(wasWide ? Limits.wideReachToStay : Limits.wideReach, reach)
        }

        func isInPlace(since earlier: Reading) -> Bool {
            guard let distance = hand.baseDistance(from: earlier.hand) else { return false }
            return distance <= Limits.stillDistance + 1e-12
        }
    }

    private struct Together {
        var since: Reading
        var latest: Reading
        /// The images from the last `fanTime` of it.
        var recent: [Reading]
        /// It was moved away from where it was before `since`.
        var hasMoved: Bool

        func hasGrown(to wide: Reading) -> Bool {
            [\Reading.gap, \.reach].contains { measure in
                let least = recent.map { $0[keyPath: measure] }.min() ?? .infinity
                return Limits.isAtLeast(least * Limits.growth, wide[keyPath: measure])
            }
        }
        var isEstablished: Bool { Limits.isAtLeast(Limits.togetherTime, latest.time - since.time + 1e-6) }
    }

    // About the latest image:
    /// Why it ended or completed an attempt that did not count.
    private(set) var problem: SpreadProblem?
    /// How many images ago the spread going on, or the one that has just counted, left the hand that was not
    /// spread. Nil unless the hand is wide open and may still count, or has just counted.
    private(set) var age: Int?

    private var image = 0
    /// The hand that is not spread: since when it has been in one place, and the latest image of it.
    private var together: Together?
    private var wide: (since: Reading, latest: Reading)?
    /// Since the hand was last together: it has counted or been explained, and why it was not wide enough has.
    private var isSettled = false, isFanExplained = false
    /// The farthest it was spread since then.
    private var widest: Reading?
    private var lastTime = -TimeInterval.infinity
    private var lastPinch = -TimeInterval.infinity
    private var lastSwipe = -TimeInterval.infinity
    private var lastSpread = -TimeInterval.infinity

    /// Takes what one image shows, after pinches and swipes have been looked for in it. `hand` is nil if it shows
    /// none. Returns whether it completed a spread.
    mutating func process(_ hand: PinchClassifier?, at time: TimeInterval, isPinched: Bool, isSwipe: Bool) -> Bool {
        image += 1
        problem = nil
        age = nil
        if isSwipe { lastSwipe = time }
        if isPinched {
            lastPinch = time
            forgetHand()
            return false
        }
        let reading = hand?.openHandReading(at: time, image: image, rememberedSize: nil).flatMap(Reading.init)
        if time - lastTime > Limits.lostTime + 1e-12, lastTime > -.infinity {
            if isAttempt { problem = .lost }
            forgetHand()
        }
        guard let now = reading else { return false }
        lastTime = time

        if now.isTogether {
            noteTogether(now)
            return false
        }
        if widest.map({ now.gap > $0.gap }) ?? true { widest = now }
        if now.isWide(after: wide != nil) {
            wide = (wide?.since ?? now, now)
        } else if let last = wide, time - last.latest.time > Limits.noiseTime + 1e-12 {
            endWide()
        }
        guard let wide else {
            explainFan(at: time)
            return false
        }
        // An image that shows something else does not complete it.
        guard !isSettled, wide.latest.time == time else { return false }
        let found = rejection(of: wide.since, at: now)
        if found == nil, let together { age = image - together.latest.hand.image }
        guard Limits.isAtLeast(Limits.wideTime, time - wide.since.time + 1e-6) else { return false }
        if let found {
            // A hand that came in open and is still being moved to its place is not trying anything yet.
            if found == .alreadyOpen, !now.isInPlace(since: wide.since) {
                self.wide = (now, now)
                return false
            }
            isSettled = true
            // A hand that has only been seen open is open for pointing or swiping, and has not fanned out.
            problem = found == .alreadyOpen && together == nil ? nil : found
            return false
        }
        isSettled = true
        lastSpread = time
        return true
    }

    /// The hand was wide for long enough to mean something, and nothing has come of it yet.
    private var isAttempt: Bool {
        guard let wide, !isSettled else { return false }
        return Limits.isAtLeast(Limits.attemptTime, wide.latest.time - wide.since.time)
    }

    private mutating func forgetHand() {
        together = nil
        wide = nil
        widest = nil
        isSettled = false
        isFanExplained = false
        lastTime = -.infinity
    }

    private mutating func noteTogether(_ now: Reading) {
        // One misread image does not end a wide hand.
        if let wide, now.time - wide.latest.time <= Limits.noiseTime + 1e-12 { return }
        endWide()
        explainFan(at: nil)
        // The time in which it was open does not count.
        let isSameHand = together.map { now.time - $0.latest.time <= Limits.noiseTime + 1e-12 } ?? false
        let isGoingOn = isSameHand && together.map { now.isInPlace(since: $0.since) } ?? false
        let recent = (isGoingOn ? together?.recent ?? [] : []).filter { now.time - $0.time <= Limits.fanTime }
        together = Together(
            since: isGoingOn ? together?.since ?? now : now, latest: now, recent: recent + [now],
            hasMoved: isSameHand && (!isGoingOn || together?.hasMoved ?? false))
        widest = nil
        isSettled = false
        isFanExplained = false
    }

    private mutating func endWide() {
        if isAttempt {
            // Without having been together first, it is only a hand that happens to be open.
            if together != nil { problem = lastSwipe >= (wide?.since.time ?? 0) ? .swiped : .notHeld }
            isSettled = true
        }
        wide = nil
    }

    /// The fingers fanned out, but not far enough: once they are back together, for which `time` is nil, or have
    /// stopped short. Fingers also seem to fan out when a hand moves or swipes, which is not worth a message.
    private mutating func explainFan(at time: TimeInterval?) {
        guard !isSettled, !isFanExplained, let together, let widest, together.isEstablished,
              widest.time - together.latest.time <= Limits.fanTime,
              together.hasGrown(to: widest), widest.gap >= Limits.attemptGap else { return }
        if let time, time - together.latest.time <= Limits.fanTime { return }
        isFanExplained = true
        guard problem == nil, lastSwipe < together.latest.time, widest.isInPlace(since: together.latest),
              together.latest.time - lastPinch >= Limits.pinchWait else { return }
        problem = .notWideEnough
    }

    /// Why a hand that has been wide since `first` does not count, however long it stays so.
    private func rejection(of first: Reading, at now: Reading) -> SpreadProblem? {
        // Also if the fingers never came together after the pinch.
        if (together?.latest.time ?? first.time) - lastPinch < Limits.pinchWait { return .afterPinch }
        guard let together else { return .alreadyOpen }
        let start = together.latest
        if lastSwipe >= start.time { return .swiped }
        guard together.isEstablished else { return together.hasMoved ? .handMoved : .alreadyOpen }
        if !first.isInPlace(since: start) || !now.isInPlace(since: start) { return .handMoved }
        if first.time - start.time > Limits.fanTime + 1e-12 { return .tooSlow }
        if now.time - lastSpread < Limits.rearmTime - 1e-12 { return .tooSoon }
        guard let widest, together.hasGrown(to: widest) else { return .notWideEnough }
        return nil
    }
}
