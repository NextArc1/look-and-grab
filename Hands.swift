import Foundation

enum HandEvent: Equatable {
    case grab
    /// The middle finger joined in while holding.
    case withTwo
    case letGo(withTwo: Bool)
    case snap
    case secondSnap
    case slide(SwipeDirection)
    /// A fist popped open.
    case pop
    /// The index finger held up.
    case point
    case thumbUp
    case up
    case down
    /// Two fingers began to scroll.
    case scroll
    /// A flat palm, held still.
    case palm(PalmHold.Length)
    /// Two claps.
    case lock
}

/// Turns what the camera sees of the hand into events. Snaps and slides are found by the code from Fling.
struct HandMotions {
    /// After letting go or a snap, the hand is still opening, and that can look like a slide.
    private static let quiet = 0.7

    private var pinch = PinchSwitch()
    private var snaps = FingerSnapDetector()
    private var slides = SwipeTracker(setting: .on, sensitivity: .normal)
    private var isHolding = false
    private var wasWithTwo = false
    private var ended = -Double.infinity
    private var firstSnap = -Double.infinity
    private var lastSnap = -Double.infinity
    private var lastSlide = -Double.infinity
    private var fist = FistPop()
    private var pointing = HeldShape { $0.isPoint }
    private var thumb = HeldShape { $0.isThumbUp }
    private var upDown = UpDownSwipe()
    private var scroller = TwoFingerScroll()
    private var palm = PalmHold()
    /// How far two fingers scroll now, in points, up is positive.
    private(set) var scroll: Double?
    /// The hand while it clearly holds something.
    private(set) var hold: Hold?

    var isSteady: Bool { isHolding && pinch.isSteady }

    /// `isBusy`: the keyboard or the mouse was just used, so the hand means those. Nothing new begins then.
    mutating func process(_ points: HandPoints?, aspect: Double, at time: Double, isBusy: Bool) -> [HandEvent] {
        var events: [HandEvent] = []
        let wasHeld = pinch.isHeld
        pinch.update(points, aspect: aspect, at: time)
        if pinch.isHeld, !wasHeld, !isBusy {
            isHolding = true
            wasWithTwo = pinch.isWithTwo
            events.append(.grab)
            if wasWithTwo { events.append(.withTwo) }
        } else if isHolding, !pinch.isHeld {
            isHolding = false
            ended = time
            events.append(.letGo(withTwo: wasWithTwo))
        } else if isHolding, pinch.isWithTwo, !wasWithTwo {
            wasWithTwo = true
            events.append(.withTwo)
        }

        let hand = points.map(Hand.init)
        let isPinching = pinch.isHeld
        let isSnap = snaps.process(hand, at: time, aspectRatio: aspect)
        // Always told, so that it knows where the hand was.
        let slide = slides.process(
            hand.map { PinchClassifier(hand: $0, aspectRatio: aspect) }, at: time,
            state: isPinching ? .grabbed : .handSeen, mustOpen: false, mapping: GestureMapping())
        let shape = HandShape(points, aspect: aspect)
        hold = isSteady ? shape.map { Hold(x: $0.x, y: $0.y, size: $0.size, turn: $0.turn) } : nil
        // A hand is also a fist after a snap, or if it closes at the end of a pinch.
        let isPop = fist.process(shape, at: time, after: max(ended + 0.3, lastSnap + FingerSnapThresholds.pairTime))
        // The end of a snap looks like it for a moment.
        let isPoint = pointing.process(shape, at: time, needed: snaps.isQuiet(at: time - 1.8) ? 1.2 : 0.8)
        let isThumbUp = thumb.process(shape, at: time, needed: 0.8)
        let isUp = upDown.process(isPinching ? nil : shape, at: time)
        if let held = palm.process(isPinching || isBusy ? nil : shape, at: time) { events.append(.palm(held)) }
        let wasScrolling = scroller.isOn
        scroll = nil
        let step = scroller.process(isPinching ? nil : shape, at: time)
        if let step, !isPinching, !isBusy, wasScrolling || time - ended > Self.quiet {
            if !wasScrolling { events.append(.scroll) }
            scroll = step
            ended = time
            return events
        }
        guard !isPinching, !isBusy, time - ended > Self.quiet else { return events }
        if isSnap {
            lastSnap = time
            if time - firstSnap <= FingerSnapThresholds.pairTime {
                firstSnap = -.infinity
                events.append(.secondSnap)
            } else {
                firstSnap = time
                events.append(.snap)
            }
        } else if let slide, !snaps.isQuiet(at: time) {
            lastSlide = time
            events.append(.slide(slide))
        } else if isPop {
            ended = time
            events.append(.pop)
        } else if isPoint {
            ended = time
            events.append(.point)
        } else if isThumbUp {
            ended = time
            events.append(.thumbUp)
        } else if let isUp, !snaps.isQuiet(at: time), time - lastSlide > Self.quiet {
            ended = time
            events.append(isUp ? .up : .down)
        }
        return events
    }
}

extension Hand {
    init(_ points: HandPoints) {
        func point(_ name: String) -> HandPoint {
            points[name].map { HandPoint(x: $0.x, y: $0.y, confidence: $0.confidence) } ?? HandPoint(x: 0, y: 0, confidence: 0)
        }
        self.init(
            thumbTip: point("thumbTip"), indexTip: point("indexTip"), wrist: point("wrist"),
            middleKnuckle: point("middleKnuckle"), middleTip: point("middleTip"), ringTip: point("ringTip"),
            littleTip: point("littleTip"), indexKnuckle: point("indexKnuckle"),
            ringKnuckle: point("ringKnuckle"), littleKnuckle: point("littleKnuckle"))
    }
}
