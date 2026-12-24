import Foundation

// Positions are as Vision reports them: a share of the image's width or height, with the origin at
// the BOTTOM-left of the un-mirrored camera image and y growing upward.

/// One tracked point on a hand.
public struct HandPoint: Equatable, Codable, Sendable {
    public let x: Double
    public let y: Double
    /// From 0 (not found) to 1.
    public let confidence: Double

    public init(x: Double, y: Double, confidence: Double) {
        self.x = x
        self.y = y
        self.confidence = confidence
    }
}

/// The points of a hand that gestures depend on.
public struct Hand: Equatable, Codable, Sendable {
    public let thumbTip: HandPoint
    public let indexTip: HandPoint
    public let wrist: HandPoint
    /// Where the middle finger meets the palm.
    public let middleKnuckle: HandPoint
    // Nil if unknown, as in older recordings. They tell a pinch from a hand that is closing, and
    // `PinchStrictness.relaxed` does without them.
    public let middleTip: HandPoint?
    public let ringTip: HandPoint?
    public let littleTip: HandPoint?
    public let indexKnuckle: HandPoint?
    public let ringKnuckle: HandPoint?
    public let littleKnuckle: HandPoint?

    public init(
        thumbTip: HandPoint, indexTip: HandPoint, wrist: HandPoint, middleKnuckle: HandPoint,
        middleTip: HandPoint? = nil, ringTip: HandPoint? = nil, littleTip: HandPoint? = nil,
        indexKnuckle: HandPoint? = nil, ringKnuckle: HandPoint? = nil,
        littleKnuckle: HandPoint? = nil
    ) {
        self.thumbTip = thumbTip
        self.indexTip = indexTip
        self.wrist = wrist
        self.middleKnuckle = middleKnuckle
        self.middleTip = middleTip
        self.ringTip = ringTip
        self.littleTip = littleTip
        self.indexKnuckle = indexKnuckle
        self.ringKnuckle = ringKnuckle
        self.littleKnuckle = littleKnuckle
    }
}

/// Where the hand is in the image: the point midway between the tips of thumb and index finger.
public struct HandPosition: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// What the camera saw at one moment.
public struct HandFrame: Equatable, Sendable {
    /// Seconds from any fixed moment.
    public let time: TimeInterval
    /// Nil when no hand was found.
    public let hand: Hand?
    /// Image width divided by height, needed to compare distances across with distances up.
    public let aspectRatio: Double
    /// What a second camera sees of a pinch.
    let side: SidePinch?

    public init(time: TimeInterval, hand: Hand?, aspectRatio: Double) {
        self.init(time: time, hand: hand, aspectRatio: aspectRatio, side: nil)
    }

    init(time: TimeInterval, hand: Hand?, aspectRatio: Double, side: SidePinch?) {
        self.time = time
        self.hand = hand
        self.aspectRatio = aspectRatio
        self.side = side
    }
}

/// The shape of the hand as a second camera sees it.
struct SidePinch: Equatable, Sendable {
    /// Between the tips of thumb and index finger, in hand sizes.
    let gap: Double
    let isExtended: Bool
    let isCurled: Bool
    /// The second camera decides alone, instead of only ruling out what looks like a pinch to the first.
    let isAlone: Bool
}
