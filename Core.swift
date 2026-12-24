import Foundation

/// Where the head points, in radians, as the camera sees it, and where the pupils sit in the eyes. Those are in eye
/// widths from the middle of the eye, nil if they cannot be seen.
struct Look: Codable {
    var yaw: Double
    var pitch: Double
    var eyeX: Double?
    var eyeY: Double?

    /// The middle of several, so that one bad image does not count.
    static func middle(_ looks: [Look]) -> Look {
        let xs = looks.compactMap(\.eyeX), ys = looks.compactMap(\.eyeY)
        let areEyesSeen = xs.count * 2 >= looks.count && ys.count * 2 >= looks.count
        return Look(
            yaw: median(looks.map(\.yaw)), pitch: median(looks.map(\.pitch)),
            eyeX: areEyesSeen ? median(xs) : nil, eyeY: areEyesSeen ? median(ys) : nil)
    }
}

/// Leaves out blinks. While the lids close, the pupils seem to drop far below any screen, and need a moment to come back.
struct BlinkFilter {
    private var blinkedAt = -Double.infinity
    mutating func isBlinking(_ look: Look, at time: Double) -> Bool {
        if let eyeY = look.eyeY, eyeY < 0.06 { blinkedAt = time }
        return time - blinkedAt < 0.2
    }
}

/// How the user looked at one place. `x` and `y` are shares of the screen from its top left corner.
struct Spot: Codable { var screen: Int; var x: Double; var y: Double; var look: Look }

/// A place on a screen, as shares from its top left corner. They can be a little outside it.
struct Gaze: Equatable { var screen: Int; var x: Double; var y: Double }

/// Knows how the user looks at each part of each screen.
struct GazeModel: Codable {
    var spots: [Spot] = []

    var screens: Set<Int> { Set(spots.map(\.screen)) }

    /// Sideways, head and eyes add up: half a turn of each looks as far as a whole turn of one. The numbers come from
    /// the owner's first 80 looks. How far the head tilts is left out, because the camera hardly sees it. The height of
    /// the pupils does tell a low screen from the one above it.
    private static func across(_ look: Look) -> Double { look.yaw + 3 * (look.eyeX ?? 0) }
    private static func down(_ look: Look) -> Double? { look.eyeY.map { -12 * $0 } }

    private func middle(_ spots: [Spot]) -> (across: Double, down: Double) {
        let downs = spots.compactMap { Self.down($0.look) }
        return (
            spots.reduce(0) { $0 + Self.across($1.look) } / Double(max(spots.count, 1)),
            downs.reduce(0, +) / Double(max(downs.count, 1)))
    }
    private func distance(_ look: Look, _ screen: Int) -> Double {
        let own = spots.filter { $0.screen == screen }
        let middle = middle(own), across = Self.across(look)
        let sides = [own.filter { $0.x < 0.5 }, own.filter { $0.x > 0.5 }].filter { !$0.isEmpty }.map { self.middle($0).across }
        // From the nearest edge of what was learned, not from the middle: screens are not all equally wide to look at.
        // The middle only decides where two screens overlap.
        let outside = max(0, across - (sides.max() ?? middle.across), (sides.min() ?? middle.across) - across)
        return hypot(
            outside + 0.1 * abs(across - middle.across), Self.down(look).map { $0 - middle.down } ?? 0)
    }

    /// `current` keeps its place until another screen is clearly nearer.
    func gaze(_ look: Look, current: Int? = nil) -> Gaze? {
        guard var screen = screens.min(by: { distance(look, $0) < distance(look, $1) }) else { return nil }
        if let current, current != screen, screens.contains(current),
           distance(look, screen) >= 0.75 * distance(look, current) { screen = current }
        let own = spots.filter { $0.screen == screen }
        /// Where the value lies between those for the two sides.
        func share(_ value: Double?, _ side: (Spot) -> Double, _ of: ([Spot]) -> Double) -> Double {
            let low = own.filter { side($0) < 0.5 }, high = own.filter { side($0) > 0.5 }
            guard let value, !low.isEmpty, !high.isEmpty else { return 0.5 }
            let a = of(low), b = of(high)
            guard abs(b - a) > 0.02 else { return 0.5 }
            let from = side(low[0]), to = side(high[0])
            return min(max(from + (value - a) / (b - a) * (to - from), -0.2), 1.2)
        }
        return Gaze(
            screen: screen, x: share(Self.across(look), \.x) { middle($0).across },
            y: share(Self.down(look), \.y) { middle($0).down })
    }
}

/// The part of a screen a card goes to. It changes only once the look is well past the middle.
struct Part: Equatable {
    var isRight = false
    var isLow = false
    mutating func follow(_ gaze: Gaze) {
        if gaze.x > (isRight ? 0.42 : 0.58) { isRight = true } else if gaze.x < 0.42 { isRight = false }
        if gaze.y > (isLow ? 0.42 : 0.58) { isLow = true } else if gaze.y < 0.42 { isLow = false }
    }
}

struct Point3: Codable { var x: Double; var y: Double; var confidence: Double }

/// A hand's points by name, the same names as in Fling's recordings.
typealias HandPoints = [String: Point3]

/// Holding or not, from the distance between the thumb and the index finger. If the middle finger is on the thumb too,
/// it is a pinch with two fingers.
struct PinchSwitch {
    private(set) var isHeld = false
    /// Once the middle finger has joined in, it stays so until the fingers let go: they never open all at once.
    private(set) var isWithTwo = false
    /// Clearly held in the latest image, not about to let go or out of sight.
    private(set) var isSteady = false
    private var since: Double?
    private var joined: Double?
    private var measured = -Double.infinity

    mutating func update(_ hand: HandPoints?, aspect: Double, at time: Double) {
        isSteady = false
        guard let hand, let gap = Self.gap("thumbTip", "indexTip", hand, aspect) else {
            // A hand that drops out of sight has let go.
            if isHeld, time - measured > 0.5 { self = PinchSwitch() }
            return
        }
        measured = time
        let isMiddleOn = (Self.gap("thumbTip", "middleTip", hand, aspect) ?? 1) < 0.32
        let want = isHeld
            ? gap <= (isWithTwo ? 0.5 : 0.45)
            : gap < (isMiddleOn ? 0.32 : 0.25) && Self.extendedFingers(hand, aspect) >= 2
        if want != isHeld {
            let start = since ?? time
            since = start
            if time - start >= 0.12 {
                isHeld = want
                since = nil
                joined = nil
                isWithTwo = want && isMiddleOn
            }
        } else {
            since = nil
            isSteady = isHeld
        }
        // In a hand that closes to a fist, the middle finger gets to the thumb too.
        guard isHeld, isSteady, isMiddleOn, Self.extendedFingers(hand, aspect, of: ["ring", "little"]) >= 1 else { return joined = nil }
        let start = joined ?? time
        joined = start
        if time - start >= 0.12 { isWithTwo = true }
    }

    private static func distance(_ h: HandPoints, _ a: String, _ b: String, _ aspect: Double) -> Double? {
        guard let p = h[a], let q = h[b], p.confidence >= 0.3, q.confidence >= 0.3 else { return nil }
        return hypot((p.x - q.x) * aspect, p.y - q.y)
    }
    /// In hand sizes.
    private static func gap(_ a: String, _ b: String, _ h: HandPoints, _ aspect: Double) -> Double? {
        let sizes = ["middleKnuckle", "indexKnuckle", "littleKnuckle"].compactMap { distance(h, "wrist", $0, aspect) }
            + [distance(h, "indexKnuckle", "littleKnuckle", aspect).map { $0 * 1.25 }].compactMap { $0 }
        guard let size = sizes.max(), size > 0.01, let gap = distance(h, a, b, aspect) else { return nil }
        return gap / size
    }
    private static func extendedFingers(
        _ h: HandPoints, _ aspect: Double, of fingers: [String] = ["middle", "ring", "little"]
    ) -> Int {
        fingers.filter { finger in
            guard let tip = distance(h, "wrist", finger + "Tip", aspect),
                  let knuckle = distance(h, "wrist", finger + "Knuckle", aspect), knuckle > 0 else { return false }
            return tip / knuckle >= 1.3
        }.count
    }
}

func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
