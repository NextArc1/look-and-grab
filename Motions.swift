import Foundation

/// The measures the newer motions share.
struct HandShape {
    let x: Double, y: Double      // Of the palm, in image heights, right and down as the user sees them.
    let size: Double              // The length of the palm, in image heights.
    let turn: Double?             // Clockwise as the user sees it, in degrees.
    let thumbUp: Double           // How far the thumb is above everything else, in palm lengths.
    let fingersUp: Double         // How far the index and middle fingertips are above their knuckles, in palm lengths.
    let width: Double             // From the index to the little knuckle, in palm lengths.
    let thumbGap: Double          // From the thumb to the middle fingertip, in palm lengths. A snap begins with them together.
    let reaches: [Double]         // How far the fingertips are from the wrist, compared with their knuckles.

    init?(_ hand: HandPoints?, aspect: Double) {
        guard let hand else { return nil }
        func point(_ name: String) -> (x: Double, y: Double)? {
            // The camera faces the user, so left and right are the other way round.
            hand[name].flatMap { $0.confidence >= 0.3 ? (-$0.x * aspect, 1 - $0.y) : nil }
        }
        guard let wrist = point("wrist") else { return nil }
        let knuckles = ["index", "middle", "ring", "little"].map { point($0 + "Knuckle") }
        func far(_ p: (x: Double, y: Double)) -> Double { hypot(p.x - wrist.x, p.y - wrist.y) }
        let seen = knuckles.compactMap { $0 }
        guard seen.count >= 2, let size = seen.map(far).max(), size > 0.02 else { return nil }
        self.size = size
        let middle = (x: seen.reduce(0) { $0 + $1.x } / Double(seen.count), y: seen.reduce(0) { $0 + $1.y } / Double(seen.count))
        x = middle.x
        y = middle.y
        turn = seen.count >= 3 ? atan2(middle.x - wrist.x, wrist.y - middle.y) * 180 / .pi : nil
        let highest = (seen + ["index", "middle", "ring", "little"].compactMap { point($0 + "Tip") }).map(\.y).min()!
        thumbUp = point("thumbTip").map { (highest - $0.y) / size } ?? 0
        thumbGap = point("thumbTip").flatMap { thumb in point("middleTip").map { hypot(thumb.x - $0.x, thumb.y - $0.y) / size } } ?? .infinity
        let raised = zip(["index", "middle"], knuckles).compactMap { name, knuckle in
            knuckle.flatMap { knuckle in point(name + "Tip").map { (knuckle.y - $0.y) / size } }
        }
        fingersUp = raised.count == 2 ? (raised[0] + raised[1]) / 2 : 0
        width = knuckles[0].flatMap { index in knuckles[3].map { hypot(index.x - $0.x, index.y - $0.y) / size } } ?? 0
        reaches = zip(["index", "middle", "ring", "little"], knuckles).compactMap { name, knuckle in
            guard let knuckle, let tip = point(name + "Tip"), far(knuckle) > 0.01 else { return nil }
            return far(tip) / far(knuckle)
        }
    }

    var isOpen: Bool { reaches.count >= 3 && reaches.filter { $0 >= 1.4 }.count >= 3 }
    /// Only the index finger is up. They come in the order index, middle, ring, little, if all are seen.
    var isPoint: Bool { reaches.count == 4 && reaches[0] >= 1.4 && reaches.dropFirst().allSatisfy { $0 < 1.15 } }
    /// All fingers straight up, and the hand not seen from its side.
    var isPalm: Bool { reaches.count == 4 && reaches.allSatisfy { $0 >= 1.5 } && abs(turn ?? 90) <= 30 && width >= 0.45 }
    /// Only the index and middle fingers are straight.
    var isTwo: Bool { reaches.count == 4 && reaches[0] >= 1.4 && reaches[1] >= 1.4 && reaches[2] < 1.25 && reaches[3] < 1.25 && thumbGap > 0.6 }
    var isThumbUp: Bool { thumbUp >= 0.35 && reaches.count >= 3 && reaches.allSatisfy { $0 < 1.25 } }
    var isFist: Bool { !isThumbUp && reaches.count >= 3 && reaches.allSatisfy { $0 < 1.15 } }
}

/// A fist that pops open.
struct FistPop {
    private var since: Double?
    private var latest = -Double.infinity

    /// `after`: a fist from before then is what is left of another motion.
    mutating func process(_ shape: HandShape?, at time: Double, after: Double) -> Bool {
        if time - latest > 0.4 { since = nil }
        guard let shape else { return false }
        // What opens after a thumbs up is no fist.
        if shape.isThumbUp { since = nil }
        if shape.isFist {
            since = since ?? time
            latest = time
            return false
        }
        guard shape.isOpen, let start = since else { return false }
        since = nil
        return latest - start >= 0.4 && start > after
    }
}

/// A hand that keeps a shape for a while.
struct HeldShape {
    let isIt: (HandShape) -> Bool
    private var since: Double?
    private var latest = -Double.infinity
    private var isDone = false

    /// `needed`: how long. Fires once, until the hand does something else.
    mutating func process(_ shape: HandShape?, at time: Double, needed: Double) -> Bool {
        if time - latest > 0.2 { since = nil; isDone = false }
        guard let shape, isIt(shape) else { return false }
        latest = time
        let start = since ?? time
        since = start
        guard !isDone, time - start >= needed else { return false }
        isDone = true
        return true
    }
}

/// An open hand that rests, goes quickly up or down, and stops where it can still be seen. So neither raising the hand
/// into the picture nor taking it away counts.
struct UpDownSwipe {
    private var past: [(time: Double, x: Double, y: Double, size: Double, isOpen: Bool)] = []
    private var last = (time: -Double.infinity, isUp: false)

    /// Returns whether it went up. Nil for no swipe.
    mutating func process(_ shape: HandShape?, at time: Double) -> Bool? {
        guard let shape else { return nil }
        if let latest = past.last, time - latest.time > 0.25 { past = [] }
        past.append((time, shape.x, shape.y, shape.size, shape.isOpen))
        past.removeAll { $0.time < time - 1.2 }
        let size = median(past.map(\.size))
        // It has stopped:
        let end = past[past.count - 1]
        guard let before = past.last(where: { $0.time <= time - 0.09 }),
              hypot(end.x - before.x, end.y - before.y) < 0.3 * size else { return nil }
        for start in past where before.time - start.time >= 0.06 && before.time - start.time <= 0.45 {
            let down = (before.y - start.y) / size, across = (before.x - start.x) / size
            guard abs(down) >= 1.5, abs(across) <= 0.5 * abs(down), abs(down) / (before.time - start.time) >= 4 else { continue }
            // It rested before:
            let rest = past.filter { $0.time >= start.time - 0.3 && $0.time <= start.time }
            guard let first = rest.first, start.time - first.time >= 0.2,
                  rest.allSatisfy({ hypot($0.x - start.x, $0.y - start.y) < 0.45 * size }) else { continue }
            let stroke = past.filter { $0.time >= first.time }
            guard stroke.filter(\.isOpen).count * 3 >= stroke.count * 2 else { continue }
            let isUp = down < 0
            // The hand coming back is not a swipe the other way.
            if start.time - last.time < 1.2, last.isUp != isUp { return nil }
            last = (time, isUp)
            past = [end]
            return isUp
        }
        return nil
    }
}

/// The hand while it clearly holds something.
struct Hold { let x: Double; let y: Double; let size: Double; let turn: Double? }

/// Holding on and turning the hand, as on a volume knob.
struct Knob {
    /// Tilting less than this is only holding.
    static let slack = 25.0
    /// Degrees from silent to full.
    static let range = 100.0

    private var first: [Double] = []
    private var start: Double?
    private var over: Double?
    private var smooth = 0.0
    private var zero: Double?
    var isOn: Bool { zero != nil }

    /// How far it was turned, from -1 to 1. Nil as long as it only holds.
    mutating func update(_ turn: Double, at time: Double) -> Double? {
        guard let start else {
            first.append(turn)
            if first.count >= 6 { start = median(first) }
            return nil
        }
        // Past upside down it starts over at the other side.
        let angle = (turn - start + 540).truncatingRemainder(dividingBy: 360) - 180
        smooth += (angle - smooth) * 0.4
        if let zero { return (smooth - zero) / Self.range }
        guard abs(smooth) >= Self.slack else { over = nil; return nil }
        let since = over ?? time
        over = since
        guard time - since >= 0.15 else { return nil }
        let zero = smooth > 0 ? Self.slack : -Self.slack
        self.zero = zero
        return (smooth - zero) / Self.range
    }
}

/// Holding on with two fingers and moving the hand: the free corner of the window follows it.
struct Stretch {
    /// The part of the screen's width and height that the window gets.
    struct Size: Equatable { var width: Double; var height: Double }

    /// Lets go of the quarter only after the hand moved this far, in palm lengths.
    static let slack = 0.45
    /// How much of the screen one palm length is.
    static let gain = 0.25
    static let smallest = 0.2
    /// Sizes it catches on.
    static let marks = [0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 1]

    private var part: Part?
    private var since = 0.0
    private var origin: Hold?
    private var smooth = (x: 0.0, y: 0.0)
    private var past: [(time: Double, size: Size)] = []
    private(set) var isOn = false

    /// `halfHeight`: the window starts with half the height, not all of it.
    mutating func update(_ hold: Hold, part now: Part, halfHeight: Bool, at time: Double) {
        if !isOn, part != now {
            part = now
            since = time
            origin = nil
        }
        // The hand moves a little while the head turns to another part.
        guard time - since >= 0.4, let part else { return }
        guard let origin else {
            origin = hold
            smooth = (0, 0)
            return
        }
        smooth.x += ((hold.x - origin.x) / origin.size - smooth.x) * 0.4
        smooth.y += ((hold.y - origin.y) / origin.size - smooth.y) * 0.4
        if max(abs(smooth.x), abs(smooth.y)) > Self.slack { isOn = true }
        guard isOn else { return }
        func share(_ start: Double, _ way: Double) -> Double {
            let beyond = way > 0 ? max(way - Self.slack, 0) : min(way + Self.slack, 0)
            let share = min(max(start + beyond * Self.gain, Self.smallest), 1)
            return Self.marks.first { abs($0 - share) < 0.025 } ?? share
        }
        let isLow = halfHeight && part.isLow
        past.append((time, Size(
            width: share(0.5, part.isRight ? -smooth.x : smooth.x),
            height: share(halfHeight ? 0.5 : 1, isLow ? -smooth.y : smooth.y))))
        while past.count > 1, past[1].time <= time - 0.12 { past.removeFirst() }
    }

    /// Where it stays, whatever the user looks at meanwhile.
    var anchor: Part? { isOn ? part : nil }
    /// From a moment ago, because opening the fingers moves the hand.
    var size: Size? { isOn ? past.first?.size : nil }

    static func frame(_ size: Size, at part: Part, in area: CGRect) -> CGRect {
        let width = (area.width * size.width).rounded(), height = (area.height * size.height).rounded()
        return CGRect(
            x: part.isRight ? area.maxX - width : area.minX, y: part.isLow ? area.maxY - height : area.minY,
            width: width, height: height)
    }
}

/// Which of the hands in the picture the motions follow: the one from before, or else the nearest to the camera.
struct HandChoice {
    private var last: (time: Double, x: Double, y: Double)?

    mutating func choose(_ hands: [HandPoints], aspect: Double, at time: Double) -> HandPoints? {
        let all = hands.map { ($0, HandShape($0, aspect: aspect)) }
        let seen = all.compactMap { hand, shape in shape.map { (hand, $0) } }
        guard !seen.isEmpty else { return hands.first }
        var chosen = seen.max { $0.1.size < $1.1.size }!
        if let last, time - last.time < 0.3 {
            func far(_ shape: HandShape) -> Double { hypot(shape.x - last.x, shape.y - last.y) / shape.size }
            chosen = seen.min { far($0.1) < far($1.1) }!
            // The other hand is not this one having jumped there.
            if far(chosen.1) > 1.5 + 10 * (time - last.time) { return nil }
        }
        last = (time, chosen.1.x, chosen.1.y)
        return chosen.0
    }
}

/// Two fingers that point up or down, for as long as they do. The hand itself can stay where it is.
struct TwoFingerScroll {
    /// Seconds before it starts, so that a passing shape does nothing.
    static let wait = 0.35
    /// Points a second, at first and after two more seconds.
    static let slow = 450.0, fast = 1500.0

    private var isUp = false
    private var since: Double?
    private var latest = -Double.infinity
    private(set) var isOn = false

    /// How far the page goes with this image, in points, up is positive. Nil if they do not scroll.
    mutating func process(_ shape: HandShape?, at time: Double) -> Double? {
        // A misread image or two do not end it.
        if time - latest > 0.15 { since = nil; isOn = false }
        guard let shape, shape.isTwo, abs(shape.fingersUp) >= 0.5 else { return nil }
        if since == nil || (shape.fingersUp > 0) != isUp {
            isUp = shape.fingersUp > 0
            since = time
            isOn = false
        }
        let passed = time - latest, held = time - since!
        latest = time
        guard held >= Self.wait else { return nil }
        isOn = true
        let speed = Self.slow + (Self.fast - Self.slow) * min((held - Self.wait) / 2, 1)
        return (isUp ? 1 : -1) * speed * min(passed, 0.1)
    }
}

/// A flat palm that is held up to the camera and kept still.
struct PalmHold {
    enum Length { case short, long }
    static let short = 0.8, long = 2.0

    private var past: [(time: Double, x: Double, y: Double, size: Double)] = []
    private var since: Double?
    private var told = 0

    /// Says once that it was held for a short while, and once more if it goes on.
    mutating func process(_ shape: HandShape?, at time: Double) -> Length? {
        if let last = past.last, time - last.time > 0.25 { self = PalmHold() }
        guard let shape, shape.isPalm else { return nil }
        past.append((time, shape.x, shape.y, shape.size))
        past.removeAll { $0.time < time - 0.5 }
        let first = past[0]
        // It moved, so it is something else, such as a slide.
        if hypot(shape.x - first.x, shape.y - first.y) > 0.4 * shape.size { self = PalmHold(); return nil }
        let start = since ?? time
        since = start
        if told == 0, time - start >= Self.short { told = 1; return .short }
        if told == 1, time - start >= Self.long { told = 2; return .long }
        return nil
    }
}

/// Whether motions count. A palm turns them on, and they go off once nothing was done with them for a while.
struct OnOff {
    static let pause = 10.0
    private(set) var isOn = false
    private var acted = -Double.infinity
    /// The palm that turned it on does not turn it off, however long it stays.
    private var isSamePalm = false

    /// Returns whether it changed.
    mutating func see(_ palm: PalmHold.Length, at time: Double) -> Bool {
        switch palm {
        case .short:
            isSamePalm = !isOn
            guard !isOn else { return false }
            isOn = true
            acted = time
            return true
        case .long:
            guard isOn, !isSamePalm else { return false }
            isOn = false
            return true
        }
    }
    /// Something on the screens was changed by hand. Looking around is not enough.
    mutating func act(at time: Double) { acted = time }
    /// Returns whether it went off just now.
    mutating func rest(at time: Double, isHolding: Bool) -> Bool {
        if isHolding { acted = time }
        guard isOn, time - acted >= Self.pause else { return false }
        isOn = false
        return true
    }
}
