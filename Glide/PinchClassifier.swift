import Foundation

/// How sure Fling has to be that a hand is pinching.
public enum PinchStrictness: String, CaseIterable, Sendable {
    /// Only the distance between thumb and index finger counts.
    case relaxed
    /// They have to touch, and the hand must not be closing.
    case normal
    /// They have to touch closely, with the other three fingers clearly extended.
    case strict

    public var title: String { rawValue.capitalized }

    /// A pinch starts when thumb tip and index tip are closer than this, in hand sizes...
    public var engageDistance: Double {
        switch self {
        case .relaxed: return GestureThresholds.pinchEngageDistance
        case .normal: return 0.2
        case .strict: return 0.15
        }
    }

    /// ...and ends only when they are further apart than this.
    public var releaseDistance: Double {
        switch self {
        case .relaxed: return GestureThresholds.pinchReleaseDistance
        case .normal, .strict: return 0.4
        }
    }

    /// An extended finger's tip is at least this many times as far from the wrist as its knuckle.
    /// About 1.8 for a straight finger, 1.2 to 1.45 for one curled halfway and 1 in a fist.
    var minimumReach: Double { self == .strict ? 1.55 : 1.4 }

    /// An extended middle or ring finger's tip is at least this far from the thumb tip, in hand sizes. It tells a
    /// pinch from all fingertips closing on the thumb together.
    var minimumThumbClearance: Double { self == .strict ? 0.4 : 0.3 }

    /// How many of the middle, ring and little fingers have to be seen extended. One of them often
    /// follows the index finger or is hidden behind it, which only `strict` minds.
    var extendedFingers: Int { self == .strict ? 3 : 2 }
}

/// Measures a hand in one image and decides whether its shape is that of a pinch.
struct PinchClassifier {
    /// The palm's length is about this many times its width across the knuckles.
    static let palmLengthPerWidth = 1.25
    /// How far a finger may fall short of what starts a pinch before it stops one from becoming a
    /// grab, as a share of it.
    static let slack = 0.9

    let hand: Hand
    /// Image width divided by height.
    let aspectRatio: Double

    /// From wrist to middle knuckle, in image heights. Nil if it cannot be measured.
    var palmLength: Double? { atLeastMinimum(distance(hand.wrist, hand.middleKnuckle)) }

    /// The same length, but from every part of the palm that can be seen. Turning the hand sideways
    /// shortens the palm's width in the image and pointing it at the camera shortens its length, so the
    /// longest is the one to trust.
    var handSize: Double? {
        let lengths = [hand.middleKnuckle, hand.indexKnuckle, hand.littleKnuckle]
            .compactMap { distance(hand.wrist, $0) }
        let width = distance(hand.indexKnuckle, hand.littleKnuckle)
            .map { $0 * Self.palmLengthPerWidth }
        return atLeastMinimum((lengths + [width].compactMap { $0 }).max())
    }

    /// Between the tips of thumb and index finger, in image heights.
    var gap: Double? { distance(hand.thumbTip, hand.indexTip) }

    /// Whether enough of the other fingers are seen to be extended to start a pinch.
    func isExtended(for strictness: PinchStrictness, handSize: Double) -> Bool {
        strictness == .relaxed
            || fingers(for: strictness, handSize: handSize, slack: 1).filter { $0 }.count
                >= strictness.extendedFingers
    }

    /// Whether so many of the other fingers are seen to be curled that this cannot be a pinch. Fingers
    /// that cannot be seen are neither extended nor curled.
    func isCurled(for strictness: PinchStrictness, handSize: Double) -> Bool {
        strictness != .relaxed
            && fingers(for: strictness, handSize: handSize, slack: Self.slack).filter { !$0 }.count
                > 3 - strictness.extendedFingers
    }

    /// For each of the middle, ring and little fingers that can be seen, whether it is extended.
    private func fingers(
        for strictness: PinchStrictness, handSize: Double, slack: Double
    ) -> [Bool] {
        [
            // Turned sideways, an extended little finger can look close to the thumb, so its distance
            // from it says nothing.
            (hand.middleTip, hand.middleKnuckle, true), (hand.ringTip, hand.ringKnuckle, true),
            (hand.littleTip, hand.littleKnuckle, false),
        ].compactMap { tip, ownKnuckle, needsClearance -> Bool? in
            guard let clearance = distance(tip, hand.thumbTip) else { return nil }
            guard let reach = reach(of: tip, from: ownKnuckle, handSize: handSize) else { return nil }
            return reach >= strictness.minimumReach * slack
                && (!needsClearance || clearance / handSize >= strictness.minimumThumbClearance * slack)
        }
    }

    /// How many times as far from the wrist a fingertip is as its knuckle, or as the middle one if its own
    /// cannot be seen. Nil if that cannot be measured.
    private func reach(
        of tip: HandPoint?, from ownKnuckle: HandPoint?, handSize: Double
    ) -> Double? {
        let knuckle = distance(tip, ownKnuckle) == nil ? hand.middleKnuckle : ownKnuckle
        if let far = distance(hand.wrist, tip), let near = distance(hand.wrist, knuckle), near > 0 {
            // Both shorten alike when the hand turns, so this needs no hand size.
            return far / near
        }
        // Close to the camera the wrist is often outside the image.
        return distance(tip, knuckle).map { 1 + $0 / handSize }
    }

    /// What swipes depend on. `rememberedSize` is used if it is larger and the palm's width is out of sight,
    /// because the length of a palm that points at the camera says little. Nil without a size.
    func openHandReading(
        at time: TimeInterval, image: Int, rememberedSize: Double?
    ) -> OpenHandReading? {
        let isFullSize = distance(hand.indexKnuckle, hand.littleKnuckle) != nil
        let size = isFullSize ? handSize : [handSize, rememberedSize].compactMap { $0 }.max()
        guard let size else { return nil }
        func place(_ point: HandPoint?) -> OpenHandReading.Point? {
            point.flatMap {
                Self.isUsable($0) ? OpenHandReading.Point(x: $0.x * aspectRatio, y: $0.y) : nil
            }
        }
        let fingers = [
            (hand.indexTip, hand.indexKnuckle), (hand.middleTip, hand.middleKnuckle),
            (hand.ringTip, hand.ringKnuckle), (hand.littleTip, hand.littleKnuckle),
        ]
        return OpenHandReading(
            time: time, image: image, aspectRatio: aspectRatio, handSize: size, isFullSize: isFullSize,
            wrist: place(hand.wrist), knuckles: fingers.map { place($0.1) }, tips: fingers.map { place($0.0) },
            reaches: fingers.map { reach(of: $0.0, from: $0.1, handSize: size) }, gap: gap.map { $0 / size })
    }

    private func atLeastMinimum(_ size: Double?) -> Double? {
        size.flatMap { $0 >= GestureThresholds.minimumHandSize ? $0 : nil }
    }

    /// Nil unless both points are known well enough.
    private func distance(_ a: HandPoint?, _ b: HandPoint?) -> Double? {
        guard let a, let b, Self.isUsable(a), Self.isUsable(b) else { return nil }
        return hypot((a.x - b.x) * aspectRatio, a.y - b.y)
    }

    private static func isUsable(_ point: HandPoint) -> Bool {
        point.confidence >= GestureThresholds.minimumConfidence
            && point.x.isFinite && point.y.isFinite
    }
}
