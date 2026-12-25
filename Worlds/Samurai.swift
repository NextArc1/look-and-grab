import AppKit
import MetalKit

// Ink that comes alive. Everything is painted once from thousands of brush strokes, each with the moment it was laid,
// so that the shader can paint any scene again in the right order.

/// One stroke of a brush, or one slice of a hill.
private struct SamuraiStroke {
    /// Four points of a curve, in pixels, y up.
    var a = SIMD4<Float>(), b = SIMD4<Float>()
    /// Half its width at the start, the middle and the end, and what it is: 0 a stroke, 1 a slice of a hill, 2 a drop.
    var c = SIMD4<Float>()
    /// How much ink, how dry, how much of it is a soft wash, and a number of its own.
    var d = SIMD4<Float>()
    /// When it begins and ends, from 0 to 1, how far back it is, and how much it hides.
    var e = SIMD4<Float>()
}

private func length(_ v: SIMD2<Float>) -> Float { (v.x * v.x + v.y * v.y).squareRoot() }

/// Remembers strokes for one sheet.
private struct SamuraiBrush {
    var hills: [SamuraiStroke] = [], strokes: [SamuraiStroke] = []
    /// Sheets that go around in a circle repeat after this many pixels.
    var around: Float = 0
    private var state: UInt64
    init(_ seed: UInt64, around: Float = 0) { (state, self.around) = (seed &* 2685821657736338717 | 1, around) }
    mutating func any() -> Float { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return Float(state >> 40) / 16777216 }
    mutating func any(_ low: Float, _ high: Float) -> Float { low + (high - low) * any() }

    mutating func line(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ p3: SIMD2<Float>, _ w: SIMD3<Float>, ink: Float, dry: Float = 0.3, wash: Float = 0, at t: Float, to: Float? = nil, z: Float = 0.5, hides: Float = 0) {
        var one = SamuraiStroke(a: SIMD4(p0.x, p0.y, p1.x, p1.y), b: SIMD4(p2.x, p2.y, p3.x, p3.y), c: SIMD4(w.x, w.y, w.z, 0), d: SIMD4(ink, dry, wash, any() * 50), e: SIMD4(t, to ?? min(t + 0.02, 1), z, hides))
        strokes.append(one)
        guard around > 0 else { return }
        let low = min(p0.x, p1.x, p2.x, p3.x) - 80, high = max(p0.x, p1.x, p2.x, p3.x) + 80, move: Float = low < 0 ? around : high > around ? -around : 0
        guard move != 0 else { return }
        one.a += SIMD4(move, 0, move, 0)
        one.b += SIMD4(move, 0, move, 0)
        strokes.append(one)
    }
    /// From one point to another, bent a little to its side.
    mutating func dash(_ from: SIMD2<Float>, _ to: SIMD2<Float>, bend: Float = 0, _ w: SIMD3<Float>, ink: Float, dry: Float = 0.3, wash: Float = 0, at t: Float, to end: Float? = nil, z: Float = 0.5, hides: Float = 0) {
        let d = to - from, side = SIMD2(-d.y, d.x) * bend
        line(from, from + d * 0.33 + side, from + d * 0.67 + side, to, w, ink: ink, dry: dry, wash: wash, at: t, to: end, z: z, hides: hides)
    }

    // MARK: Hills

    struct Hill { var x: Float, high: Float, half: Float, sharp: Float, rough: Float, steps: Float, seed: Float
        func top(_ at: Float) -> Float {
            let s = (at - x) / half
            guard abs(s) < 1 else { return 0 }
            func wave(_ f: Float, _ k: Float) -> Float { let v = sin(s * f + seed * k); return v * abs(v) }
            var body = pow(1 - abs(s), sharp)
            body += rough * sqrt(body) * (wave(5, 3) * 0.16 + wave(11, 7) * 0.09 + wave(23, 5) * 0.05 + wave(47, 11) * 0.022 + sin(s * 131 + seed) * 0.008)
            // Ledges, as rock breaks.
            let k = body * steps, f = k - floor(k), ledge = (floor(k) + f * f * f * (f * (f * 6 - 15) + 10)) / max(steps, 1)
            body = steps > 0 ? body * 0.45 + ledge * 0.55 : body
            return high * max(body, 0) * min((1 - abs(s)) * 9, 1)
        }
    }
    /// `lines`: how much rock is drawn on it. `ink`: of the lines, `wash`: of the soft tone at its top.
    mutating func hill(_ hill: Hill, z: Float, ink: Float, wash: Float, depth: Float, lines: Int, thick: Float, at t: Float) {
        let slice: Float = 6
        var x = hill.x - hill.half
        while x < hill.x + hill.half {
            let y0 = hill.top(x), y1 = hill.top(x + slice)
            for move in [0, around, -around] where around > 0 && (x + move + slice > 0 && x + move < around) || move == 0 {
                hills.append(SamuraiStroke(a: SIMD4(x + move, y0, x + slice + move, y1), b: SIMD4(-4, 0, 0, 0), c: SIMD4(0, 0, 0, 1), d: SIMD4(wash, depth, 1, hill.seed),
                                           e: SIMD4(t + 0.25 * abs(x - hill.x) / hill.half, t + 0.3, z, 1)))
            }
            x += slice
        }
        func at(_ x: Float) -> SIMD2<Float> { SIMD2(x, hill.top(x)) }
        // The ridge: a brush that presses, lifts, and leaves gaps.
        x = hill.x - hill.half * 0.96
        while x < hill.x + hill.half * 0.95 {
            let long = any(26, 110), shade: Float = x > hill.x ? 1 : 0.7
            if any() < 0.86 {
                let w = thick * any(0.5, 1.5) * shade
                line(at(x), at(x + long * 0.33), at(x + long * 0.66), at(x + long), SIMD3(w * 0.4, w, w * 0.25), ink: ink * any(0.6, 1), dry: any(0.1, 0.5), at: t + 0.2 * abs(x - hill.x) / hill.half, z: z)
                if any() < 0.35 { line(at(x) - SIMD2(0, 5), at(x + long * 0.3) - SIMD2(0, 9), at(x + long * 0.6) - SIMD2(0, 10), at(x + long * 0.9) - SIMD2(0, 7), SIMD3(1, thick * 2.6, 1), ink: ink * 0.4, dry: 0.65, at: t + 0.1, z: z) }
            }
            x += long * any(0.7, 1.05)
        }
        // Folds of the rock: strokes side by side that run down from the ridge, darker on the side away from the light.
        for _ in 0..<lines {
            let s = any(-0.92, 0.92), sx = hill.x + s * hill.half, down = pow(any(), 1.7) * 0.72, top = hill.top(sx)
            guard top > 30 else { continue }
            let fold = sin(s * 9 + hill.seed * 3 + down * 3), side: Float = fold > 0 ? 1 : -1, dark = side > 0 ? any(0.55, 1) : any(0.15, 0.5)
            let count = side > 0 ? Int(any(4, 9)) : Int(any(2, 4)), long = any(24, 78) * (1 - down * 0.4), lean = side * any(0.18, 0.75) + s * 0.35
            for k in 0..<count {
                let from = SIMD2(sx + Float(k) * any(4, 8) * side, top * (1 - down) - Float(k) * any(1, 7) - 3)
                guard from.y < hill.top(from.x) - 2, from.y > 8 else { continue }
                let to = from + SIMD2(lean, -1) * long * any(0.7, 1.2)
                dash(from, to, bend: any(-0.12, 0.12), SIMD3(thick * any(0.35, 0.8), thick * any(0.25, 0.6), 0.3), ink: ink * dark * (1 - down * 0.75), dry: any(0.25, 0.75), at: min(t + 0.12 + down * 0.4 + any() * 0.12, 0.95), z: z)
            }
        }
        // Moss, and trees that are only a few touches.
        for _ in 0..<(lines / 3) {
            let sx = hill.x + any(-0.85, 0.85) * hill.half, y = hill.top(sx) * (any() < 0.6 ? 1 : 1 - pow(any(), 2) * 0.5)
            guard y > 30 else { continue }
            for _ in 0..<Int(any(2, 7)) {
                let p = SIMD2(sx + any(-13, 13), y + any(-7, 5)), w = thick * any(0.6, 1.5)
                dash(p, p + SIMD2(any(2, 7), any(-3, 3)), SIMD3(w * 0.5, w, w * 0.3), ink: ink * any(0.5, 1), dry: 0.15, at: min(t + 0.4 + any() * 0.2, 0.97), z: z)
            }
            if any() < 0.5, sin(sx * 0.013 + hill.seed * 7) + 0.6 * sin(sx * 0.037 + hill.seed) > 0.55 {
                let base = SIMD2(sx, hill.top(sx) - 3), high = any(12, 40)
                dash(base, base + SIMD2(any(-3, 3), high), SIMD3(1.2, 0.9, 0.4) * thick * 0.5, ink: ink, dry: 0.2, at: min(t + 0.42, 0.97), z: z)
                for k in 0..<5 { let y = high * (0.35 + 0.15 * Float(k)), w = high * 0.42 * (1.1 - Float(k) * 0.17); dash(base + SIMD2(-w, y), base + SIMD2(w, y + any(-2, 2)), bend: 0.1, SIMD3(0.5, 1.7, 0.4) * thick * 0.55, ink: ink * any(0.6, 1), dry: 0.35, at: min(t + 0.44, 0.98), z: z) }
            }
        }
    }

    // MARK: Plants

    mutating func reeds(_ width: Float, count: Int, plumes: Int, high: ClosedRange<Float>) {
        for _ in 0..<count {
            let x = any(0, width), y = any(high.lowerBound, high.upperBound) * (0.55 + 0.45 * any()), lean = any(-0.12, 0.55) * y, w = any(1.3, 4.6), t = any() * 0.6
            // Some blades break over near their tip.
            let falls: Float = any() < 0.3 ? 0.55 : 1
            line(SIMD2(x, -8), SIMD2(x + lean * 0.12, y * 0.4), SIMD2(x + lean * 0.5, y * 0.86), SIMD2(x + lean * 1.25, y * falls), SIMD3(w * 0.8, w, 0.3), ink: any(0.3, 1), dry: any(0.05, 0.6), at: t, to: t + 0.3)
        }
        for _ in 0..<plumes {
            let x = any(0, width), y = high.upperBound * any(0.72, 1.16), lean = any(0.10, 0.30) * y, t = any(0.2, 0.6), ink = any(0.45, 0.9), tip = SIMD2(x + lean, y)
            line(SIMD2(x, -8), SIMD2(x + lean * 0.1, y * 0.4), SIMD2(x + lean * 0.4, y * 0.75), tip, SIMD3(2.2, 1.6, 0.9), ink: ink, dry: 0.2, at: t, to: t + 0.2)
            for k in 0..<34 {
                let f = Float(k) / 34, from = tip + SIMD2(-lean * 0.3 * f, -y * 0.17 * f), long = any(26, 58) * (0.5 + f * 0.6)
                dash(from, from + SIMD2(long * any(0.75, 1.1), long * any(-0.65, 0.25) - f * 8), bend: any(-0.25, -0.05), SIMD3(0.8, any(0.8, 1.9), 0.3), ink: ink * any(0.35, 0.8), dry: any(0.3, 0.7), at: t + 0.2 + any() * 0.1)
            }
        }
    }
    /// On a sheet of 1024 x 1024.
    mutating func pine(lean: Float, high: Float, boughs: Int, needles: Int, dark: Float) {
        let foot = SIMD2<Float>(512 - lean * 0.4, 0), top = SIMD2<Float>(512 + lean * 0.6, high)
        let p1 = foot + SIMD2(lean * 0.9, high * 0.33), p2 = top - SIMD2(lean * 0.75, high * 0.36)
        func trunk(_ s: Float) -> SIMD2<Float> { let k = 1 - s; return foot * (k * k * k) + p1 * (3 * k * k * s) + p2 * (3 * k * s * s) + top * (s * s * s) }
        line(foot, p1, p2, top, SIMD3(19, 11, 3), ink: 0.5 * dark, dry: 0.35, wash: 0.5, at: 0, to: 0.2, hides: 0.8)
        for _ in 0..<46 {
            let s = any(0, 0.85), p = trunk(s), w = 17 * (1 - s)
            dash(p + SIMD2(any(-w, w), 0), trunk(min(s + any(0.03, 0.09), 1)) + SIMD2(any(-w, w) * 0.8, 0), bend: any(-0.2, 0.2), SIMD3(1, any(1.2, 3.6), 0.6), ink: any(0.5, 1) * dark, dry: 0.45, at: 0.05 + s * 0.15)
        }
        for i in 0..<boughs {
            let s = 0.30 + 0.70 * pow(Float(i) / Float(boughs - 1), 0.85), from = trunk(s), side: Float = any() < 0.5 ? 1 : -1, reach = side * any(70, 300) * (1.2 - s * 0.95), t = 0.15 + s * 0.35, own = any(0.3, 1.0)
            let to = from + SIMD2(reach, any(-70, 60) + 40 * s), mid = from + SIMD2(reach * 0.5, any(-50, 30))
            line(from, from + (mid - from) * 0.6, mid, to, SIMD3(6.5 * (1.2 - s), 3.6, 1.2), ink: 0.85 * dark * own, dry: 0.35, at: t, to: t + 0.05)
            let pads = max(3, Int(abs(reach) / 26))
            for k in 0..<pads {
                let f = (Float(k) + any(0.3, 1.0)) / Float(pads), p = from + (mid - from) * min(f * 2, 1) + (to - mid) * max(f * 2 - 1, 0) + SIMD2(any(-26, 26), any(-14, 34)), t = t + 0.08 + f * 0.12, tone = own * any(0.45, 1.1) * dark, size = any(0.6, 1.3)
                dash(p + SIMD2(-40, 6) * size, p + SIMD2(40, 16) * size, bend: 0.2, SIMD3(3, 26 * size, 3), ink: 0.26 * tone, dry: 0.3, wash: 1, at: t, hides: 0.25)
                for _ in 0..<needles {
                    // Quick and rough, mostly upward, like grass.
                    let spread = any(-1, 1), angle: Float = 1.57 - spread * abs(spread) * 1.25 + side * 0.12, long = any(24, 78) * size, root = p + SIMD2(spread * 34 * size, any(-14, 10))
                    dash(root, root + SIMD2(cos(angle), sin(angle)) * long, bend: any(-0.14, 0.14), SIMD3(any(0.9, 2.2), any(0.8, 1.9), 0.3), ink: min(1, tone * any(0.45, 1.1)), dry: any(0.1, 0.6), at: min(t + any() * 0.16, 0.98))
                }
            }
        }
    }
    mutating func bamboo() {
        for (x, w, ink, lean, order) in [(372, 15, 0.42, -60, 0), (622, 20, 0.62, 66, 1), (505, 25, 0.95, 22, 2)] as [(Float, Float, Float, Float, Int)] {
            var y: Float = -40, part = 0, long: Float = 118
            func at(_ y: Float) -> SIMD2<Float> { SIMD2(x + lean * (y / 1000) * (y / 1000), y) }
            while y < 1060 {
                let t = Float(order) * 0.12 + 0.28 * y / 1000
                line(at(y + 5), at(y + long * 0.35), at(y + long * 0.7), at(y + long - 5), SIMD3(w * 1.05, w * 0.86, w * 1.08), ink: ink * any(0.75, 0.95), dry: any(0.3, 0.55), wash: 0.45, at: t, to: t + 0.05, hides: 0.9)
                line(at(y + long) + SIMD2(-w * 1.2, 2), at(y + long) + SIMD2(-w * 0.4, -5), at(y + long) + SIMD2(w * 0.4, -5), at(y + long) + SIMD2(w * 1.25, 3), SIMD3(1.5, 3.2, 1.5), ink: ink, dry: 0.1, at: t + 0.05)
                if part > 2 {
                    let side: Float = part % 2 == 0 ? 1 : -1, from = at(y + long), to = from + SIMD2(side * any(90, 175), any(40, 130))
                    line(from, from + (to - from) * 0.4 + SIMD2(0, 30), to + SIMD2(-side * 40, 10), to, SIMD3(4, 2.4, 1), ink: ink, dry: 0.3, at: 0.45 + 0.01 * Float(part))
                    for k in 0..<9 {
                        let root = from + (to - from) * (0.35 + 0.65 * Float(k) / 8)
                        for _ in 0..<3 {
                            let angle = side * any(-1.35, 0.1) - (side < 0 ? .pi : 0), size = any(66, 122)
                            dash(root, root + SIMD2(cos(angle), sin(angle) * 0.95 - 0.12) * size, bend: any(-0.08, 0.08), SIMD3(1.5, any(7, 12), 0.3), ink: ink * any(0.55, 1), dry: any(0, 0.45), at: 0.55 + any() * 0.4)
                        }
                    }
                }
                y += long; long *= 1.045; part += 1
            }
        }
    }
    /// More bamboo, each stem with its own height. A stem that ends in the picture gets thin and has its leaves at the top.
    mutating func bamboo(_ stems: [(x: Float, w: Float, ink: Float, lean: Float, high: Float)], first: Int, long start: Float, leaf: ClosedRange<Float>, every: Int) {
        for (order, stem) in stems.enumerated() {
            var y: Float = -40, part = 0, long = start * any(0.9, 1.1)
            func at(_ y: Float) -> SIMD2<Float> { SIMD2(stem.x + stem.lean * (y / 1000) * (y / 1000), y) }
            while y < min(stem.high, 1060) {
                let t = Float(order) / Float(stems.count) * 0.3 + 0.28 * y / 1000, w = stem.w * (stem.high > 1060 ? 1 : max(0.16, 1 - pow(max(y, 0) / stem.high, 2.2)))
                line(at(y + 4), at(y + long * 0.35), at(y + long * 0.7), at(y + long - 4), SIMD3(w * 1.05, w * 0.86, w * 1.05), ink: stem.ink * any(0.72, 0.95), dry: any(0.3, 0.6), wash: w > 18 ? 0.12 : 0.45, at: t, to: t + 0.05, hides: 0.9)
                line(at(y + long) + SIMD2(-w * 1.2, 2), at(y + long) + SIMD2(-w * 0.4, -w * 0.2), at(y + long) + SIMD2(w * 0.4, -w * 0.2), at(y + long) + SIMD2(w * 1.25, 3), SIMD3(1.2, max(1.4, w * 0.13), 1.2), ink: stem.ink, dry: 0.1, at: t + 0.05)
                if part >= first, (part + order) % every == 0 || y + long * 2 > stem.high {
                    let side: Float = any() < 0.5 ? 1 : -1, from = at(y + long), reach = leaf.upperBound, to = from + SIMD2(side * any(0.7, 1.5) * reach, any(0.1, 1) * reach)
                    line(from, from + (to - from) * 0.4 + SIMD2(0, reach * 0.25), to + SIMD2(-side * reach * 0.3, reach * 0.1), to, SIMD3(max(1.4, w * 0.16), 1.8, 0.8), ink: stem.ink, dry: 0.3, at: 0.45 + 0.01 * Float(min(part, 20)))
                    for k in 0..<7 {
                        let root = from + (to - from) * (0.25 + 0.75 * Float(k) / 6)
                        for _ in 0..<3 {
                            let angle = side * any(-1.45, 0.25) - (side < 0 ? .pi : 0), size = any(leaf.lowerBound, leaf.upperBound)
                            dash(root, root + SIMD2(cos(angle), sin(angle) * 0.95 - 0.12) * size, bend: any(-0.1, 0.1), SIMD3(1, size * any(0.07, 0.115), 0.3), ink: stem.ink * any(0.5, 1), dry: any(0, 0.5), at: 0.55 + any() * 0.4)
                        }
                    }
                }
                y += long; long *= 1.04; part += 1
            }
        }
    }
    /// One blossom of five petals; soft ink becomes red in the shader.
    mutating func blossom(_ c: SIMD2<Float>, _ size: Float, _ ink: ClosedRange<Float>) {
        let start = any(0, 6.28), t = min(0.6 + any() * 0.3, 0.95)
        for k in 0..<5 { let a = start + Float(k) * 1.2566, d = SIMD2(cos(a), sin(a) * 0.85); dash(c + d * size * 0.25, c + d * size * 1.25, SIMD3(size * 0.3, size * 0.58, size * 0.42), ink: any(ink.lowerBound, ink.upperBound), dry: 0.1, wash: 1, at: t) }
        for k in 0..<5 { let a = start + Float(k), d = SIMD2(cos(a), sin(a)); dash(c, c + d * size * 0.7, SIMD3(0.6, 0.6, 1.2), ink: 0.8, dry: 0, at: 0.96) }
    }
    /// An old plum tree that stands on the ground: a bent trunk, bare twigs, few blossoms.
    mutating func plum() {
        func grow(_ from: SIMD2<Float>, _ angle: Float, _ long: Float, _ w: Float, _ level: Int) {
            let turn = any(0.25, 0.7) * (any() < 0.5 ? -1 : 1), to = from + SIMD2(cos(angle), sin(angle)) * long, mid = from + SIMD2(cos(angle + turn), sin(angle + turn)) * long * 0.5, t = Float(level) * 0.1
            line(from, mid, mid + (to - mid) * 0.4, to, SIMD3(w, w * 0.78, w * 0.62), ink: any(0.8, 1), dry: any(0.35, 0.62), at: t, to: t + 0.08, hides: 0.85)
            if level >= 2 { for _ in 0..<4 where any() < 0.62 { blossom(from + (to - from) * any(0.15, 1.05) + SIMD2(any(-12, 12), any(-10, 12)), any(9, 17), 0.45...0.95) } }
            guard level < 5 else { return }
            // Twigs always want to go up again.
            let up = angle + (1.5 - angle) * 0.18
            grow(to, up + any(-0.5, 0.5), long * any(0.68, 0.86), w * 0.62, level + 1)
            grow(to, up + (any() < 0.5 ? -1 : 1) * any(0.6, 1.1), long * any(0.55, 0.8), w * 0.45, level + 1)
        }
        let foot = P(560, -20), knee = P(430, 210), neck = P(520, 380)
        line(foot, P(570, 90), P(410, 130), knee, SIMD3(50, 36, 30), ink: 0.95, dry: 0.5, at: 0, to: 0.06, hides: 0.95)
        line(knee, P(440, 270), P(530, 300), neck, SIMD3(31, 26, 22), ink: 1, dry: 0.5, at: 0.06, to: 0.1, hides: 0.95)
        for _ in 0..<26 { let y = any(0, 200), x = 565 - 125 * y / 200; dash(P(x + any(-34, 30), y), P(x + any(-40, 24), y + any(20, 60)), bend: 0.2, SIMD3(1, 3, 1), ink: 1, dry: 0.4, at: 0.08) }
        grow(knee, 2.45, 135, 17, 1)
        grow(neck, 0.85, 150, 18, 1)
        grow(neck, 1.75, 150, 16, 1)
    }
    /// The hanging twigs of a cherry tree whose boughs are above the picture.
    mutating func weeping() {
        for n in 0..<17 {
            let x = 90 + 840 * (Float(n) + any(0, 0.9)) / 17, long = any(260, 860) * (0.55 + 0.45 * sin(x / 1024 * 3.1)), sway = any(-46, 70)
            let p0 = P(x, 1044), p1 = P(x + sway * 1.5, 1044 - long * 0.3), p2 = P(x + sway, 1044 - long * 0.7), p3 = P(x + sway * 0.7, 1044 - long), t = any(0, 0.3), dark = any(0.45, 1)
            line(p0, p1, p2, p3, SIMD3(any(4, 7), 2.6, 0.7), ink: dark, dry: 0.4, at: t, to: t + 0.2, hides: 0.3)
            var s: Float = 0.12
            while s < 1 {
                let k = 1 - s, c = p0 * (k * k * k) + p1 * (3 * k * k * s) + p2 * (3 * k * s * s) + p3 * (s * s * s)
                blossom(c + P(any(-13, 13), any(-6, 6)), any(6, 14) * (1.1 - 0.45 * s), (0.3 * dark)...(0.95 * dark))
                s += any(12, 46) / long
            }
        }
    }
    /// A bare branch from the left; what is soft in it are blossoms.
    mutating func branch() {
        func grow(_ from: SIMD2<Float>, _ angle: Float, _ long: Float, _ w: Float, _ level: Int, _ t: Float) {
            let turn = any(-0.5, 0.5), to = from + SIMD2(cos(angle), sin(angle)) * long, mid = from + SIMD2(cos(angle + turn), sin(angle + turn)) * long * 0.5
            line(from, mid, mid + (to - mid) * 0.4, to, SIMD3(w, w * 0.72, w * 0.55), ink: any(0.75, 1), dry: any(0.35, 0.6), at: t, to: t + 0.08, hides: 0.8)
            if level >= 2 { for _ in 0..<(level > 2 ? 3 : 2) where any() < 0.75 {
                let c = from + (to - from) * any(0.2, 1) + SIMD2(any(-16, 16), any(-12, 14)), size = any(13, 25), start = any(0, 6.28)
                for k in 0..<5 { let a = start + Float(k) * 1.2566, d = SIMD2(cos(a), sin(a) * 0.85); dash(c + d * size * 0.25, c + d * size * 1.25, SIMD3(size * 0.3, size * 0.58, size * 0.42), ink: any(0.5, 0.95), dry: 0.1, wash: 1, at: min(0.6 + any() * 0.3, 0.95)) }
                for k in 0..<6 { let a = start + Float(k), d = SIMD2(cos(a), sin(a)); dash(c, c + d * size * 0.75, SIMD3(0.7, 0.6, 1.4), ink: 0.8, dry: 0, at: 0.96) }
            } }
            guard level < 4 else { return }
            grow(to, angle + any(-0.35, 0.3), long * any(0.72, 0.9), w * 0.62, level + 1, t + 0.09)
            grow(to, angle + (any() < 0.5 ? -1 : 1) * any(0.5, 1.05), long * any(0.5, 0.8), w * 0.42, level + 1, t + 0.1)
            if any() < 0.6 { grow(from + (to - from) * 0.5, angle + (any() < 0.5 ? 1 : -1) * any(0.6, 1.2), long * any(0.45, 0.7), w * 0.36, level + 1, t + 0.1) }
        }
        grow(SIMD2(-30, 470), 0.42, 235, 25, 0, 0)
    }

    // MARK: People and birds

    typealias P = SIMD2<Float>
    /// Cloth from many strokes that lie side by side between two curves, each running dry on its way to the hem.
    mutating func cloth(_ a: [P], _ b: [P], _ count: Int, wide: Float, ink: ClosedRange<Float>, dry: Float, at t: Float, hem: Float = 24, dark: Float = 0) {
        for k in 0..<count {
            let f = Float(k) / Float(count - 1), g = f + any(-0.5, 0.5) / Float(count), fold = 0.5 + 0.5 * sin(f * 13 + dark * 5 + sin(f * 29) * 0.8)
            func at(_ i: Int) -> P { a[i] + (b[i] - a[i]) * (i == 0 ? f : g) }
            let end = at(3) + (at(3) - at(2)) * any(-hem, hem) / 160
            line(at(0), at(1), at(2), end, SIMD3(wide * 0.8, wide * any(0.8, 1.2), wide * any(0.35, 0.8)), ink: ink.lowerBound + (ink.upperBound - ink.lowerBound) * min(1, fold * 0.75 + any(0, 0.3)), dry: dry * any(0.6, 1.25), at: t + 0.12 * f, to: t + 0.12 * f + 0.1, hides: 1)
        }
        // The deepest folds once more, thin and black.
        for _ in 0..<(count / 3) {
            let f = any(0.05, 0.95), g = f + any(-0.05, 0.05)
            func at(_ i: Int) -> P { a[i] + (b[i] - a[i]) * (i == 0 ? f : g) }
            line(at(0), at(1), at(2), at(3), SIMD3(0.8, wide * any(0.10, 0.34), 0.4), ink: 1, dry: 0.5, at: t + 0.2 + any() * 0.1)
        }
    }
    /// A traveller with a wide straw hat and a long coat in the wind, a hand on the sword. Facing left, ready to draw.
    mutating func traveller() {
        // Feet: an ankle that comes out of the wide trousers, a sole that grips.
        for (x, toe) in [(388, 318), (728, 640)] as [(Float, Float)] {
            line(P(x + 6, 170), P(x + 6, 130), P(x + 4, 95), P(x, 62), SIMD3(24, 19, 17), ink: 1, dry: 0, at: 0.2, hides: 1)
            line(P(x + 18, 58), P(x - 8, 60), P(toe + 28, 54), P(toe, 47), SIMD3(13, 14, 6), ink: 1, dry: 0.05, at: 0.24, hides: 1)
        }
        // The end of the coat that the wind has taken.
        cloth([P(590, 610), P(690, 520), P(745, 400), P(812, 292)], [P(588, 705), P(740, 668), P(850, 560), P(992, 540)], 34, wide: 8, ink: 0.42...0.98, dry: 0.72, at: 0.18, hem: 70)
        // The legs, wide apart, the front knee bent: first a wet body, then the dry folds over it.
        let legs: [([P], [P])] = [([P(520, 530), P(545, 400), P(580, 260), P(648, 118)], [P(652, 530), P(700, 410), P(745, 260), P(806, 100)]), ([P(446, 530), P(424, 430), P(340, 290), P(316, 108)], [P(596, 530), P(600, 400), P(500, 270), P(466, 98)])]
        for (n, leg) in legs.enumerated() {
            cloth(leg.0, leg.1, 18, wide: 14, ink: 0.76...0.88, dry: 0.06, at: 0.12, hem: 10, dark: Float(n))
            cloth(leg.0, leg.1, 17, wide: 6, ink: 0.4...1, dry: 0.62, at: 0.16, hem: 34, dark: Float(n) + 1)
        }
        // The body: the strokes begin at the neck and fall over the shoulders. Below the sash the coat opens.
        cloth([P(478, 734), P(396, 694), P(398, 600), P(440, 484)], [P(566, 734), P(672, 700), P(682, 600), P(642, 484)], 22, wide: 15, ink: 0.78...0.90, dry: 0.05, at: 0.28, hem: 6, dark: 2)
        cloth([P(478, 736), P(390, 696), P(392, 600), P(436, 478)], [P(566, 736), P(680, 702), P(690, 600), P(648, 478)], 18, wide: 6, ink: 0.4...1, dry: 0.6, at: 0.32, hem: 16, dark: 3)
        cloth([P(440, 510), P(420, 460), P(396, 410), P(376, 352)], [P(646, 510), P(680, 450), P(716, 390), P(768, 336)], 34, wide: 9, ink: 0.7...1, dry: 0.46, at: 0.36, hem: 40, dark: 4)
        line(P(438, 500), P(500, 486), P(580, 486), P(646, 502), SIMD3(9, 12, 9), ink: 1, dry: 0.1, at: 0.4, hides: 1)
        // The sword through the sash: scabbard, guard and grip.
        line(P(388, 524), P(540, 462), P(700, 372), P(862, 244), SIMD3(9, 9, 5), ink: 1, dry: 0.05, at: 0.6, to: 0.66, hides: 1)
        line(P(384, 526), P(352, 541), P(310, 560), P(250, 588), SIMD3(8, 7.5, 8.5), ink: 1, dry: 0.1, at: 0.66, to: 0.69, hides: 1)
        line(P(364, 508), P(371, 523), P(378, 540), P(385, 556), SIMD3(3, 5, 3), ink: 1, dry: 0, at: 0.69, hides: 1)
        // The arm: over the elbow and forward to the grip, the sleeve open under it. The other hand holds the scabbard.
        line(P(462, 690), P(392, 672), P(356, 632), P(338, 590), SIMD3(38, 36, 19), ink: 1, dry: 0.06, at: 0.42, hides: 1)
        cloth([P(384, 662), P(366, 620), P(368, 590), P(364, 566)], [P(470, 660), P(452, 590), P(430, 540), P(404, 494)], 20, wide: 9, ink: 0.8...1, dry: 0.28, at: 0.44, hem: 14, dark: 5)
        line(P(342, 600), P(332, 586), P(324, 574), P(318, 562), SIMD3(13, 12, 13), ink: 1, dry: 0, at: 0.67, hides: 1)
        line(P(336, 562), P(326, 557), P(314, 554), P(300, 562), SIMD3(14, 20, 13), ink: 1, dry: 0, at: 0.67, hides: 1)
        line(P(424, 520), P(412, 510), P(402, 506), P(394, 512), SIMD3(14, 16, 11), ink: 1, dry: 0, at: 0.67, hides: 1)
        // Neck, jaw and the head up into the hat: the face stays in its shade.
        cloth([P(478, 772), P(456, 760), P(478, 738), P(484, 704)], [P(562, 772), P(572, 756), P(556, 738), P(566, 704)], 14, wide: 7, ink: 1...1, dry: 0, at: 0.04, hem: 2)
        // The hat: its dark inside, the straw, the rim.
        line(P(300, 778), P(400, 766), P(610, 774), P(716, 794), SIMD3(4, 17, 4), ink: 1, dry: 0, at: 0, hides: 1)
        cloth([P(496, 890), P(420, 850), P(330, 806), P(262, 776)], [P(506, 890), P(590, 856), P(670, 822), P(752, 798)], 58, wide: 7, ink: 0.34...0.92, dry: 0.34, at: 0, hem: 5, dark: 4)
        line(P(258, 776), P(390, 752), P(620, 764), P(756, 799), SIMD3(2.5, 10, 2.5), ink: 1, dry: 0.08, at: 0.1, hides: 1)
        line(P(256, 778), P(340, 812), P(430, 860), P(500, 898), SIMD3(2, 4, 6), ink: 1, dry: 0.2, at: 0.1)
        line(P(756, 801), P(670, 826), P(580, 862), P(500, 898), SIMD3(2, 7, 6), ink: 1, dry: 0.3, at: 0.1)
    }
    /// A ferry on a river in the rain: the boatman at the pole, a passenger under a straw hat. It goes to the left.
    mutating func ferry() {
        // The pole, and the hull of three planks with a high bow.
        line(P(548, 806), P(628, 570), P(712, 322), P(786, 96), SIMD3(4, 5, 4.5), ink: 1, dry: 0.2, at: 0.3, to: 0.36, hides: 1)
        cloth([P(40, 276), P(230, 176), P(700, 164), P(990, 232)], [P(112, 170), P(270, 92), P(720, 92), P(944, 166)], 15, wide: 9, ink: 0.72...0.95, dry: 0.12, at: 0, hem: 4)
        cloth([P(36, 284), P(230, 184), P(700, 172), P(994, 240)], [P(96, 196), P(270, 120), P(720, 116), P(952, 184)], 9, wide: 6, ink: 0.5...1, dry: 0.55, at: 0.06, hem: 8, dark: 1)
        line(P(26, 292), P(230, 188), P(700, 176), P(1002, 246), SIMD3(5, 9, 6), ink: 1, dry: 0.15, at: 0.12, hides: 1)
        // A bent stick at the bow for the lantern.
        line(P(92, 236), P(66, 360), P(82, 462), P(150, 452), SIMD3(5, 4, 2.2), ink: 1, dry: 0.15, at: 0.2, hides: 1)
        line(P(150, 452), P(151, 446), P(150, 440), P(150, 430), SIMD3(1.5, 1.5, 1.5), ink: 1, dry: 0, at: 0.2, hides: 1)

        // The passenger sits, wrapped in a coat, the sword against the shoulder.
        line(P(496, 196), P(514, 320), P(530, 420), P(548, 556), SIMD3(7, 7, 7.5), ink: 1, dry: 0.08, at: 0.5, hides: 1)
        line(P(518, 462), P(530, 460), P(540, 458), P(552, 455), SIMD3(3, 4.5, 3), ink: 1, dry: 0, at: 0.5, hides: 1)
        cloth([P(374, 452), P(304, 392), P(296, 306), P(214, 184)], [P(430, 452), P(546, 424), P(530, 290), P(566, 182)], 26, wide: 13, ink: 0.8...0.92, dry: 0.05, at: 0.3, hem: 6)
        line(P(330, 270), P(286, 276), P(246, 250), P(222, 190), SIMD3(34, 34, 22), ink: 0.9, dry: 0.08, at: 0.32, hides: 1)
        cloth([P(374, 454), P(298, 394), P(288, 306), P(204, 182)], [P(430, 454), P(552, 426), P(538, 290), P(578, 180)], 24, wide: 6, ink: 0.4...1, dry: 0.6, at: 0.34, hem: 26, dark: 2)
        line(P(486, 330), P(500, 336), P(514, 340), P(530, 334), SIMD3(13, 16, 12), ink: 1, dry: 0, at: 0.52, hides: 1)
        cloth([P(374, 496), P(362, 478), P(376, 460), P(382, 430)], [P(428, 496), P(436, 478), P(424, 460), P(424, 430)], 10, wide: 7, ink: 1...1, dry: 0, at: 0.26, hem: 2)
        line(P(282, 482), P(350, 472), P(460, 476), P(520, 492), SIMD3(3, 13, 3), ink: 1, dry: 0, at: 0.22, hides: 1)
        cloth([P(392, 576), P(350, 545), P(300, 508), P(254, 480)], [P(400, 576), P(446, 550), P(500, 516), P(548, 492)], 40, wide: 6, ink: 0.36...0.95, dry: 0.34, at: 0.2, hem: 4, dark: 4)
        line(P(250, 480), P(330, 462), P(470, 468), P(552, 493), SIMD3(2, 8, 2), ink: 1, dry: 0.08, at: 0.24, hides: 1)

        // The boatman: bare legs braced against the push, straw over the shoulders, both hands on the pole.
        for (hip, knee, foot) in [(P(792, 330), P(728, 268), P(742, 192)), (P(838, 330), P(872, 262), P(884, 198))] {
            line(hip, hip + (knee - hip) * 0.7, knee, knee + (foot - knee) * 0.35, SIMD3(34, 27, 17), ink: 1, dry: 0.04, at: 0.6, hides: 1)
            line(knee + P(2, 6), knee + (foot - knee) * 0.3, knee + (foot - knee) * 0.7, foot, SIMD3(17, 15, 10), ink: 1, dry: 0, at: 0.62, hides: 1)
            line(foot + P(14, -2), foot + P(0, 0), foot + P(-18, -4), foot + P(-36, -8), SIMD3(8, 10, 5), ink: 1, dry: 0, at: 0.63, hides: 1)
        }
        line(P(780, 520), P(738, 520), P(704, 520), P(664, 492), SIMD3(24, 19, 11), ink: 1, dry: 0.03, at: 0.66, hides: 1)
        cloth([P(752, 566), P(702, 520), P(730, 410), P(742, 300)], [P(796, 566), P(880, 520), P(878, 410), P(892, 298)], 20, wide: 13, ink: 0.8...0.92, dry: 0.05, at: 0.56, hem: 8, dark: 1)
        cloth([P(750, 566), P(676, 516), P(704, 430), P(700, 356)], [P(798, 566), P(900, 520), P(916, 430), P(936, 348)], 44, wide: 5, ink: 0.6...1, dry: 0.62, at: 0.66, hem: 60, dark: 3)
        line(P(790, 470), P(752, 440), P(724, 412), P(692, 408), SIMD3(24, 18, 11), ink: 1, dry: 0.03, at: 0.7, hides: 1)
        line(P(676, 498), P(666, 494), P(656, 490), P(645, 496), SIMD3(12, 15, 10), ink: 1, dry: 0, at: 0.72, hides: 1)
        line(P(704, 412), P(694, 406), P(684, 402), P(673, 408), SIMD3(12, 15, 10), ink: 1, dry: 0, at: 0.72, hides: 1)
        cloth([P(742, 612), P(728, 594), P(744, 574), P(752, 540)], [P(796, 612), P(804, 594), P(792, 574), P(796, 540)], 10, wide: 7, ink: 1...1, dry: 0, at: 0.54, hem: 2)
        line(P(650, 592), P(720, 588), P(820, 600), P(876, 618), SIMD3(3, 13, 3), ink: 1, dry: 0, at: 0.5, hides: 1)
        cloth([P(754, 694), P(716, 660), P(668, 622), P(626, 588)], [P(762, 694), P(808, 670), P(858, 642), P(902, 622)], 40, wide: 6, ink: 0.36...0.95, dry: 0.34, at: 0.48, hem: 4, dark: 2)
        line(P(622, 588), P(700, 576), P(830, 588), P(906, 622), SIMD3(2, 8, 2), ink: 1, dry: 0.08, at: 0.52, hides: 1)
    }
    /// Close by: a hand on the sword, a moment before it is drawn. The hand is paper with an outline, all else is ink.
    mutating func grip() {
        let g = P(585, 480), u = P(-0.84, 0.543), n = P(0.543, 0.84)
        func at(_ along: Float, _ up: Float) -> P { g + u * along + n * up }
        // The coat, the sash, and the scabbard that goes into it.
        cloth([P(830, 1060), P(735, 700), P(716, 420), P(640, -30)], [P(1070, 1060), P(1070, 640), P(1070, 420), P(1070, -30)], 20, wide: 17, ink: 0.76...0.9, dry: 0.05, at: 0, hem: 6)
        cloth([P(825, 1060), P(728, 700), P(706, 420), P(620, -30)], [P(1070, 1060), P(1070, 640), P(1070, 420), P(1070, -30)], 26, wide: 8, ink: 0.4...1, dry: 0.6, at: 0.05, hem: 20, dark: 2)
        line(at(-14, 0), at(-180, 0), at(-360, -8), at(-560, -24), SIMD3(31, 30, 30), ink: 1, dry: 0.04, at: 0.3, hides: 1)
        // The grip, wound with cord: between the cords the ray skin shows. Then the end cap, the collar and the guard.
        for side in [Float(-1), 1] { line(at(250, 24 * side), at(310, 25 * side), at(380, 26 * side), at(446, 28 * side), SIMD3(5, 5, 6), ink: 1, dry: 0.1, at: 0.4, hides: 1) }
        line(at(250, 0), at(310, 0), at(380, 0), at(446, 0), SIMD3(27, 27, 29), ink: 0.10, dry: 0, at: 0.38, hides: 1)
        for j in 0..<5 {
            let a = 246 + Float(j) * 40
            for side in [Float(-1), 1] { line(at(a, -25 * side), at(a + 13, -9 * side), at(a + 27, 9 * side), at(a + 40, 25 * side), SIMD3(9, 7, 9), ink: 1, dry: 0.12, at: 0.42, hides: 1) }
        }
        line(at(446, 0), at(454, 0), at(462, 0), at(470, 0), SIMD3(33, 33, 28), ink: 1, dry: 0.05, at: 0.44, hides: 1)
        line(at(4, 0), at(14, 0), at(22, 0), at(32, 0), SIMD3(29, 29, 29), ink: 1, dry: 0, at: 0.36, hides: 1)
        line(at(-2, 96), at(2, 40), at(2, -40), at(-2, -96), SIMD3(9, 13, 9), ink: 1, dry: 0.06, at: 0.34, hides: 1)
        // The back of the hand and the wrist.
        line(at(136, 40), at(134, 120), at(112, 200), at(84, 300), SIMD3(100, 88, 60), ink: 0.05, dry: 0, at: 0.5, hides: 1)
        // Four fingers around the grip, from the guard to the little one.
        for i in 0..<4 {
            let c = 62 + Float(i) * 49, low: Float = [-66, -74, -70, -56][i], w: Float = [24, 25, 24, 21][i], top: Float = [56, 66, 62, 46][i]
            line(at(c, top + 30), at(c, 30), at(c, -20), at(c, low + 14), SIMD3(w, w, w * 0.8), ink: 0.05, dry: 0, at: 0.52, hides: 1)
            line(at(c - w, top), at(c - w - 3, -30), at(c - w * 0.8, low - 12), at(c, low - 8), SIMD3(3, 5, 4), ink: 1, dry: 0.15, at: 0.56, hides: 1)
            line(at(c, low - 8), at(c + w * 0.8, low - 12), at(c + w + 3, -30), at(c + w, top), SIMD3(4, 6, 2), ink: 1, dry: 0.15, at: 0.56, hides: 1)
            // The knuckle, and the fold at the joint.
            line(at(c - w * 0.8, top + 8), at(c - w * 0.4, top + 26), at(c + w * 0.4, top + 26), at(c + w * 0.8, top + 6), SIMD3(2, 5, 1.5), ink: 0.95, dry: 0.25, at: 0.6)
            line(at(c - w * 0.6, -14), at(c - 5, -8), at(c + 5, -8), at(c + w * 0.6, -14), SIMD3(1, 3, 1), ink: 0.8, dry: 0.3, at: 0.62)
        }
        // The thumb lies along the grip and pushes at the guard. The outline of the hand, its sinews.
        line(at(38, 92), at(22, 130), at(26, 170), at(44, 232), SIMD3(4, 7, 5), ink: 1, dry: 0.2, at: 0.58, hides: 1)
        line(at(236, 48), at(246, 110), at(216, 180), at(160, 286), SIMD3(4, 8, 5), ink: 1, dry: 0.2, at: 0.58, hides: 1)
        line(at(38, 92), at(30, 78), at(32, 64), at(40, 52), SIMD3(5, 5, 3), ink: 1, dry: 0.1, at: 0.58, hides: 1)
        for i in 1..<4 { let c = 62 + Float(i) * 49; line(at(c - 12, 106), at(c - 22, 140), at(c - 34, 170), at(c - 50, 206), SIMD3(0.8, 3, 0.6), ink: 0.55, dry: 0.5, at: 0.64) }
        // The sleeve, wide and open at the wrist.
        cloth([P(660, 1050), P(560, 990), P(506, 910), P(496, 762)], [P(1060, 960), P(960, 860), P(850, 780), P(748, 678)], 20, wide: 17, ink: 0.78...0.92, dry: 0.05, at: 0.2, hem: 6)
        cloth([P(650, 1050), P(548, 990), P(494, 910), P(482, 748)], [P(1060, 950), P(960, 850), P(850, 770), P(752, 662)], 34, wide: 8, ink: 0.4...1, dry: 0.58, at: 0.24, hem: 24, dark: 3)
        line(P(480, 756), P(560, 768), P(680, 730), P(756, 664), SIMD3(5, 9, 5), ink: 1, dry: 0.3, at: 0.3, hides: 1)
    }
    /// A crane that stands on one leg in the shallows and looks to the left.
    mutating func wader() {
        line(P(538, 440), P(548, 330), P(520, 220), P(524, 52), SIMD3(9, 6, 5), ink: 1, dry: 0.15, at: 0.3, hides: 1)
        line(P(600, 440), P(640, 390), P(650, 330), P(610, 276), SIMD3(9, 6, 5), ink: 1, dry: 0.15, at: 0.32, hides: 1)
        line(P(610, 276), P(580, 268), P(556, 250), P(540, 214), SIMD3(5, 4, 2), ink: 1, dry: 0.15, at: 0.34, hides: 1)
        for x in [Float(478), 500, 562] { line(P(524, 58), P((524 + x) / 2, 54), P(x, 48), P(x - 6, 42), SIMD3(4, 3, 1), ink: 1, dry: 0.1, at: 0.35) }
        // White body, then its outline and the long dark feathers.
        cloth([P(404, 566), P(470, 660), P(640, 630), P(790, 470)], [P(398, 520), P(440, 400), P(620, 390), P(780, 430)], 16, wide: 13, ink: 0.02...0.14, dry: 0.05, at: 0, hem: 4)
        line(P(420, 596), P(490, 664), P(640, 640), P(800, 470), SIMD3(2, 6, 3), ink: 0.9, dry: 0.4, at: 0.05, hides: 1)
        line(P(396, 540), P(420, 400), P(560, 380), P(690, 420), SIMD3(2, 7, 2), ink: 0.9, dry: 0.4, at: 0.05, hides: 1)
        for k in 0..<4 { let y = 590 - 34 * Float(k); line(P(480 + 20 * Float(k), y), P(560, y - 6), P(640, y - 26), P(700, y - 66), SIMD3(1, 3, 1), ink: 0.5, dry: 0.5, at: 0.1) }
        for k in 0..<30 {
            let f = (Float(k) + any(0, 0.9)) / 30, start = any(-0.02, 0.30) + 0.10 * sin(f * 3.1), a = P(630 - 30 * f, 604 - 116 * f), b = P(890 - 112 * f, 330 - 30 * f), bend = P(790 - 70 * f, 520 - 90 * f), from = a + (bend - a) * start
            line(from, from + (bend - from) * 0.6, bend, b + P(any(-14, 14), any(-26, 26)), SIMD3(0.8, any(6, 9), any(1.5, 5)), ink: any(0.7, 1), dry: any(0.3, 0.6), at: 0.14 + f * 0.1, hides: 1)
        }
        // The neck, dark in front, and the head.
        line(P(436, 560), P(330, 650), P(476, 740), P(420, 868), SIMD3(44, 25, 17), ink: 0.06, dry: 0, at: 0.2, hides: 1)
        line(P(400, 570), P(304, 655), P(450, 750), P(402, 862), SIMD3(4, 13, 9), ink: 1, dry: 0.3, at: 0.22, hides: 1)
        line(P(480, 584), P(364, 650), P(500, 740), P(438, 864), SIMD3(2, 4, 3), ink: 0.9, dry: 0.4, at: 0.22, hides: 1)
        line(P(446, 868), P(432, 890), P(404, 892), P(376, 874), SIMD3(14, 20, 9), ink: 0.06, dry: 0, at: 0.24, hides: 1)
        line(P(446, 866), P(438, 908), P(400, 908), P(372, 882), SIMD3(3, 4, 3), ink: 1, dry: 0.2, at: 0.25, hides: 1)
        line(P(376, 878), P(330, 868), P(290, 856), P(236, 838), SIMD3(9, 6, 1), ink: 1, dry: 0.1, at: 0.26, hides: 1)
        line(P(392, 882), P(390, 884), P(387, 884), P(384, 882), SIMD3(4, 5, 4), ink: 1, dry: 0, at: 0.27, hides: 1)
    }
    /// Only the scarf, on a sheet of its own, because it is the one thing with a color.
    mutating func scarf() {
        cloth([P(566, 706), P(690, 700), P(780, 610), P(948, 640)], [P(560, 742), P(700, 752), P(800, 660), P(985, 706)], 12, wide: 6, ink: 0.7...1, dry: 0.42, at: 0.4, hem: 60)
        cloth([P(566, 706), P(660, 660), P(740, 560), P(860, 566)], [P(560, 735), P(690, 700), P(770, 590), P(900, 610)], 9, wide: 6, ink: 0.6...0.95, dry: 0.5, at: 0.45, hem: 70)
        line(P(446, 732), P(480, 716), P(540, 716), P(588, 738), SIMD3(10, 15, 11), ink: 1, dry: 0.12, at: 0.38, hides: 1)
    }
    /// The other one: no hat, low on wide legs, the blade drawn and pointed at the traveller. Facing right.
    mutating func rival() {
        for (x, toe) in [(702, 776), (268, 346)] as [(Float, Float)] {
            line(P(x - 6, 170), P(x - 6, 130), P(x - 4, 95), P(x, 62), SIMD3(24, 19, 17), ink: 1, dry: 0, at: 0.3, hides: 1)
            line(P(x - 18, 58), P(x + 8, 60), P(toe - 28, 54), P(toe, 47), SIMD3(13, 14, 6), ink: 1, dry: 0.05, at: 0.32, hides: 1)
        }
        // The coat's back in the wind, and the empty scabbard.
        cloth([P(500, 660), P(400, 620), P(300, 560), P(150, 590)], [P(470, 520), P(380, 470), P(290, 420), P(190, 392)], 26, wide: 8, ink: 0.4...0.95, dry: 0.75, at: 0.1, hem: 70, dark: 3)
        line(P(560, 508), P(450, 478), P(330, 430), P(206, 356), SIMD3(9, 9, 6), ink: 1, dry: 0.05, at: 0.34, hides: 1)
        // The legs: the back one stretched, the front knee over its foot.
        let legs: [([P], [P])] = [([P(424, 510), P(340, 400), P(250, 250), P(178, 110)], [P(566, 510), P(520, 360), P(440, 230), P(368, 98)]), ([P(456, 510), P(530, 390), P(600, 270), P(612, 100)], [P(610, 510), P(704, 440), P(770, 290), P(784, 108)])]
        for (n, leg) in legs.enumerated() {
            cloth(leg.0, leg.1, 18, wide: 14, ink: 0.76...0.88, dry: 0.06, at: 0.14, hem: 10, dark: Float(n))
            cloth(leg.0, leg.1, 17, wide: 6, ink: 0.4...1, dry: 0.62, at: 0.18, hem: 30, dark: Float(n) + 1)
        }
        // The body leans forward; the shoulders slope from the neck.
        cloth([P(560, 748), P(468, 722), P(420, 600), P(424, 458)], [P(622, 738), P(706, 690), P(672, 570), P(612, 458)], 22, wide: 15, ink: 0.78...0.90, dry: 0.05, at: 0.05, hem: 6, dark: 4)
        cloth([P(560, 750), P(462, 724), P(414, 600), P(420, 452)], [P(622, 740), P(712, 692), P(678, 570), P(616, 452)], 18, wide: 6, ink: 0.4...1, dry: 0.6, at: 0.08, hem: 14, dark: 5)
        line(P(420, 488), P(490, 470), P(560, 468), P(614, 482), SIMD3(9, 12, 9), ink: 1, dry: 0.1, at: 0.35, hides: 1)
        // Neck, skull, brow and jaw, and hair tied high.
        cloth([P(594, 846), P(548, 836), P(556, 790), P(566, 712)], [P(612, 846), P(670, 838), P(642, 776), P(634, 712)], 18, wide: 7, ink: 1...1, dry: 0, at: 0, hem: 2)
        line(P(612, 786), P(640, 786), P(658, 776), P(640, 757), SIMD3(12, 17, 7), ink: 1, dry: 0, at: 0.01, hides: 1)
        line(P(642, 806), P(654, 802), P(663, 795), P(650, 784), SIMD3(8, 6, 6), ink: 1, dry: 0, at: 0.01, hides: 1)
        line(P(604, 838), P(592, 854), P(580, 864), P(562, 868), SIMD3(16, 9, 12), ink: 1, dry: 0, at: 0.02, hides: 1)
        for _ in 0..<26 { line(P(572, 862), P(540, any(872, 896)), P(490, any(826, 872)), P(any(380, 460), any(766, 846)), SIMD3(4, 3.4, 0.3), ink: any(0.8, 1), dry: 0.4, at: 0.05) }
        // The blade: paper left white between two thin lines.
        line(P(778, 584), P(850, 630), P(920, 684), P(996, 752), SIMD3(8, 7.5, 0.8), ink: 0.02, dry: 0, at: 0.6, to: 0.66, hides: 1)
        line(P(778, 576), P(852, 621), P(924, 676), P(996, 752), SIMD3(2.2, 2.6, 1), ink: 1, dry: 0.03, at: 0.6, to: 0.66)
        line(P(774, 591), P(846, 637), P(916, 691), P(996, 752), SIMD3(1.6, 1.9, 0.8), ink: 1, dry: 0.03, at: 0.62, to: 0.68)
        // Grip and guard, both arms, and both hands around the grip.
        line(P(676, 522), P(710, 542), P(744, 563), P(778, 584), SIMD3(8.5, 7.5, 8), ink: 1, dry: 0.05, at: 0.58, hides: 1)
        line(P(790, 568), P(783, 580), P(776, 592), P(769, 604), SIMD3(3, 5, 3), ink: 1, dry: 0, at: 0.6, hides: 1)
        line(P(640, 696), P(722, 694), P(768, 650), P(756, 588), SIMD3(26, 24, 12), ink: 1, dry: 0.04, at: 0.24, hides: 1)
        line(P(590, 690), P(664, 692), P(708, 630), P(704, 556), SIMD3(38, 40, 15), ink: 1, dry: 0.05, at: 0.26, hides: 1)
        cloth([P(590, 650), P(604, 590), P(622, 540), P(630, 488)], [P(702, 640), P(706, 610), P(694, 580), P(684, 556)], 20, wide: 9, ink: 0.8...1, dry: 0.28, at: 0.27, hem: 14, dark: 6)
        for h in [P(700, 540), P(752, 570)] { line(h + P(-14, 0), h + P(-6, 9), h + P(6, 12), h + P(13, 6), SIMD3(14, 19, 13), ink: 1, dry: 0, at: 0.58, hides: 1) }
    }
    /// Sixteen moments of a crane's wing beat, in four rows from below. Flying left.
    mutating func cranes() {
        // Where the bend and the tip of the near and the far wing are: up, on the way down, down, on the way up.
        let near = [(P(-34, 118), P(46, 236)), (P(-6, 66), P(122, 120)), (P(-14, -58), P(74, -182)), (P(-26, 74), P(70, 38))]
        let far = [(P(-104, 98), P(-92, 214)), (P(-92, 68), P(-66, 150)), (P(-66, -30), P(-54, -136)), (P(-92, 64), P(-104, 92))]
        for frame in 0..<16 {
            let o = P(Float(frame % 4) * 256, Float(frame / 4) * 256), one = frame / 4, part = Float(frame % 4) / 4, f = part * part * (3 - 2 * part)
            func q(_ x: Float, _ y: Float) -> P { o + P(x, y) * 0.5 }
            for (wing, root, tone) in [(far, P(218, 268), Float(0.75)), (near, P(262, 262), 1)] {
                let mid = root + wing[one].0 * (1 - f) + wing[(one + 1) % 4].0 * f, tip = root + wing[one].1 * (1 - f) + wing[(one + 1) % 4].1 * f
                func lead(_ s: Float) -> P { let k = 1 - s; return root * (k * k) + mid * (2 * k * s) + tip * (s * s) }
                // Long feathers from the front edge backwards. Those near the body have black ends, the outer ones only an outline.
                for k in 0..<24 {
                    let s = Float(k) / 23, from = lead(s), out = (tip - mid) / max(length(tip - mid), 1), fan = s * s * 1.15
                    var way = P(1, -0.20) * (1 - fan * 0.62) + out * fan
                    way /= length(way)
                    let long: Float = 104 * (0.80 + 0.32 * sin(s * 2.9)), to = from + way * long, isDark = s < 0.50
                    dash(q(from.x, from.y), q(to.x, to.y), bend: 0.07, SIMD3(4, 4.4, 1.2), ink: 0.05, dry: 0, at: 0.1, hides: 1)
                    if isDark { dash(q(from.x + way.x * long * 0.42, from.y + way.y * long * 0.42), q(to.x, to.y), bend: 0.07, SIMD3(1.6, 3.8, 0.9), ink: 0.96 * tone, dry: 0.3, at: 0.2, hides: 1) }
                    else { dash(q(from.x + way.x * long * 0.3, from.y + way.y * long * 0.3), q(to.x, to.y), bend: 0.07, SIMD3(0.3, 0.8, 0.5), ink: 0.7 * tone, dry: 0.2, at: 0.2) }
                }
                let a = lead(0.33), b = lead(0.67)
                line(q(root.x - 8, root.y + 4), q(a.x - 4, a.y + 4), q(b.x - 4, b.y + 4), q(tip.x, tip.y), SIMD3(1.5, 1.7, 0.6), ink: 0.95 * tone, dry: 0.15, at: 0.2)
            }
            line(q(336, 246), q(290, 282), q(240, 280), q(200, 262), SIMD3(2, 13, 4), ink: 0.05, dry: 0, at: 0.1, hides: 1)
            line(q(336, 244), q(290, 234), q(240, 236), q(200, 254), SIMD3(0.6, 1.4, 0.7), ink: 0.8, dry: 0.2, at: 0.2)
            line(q(206, 262), q(166, 262), q(130, 290), q(86, 292), SIMD3(4.6, 2.9, 2.8), ink: 0.95, dry: 0.1, at: 0.2, hides: 1)
            dash(q(88, 292), q(42, 286), SIMD3(1.9, 1.2, 0.4), ink: 0.8, dry: 0, at: 0.2)
            for y in [0, -8] as [Float] { line(q(326, 248 + y), q(370, 240 + y), q(420, 237 + y), q(492, 230 + y), SIMD3(1.6, 1.2, 0.6), ink: 0.9, dry: 0.1, at: 0.2) }
        }
    }
    /// The long fibers of handmade paper. What is soft in it are thin and thick places.
    mutating func paper() {
        for _ in 0..<2600 {
            let p = SIMD2(any(-60, 1084), any(-60, 1084)), a = any(0, 6.28), long = any(40, 260), q = p + SIMD2(cos(a), sin(a)) * long, k = SIMD2(any(-40, 40), any(-40, 40))
            line(p, p + (q - p) * 0.3 + k, p + (q - p) * 0.7 - k * any(-1, 1), q, SIMD3(0.5, any(0.5, 1.3), 0.4), ink: any(0.1, 0.75), dry: 0.1, at: 0)
        }
        for _ in 0..<150 { let p = SIMD2(any(0, 1024), any(0, 1024)); dash(p, p + SIMD2(any(-110, 110), any(-110, 110)), bend: any(-0.4, 0.4), SIMD3(20, any(30, 90), 16), ink: 0.16, dry: 0, wash: 1, at: 0) }
    }
    mutating func blot(_ at: SIMD2<Float>, _ size: Float, ink: Float, at t: Float) {
        strokes.append(SamuraiStroke(a: SIMD4(at.x, at.y, 0, 0), c: SIMD4(size, 0, 0, 2), d: SIMD4(ink, 0, 0.35, any() * 50), e: SIMD4(t, t, 0.5, 0)))
    }
    /// Drops that flew off a brush.
    mutating func drops() {
        for _ in 0..<15 {
            let c = SIMD2(any(80, 944), any(80, 944)), size = pow(any(), 4) * 34 + 3, a = any(0, 6.28), way = SIMD2(cos(a), sin(a)), t = any() * 0.7
            let ink = any(0.7, 0.98)
            blot(c, size, ink: ink, at: t)
            for _ in 0..<Int(any(6, 26)) {
                let b = a + any(-0.75, 0.75), d = SIMD2(cos(b), sin(b)), far = size * any(1.3, 7), s = pow(any(), 2) * size * 0.22 + 0.9
                if any() < 0.7 { blot(c + d * far, s * 1.2, ink: any(0.6, 1), at: min(t + 0.05, 1)) } else { dash(c + d * far, c + d * (far + s * any(2.4, 7)), SIMD3(0, s, 0), ink: any(0.6, 1), dry: 0, at: min(t + 0.05, 1)) }
            }
        }
    }
}

/// The painted sheets: strips that go around in a circle, single things, and characters.
@MainActor private final class SamuraiArt {
    let strips, things, signs: MTLTexture
    static let wide = 6144, high = 640
    var all: [MTLTexture] { [strips, things, signs] }

    init?(_ device: MTLDevice) {
        let wide = Float(Self.wide)
        func sheet(_ w: Int, _ h: Int, _ many: Int) -> MTLTexture? {
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
            form.textureType = .type2DArray
            form.arrayLength = many
            form.usage = [.renderTarget, .shaderRead]
            form.storageMode = .private
            return device.makeTexture(descriptor: form)
        }
        var strips: [SamuraiBrush] = []
        // Far: soft shapes in mist. Middle: rock. Near: heavy rock.
        var far = SamuraiBrush(11, around: wide)
        for i in 0..<15 { far.hill(.init(x: (Float(i) + far.any(-0.4, 0.4)) * wide / 15, high: far.any(200, 480), half: far.any(260, 560), sharp: far.any(1.05, 1.6), rough: far.any(0.5, 1), steps: 0, seed: far.any(0, 60)), z: Float(i * 7 % 15) / 15, ink: 0.42, wash: 0.62, depth: 190, lines: 16, thick: 3, at: far.any(0, 0.35)) }
        var middle = SamuraiBrush(23, around: wide)
        for i in 0..<21 { middle.hill(.init(x: (Float(i) + middle.any(-0.45, 0.45)) * wide / 21, high: middle.any(170, 590), half: middle.any(150, 340), sharp: middle.any(0.55, 1.05), rough: middle.any(0.8, 1.5), steps: middle.any(3, 6), seed: middle.any(0, 60)), z: Float(i * 8 % 21) / 21, ink: 0.85, wash: 0.42, depth: 120, lines: 150, thick: 2.6, at: middle.any(0, 0.35)) }
        var near = SamuraiBrush(37, around: wide)
        for i in 0..<15 { near.hill(.init(x: (Float(i) + near.any(-0.4, 0.4)) * wide / 15, high: near.any(90, 470), half: near.any(170, 430), sharp: near.any(0.6, 1.1), rough: near.any(0.9, 1.6), steps: near.any(2, 5), seed: near.any(0, 60)), z: Float(i * 7 % 15) / 15, ink: 1, wash: 0.62, depth: 150, lines: 230, thick: 4.2, at: near.any(0, 0.35)) }
        var reeds = SamuraiBrush(41, around: wide)
        reeds.reeds(wide, count: 2300, plumes: 120, high: 130...500)
        strips = [far, middle, near, reeds]
        var things = (0..<17).map { SamuraiBrush(UInt64(71 + $0 * 13)) }
        things[0].traveller()
        things[1].rival()
        things[2].pine(lean: 60, high: 880, boughs: 22, needles: 30, dark: 1)
        things[3].pine(lean: -210, high: 800, boughs: 18, needles: 28, dark: 0.9)
        things[4].cranes()
        things[5].bamboo()
        things[6].branch()
        things[7].paper()
        things[8].drops()
        things[9].scarf()
        // Two thick stems for close by, a grove for far away.
        things[10].bamboo([(410, 25, 0.8, -50, 2000), (585, 43, 1, 70, 2000)], first: 3, long: 150, leaf: 70...128, every: 2)
        things[11].bamboo([(262, 8, 0.5, -90, 560), (340, 10, 0.8, 20, 830), (420, 9, 0.55, -40, 700), (520, 13, 1, 65, 960), (590, 9, 0.65, 130, 640), (690, 11, 0.85, 40, 780), (768, 7, 0.5, 90, 480)], first: 4, long: 58, leaf: 38...74, every: 3)
        things[12].plum()
        things[13].weeping()
        things[14].ferry()
        things[15].grip()
        things[16].wader()

        guard let one = sheet(Self.wide, Self.high, strips.count), let two = sheet(1024, 1024, things.count), let three = Self.write(device), let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer() else { return nil }
        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil), form = MTLRenderPipelineDescriptor(), target = form.colorAttachments[0]!
            form.vertexFunction = library.makeFunction(name: "samuraiBrushPoint")
            form.fragmentFunction = library.makeFunction(name: "samuraiBrushInk")
            form.depthAttachmentPixelFormat = .depth32Float
            target.pixelFormat = .rgba8Unorm
            target.isBlendingEnabled = true
            // Ink over ink gets darker, never lighter. The last number is the first moment that anything was painted there.
            (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor, target.alphaBlendOperation) = (.one, .oneMinusSourceColor, .min)
            let state = try device.makeRenderPipelineState(descriptor: form)
            func depth(_ writes: Bool) -> MTLDepthStencilState? {
                let form = MTLDepthStencilDescriptor()
                form.depthCompareFunction = .lessEqual
                form.isDepthWriteEnabled = writes
                return device.makeDepthStencilState(descriptor: form)
            }
            guard let hides = depth(true), let lies = depth(false) else { return nil }
            func paint(_ brushes: [SamuraiBrush], on sheet: MTLTexture) {
                let deep = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: sheet.width, height: sheet.height, mipmapped: false)
                deep.usage = .renderTarget
                deep.storageMode = .private
                guard let depth = device.makeTexture(descriptor: deep) else { return }
                for (index, brush) in brushes.enumerated() {
                    let pass = MTLRenderPassDescriptor(), color = pass.colorAttachments[0]!
                    (color.texture, color.slice, color.loadAction, color.storeAction, color.clearColor) = (sheet, index, .clear, .store, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1))
                    (pass.depthAttachment.texture, pass.depthAttachment.loadAction, pass.depthAttachment.storeAction, pass.depthAttachment.clearDepth) = (depth, .clear, .dontCare, 1)
                    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { continue }
                    var size = SIMD4(Float(sheet.width), Float(sheet.height), Float(index), 0)
                    encoder.setRenderPipelineState(state)
                    encoder.setVertexBytes(&size, length: 16, index: 1)
                    for (strokes, how) in [(brush.hills.sorted { $0.e.z < $1.e.z }, hides), (brush.strokes, lies)] where !strokes.isEmpty {
                        guard let data = device.makeBuffer(bytes: strokes, length: strokes.count * MemoryLayout<SamuraiStroke>.stride) else { continue }
                        encoder.setDepthStencilState(how)
                        encoder.setVertexBuffer(data, offset: 0, index: 0)
                        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 34, instanceCount: strokes.count)
                    }
                    encoder.endEncoding()
                }
            }
            paint(strips, on: one)
            paint(things, on: two)
            guard let copier = buffer.makeBlitCommandEncoder() else { return nil }
            [one, two, three].forEach(copier.generateMipmaps)
            copier.endEncoding()
            buffer.commit()
        } catch {
            NSLog("The ink cannot be painted: \(error)")
            print("The ink cannot be painted: \(error)")
            return nil
        }
        (self.strips, self.things, signs) = (one, two, three)
    }

    /// Complete, stop, wait, spring, summer, autumn, winter, one.
    static let characters = ["完", "止", "待", "春", "夏", "秋", "冬", "一"]
    static func face(_ points: CGFloat) -> NSFont { NSFont(name: "HiraMinProN-W6", size: points) ?? NSFont.systemFont(ofSize: points, weight: .bold) }
    private static func write(_ device: MTLDevice) -> MTLTexture? {
        let side = 256, w = side * 4, h = side * 2
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: form) else { return nil }
        for (index, one) in characters.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: one, attributes: [.font: face(196), .foregroundColor: NSColor.white]))
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            context.textPosition = CGPoint(x: Double(index % 4 * side + side / 2) - box.midX, y: Double(index / 4 * side + side / 2) - box.midY)
            CTLineDraw(line, context)
        }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: w)
        return texture
    }

    static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Stroke { float4 a, b, c, d, e; };
    struct Point { float4 position [[position]]; float2 at, across; float4 d [[flat]], e [[flat]]; float2 kind [[flat]]; float wide; };
    float rnd(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    float soft(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
        return mix(mix(rnd(i), rnd(i + float2(1, 0)), f.x), mix(rnd(i + float2(0, 1)), rnd(i + 1), f.x), f.y); }
    float cloud(float2 p) { return soft(p) * .5 + soft(p * 2.1 + 7) * .27 + soft(p * 4.3 + 3) * .15 + soft(p * 9.1) * .08; }

    vertex Point samuraiBrushPoint(uint v [[vertex_id]], uint i [[instance_id]], constant Stroke *all [[buffer(0)]], constant float4 &size [[buffer(1)]]) {
        Stroke s = all[i];
        Point o; o.d = s.d; o.e = s.e; o.kind = s.c.ww;
        float side = (v & 1) ? 1. : -1., u = float(v / 2) / 16.;
        float2 p;
        if (s.c.w > 1.5) {
            uint n = min(v, 3u);
            float2 c = float2(n & 1 ? 1. : -1., n > 1 ? 1. : -1.) * s.c.x * 2.6;
            p = s.a.xy + c; o.at = c; o.across = float2(0); o.wide = s.c.x;
        } else if (s.c.w > .5) {
            float2 top = mix(s.a.xy, s.a.zw, step(.5, u));
            top.y += 1.5;
            p = float2(top.x, side > 0 ? top.y : s.b.x);
            o.at = p; o.across = float2(top.y - p.y, 0); o.wide = 1;
        } else {
            float k = 1 - u;
            p = s.a.xy * k * k * k + s.a.zw * 3 * k * k * u + s.b.xy * 3 * k * u * u + s.b.zw * u * u * u;
            float2 d = (s.a.zw - s.a.xy) * k * k + (s.b.xy - s.a.zw) * 2 * k * u + (s.b.zw - s.b.xy) * u * u;
            d = length(d) > 1e-4 ? normalize(d) : float2(1, 0);
            float w = u < .5 ? mix(s.c.x, s.c.y, sin(u * 3.14159)) : mix(s.c.z, s.c.y, sin(u * 3.14159));
            float wide = max(w, .35) + 1.;
            p += float2(-d.y, d.x) * side * wide;
            float len = length(s.a.zw - s.a.xy) + length(s.b.xy - s.a.zw) + length(s.b.zw - s.b.xy);
            o.at = float2(u, u * len); o.across = float2(side * wide, len); o.wide = max(w, .35);
        }
        o.position = float4(p / size.xy * 2 - 1, s.e.z, 1);
        return o;
    }
    fragment float4 samuraiBrushInk(Point in [[stage_in]]) {
        float2 px = in.position.xy;
        if (in.kind.x > 1.5) {
            // A drop: round, with a few short fingers where it burst.
            float l = length(in.at) / in.wide; float2 way = in.at / max(length(in.at), 1e-3);
            float finger = soft(way * 1.7 + in.d.w) * .75 + pow(soft(way * 3.1 + in.d.w * 2.), 3.) * 1.1, r = l - .55 - finger * .5;
            float on = 1 - smoothstep(-.9 / in.wide, .9 / in.wide, r), ink = in.d.x * on * (.82 + .25 * smoothstep(-.35, 0., r));
            return float4(ink * in.d.z, ink * (1 - in.d.z), 0, ink > .06 ? in.e.x : 1);
        }
        if (in.kind.x > .5) {
            float deep = in.across.x - 1.5, n = cloud(in.at * .011 + in.d.w), cover = smoothstep(-1.2, .6, deep);
            float wash = in.d.x * exp(-max(deep, 0.) / (in.d.y * (.35 + 1.3 * n))) * (.45 + n) * cover * (.92 + .16 * rnd(px));
            return float4(wash, 0, cover, cover > .3 ? mix(in.e.x, in.e.y, saturate(deep / 300.)) : 1);
        }
        float u = in.at.x, w = in.wide, seed = in.d.w, r = abs(in.across.x) / w;
        // The edge of a brush is never straight, and least where it has little ink.
        float ragged = min(.55, 1.2 / w + .16) * (soft(float2(in.at.y * .11, seed + sign(in.across.x) * 9.)) + .6 * soft(float2(in.at.y * .5, seed * 3.)) - .5);
        float edge = 1 - smoothstep(1 - max(.9 / w, .05 + .25 * in.d.z), 1 + min(.9 / w, .6), r + ragged * (.5 + in.d.y));
        float ends = smoothstep(-.01, .02, u) * (1 - smoothstep(.975, 1.01, u + ragged * .1));
        float hair = soft(float2(in.across.x * (w > 14. ? .42 : .8) + seed * 31., in.at.y * .012 + seed)), hair2 = soft(float2(in.across.x * 1.1 + seed * 7., in.at.y * .03));
        float grain = soft(px * .55 + 3.) * .6 + soft(px * 1.3) * .4;
        // It runs dry on its way: only the high fibers of the paper still take ink.
        float dry = in.d.y * smoothstep(0., .95, u) * 1.02 + in.d.y * .10;
        float touch = in.d.y > 0 ? smoothstep(dry - .13, dry + .13, hair * .42 + hair2 * .18 + grain * .42) : 1.;
        float ink = in.d.x * edge * ends * touch * (.80 + .28 * hair);
        // In a wet stroke the ink gathers at the edge.
        ink *= mix(1., .72 + .5 * smoothstep(.55, .92, r) + .25 * (cloud(px * .03 + seed) - .5), in.d.z);
        ink = saturate(ink);
        float cover = in.e.w * (1 - smoothstep(1 - max(.9 / w, .12), 1 - .1 / w, r + ragged)) * ends;
        return float4(ink * in.d.z, ink * (1 - in.d.z), cover, max(ink, cover) > .06 ? mix(in.e.x, in.e.y, u) : 1);
    }
    """
}

private let samuraiShader = """
constexpr sampler samuraiAround(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_zero);
constexpr sampler samuraiInside(filter::linear, mip_filter::linear, address::clamp_to_zero);
constexpr sampler samuraiMirror(filter::linear, mip_filter::linear, address::mirrored_repeat);
constant float3 samuraiInk = float3(.052, .055, .072), samuraiRed = float3(.745, .095, .035), samuraiSheet = float3(.800, .765, .695);
typedef texture2d_array<float> SamuraiSheets;

float4 samuraiStrip(SamuraiSheets a, int slice, float x, float y, float scale, float px) {
    float size = 1080. / scale;
    return a.sample(samuraiAround, float2(x * size / 6144., 1 - y * size / 640.), slice, level(max(0., log2(px * size) - .3)));
}
// One thing, `q` from 0 to 1 in its square, `big` how large that is in screen heights.
float4 samuraiThing(SamuraiSheets a, int slice, float2 q, float big, float px) {
    if (any(q < 0.) || any(q > 1.)) return float4(0, 0, 0, 1);
    return a.sample(samuraiInside, float2(q.x, 1 - q.y), slice, level(max(0., log2(px * 1024. / big) - .3)));
}
float samuraiSign(texture2d<float> t, int which, float2 q) {
    if (any(q < 0.) || any(q > 1.)) return 0;
    return t.sample(samuraiInside, (float2(which % 4, 1 - which / 4) + float2(q.x, 1 - q.y)) / float2(4, 2), level(0)).r;
}
// Handmade paper with light from the upper left, so that its fibers stand out. Around 1.
float samuraiFibers(SamuraiSheets a, float2 p) {
    float4 c = a.sample(samuraiMirror, p / 1024., 7, level(0.)), d = a.sample(samuraiMirror, (p + float2(1.3, -1.3)) / 1024., 7, level(0.));
    return 1. + (c.g - d.g) * .10 + c.g * .035 - c.r * .10 + (hash2(floor(p)) - .5) * .022;
}
// Which row of screens this is: 0 is the one where it happens. Each row shows another part of the picture.
float samuraiRow(constant World &u) { return round((u.frame.y + u.frame.w * .5 - u.origin.y) / (u.frame.w * .6)); }
// The place in the picture, in screen heights: x from its middle, y from the lower end of this screen.
float2 samuraiPlace(Corner in, constant World &u) {
    float2 p = globalPoint(in, u);
    return float2((p.x - (samuraiRow(u) == 0 ? u.origin.x : u.all.x + u.all.z * .5)) / u.frame.w, in.at.y);
}
float samuraiHalf(constant World &u) { return u.all.z * .5 / u.frame.w; }

struct SamuraiMood {
    float season, seen, clock, wind, snow, rain, storm, sun, moon, clear, duel, night, river, number, near;
    float2 disc; float big;
};
// Lays one painted sheet on the picture: first it hides what is behind, then the ink soaks in.
void samuraiLay(thread float3 &c, float3 blank, float4 s, float seen, float tone, float there) {
    float on = smoothstep(s.a - .015, s.a + .035, seen), soak = smoothstep(s.a - .02, s.a + .30, seen), fresh = on * exp(-max(seen - s.a, 0.) * 9.);
    c = mix(c, blank, s.b * smoothstep(s.a - .02, s.a + .12, seen) * there);
    float ink = saturate(1 - (1 - s.r * soak) * (1 - s.g * on));
    c = mix(c, samuraiInk, saturate(ink * tone * there * (1 + .35 * fresh)));
}
float3 samuraiLand(SamuraiSheets strips, SamuraiSheets things, float2 q, float px, float row, SamuraiMood m, float3 blank) {
    float x = q.x + row * 7.3, y = q.y, z = m.clock / 7200.;
    float3 c = blank;
    float drift = noise2(float2(x * .9 - m.clock * .012, y * 2.2 + row)), slow = noise2(float2(x * 2.3 + m.clock * .017, y * 5. - m.clock * .006 + 9.));
    float mist = drift * .65 + slow * .35, wet = smoothstep(.0, .9, m.seen);
    // The sky: a wide wet brush, darker before rain and behind snow.
    float sky = smoothstep(.30, 1.05, y + (mist - .5) * .7);
    float cloud = 0;
    if (m.storm > 0) {
        // Rain clouds: wet ink dropped into wet paper, so it has hard rims in some places and none in others.
        float2 w = float2(x * 1.25 - m.clock * .018, y * 2.3 + m.clock * .006); float a = fbm2(w + 1.3 * fbm2(w * 1.6 + 5.)), b = fbm2(w * 2.7 + a * 2.);
        cloud = smoothstep(.40, .74, a) * .62 + smoothstep(.50, .56, a) * .16 + smoothstep(.45, .75, b) * .34 * smoothstep(.36, .6, a);
    }
    c = mix(c, samuraiInk, wet * (sky * (.07 + .05 * m.night) + m.snow * (.20 + .34 * smoothstep(.15, .85, y + (mist - .5) * .9)) + m.storm * smoothstep(.40, .95, y + (mist - .5) * .4) * saturate(cloud) * 1.02));
    // The one color.
    float2 d = q - m.disc; float r = length(d);
    if (m.sun > 0) {
        float hair = noise2(turn(.35) * d * float2(5., 120.) + 3.) * .6 + noise2(turn(.35) * d * float2(9., 300.)) * .4;
        // Its edge is where a round, dry brush ran: a hand's wobble, then hairs along the way that leave the paper in some places and not in others.
        float2 way = d / max(r, .001);
        float hairs = noise2(float2(r * 210. + way.x * 5., dot(way, float2(2.3, -1.9)) * 1.7 + 8.)) * .65 + noise2(float2(r * 480. - way.y * 7., way.x * 3.1 + way.y * 1.3)) * .35;
        float edge = (noise2(way * 1.3 + 4.) - .5) * .034 + (fbm2(way * 3.7 + 21.) - .5) * .012 + (noise2(d * 230.) - .5) * .0022;
        float ran = smoothstep(.42, .72, noise2(way * 1.15 + float2(13., 2.))) * .8 + .2;
        edge += ran * hairs * hairs * .045 * smoothstep(.10, .0, m.big - r);
        float in_ = smoothstep(m.big + .0025, m.big - .0025, r + edge), rim = smoothstep(m.big - .035, m.big, r + edge);
        float dry = smoothstep(.06, .75, hair + .55 - .5 * smoothstep(-.2, 1., (d.x - d.y) / m.big * .5 + .2));
        float full = in_ * (.72 + .28 * dry) * (.86 + .16 * rim) * saturate(1.15 - .55 * smoothstep(.25, -.9, d.y / m.big + (mist - .5) * 1.2));
        c = mix(c, samuraiRed * (.92 + .22 * mist), full * m.sun);
        c = mix(c, samuraiRed * 1.1, m.sun * .16 * exp(-max(r - m.big, 0.) * 7.) * (1 - in_));
    }
    if (m.moon > 0) {
        float disc = smoothstep(m.big * .46 + .003, m.big * .46 - .003, r + noise2(d * 40.) * .005);
        c = mix(c, samuraiInk, m.moon * .26 * exp(-abs(r - m.big * .46) * 5.) * (1 - disc) * (.6 + mist * .8));
        c = mix(c, blank * 1.42, disc * m.moon);
    }
    // Far, middle and near. The paper that stays empty at their feet is the mist.
    float back = m.clear, foot, there = .22 + .78 * smoothstep(.30, .62, noise2(float2(x * .55 + z * 4. * 6144. * 1.45 / 1080. * .55, 2.)));
    // Mist keeps the sun and the moon free, but for their lower part.
    float free = 1 - max(m.sun, m.moon * .9) * smoothstep(1.35, .85, length(d * float2(1, .9) - float2(0, m.big * .35)) / (m.big * (m.moon > 0 ? .6 : 1.)));
    foot = smoothstep(.27, .50, y + (mist - .5) * .34) * smoothstep(.305, .37, y);
    samuraiLay(c, mix(blank, c, .2), samuraiStrip(strips, 0, x + z * 4. * 6144. * 1.45 / 1080., y - .30, 1.45, px), m.seen * 1.2 - .02, .42 + .1 * m.storm, foot * back * there * free);
    there = smoothstep(.34, .60, noise2(float2((x + z * 8. * 6144. * 1.15 / 1080.) * .62 + 3., 7.)));
    foot = smoothstep(.15, .40, y + (slow - .5) * .30 + (drift - .5) * .16) * smoothstep(.175, .25, y);
    float4 s = samuraiStrip(strips, 1, x * 1.0 + 2.1 + z * 8. * 6144. * 1.15 / 1080., y - .17, 1.15, px);
    float white = m.snow * smoothstep(.25, .62, noise2(float2(x * 21., y * 34.)) * .5 + .55 * s.b - .3 * s.r);
    samuraiLay(c, blank * mix(1., 1.06, m.snow), s * float4(float2(1 - white * .75), 1, 1), m.seen * 1.2 - .1, .70, foot * back * there * mix(1., free, .85));
    return c;
}
float3 samuraiFront(SamuraiSheets strips, SamuraiSheets things, float3 c, float2 q, float px, float row, SamuraiMood m, float3 blank, float half_) {
    float x = q.x + row * 7.3, y = q.y, z = m.clock / 7200., mist = noise2(float2(x * 1.5 + m.clock * .02, y * 4.5)), back = m.clear;
    // Water, or a plain: a few level touches.
    float line_ = noise2(float2(x * 2.2 + m.clock * .01, y * 170.)) * noise2(float2(x * 1.9 + 5., y * 41.)), low = smoothstep(.26, .10, y) * smoothstep(.0, .05, y);
    c = mix(c, samuraiInk, smoothstep(.36, .55, line_) * low * .17 * smoothstep(.2, .7, m.seen) * back);
    // Trees in the mist, each at its own place. Paler ones are farther.
    for (int i = 0; i < 2; i++) {
        float cell = i == 0 ? 1.15 : 2.3, big = i == 0 ? .52 : .98, at = x + z * (i == 0 ? 8. * 6144. * 1.15 : 16. * 6144.) / 1080. + float(i) * .7, id = floor(at / cell), k = hash2(float2(id, row + float(i) * 7. + 3.));
        if (k > (i == 0 ? .75 : .55)) continue;
        big *= .82 + .35 * fract(k * 17.); 
        float2 at2 = float2((at - (id + .5) * cell) / big + .5 + (fract(k * 31.) - .5) * .12, (y - (i == 0 ? .16 : .02)) / big);
        at2.x += (m.wind - .3) * .018 * at2.y * at2.y * sin(m.clock * 1.7 + k * 40. + at2.y * 5.);
        if (fract(k * 53.) > .5) at2.x = 1 - at2.x;
        float4 s = samuraiThing(things, fract(k * 7.) > .45 ? 2 : 3, at2, big, px);
        float cap = m.snow * smoothstep(.30, .62, noise2(at2 * float2(46., 60.)) * .55 + .4 * s.b);
        s.rg *= 1 - cap * .8;
        samuraiLay(c, blank, s, m.seen * 1.25 - .15 * hash1(id), i == 0 ? .42 : .86, smoothstep(.0, i == 0 ? .5 : .3, at2.y + (mist - .5) * .5) * back);
    }
    // Rock close by, only here and there.
    float there = smoothstep(.42, .66, noise2(float2(x * .42 + z * 1.5 * 91., 4.))) * smoothstep(.0, .2, y + (mist - .5) * .2) * (1 - m.river);
    if (there > 0) {
        float4 s = samuraiStrip(strips, 2, x + z * 16. * 6144. / 1080., y + .10, 1., px);
        s.rg *= 1 - m.snow * .7 * smoothstep(.3, .6, noise2(float2(x * 24., y * 30.)) * .6 + .3 * s.b);
        samuraiLay(c, blank * mix(1., 1.05, m.snow), s, m.seen * 1.2 - .1, .95, there * back);
    }
    return c;
}
float samuraiGust(float x, float t, float force) { return force * (.35 + .65 * noise2(float2(x * .8 + t * .9, t * .23))) + .18 * force * sin(x * 7. + t * 3.1); }
// Reeds bend as whole blades: more at the top, and the gusts run along the screens.
float3 samuraiReeds(SamuraiSheets strips, float3 c, float2 q, float px, float row, SamuraiMood m, float3 blank, float tall) {
    float x = q.x + row * 7.3, z = m.clock / 7200.;
    for (int i = 0; i < 2; i++) {
        float scale = (i == 0 ? .62 : 1.12) * tall, y = q.y + (i == 0 ? -.02 : .085) + m.river * (i == 0 ? .26 : .155);
        float h = y * 1080. / 640. / scale;
        if (h > 1.02) continue;
        float g = samuraiGust(x + float(i) * 3., m.clock, m.wind), bend = g * h * h * .16 * scale + .012 * m.wind * h * sin(m.clock * 5.3 + x * 31.);
        float4 s = samuraiStrip(strips, 3, x - bend + float(i) * 1.7 + z * (i == 0 ? 14. : 22.) * 6144. / 1080. * scale, y + abs(bend) * .35, scale, px);
        s.rg *= 1 - m.snow * .45;
        samuraiLay(c, blank, s, m.seen * 1.2 - .12, i == 0 ? .50 : .96, (i == 0 ? smoothstep(-.02, .16, y) : 1.) * m.clear);
    }
    return c;
}
// Somebody in the picture, standing at `foot`.
float3 samuraiPerson(SamuraiSheets things, float3 c, float2 q, float px, int who, float2 foot, float big, bool turned, SamuraiMood m, float3 blank, float tone) {
    float2 at = (q - foot) / big + float2(.5, .045);
    if (any(at < 0.) || any(at > 1.)) return c;
    if (turned) at.x = 1 - at.x;
    float side = who == 0 ? smoothstep(.55, .95, at.x) * smoothstep(.30, .50, at.y) : smoothstep(.45, .2, at.x) * smoothstep(.45, .6, at.y);
    at.y += side * .028 * m.wind * sin(at.x * 17. - m.clock * 6.3) + side * .012 * m.wind * sin(at.x * 41. - m.clock * 11.);
    float4 s = samuraiThing(things, who, at, big, px);
    samuraiLay(c, blank, s, m.seen * 1.15 - .1, tone, m.clear);
    if (who == 0) {
        // The scarf, which the wind plays with most.
        float loose = smoothstep(.56, .95, at.x); at.y += loose * .030 * (.3 + m.wind) * sin(at.x * 15. - m.clock * 7.1);
        float4 r = samuraiThing(things, 9, at, big, px);
        c = mix(c, samuraiRed * (.75 + .4 * r.g), saturate(r.g * 1.5) * smoothstep(.75, .95, m.seen) * tone * m.clear);
    }
    return c;
}
// Petals, leaves and flakes: they turn as they fall. rgb is their color, a how much they cover.
float4 samuraiFall(float2 q, float t, float wind, float kind, float amount, float px) {
    float4 c = float4(0);
    for (int i = 0; i < 4; i++) {
        float near = float(i) / 3., cell = mix(.075, .30, near), speed = mix(.030, .085, near) * (kind == 2 ? .8 : 1.);
        float2 p = q + float2(-t * (wind * .16 + .02) * (.5 + near), t * speed) + float2(float(i) * 3.7, 0);
        p.x += .02 * sin(p.y * 9. + float(i));
        float2 id = floor(p / cell), f = p / cell - id - .5;
        float k = hash2(id + float(i) * 57.);
        if (k >= amount) continue;
        float2 o = (hash22(id + 5.) - .5) * .55; f -= o;
        float size = cell * mix(.05, .085, fract(k * 91.)) * mix(1.1, .62, near) * (kind == 2 ? .62 : 1.2);
        float a = t * (1.1 + k * 9.) + k * 60., b = t * (1.7 + k * 5.) + k * 90.;
        f = turn(kind == 2 ? 0. : a) * f * cell;
        float face = kind == 2 ? 1. : .30 + .70 * abs(sin(b));
        f.y /= face;
        float e;
        if (kind == 1) { float an = atan2(f.y, f.x), l = length(f); float lobe = abs(fract(an / 6.28318 * 7.) - .5) * 2.; e = l - size * 1.45 * (.30 + .70 * pow(lobe, 1.7) * (.62 + .38 * cos(an - 1.57))); }
        else if (kind == 2) e = length(f) - size;
        else { float2 g = f / size; e = (length(float2(g.x * (1.25 + .5 * g.y), g.y)) - 1. + .35 * smoothstep(.12, 0., abs(g.x)) * smoothstep(.5, 1., g.y)) * size; }
        float blur = px * 1.1 + cell * .012 * smoothstep(.8, 1., near) + (kind == 2 ? size * .5 : 0);
        float on = smoothstep(blur, -blur, e) * mix(.55, .96, near);
        float3 tint = kind == 2 ? float3(.93, .92, .90) : mix(samuraiRed, kind == 0 ? float3(.90, .55, .47) : float3(.55, .07, .04), fract(k * 37.) * .85) * (.72 + .4 * abs(sin(b)));
        c = over(float4(tint * on, on), c);
    }
    return c;
}
float samuraiRain(float2 q, float t) {
    float r = 0;
    for (int i = 0; i < 3; i++) {
        float s = mix(1., 2.1, float(i) / 2.); float2 p = float2(q.x + q.y * .20, q.y) / (float2(.0023, .17) * s);
        float col = floor(p.x), fall = p.y + t * (6.5 + 2. * hash1(col + float(i) * 91.)) + hash1(col * 1.7) * 40., drop = hash2(float2(col, fmod(floor(fall), 997.)));
        r += smoothstep(0., .5, fract(p.x)) * smoothstep(1., .5, fract(p.x)) * smoothstep(0., .15, fract(fall)) * smoothstep(.62, .2, fract(fall)) * step(.90, drop) * mix(.22, .55, float(i) / 2.);
    }
    return r;
}

// MARK: The cut
// How far above the cut a point is, along x and across, in screen heights. The same line on all screens.
float2 samuraiCut(float2 global, float y, constant World &u) {
    float wide = samuraiHalf(u), slope = min(.36, .30 / max(wide, .5)), x = (global.x - u.all.x - u.all.z * .5) / u.frame.w;
    float2 way = normalize(float2(1, slope));
    float2 p = float2(x, y - .47);
    return float2(dot(p, way), dot(p, float2(-way.y, way.x)));
}
// Polished steel: dark folded grain, a bright ridge, and below the milky, uneven temper line.
float3 samuraiSteel(float along, float v, float light, float t) {
    float wave = .09 * sin(along * 5.3) + .10 * pow(abs(sin(along * 6.4 + .6 * sin(along * 2.1))), .7) - .06 + .06 * sin(along * 11.7 + 1.) + .10 * (noise2(float2(along * 14., 3.)) - .5) + .05 * (noise2(float2(along * 47., 9.)) - .5);
    float temper = -.34 + wave, shine = exp(-pow((along - light) * 1.5, 2.)), wide = exp(-pow((along - light) * .42, 2.));
    float grain = noise2(float2(along * 34. + 4. * noise2(float2(along * 5., v * 5.)), v * 26.)) * .6 + noise2(float2(along * 120., v * 90.)) * .4;
    float3 c = mix(float3(.055, .065, .085), float3(.20, .23, .27), grain) * (.35 + .9 * wide);
    // Above the ridge the steel turns away and shows the dark room.
    float ridge = .46;
    c *= v > ridge ? .42 + .8 * smoothstep(1., ridge, v) * shine : .75 + .5 * smoothstep(-.4, ridge, v);
    float milk = smoothstep(.07, -.03, v - temper), line_ = exp(-pow((v - temper) * 16., 2.));
    float sand = pow(hash2(floor(float2(along * 900., v * 130.))), 9.) * exp(-abs(v - temper) * 9.);
    c = mix(c, float3(.60, .65, .70) * (.45 + .75 * wide) * (.86 + .2 * grain), milk * .82);
    c += float3(.80, .86, .92) * line_ * (.20 + .9 * wide) * (.6 + .6 * noise2(float2(along * 70., v * 9.)));
    c += float3(1.2) * sand * (.2 + 1.6 * shine);
    c += float3(1., .97, .90) * (exp(-pow((v - ridge) * 60., 2.)) * (.25 + 1.7 * shine) + shine * shine * .55 * (.5 + .5 * grain));
    c += float3(1.3) * smoothstep(-.93, -1., v) * (.4 + wide);
    return c;
}

// MARK: The start
float3 samuraiStart(float t, Corner in, float2 q, float2 global, constant World &u, SamuraiSheets strips, SamuraiSheets things, texture2d<float> signs) {
    float px = 1. / u.frame.w / u.time.w, row = samuraiRow(u), half_ = samuraiHalf(u);
    float2 local = in.at * u.frame.zw;
    float fibers = samuraiFibers(things, global);
    float3 blank = samuraiSheet;
    SamuraiMood m = {};
    m.clock = 40. + t; m.season = 2; m.clear = 1;
    m.seen = saturate((t - 2.15 - .16 * abs(q.x)) / 2.5);
    m.wind = .25 + .95 * smoothstep(3.4, 4.3, t) * (1 - .55 * smoothstep(5.2, 6.2, t)) * (1 - .7 * step(6.4, t));
    m.big = row == 0 ? .235 : .33; m.disc = row == 0 ? float2(.36, .66) : float2(.89, .60);
    // The sun is stamped, a little too large first.
    m.sun = smoothstep(4.30, 4.36, t); m.big *= 1 + .5 * smoothstep(4.44, 4.30, t);
    float3 c = blank;
    if (t > 2.) {
        c = samuraiLand(strips, things, q, px, row, m, blank);
        c = samuraiFront(strips, things, c, q, px, row, m, blank, half_);
        SamuraiMood late = m; late.seen = saturate((t - 3.1) / 1.5);
        if (row == 0) c = samuraiPerson(things, c, q, px, 0, float2(-.18, .05), .72, true, late, blank, 1.);
        else {
            c = samuraiPerson(things, c, q, px, 0, float2(.60, .13), .46, true, late, blank, 1.);
            c = samuraiPerson(things, c, q, px, 1, float2(1.22, .13), .46, true, late, blank, 1.);
        }
        late.seen = saturate((t - 2.9 - .1 * abs(q.x)) / 1.6);
        c = samuraiReeds(strips, c, q, px, row, late, blank, 1.);
        float4 fall = samuraiFall(q, m.clock, m.wind, 0, .34 * smoothstep(4., 5., t), px);
        c = c * (1 - fall.a) + fall.rgb;
    }
    // The first drop: it falls, and the ink creeps out along the fibers.
    float2 d = q - (row == 0 ? float2(0, .53) : float2(99.));
    float fallen = .53 + (.60) * (1 - pow(saturate(t / .95), 2.2) * 1.0);
    if (row == 0 && t < .97) {
        float2 e = q - float2(0, fallen); e.y /= 1.9; e.x *= 1 + smoothstep(0., .016, e.y) * 2.2;
        float drop = smoothstep(.0135, .0115, length(e));
        c = mix(c, samuraiInk, drop); c += .55 * exp(-dot(e - float2(-.004, .003), e - float2(-.004, .003)) * 9e4) * drop;
        float near = saturate(1 - (fallen - .53) * 3.); c *= 1 - .30 * near * exp(-dot(d, d) * mix(300., 2600., near));
    }
    if (t > .94 && t < 4.4 && length(d) < 1.6) {
        float age = t - .95, an = atan2(d.y, d.x), r = length(d);
        float grow = .045 + .27 * (1 - exp(-age * 1.5)) + .16 * smoothstep(1.0, 2.2, age);
        float warp = fbm2(turn(.7) * d * 5. + 3. + .9 * float2(noise2(d * 9.), noise2(d * 9. + 5.))) - .5, fine = fbm2(d * 26. + warp * 3.) - .5, spokes = noise2(float2(cos(an), sin(an)) * 3.1 + r * 2.) - .5;
        float e = r + warp * grow * 1.5 + fine * grow * .55 + spokes * grow * .35 * smoothstep(0., .4, age);
        float body = smoothstep(grow * 1.02, grow * .86, e), rim = exp(-pow((e - grow * .92) * 34., 2.)), feather = smoothstep(grow * 1.9, grow * .8, e + fine * .12);
        float ink = saturate(body * (.70 + .3 * exp(-age)) * (.78 + .5 * (fine + .5)) + rim * .35 * body + feather * .26);
        // Ring after ring, as the drop hits.
        ink = max(ink, .5 * exp(-pow((r - age * .55) * 60., 2.)) * exp(-age * 5.));
        c = mix(c, samuraiInk, ink * (1 - smoothstep(2.1, 3.3, t + warp)));
    }
    // The storm: strokes as wide as a broom rush over the paper, and turn into land.
    if (t > 1.45 && t < 5.2) {
        float w0 = min(half_, 9.) + .4;
        for (int k = 0; k < 9; k++) {
            float s = hash1(float(k) + 3.), begin = 1.80 + .27 * float(k) + .1 * s, age = t - begin;
            if (age < 0) continue;
            float way = k % 2 == 0 ? 1. : -1., seed = float(k) * 7.7 + row, wide = mix(.055, .17, hash1(seed + 1.)) * (k == 8 ? 1.4 : 1.);
            float path = mix(.10, .92, hash1(seed + 5.)) + mix(.10, .42, hash1(seed + 8.)) * sin(q.x * (.9 + 1.1 * s) + seed) + .06 * sin(q.x * 3.7 + seed * 3.) + way * q.x * .03;
            wide *= .45 + 1.35 * smoothstep(.2, .8, noise2(float2(q.x * .9 + seed, seed * 3.)));
            float gx = (global.x - u.all.x - u.all.z * .5) / u.frame.w, head = -w0 + age * w0 * 2. / .62, along = head - gx * way;
            if (along < -.3) { continue; }
            float v = (q.y - path) / (wide * (.75 + .35 * noise2(float2(q.x * 1.3, seed))));
            if (abs(v) > 1.4) continue;
            float hair = noise2(float2(v * 44. + seed * 13., q.x * .7 * way)) * .62 + noise2(float2(v * 130., q.x * 2.2 + seed)) * .38, grain = noise2(turn(.7) * global * .47) * .55 + noise2(turn(.3) * global * 1.05) * .45;
            // The tip of the brush is a bundle of hairs, not a square.
            along += (hair - .72) * .55 - v * v * .22;
            if (along < 0) continue;
            float since = along / (w0 * 2. / .62), dry = .22 + .30 * s + .18 * sin(gx * 1.1 + seed) + .62 * smoothstep(.35, 1.35, since);
            float edge = smoothstep(1.02, .90, abs(v) + (hair - .5) * .30), touch = smoothstep(dry - .10, dry + .12, hair * .66 + grain * .34 + .06);
            float ink = edge * touch * (.93 - .35 * smoothstep(.2, 1.3, since)) * (1 - smoothstep(.55, 1.12, since));
            c = mix(c, samuraiInk, saturate(ink));
            // Still wet behind the brush: it shines.
            c += .22 * ink * exp(-since * 7.) * smoothstep(.55, .8, hair) * smoothstep(.0, .3, grain);
        }
        for (int k = 0; k < 4; k++) {
            float s = float(k) + row * 5., on = 1.95 + .55 * float(k), big = 1.3 + .5 * float(k % 2);
            if (t < on) continue;
            float2 at = fract(turn(s * 1.9) * q / big + hash22(float2(s, 3.)));
            float4 g = samuraiThing(things, 8, at, big, px);
            c = mix(c, samuraiInk, saturate(g.r + g.g) * step(g.a * .5 + .5 * noise2(q * .8 + s), t - on) * (1 - smoothstep(4.2, 5.1, t)) * .92);
        }
    }
    // A stamp shakes the paper's light.
    c *= 1 + .10 * exp(-max(t - 4.32, 0.) * 7.) * step(4.32, t);
    // The painter's seal.
    float2 e = (q - (row == 0 ? float2(.62, .13) : float2(1.52, .16))) / .062;
    float seal = smoothstep(.03, -.03, toBox(e, float2(.62), .10) + (noise2(e * 9.) - .5) * .10);
    seal *= 1 - samuraiSign(signs, 7, e * .5 + .5) * .95;
    c = mix(c, samuraiRed, seal * (.80 + .2 * noise2(e * 30.)) * smoothstep(4.85, 4.90, t));
    c *= fibers;
    float2 v = in.at - .5;
    return c * (1 - dot(v, v) * .34);
}
float4 samuraiEnter(Corner in, constant World &u, SamuraiSheets strips, SamuraiSheets things, texture2d<float> signs) {
    float t = u.time.x, px = 1. / u.frame.w / u.time.w;
    float2 global = globalPoint(in, u), q = samuraiPlace(in, u), cut = samuraiCut(global, q.y, u), way = normalize(float2(1, min(.36, .30 / max(samuraiHalf(u), .5)))), up = float2(-way.y, way.x);
    float shake = (exp(-max(t - 4.32, 0.) * 6.) * step(4.32, t) + .7 * exp(-max(t - .95, 0.) * 9.) * step(.95, t) + .5 * smoothstep(1.9, 2.3, t) * smoothstep(4.3, 3.9, t)) * .006;
    float2 off = shake * float2(sin(t * 91.), cos(t * 77.));
    off += (q - float2(0, .45)) * -.030 * smoothstep(4.5, 6.4, t);
    float cover = smoothstep(0., .22, t);
    float3 c = float3(0);
    if (t < 7.02) {
        c = samuraiStart(t, in, q + off, global, u, strips, things, signs);
        // A slit in the picture, and in it the blade as it is drawn.
        float open = .092 * smoothstep(5.48, 5.80, t) * (1 - smoothstep(6.16, 6.30, t));
        if (open > .0005) {
            float v = cut.y / .092, light = mix(-samuraiHalf(u) - 1., samuraiHalf(u) + 1., smoothstep(5.55, 6.26, t));
            float in_ = smoothstep(open + px, open - px, abs(cut.y)), deep = smoothstep(open, open * .75, abs(cut.y));
            float3 steel = samuraiSteel(cut.x * 1.15 - t * .22, v, (light - t * .0) * 1.15 - t * .22, t);
            c = mix(c * (1 - .62 * exp(-max(abs(cut.y) - open, 0.) * 42.)), steel * (.35 + .65 * deep), in_);
        }
        // The cut: too fast to see, only its light stays.
        float head = mix(samuraiHalf(u) + .3, -samuraiHalf(u) - .3, saturate((t - 6.38) / .085)), done = step(head, cut.x) * step(6.38, t), age = max(t - 6.40, 0.);
        float flash = done * exp(-age * 13.);
        c = mix(c, c.bgr * .25, flash * .75);
        c += done * float3(1., .97, .9) * (exp(-abs(cut.y) / (.0016 + .012 * flash)) * (3.2 * flash + .15 * exp(-age * 4.)) + 1.5 * flash * exp(-abs(cut.y) * 16.));
        c = mix(c, samuraiInk * .4, done * smoothstep(.0011 + px * .4, .0006, abs(cut.y)) * smoothstep(.10, .25, age));
        return float4(c * cover, cover);
    }
    // First the upper half slips along the cut, as if it had only now noticed. Then both fall apart.
    float a = t - 7.02, slip = .075 * smoothstep(0., .42, a) + .25 * a * a * step(0., a), part = 1.42 * pow(saturate((a - .30) / 1.02), 2.3);
    float2 high = -way * slip + up * part, low = way * slip * .6 - up * part * 1.05;
    float torn = (noise2(float2(cut.x * 60., 3.)) - .5) * .0035 + (noise2(float2(cut.x * 340., 8.)) - .5) * .002;
    float above = cut.y - dot(high, up) - torn, below = -(cut.y - dot(low, up)) - torn;
    float4 result = float4(0);
    float gone = 1 - smoothstep(1.22, 1.42, a);
    if (above > 0 || below > 0) {
        float2 move = above > 0 ? high : low; float e = above > 0 ? above : below;
        Corner there = in; there.at = in.at - move * float2(u.frame.w / u.frame.z, 1);
        // The sheet lifts at the edge: it catches light, then turns away from it.
        c = samuraiStart(6.99, there, q - move + off, global - move * u.frame.w, u, strips, things, signs);
        float lift = smoothstep(0., .5, a);
        c *= 1 + lift * (.13 * exp(-pow((e - .035) * 45., 2.)) - .28 * exp(-e * 60.));
        c = mix(c, float3(.95, .92, .86), smoothstep(.0040, .0022, e) * (.75 + .25 * noise2(float2(cut.x * 400., e * 900.))));
        result = float4(c, 1);
    } else {
        // Its shadow on the desktop.
        float s = exp(-max(-above, 0.) * 13.) * .55 + exp(-max(-below, 0.) * 30.) * .35;
        result = float4(0, 0, 0, saturate(s) * (1 - smoothstep(.75, 1.3, a)));
    }
    return result * gone;
}

// Something that grows at one place of the land. Every place has another one, never two of a kind side by side, and some have none.
// `close`: only what stands before the reeds, or only what stands behind them.
float3 samuraiPlants(SamuraiSheets things, float3 c, float2 q, float px, float row, SamuraiMood m, float3 blank, float z, bool close) {
    bool summer = m.season == 1;
    if (summer && m.near > 0) return c;
    float x, cell = 2.55, id, k, wide = cell; int kind;
    if (summer) {
        // The ferry needs an open river, so here each group has its place beside it, another one every summer.
        x = q.x + .0237 * m.duel; float turn_ = fmod(floor(m.number / 4.), 2.);
        if (row == 0) { id = x < .3 ? 0 : 1; wide = 2.2; x -= id == 0 ? -2.05 : .72; kind = id == 1 ? 2 : turn_ > 0 ? 0 : 1; }
        else if (x < -2.35) { id = 0; x -= -4.55; wide = 2.2; kind = 0; }
        else if (x < .2) { id = 1; x -= -2.35; kind = turn_ > 0 ? 2 : 1; }
        else if (x > 1.9 && x < 4.4) { id = 2; x -= 1.9; wide = 2.5; kind = turn_ > 0 ? 1 : 2; }
        else return c;
        k = hash2(float2(id + m.number * 1.7, row + 41.));
    } else {
        x = q.x + row * 3.1 + z * 30. * 6144. / 1080. / 7200. + 1.35; id = floor(x / cell); x -= id * cell; k = hash2(float2(id, row + 41.));
        if (fract(k * 7.3) > .84) return c;
        kind = int(fmod(id + row * 2. + 30000., 3.));
    }
    if (close != (kind == 1)) return c;
    float a = fract(k * 23.7), b = fract(k * 57.1), g = fract(k * 91.9);
    // How large, how high its foot, how dark.
    float3 how = summer ? (kind == 0 ? float3(1.12, -.04, .86) : kind == 1 ? float3(1.95, -.55, 1.) : float3(.74, .10, .52)) : (kind == 0 ? float3(1.05, 0, .95) : kind == 1 ? float3(1.18, 0, 1.) : float3(.80, .07, .80));
    float big = how.x * mix(.88, 1.12, a);
    float2 f = float2((x - max(0., wide - big) * (summer ? .35 + .3 * b : b)) / big, (q.y - how.y) / big);
    int slice = summer ? (kind == 0 ? 5 : kind == 1 ? 10 : 11) : (kind == 0 ? 6 : kind == 1 ? 13 : 12);
    if (g > .5) f.x = 1 - f.x;
    float way = g > .5 ? -1. : 1.;
    if (summer) {
        f.x -= way * (m.wind * .055 * f.y * f.y * (1 + .3 * sin(z * 1.9 + f.y * 3. + k * 9.))) + (a - .5) * .16 * f.y;
        f.y += m.wind * .012 * sin(f.x * 13. + z * 3.7 + k * 20.);
    }
    else if (kind == 0) { f = float2(1.04 - q.y, f.x) / float2(big, 1.); f.y += .006 * sin(z * .9 + f.x * 4.) * f.x; }
    else if (kind == 1) { f.y = 1 - (1.02 - q.y) / big; float low = 1 - f.y; f.x -= way * low * low * (.05 * m.wind + .035 * sin(z * .8 + f.x * 5.) + .012 * sin(z * 1.9 + f.x * 23.)); }
    else f.x += .004 * sin(z * 1.1 + f.y * 4.) * f.y;
    float4 s = samuraiThing(things, slice, f, big, px);
    if (summer) { samuraiLay(c, blank, s, m.seen * 1.2 - .1, how.z, m.clear * (kind == 2 ? smoothstep(.0, .22, f.y) : 1.)); return c; }
    float on = smoothstep(s.a, s.a + .05, m.seen * 1.2 - .1) * m.clear * (kind == 2 ? smoothstep(.0, .12, f.y) : 1.);
    c = mix(c, blank, s.b * on);
    c = mix(c, samuraiInk, s.g * on * how.z);
    return mix(c, mix(float3(.93, .70, .62), samuraiRed, saturate(s.r * 1.25 - .25)), saturate(s.r * 1.5) * on * (1 - s.g * .8));
}
// Summer's river, and the ferry on it with its picture in the water.
float3 samuraiFerry(SamuraiSheets things, float3 c, float2 q, float px, float row, SamuraiMood m, float3 blank, float half_, float z) {
    float shore = .325 + .02 * noise2(float2(q.x * 1.7 + z * .01, 3.)), wet = m.river * smoothstep(shore + .012, shore - .02, q.y) * smoothstep(.1, .5, m.seen) * m.clear;
    float far = saturate((shore - q.y) / .33);
    if (wet > 0) {
        float3 water = blank * mix(.80, .97, far);
        float2 p = float2(q.x * mix(3.4, 1.5, far) + z * .05, q.y * mix(210., 80., far));
        water = mix(water, samuraiInk, smoothstep(.50, .72, noise2(p) * .6 + noise2(p * float2(2.3, 1.7) + 9.) * .4) * .34);
        // Rings where the rain falls.
        for (int i = 0; i < 2; i++) {
            float cell = i == 0 ? .085 : .125;
            float2 r = float2(q.x, q.y * 3.2) / cell + float(i) * 5.3, id = floor(r); float k = hash2(id), life = z * (.55 + .3 * k) + k * 40., n = floor(life), age = life - n;
            float2 at = .5 + .3 * (hash22(id + fmod(n, 200.)) - .5);
            float d = abs(length(r - id - at) - age * .34);
            water = mix(water, samuraiInk, smoothstep(.028, .006, d) * (1 - age) * .55 * m.rain * step(.35, fract(k * 17. + n * .37)));
        }
        c = mix(c, water, wet);
    }
    float p = m.duel, big = row == 0 ? .74 : .80, x = row == 0 ? .38 - .0105 * p : 1.75 - .036 * p, line_ = .235;
    float seen = saturate((p - 3.) / 6.), there = m.clear * m.river;
    float2 f = float2((q.x - x) / big + .5, (q.y - line_) / big);
    if (seen <= 0 || abs(f.x - .5) > .56) return c;
    float turn_ = .010 * sin(z * .9), bob = .004 * sin(z * 1.3);
    float2 up = f; up.y += (f.x - .5) * turn_ + bob + .112;
    float2 lamp = float2(.1465 + .010 * sin(z * 1.7), .385);
    // Under the water line: the same once more, upside down and pulled apart by the waves.
    if (f.y < 0) {
        float2 down = float2(f.x + (noise2(float2(q.y * 130. - z * 1.3, q.x * 3.)) - .5) * (.02 - f.y * .16), .112 - f.y * 1.25 + bob);
        float4 s = samuraiThing(things, 14, down, big, px * 3.);
        float broken = smoothstep(.25, .6, noise2(float2(q.x * 9., q.y * 170. - z * .8))) * exp(f.y * 5.);
        c = mix(c, samuraiInk, saturate(s.r + s.g) * .62 * broken * there * smoothstep(.5, 1., seen));
        float2 l = (down - lamp) / float2(.040, .055);
        c = mix(c, samuraiRed * 1.1, exp(-dot(l, l) * .8) * .8 * broken * there * smoothstep(.7, 1., seen));
        // White water along the hull.
        c = mix(c, blank * 1.15, smoothstep(.010, .003, abs(f.y + .003 + .007 * noise2(float2(f.x * 26. + z, 1.)))) * smoothstep(.42, .30, abs(f.x - .5)) * smoothstep(.25, .6, noise2(float2(f.x * 31. - z * 1.4, 5.))) * .7 * there * seen);
        return c;
    }
    float4 s = samuraiThing(things, 14, up, big, px);
    samuraiLay(c, blank, s, seen * 1.15 - .1, 1., there);
    // The one color of the picture.
    float2 l = (up - lamp) / float2(.030, .040); float r = length(l), on = smoothstep(.8, 1., seen) * there, flick = .92 + .08 * noise2(float2(z * 5., 1.));
    float body = smoothstep(1.04, .96, r + .03 * noise2(l * 5.)), rib = .82 + .18 * smoothstep(.10, .3, abs(fract(l.y * 3.4) - .5));
    c = mix(c, samuraiRed * 1.2, .34 * exp(-r * .85) * (1 - body) * on * flick);
    c = mix(c, mix(samuraiRed * 1.12, float3(1.25, .50, .16), exp(-r * r * 3.2) * .75) * rib * flick, body * on);
    c = mix(c, samuraiInk, smoothstep(.06, .0, max(abs(l.x) - .45, abs(abs(l.y) - 1.) - .10)) * on);
    return c;
}

// The crane in the shallows: `e` from the middle of this screen.
float3 samuraiWader(SamuraiSheets things, float3 c, float2 e, float px, float2 foot, float big, SamuraiMood m, float3 blank, float z, float seen, bool water) {
    float2 f = (e - foot) / big + float2(.5, .05);
    float breath = .004 * sin(z * .8) * smoothstep(.4, .9, f.y);
    if (water && f.y < .05) {
        float2 down = float2(f.x + (noise2(float2(e.y * 90. - z * .9, e.x * 3.)) - .5) * (.02 + (.05 - f.y) * .14), .10 - f.y);
        float4 s = samuraiThing(things, 16, down, big, px * 3.);
        c = mix(c, samuraiInk, saturate(s.g) * .5 * smoothstep(.2, .6, noise2(float2(e.x * 9., e.y * 120. - z * .7))) * exp((f.y - .05) * 2.5) * seen * m.clear);
    }
    f.x += breath;
    float4 s = samuraiThing(things, 16, f, big, px);
    if (water) s *= float4(smoothstep(.045, .055, f.y), smoothstep(.045, .055, f.y), smoothstep(.045, .055, f.y), 1);
    samuraiLay(c, blank * 1.12, s, seen * 1.15 - .1, .96, m.clear);
    float2 crown = (f - float2(.408, .877)) / float2(.030, .013);
    return mix(c, samuraiRed, smoothstep(1.15, .8, length(crown)) * smoothstep(.8, 1., seen) * m.clear);
}
// The water under the row of screens: rings of rain, a crane, and above it, upside down, the ferry that passes there.
// `x`: from the middle of all screens, where the ferry is.
float3 samuraiShallows(SamuraiSheets things, float3 c, float2 e, float x, float px, SamuraiMood m, float3 blank, float z) {
    float seen = smoothstep(.1, .5, m.seen) * m.clear, far = saturate(e.y);
    float3 water = blank * mix(.99, .80, far);
    float2 p = float2(e.x * mix(1.1, 2.2, far) + z * .04, e.y * mix(26., 62., far));
    water = mix(water, samuraiInk, smoothstep(.50, .74, noise2(p) * .6 + noise2(p * float2(2.3, 1.7) + 9.) * .4) * .26);
    // The ferry's picture, pulled apart by the waves.
    float along = (x - (1.75 - .036 * m.duel)) / 1.15 + .5, deep = (1.03 - e.y) / 1.15;
    if (abs(along - .5) < .6) {
        float2 down = float2(along + (noise2(float2(e.y * 34. + z * .9, e.x * 2.)) - .5) * (.02 + .10 * deep), .10 + deep + .012 * sin(e.y * 60. + z * 1.6));
        float4 s = samuraiThing(things, 14, down, 1.15, px * 5.);
        float broken = smoothstep(.22, .62, noise2(float2(e.x * 3., e.y * 58. + z * .7))), on = smoothstep(.3, .9, saturate((m.duel - 3.) / 6.));
        water = mix(water, samuraiInk, saturate(s.r + s.g) * .60 * broken * exp(-deep * 1.0) * on);
        float2 l = (down - float2(.1465, .385)) / float2(.050, .085);
        water = mix(water, samuraiRed * 1.25, saturate(exp(-dot(l, l) * .7) * (.35 + .75 * broken)) * .85 * on);
    }
    for (int i = 0; i < 3; i++) {
        float cell = i == 0 ? .19 : i == 1 ? .29 : .43;
        float2 r = float2(e.x, e.y * 2.6) / cell + float(i) * 5.3, id = floor(r); float k = hash2(id), life = z * (.42 + .25 * k) + k * 40., n = floor(life), age = life - n;
        float2 at = .5 + .36 * (hash22(id + fmod(n, 200.)) - .5);
        float d = length(r - id - at), here = step(.35, fract(k * 17. + n * .37)) * m.rain * (1 - age);
        for (int j = 0; j < 2; j++) water = mix(water, samuraiInk, smoothstep(.016, .004, abs(d - max(age - .16 * float(j), 0.) * .34)) * here * (j == 0 ? .75 : .45));
        // The drop that jumps up again.
        water = mix(water, samuraiInk, smoothstep(.018, .008, length((r - id - at) * float2(1, .4) - float2(0, .05 * sin(min(age * 7., 3.14))))) * here * step(age, .45));
    }
    c = mix(c, water, seen);
    return samuraiWader(things, c, e, px, float2(.36, .20), .66, m, blank, z, saturate((m.duel - 1.) / 7.), true);
}

// MARK: Nobody there: a scroll without end
SamuraiMood samuraiYear(float2 q, float row, constant World &u, bool begins) {
    SamuraiMood m = {};
    float z = u.time.z, half_ = samuraiHalf(u), phase = fmod(z, 75.), late = saturate((half_ - q.x) / (2. * half_)) * 6.;
    float s = floor(z / 75.), local = phase - late;
    m.clock = z;
    if (local < 0) { s -= 1; m.clear = smoothstep(-.1, -3.2, local); m.seen = 1; }
    else { m.clear = 1; m.seen = saturate((local - .8) / 8.); }
    if (begins) m.seen = min(m.seen, saturate((u.time.x - .9 - .35 * late * .3) / 5.));
    m.season = fmod(s + 8., 4.); m.number = s + 8.;
    float p = local < 0 ? 75. : phase, calm = .55 + .45 * sin(z * .13);
    // A row of screens under another one does not show the same once more, but a detail of the same moment.
    m.near = u.all.w > u.frame.w * 1.5 && u.frame.y - u.all.y < u.frame.w * .3 ? 1. : 0.;
    m.disc = row == 0 ? float2(.34, .64) : float2(.89, .60); m.big = row == 0 ? .25 : .34;
    m.wind = .35 + .25 * calm;
    float on = smoothstep(.15, .6, m.seen) * m.clear;
    if (m.season == 1) { m.duel = p; m.river = row == 0 ? 1. : smoothstep(2.5, 1.7, abs(q.x - .1)); m.rain = smoothstep(12., 20., p) * smoothstep(70., 60., p); m.storm = max(m.rain * .85, .45 * on) ; m.wind += .9 * smoothstep(26., 34., p) * smoothstep(56., 46., p); }
    if (m.season == 2) { m.sun = on; m.wind += .35; m.duel = p; m.wind *= 1 - .75 * smoothstep(46., 50., p) * smoothstep(58., 54., p); }
    if (m.near > 0) { if (m.season == 1) m.river = 1; if (m.season == 2) { m.sun = 0; m.river = .75; } }
    if (m.season == 3) { m.disc.y = .80; m.snow = on; m.moon = on * (1 - m.near); m.wind *= .5; }
    return m;
}
float3 samuraiScroll(Corner in, constant World &u, SamuraiSheets strips, SamuraiSheets things, texture2d<float> signs, bool begins) {
    float px = 1. / u.frame.w / u.time.w, row = samuraiRow(u), z = u.time.z, half_ = samuraiHalf(u);
    float2 global = globalPoint(in, u), q = samuraiPlace(in, u);
    SamuraiMood m = samuraiYear(q, row, u, begins);
    // The other one's blade: for a breath the whole picture is in two pieces that do not fit.
    float2 cut = samuraiCut(global, q.y, u);
    float hit = m.season == 2 ? m.duel - 52. : -1.;
    float slip = hit > .5 ? .022 * smoothstep(.5, .9, hit) * (1 - smoothstep(5., 7., hit)) : 0;
    q += normalize(float2(1, .08)) * (cut.y > 0 ? slip : -slip);
    float night = smoothstep(17., 21., u.origin.w) + smoothstep(7.5, 5., u.origin.w);
    m.night = saturate(night);
    float3 blank = samuraiSheet * mix(float3(1.), float3(.93, .96, 1.02), m.snow * .6);
    float3 c = samuraiLand(strips, things, q, px, row, m, blank);
    // From the middle of this screen, and half its width.
    float side_ = .5 * u.frame.z / u.frame.w; float2 e_ = float2((in.at.x - .5) * 2. * side_, q.y);
    float t = z;
    // Cranes, far enough to be few and near enough to be seen.
    if (m.season == 0 || m.season == 3) {
        float p = fmod(z, 75.), go = m.season == 0 ? p - 20. : p - 34.;
        for (int i = 0; i < 7; i++) {
            float k = hash1(float(i) + 2.), big = mix(.13, .29, k) * (row == 0 ? 1. : 1.25);
            float2 at = float2(half_ + 1.2 + float(i) * .30 + k * .3 - go * (half_ * 2. + 5.) / 38., .60 + .24 * hash1(float(i) + 9.) + .03 * sin(z * .5 + k * 9.) + row * .02);
            if (m.season == 3 && i > 2) break;
            float2 f = (q - at) / big + .5;
            if (any(f < 0.) || any(f > 1.)) continue;
            float beat = fract(z * (.46 + .12 * k) + k); int one = int(beat * 16.) % 16;
            f.y -= .035 * cos(beat * 6.283);
            float4 s = samuraiThing(things, 4, (clamp(f, .01, .99) + float2(one % 4, one / 4)) * .25, big * 4., px);
            samuraiLay(c, blank * 1.10, s, 1.2, mix(.7, 1., k), m.clear);
            float2 crown = (f - float2(.175, .583)) * float2(1, 1.5);
            c = mix(c, samuraiRed, smoothstep(.022, .010, length(crown)) * m.clear);
        }
    }
    c = samuraiFront(strips, things, c, q, px, row, m, blank, half_);
    if (m.season == 2) {
        SamuraiMood late = m; late.seen = saturate((m.duel - 26.) / 5.); late.clear *= smoothstep(72., 66., m.duel + .5 * hash1(1.));
        float2 a = m.disc + float2(-.27, -m.disc.y + .12), b = m.disc + float2(.27, -m.disc.y + .12);
        // They stand, they pass each other in one instant, they stand.
        float pass = smoothstep(-.06, .10, hit); a.x += .54 * pass + .02 * smoothstep(.1, 1.2, hit); b.x -= .54 * pass + .02 * smoothstep(.1, 1.2, hit);
        float size = row == 0 ? .40 : .44, moving = pass * (1 - pass) * 4.;
        if (m.near > 0) {
            // Only the hand on the sword, until it is drawn. Then nobody is there any more.
            float big = 1.16; float2 f = float2(1 - (side_ + .018 - e_.x) / big, (e_.y + .10) / big); // a little over the edge
            f += float2(-.003, .002) * sin(z * .9) + float2(.0016, .001) * noise2(float2(z * 9., 2.)) * smoothstep(44., 51., m.duel);
            float4 s = samuraiThing(things, 15, f, big, px);
            samuraiLay(c, blank * 1.05, s, late.seen * 1.15 - .1, 1., late.clear * smoothstep(.05, -.02, hit));
        }
        else if (late.seen > 0) {
            float2 e = q; e.x += moving * .05 * (noise2(float2(q.y * 90., 1.)) - .5);
            c = samuraiPerson(things, c, e, px, 0, a, size, true, late, blank, 1. - .5 * moving);
            c = samuraiPerson(things, c, e, px, 1, b, size, true, late, blank, 1. - .5 * moving);
        }
        if (hit > 0 && hit < 1.6) {
            float flash = exp(-hit * 9.);
            c = mix(c, 1 - c, flash * .55);
            c += float3(1., .97, .9) * exp(-abs(cut.y) / (.0012 + .008 * flash)) * 3. * flash;
        }
        c = mix(c, samuraiInk * .5, smoothstep(.0022, .0008, abs(cut.y)) * smoothstep(.2, .5, hit) * (1 - smoothstep(5., 7., hit)));
    }
    // Bamboo in summer, blossoms in spring; in summer a ferry crosses.
    bool plants = m.season == 1 || m.season == 0;
    if (plants) c = samuraiPlants(things, c, q, px, row, m, blank, z, false);
    if (m.season == 1 && m.near > 0) c = samuraiShallows(things, c, e_, (global.x - u.all.x - u.all.z * .5) / u.frame.w, px, m, blank, z);
    else if (m.season == 1) c = samuraiFerry(things, c, q, px, row, m, blank, half_, z);
    if (m.season == 3 && m.near > 0) c = samuraiWader(things, c, e_, px, float2(.26, .17), .60, m, blank, z, saturate((m.seen - .3) / .6), false);
    c = samuraiReeds(strips, c, q, px, row, m, blank, m.season == 2 ? 1.05 : m.season == 1 ? .85 : .66);
    if (plants) c = samuraiPlants(things, c, q, px, row, m, blank, z, true);
    if (m.rain > 0) {
        float r = samuraiRain(q, fmod(z, 600.)) * m.rain;
        c = mix(c, samuraiInk * 2.2, r * .55 * smoothstep(.1, .5, max(c.r, c.b))); c += r * .16 * (1 - smoothstep(.1, .5, c.r));
        // Light far behind the clouds.
        float strike = pow(noise2(float2(floor(z * .37), 3.)), 5.) * exp(-fract(z * .37) * 6.) * (.5 + .5 * sin(z * 60.));
        c += .42 * strike * smoothstep(.2, .9, q.y) * m.rain;
    }
    float kind = m.season == 0 ? 0. : m.season == 2 ? 1. : 2.;
    if (m.season != 1) {
        float amount = (m.season == 3 ? .85 : m.season == 0 ? .34 : .20) * smoothstep(.4, 1., m.seen) * m.clear;
        float4 fall = samuraiFall(q, z, m.wind, kind, amount, px);
        c = c * (1 - fall.a) + fall.rgb;
    }
    // The season's name with a seal, as a scroll would have it, moving along with the land.
    float at = fmod(q.x + z * .012 + row * 2.3 + 40., 7.2) - .55;
    float2 e = (float2(at, q.y) - float2(0, .80)) / .115;
    if (abs(e.x) < 1. && e.y > -1.8 && e.y < 1.) {
        float2 rough = (float2(noise2(e * 9.), noise2(e * 9. + 7.)) - .5) * .045;
        float word = smoothstep(.38, .62, samuraiSign(signs, 3 + int(m.season), (e + rough) * .5 + .5)) * smoothstep(.22, .42, noise2(float2(e.x * 5. + e.y, e.y * 26.)) * .5 + noise2(global * .4) * .3 + .22);
        float2 g = (e - float2(.0, -1.32)) / .30;
        float seal = smoothstep(.05, -.05, toBox(g, float2(.82), .12) + (noise2(g * 6.) - .5) * .12) * (1 - .95 * samuraiSign(signs, 7, g * .55 + .5));
        float on = smoothstep(.75, .95, m.seen) * m.clear;
        c = mix(mix(c, samuraiInk, word * .92 * on), samuraiRed, seal * .92 * on);
    }
    c *= samuraiFibers(things, global + float2(z * 14.5, 0));
    // The silk edge of the scroll above and below.
    float edge = min(in.at.y, 1 - in.at.y) * u.frame.w;
    float2 v = in.at - .5;
    c *= 1 - dot(v, v) * .55; c *= smoothstep(-6., 60., edge) * .25 + .75;
    // In the evening it hangs in the light of a lamp.
    float lamp = .56 + .30 * (.5 + .5 * cos((q.x - .2) * 3.5343)) * exp(-pow(q.y - .60, 2.) * 1.9) + .010 * sin(z * 7.) * sin(z * 3.1);
    c *= mix(float3(1.), mix(float3(1.04, .955, .83), float3(.66, .77, .97), m.snow) * lamp * 1.12, m.night);
    return c;
}

// MARK: Short ones, over the desktop
float samuraiHair(float along, float v, float seed) { return noise2(float2(v * 26. + seed * 13., along * 2.1)) * .6 + noise2(float2(v * 85., along * 7. + seed)) * .4; }
// A dry stroke along a line: how much ink, and how much light at its edge so that it is seen over dark too.
float2 samuraiSwipe(float2 p, float2 a, float2 b, float wide, float head, float dry, float seed) {
    float2 d = b - a; float len = max(length(d), 1e-3); d /= len;
    float x = dot(p - a, d) / len, v = dot(p - a, float2(-d.y, d.x)) + sin(x * 3.14159) * wide * .5;
    float press = smoothstep(-.02, .10, x) * mix(1., .45, smoothstep(.55, 1., x)); v /= wide * max(press, .05);
    if (abs(v) > 1.6 || x < -.05 || x > 1.05) return float2(0);
    float hair = samuraiHair(x * len * 2., v, seed), level = dry + .35 * smoothstep(.3, 1., x);
    float on = step(x, head) * smoothstep(-.02, .01, x) * smoothstep(1.03, .97, x + (hair - .5) * .1);
    float ink = smoothstep(1.02, .88, abs(v) + (hair - .5) * .35) * smoothstep(level - .09, level + .09, hair + .05) * on;
    return float2(ink, on * smoothstep(1.55, 1., abs(v)) * smoothstep(.7, 1., abs(v)));
}
float4 samuraiSealShape(float2 e, texture2d<float> signs, int which, float seed) {
    float body = smoothstep(.02, -.02, toBox(e, float2(.86), .10) + (noise2(e * 7. + seed) - .5) * .07 + (noise2(e * 30.) - .5) * .03);
    float frame = smoothstep(.02, -.01, abs(toBox(e, float2(.74), .05)) - .012), word = samuraiSign(signs, which, e * .62 + .5);
    float paste = .82 + .18 * noise2(e * 22.), holes = smoothstep(.17, .24, noise2(e * 11. + 4.) * .6 + noise2(e * 41.) * .4);
    float ink = body * (1 - max(word, frame * .8)) * paste * holes, bare = body * max(word, frame * .8) * .93;
    return float4(samuraiRed * 1.05 * ink + float3(.93, .89, .81) * bare, ink + bare);
}
float4 samuraiShort(Corner in, constant World &u, constant float4 *windows, SamuraiSheets strips, SamuraiSheets things, texture2d<float> signs) {
    float t = u.time.x, px = 1. / u.frame.w; int kind = u.kind.x;
    float2 g = globalPoint(in, u), h = float2(u.frame.w), q = (g - u.origin.xy) / h;
    bool here = all(abs(u.frame.xy + u.frame.zw * .5 - u.origin.xy) <= u.frame.zw * .5 + 1.);
    float grain = noise2(g * .4);
    float4 c = float4(0);
    if (kind == ping) {
        float2 from = (u.from.xy - u.origin.xy) / h, half_ = max(u.from.zw / h, .08), e = abs(q) - half_;
        // The brush that carried it.
        float fade = 1 - smoothstep(.35, .95, t);
        if (length(from) > .05) {
            float2 s = samuraiSwipe(q, from, float2(0), .085, smoothstep(0., .22, t) * 1.05, .20 + .5 * smoothstep(.2, 1., t), 3.);
            c = float4(samuraiInk * s.x, s.x * .9) * fade; c.rgb += float3(.62, .59, .53) * s.y * .35 * fade * (.4 + .6 * grain);
        }
        // One stroke around it, thick at the start and dry at the end.
        float age = t - .17;
        if (age > 0) {
            float around_ = (atan2(-q.x / half_.x, q.y / half_.y) / 6.28318 + 1.03), at = fract(around_), out_ = length(max(e, 0.)) + min(max(e.x, e.y), 0.) - .012;
            float wide = .015 * (1.25 - .85 * at) * (.8 + .4 * noise2(float2(at * 23., 2.))), v = out_ / wide, hair = noise2(float2(v * 5. + 3., at * 60.)) * .6 + noise2(float2(v * 13., at * 240.)) * .4;
            float level = .10 + .52 * at + .4 * smoothstep(.45, 1.3, age), ink = smoothstep(1.05, .85, abs(v) + (hair - .5) * .4) * smoothstep(level - .1, level + .1, hair + .06) * step(at, age / .26);
            float gone = 1 - smoothstep(.7, 1.35, age);
            c = over(float4(samuraiInk, 1) * ink * gone, c); c.rgb += float3(.66, .62, .56) * smoothstep(2.1, 1., abs(v)) * smoothstep(.7, 1.1, abs(v)) * step(at, age / .26) * gone * .55 * (.3 + grain * .7);
            float tip = exp(-pow((at - age / .26) * 60., 2.)) * exp(-v * v * .5) * step(age, .27); c.rgb += samuraiRed * tip * 1.3;
        }
    } else if (kind == done) {
        // A seal comes down and stays for a moment.
        float2 e = q - (here ? float2(0, .02) : float2(99)); float hit = t - .20, big = .155 * (1 + .9 * pow(saturate(1 - t / .20), 1.5));
        e += .004 * exp(-max(hit, 0.) * 14.) * sin(t * 120.) * step(0., hit); e = turn(-.05) * e / big;
        if (all(abs(e) < 1.6)) {
            float on = hit < 0 ? smoothstep(0., .2, t) * .55 : 1, gone = 1 - smoothstep(2.3, 3.2, t + (grain - .5) * .5);
            float4 s = samuraiSealShape(e, signs, 0, 1.);
            c = float4(0, 0, 0, .34 * exp(-max(toBox(e - float2(.03, -.05), float2(.86), .1), 0.) * 7.) * on * gone);
            s.rgb *= 1 + .25 * exp(-max(hit, 0.) * 5.) * step(0., hit); c = over(s * on * gone, c);
        }
        // Wet paste is pressed out, and a breath of air goes over all screens.
        float r = length(q), ring_ = r - hit * 1.5; 
        if (hit > 0) c.rgb += float3(.85, .72, .60) * exp(-pow(ring_ * 7., 2.)) * .16 * exp(-hit * 2.2) * smoothstep(.35, .75, noise2(float2(atan2(q.y, q.x) * 9., r * 3.)));
        float4 fall = samuraiFall(samuraiPlace(in, u) + float2(0, .3 * t), 20. + t * 2.6, 1.2, 0, .30, px) * smoothstep(.2, .6, t) * (1 - smoothstep(2., 3.3, t));
        c = over(fall, c);
    } else if (kind == alert) {
        // Ink breaks in from the edges, and one red stroke goes through.
        float2 v = in.at; float side = min(min(v.x, 1 - v.x) * u.frame.z / u.frame.w, min(v.y, 1 - v.y)), warp = fbm2(q * 4.) - .5, fine = fbm2(q * 19. + warp) - .5;
        float rise = smoothstep(.0, .35, t) * (1 - smoothstep(1.9, 3.2, t)), beat = 1 + .16 * exp(-fmod(t, 1.05) * 4.);
        float e = side + warp * .24 + fine * .10, reach_ = .19 * rise * beat, ink = smoothstep(reach_, reach_ - .07, e);
        c = float4(samuraiInk * .5, 1) * ink * .84 * rise;
        c.rgb += samuraiRed * exp(-pow((e - reach_) * 62., 2.)) * rise * .62;
        if (here) {
            float2 s = samuraiSwipe(q + float2(0, warp * .02), float2(-.62, .24), float2(.62, -.22), .062, smoothstep(.10, .24, t) * 1.05, .16 + .5 * smoothstep(1.4, 3., t), 5.);
            // It breaks in the middle.
            float gone = 1 - smoothstep(1.9, 2.9, t), gap = smoothstep(.0, .014, abs(q.x + .35 * q.y + .03 * (noise2(float2(q.y * 40., 2.)) - .5)) - .012 * smoothstep(.3, .36, t));
            c = over(float4(samuraiRed * 1.05, 1) * s.x * gone * gap * .96, c); c = over(float4(0, 0, 0, s.y * .3 * gone), c);
            float2 z = (q - float2(.0, -.25)) / .115; float on = smoothstep(.42, .46, t) * gone;
            c = over(float4(0, 0, 0, .3 * on * exp(-max(toBox(z, float2(.86), .1), 0.) * 6.)), c);
            c = over(samuraiSealShape(z, signs, 1, 5.) * on, c);
        }
    } else if (kind == act && here) {
        bool only = u.from.z > 0 && u.from.z < 2.;
        float2 way = normalize(float2(.94, -.36)), up = float2(-way.y, way.x), p = q; float a = dot(p, way), b = dot(p, up);
        if (!only) {
            // Each window falls in two halves of dark paper.
            float age = max(t - .24, 0.), slip = .05 * smoothstep(0., .16, age), part = .95 * pow(age, 1.9), gone = 1 - smoothstep(.72, 1.05, age);
            if (t > .14) for (int i = 0; i < u.count.x; i++) {
                float4 w = windows[i];
                if (any(abs(w.xy - u.frame.xy - u.frame.zw * .5) > u.frame.zw * .5 + 40.)) continue;
                bool found = false; float shade_ = 0;
                for (int k = 0; k < 2; k++) {
                    float s = k == 0 ? 1. : -1., wind_ = hash2(w.xy * .01 + s) - .5;
                    float2 move = way * slip * s + up * s * part * (.8 + .3 * wind_) + float2(0, -.22 * age * age);
                    float2 r = g - move * h - w.xy; r = turn(-s * age * age * .10 * (1 + wind_)) * r;
                    float side = dot((r + w.xy - u.origin.xy) / h, up) * s - .0006 * step(.24, t);
                    float2 e = abs(r) - w.zw + 10.; float out_ = length(max(e, 0.)) + min(max(e.x, e.y), 0.) - 10.;
                    float torn = (noise2(r * .11) - .5) * .003 * step(.24, t);
                    if (side + torn > 0 && out_ < 0) {
                        float f = samuraiFibers(things, r + w.xy), wash = noise2(r * .006 + w.xy);
                        float3 m = mix(float3(.035, .042, .062), float3(.085, .098, .130), wash) * f;
                        m += float3(.55, .60, .66) * exp(-(side + torn) * 300.) * smoothstep(0., .06, age) + float3(.10, .12, .15) * smoothstep(3., 0., -out_);
                        m += float3(.05) * exp(-(side) * 14.) * smoothstep(0., .2, age);
                        c = over(c, float4(m, 1) * gone * smoothstep(.14, .19, t)); found = true; break;
                    }
                    shade_ = max(shade_, .4 * exp(-max(max(out_ / 60., -side * 24.), 0.)) * gone);
                }
                if (found && c.a > .98) break;
                c = over(c, float4(0, 0, 0, shade_ * smoothstep(.14, .24, t)));
            }
            // The blade's light, thinner than a hair and very bright.
            float head = mix(-1.15, 1.15, smoothstep(.03, .15, t)), behind = head - a, age2 = max(t - .15, 0.), on = step(0., behind);
            float light = on * exp(-behind * 1.1) * exp(-age2 * 9.), width_ = .0011 + .006 * exp(-pow((a - head + .22) * 4., 2.));
            c.rgb += float3(.92, .97, 1.) * light * (3.4 * exp(-pow(b / width_, 2.)) + .55 * exp(-abs(b) * 34.));
            c.rgb += float3(.9, .95, 1.) * .16 * exp(-pow((t - .15) * 14., 2.));
        }
        // Wind: a few pale threads of it.
        float gust = smoothstep(.05, .4, t) * (1 - smoothstep(.8, 1.5, t)), y = in.at.y + .05 * sin(in.at.x * 4. + 1.) + .02 * sin(in.at.x * 11.);
        float thread_ = pow(noise2(float2(in.at.x * 1.4 - t * 3.4, y * 46.)), 7.) * smoothstep(.3, .8, noise2(float2(in.at.x * 2. - t * 2.2, y * 5.)));
        c.rgb += float3(.72, .76, .80) * thread_ * gust * (only ? .60 : .22);
        float4 fall = samuraiFall(q + float2(0, .2), 9. + t * 3.2, 1.6, 0, only ? .22 : .42, px) * smoothstep(.12, .35, t) * (1 - smoothstep(.9, 1.5, t));
        c = over(fall, c);
    } else if (kind == cut) {
        // Two dark halves shut along the line of the cut.
        float2 line_ = samuraiCut(g, in.at.y, u); float open = 1.15 * (1 - smoothstep(0., .24, t)), e = abs(line_.y) - open;
        float f = samuraiFibers(things, g);
        c = float4(float3(.030, .036, .055) * f * (1 - smoothstep(.16, .30, t)), 1) * smoothstep(-.002, .002, e + .002);
        c.rgb += float3(.95, .97, 1.) * (exp(-abs(e) * 260.) * .7 + exp(-abs(line_.y) * 200.) * 1.8 * smoothstep(.17, .23, t)) * (1 - smoothstep(.24, .32, t));
        if (t > .30) c = float4(0, 0, 0, 1);
    }
    return c;
}
fragment float4 samuraiShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], SamuraiSheets strips [[texture(0)]], SamuraiSheets things [[texture(1)]], texture2d<float> signs [[texture(2)]]) {
    int kind = u.kind.x;
    if (kind == enter) return samuraiEnter(in, u, strips, things, signs);
    if (kind == away) {
        float2 q = samuraiPlace(in, u);
        // The paper comes in as if wetted: from many places at once.
        float n = noise2(q * 3.) * .6 + noise2(q * 14.) * .3 + .1 * noise2(q * 60.), on = smoothstep(n - .12, n + .12, u.time.x / 1.5 * 1.24 - .12);
        if (on <= 0) return float4(0);
        return float4(samuraiScroll(in, u, strips, things, signs, true), 1) * on;
    }
    if (kind == wake) {
        // Wet places open in the scroll, with ink gathered at their rims, and the desktop is behind.
        float t = u.time.x; float2 d = (globalPoint(in, u) - u.origin.xy) / u.frame.w; float far = max(u.origin.z / u.frame.w, .9), r = length(d) / far;
        float n = fbm2(d * 3.2) * .62 + fbm2(d * 13.) * .38, hole = smoothstep(.15, 2.7, t) * 1.75 - r - (n - .5) * 1.1 * smoothstep(.1, .9, t) - .36;
        if (hole > .13) return float4(0);
        float3 c = samuraiScroll(in, u, strips, things, signs, false);
        float ink = smoothstep(-.16, .02, hole) * (.55 + .8 * (n - .2)), a = 1 - smoothstep(.04, .10, hole + (n - .5) * .05);
        c = mix(c, samuraiInk, saturate(ink)); c += samuraiRed * .5 * exp(-pow((hole - .045) * 90., 2.));
        return float4(c, 1) * a * (1 - smoothstep(2.9, 3.3, t));
    }
    return samuraiShort(in, u, windows, strips, things, signs);
}

// MARK: Behind the windows: the same land at night, in deep blue ink
float3 samuraiNight(SamuraiSheets strips, SamuraiSheets things, texture2d<float> none, float2 q, float px, float row, float t, float2 moon, float big, float wind) {
    float x = q.x + row * 7.3, y = q.y, z = t / 7200.;
    float mist = noise2(float2(x * 1.1 - t * .010, y * 3.)) * .6 + noise2(float2(x * 2.7 + t * .014, y * 7. + 5.)) * .4;
    float2 d = q - moon; float r = length(d);
    float3 c = mix(float3(.062, .092, .138), float3(.018, .028, .052), smoothstep(.25, 1.05, y + (mist - .5) * .4));
    c += float3(.110, .140, .170) * exp(-r * 3.0) * (.5 + mist) + float3(.090, .105, .115) * exp(-r * 11.);
    float disc = smoothstep(big + px * 1.5, big - px * 1.5, r);
    c = mix(c, float3(.56, .58, .56) * (.80 + .30 * noise2(d * 26. + 4.)) * (.8 + .2 * smoothstep(-big, big, d.y - d.x)), disc * .92);
    // A thin cloud goes over the moon.
    c = mix(c, float3(.055, .075, .105), smoothstep(.50, .85, fbm2(float2(q.x * 1.7 - t * .016, y * 6. + 2.))) * .8 * smoothstep(.4, .1, r));
    float glow = exp(-abs(q.x - moon.x) * .85);
    // There is one moon only: the hills before it stand lower, so that none ever hides it for long.
    for (int i = 0; i < 3; i++) {
        float low = (i == 0 ? .30 : i == 1 ? .10 : 0.) * exp(-(q.x - moon.x) * (q.x - moon.x) * 3.2);
        float scale = i == 0 ? 1.45 : i == 1 ? 1.15 : 1., base = i == 0 ? .25 : i == 1 ? .11 : -.10, period = 6144. * scale / 1080.;
        float4 s = samuraiStrip(strips, i, x + float(i) * 2.1 + z * period * float(i + 1), y - base + low, scale, px);
        float foot = smoothstep(base + .02, base + (i == 2 ? .16 : .25), y + (mist - .5) * .26);
        if (i == 2) foot *= smoothstep(.40, .62, noise2(float2(x * .42 + z * period * 3. * .42, 4.)));
        float3 body = i == 0 ? float3(.047, .070, .106) : i == 1 ? float3(.026, .041, .067) : float3(.011, .018, .032);
        c = mix(c, body * (1 - .45 * s.r) + float3(.070, .088, .106) * s.g * (.35 + glow) * (i == 2 ? .7 : 1.), s.b * foot);
        c += float3(.050, .070, .096) * (1 - foot) * smoothstep(.0, .25, y) * (.25 + mist) * (.4 + glow) * .55;
    }
    float g = samuraiGust(x, t * .55, wind);
    float h = q.y * 1080. / 640. / .92;
    if (h < 1.) {
        float bend = g * h * h * .13;
        float4 s = samuraiStrip(strips, 3, x - bend, q.y + bend * .3, .92, px);
        c = mix(c, float3(.007, .012, .022), saturate(s.r + s.g * 1.2) * .93);
    }
    return c;
}
fragment float4 samuraiBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], SamuraiSheets strips [[texture(0)]], SamuraiSheets things [[texture(1)]], texture2d<float> signs [[texture(2)]]) {
    float px = 1. / u.frame.w / u.time.w, row = round((u.frame.y - u.all.y) / (u.frame.w * .8));
    float2 g = globalPoint(in, u), q = float2((g.x - u.all.x) / u.frame.w, in.at.y);
    // One moon for a row of screens, at one place of the whole picture, so that its light goes on over the edges.
    float2 moon = float2(u.all.z / u.frame.w * (u.count.w > 1 ? .575 : .76), .77);
    float3 c = samuraiNight(strips, things, signs, q, px, row, u.time.z, moon, .062, .5);
    c *= samuraiFibers(things, g);
    float2 v = in.at - .5; c *= 1 - dot(v, v) * .5;
    return float4(c, 1);
}

// MARK: The live screen: a folding screen of paper dyed with indigo, painted with silver and gold
constant float3 samuraiSilver = float3(.52, .57, .62), samuraiGold = float3(.78, .56, .25);
// A stalk from its root to `tall`, that has grown to `grown` (all in points).
float4 samuraiStalk(float2 p, float tall, float grown, float state, float seed, float shoots, float t, float k, SamuraiSheets things) {
    float4 c = float4(0);
    if (p.x < -90. * k || p.x > 200. * k || p.y < -20. * k || p.y > tall + 60. * k) return c;
    float w = 9.5 * k, sway = (p.y / tall) * (p.y / tall) * 5. * k * sin(t * .7 + seed * 40.), breaks = state == 2 ? grown * .62 : 1e6;
    // How high it wants to grow: a thin line, and a gold ring at the top.
    float goal = smoothstep(1.1, .3, abs(p.x)) * step(grown, p.y) * step(p.y, tall) * step(.55, fract(p.y / (13. * k)));
    c = float4(samuraiSilver, 1) * goal * .30;
    c = over(float4(samuraiGold, 1) * smoothstep(1.5 * k, .5 * k, abs(length(p - float2(0, tall)) - 6. * k)) * .75, c);
    float2 e = p; e.x -= sway;
    if (state == 2) {
        // The upper part hangs over, held by a few fibers.
        float2 v = p - float2(4. * k, breaks - 3. * k), dir = float2(.56, -.83), l = float2(dot(v, float2(dir.y, -dir.x)), dot(v, dir));
        if (l.y > 3. * k * sin(l.x * 1.7 / k) && l.y < grown - breaks && abs(l.x) < w * 1.3 && v.x > 0) e = float2(l.x, breaks + l.y);
        else if (p.y > breaks + (6. * sin(p.x * .9 / k) + 4. * sin(p.x * 2.3 / k)) * k) e = float2(1e3);
    }
    float ends = grown;
    float seg = 46. * k, id = floor(e.y / seg), f = fract(e.y / seg);
    if (e.y > 0 && e.y < ends) {
        float wide = w * (1.08 - .16 * sin(f * 3.14159)) * mix(1.1, .72, e.y / tall), v = e.x / wide, in_ = smoothstep(1.06, .94, abs(v));
        float streak = noise2(float2(e.x * 1.3 / k + seed * 90., e.y * .03 / k)), light = .30 + .75 * exp(-pow((v + .38) * 2.6, 2.)) + .16 * exp(-pow((v - .8) * 6., 2.));
        float3 tint = state == 2 ? float3(.42, .36, .34) : state == 3 ? float3(.46, .50, .50) : mix(float3(.40, .52, .50), samuraiGold * 1.05, state == 1 ? .75 : .0);
        float joint = exp(-pow((f - .015) * seg / (2.2 * k), 2.)) + exp(-pow((f - .985) * seg / (2.2 * k), 2.));
        float3 body = tint * light * (.72 + .45 * streak) * (1 - .35 * smoothstep(.0, .12, f) * smoothstep(.3, .12, f)) + tint * joint * .55;
        c = over(float4(body, 1) * in_ * .96 * smoothstep(0., 16. * k, p.y + 5. * k * sin(p.x * .8 / k)), c);
    }
    // Leaves at the joints, more of them near the top.
    for (int i = 0; i < 9; i++) {
        float n = float(i), at = ends - n * seg * .72 - 6. * k; if (at < seg * .6) break;
        if (state == 2 && at > breaks - 8. * k) continue;
        float s = hash1(seed * 91. + n * 3.1), side = fmod(n, 2.) < .5 ? -1. : 1., angle = side * (.55 + .85 * s) + .05 * sin(t * 1.1 + n * 2. + seed * 9.);
        float2 l = turn(angle) * (p - float2(sway + side * w * .4, at)); l.x += .0035 / k * l.y * l.y * side * -1.;
        float len = (34. + 34. * s) * k * (side < 0 ? 1. : .56), a = l.y / len;
        if (a < 0 || a > 1) continue;
        float wide = 6.2 * k * pow(a * 1.02, .55) * (1 - a) * 2.0, v = l.x / max(wide, .1), on = smoothstep(1.1, .85, abs(v));
        float dry = smoothstep(.28, .42, noise2(float2(l.x * 1.1 / k + n * 9., l.y * .06 / k)) + .4 - a * .35);
        float3 tint = (state == 1 ? mix(float3(.40, .50, .46), samuraiGold, .6) : state == 2 ? float3(.30, .27, .27) : float3(.33, .46, .43)) * (.62 + .5 * s) * (1 + .35 * exp(-v * v * 30.));
        c = over(float4(tint, 1) * on * dry * .92, c);
    }
    // Its top is wet while it grows.
    if (state == 0) c.rgb += float3(.75, .86, .82) * exp(-dot(p - float2(sway, ends), p - float2(sway, ends)) / (60. * k * k)) * (.35 + .20 * sin(t * 1.6 + seed * 30.));
    // One small shoot for each sub-agent.
    for (int i = 0; i < min(int(shoots), 6); i++) {
        float n = float(i), hx = (i % 2 == 0 ? -1. : 1.) * (19. + 8. * floor(n / 2.)) * k, high = (52. + 26. * hash1(n + seed * 7.) + 4. * sin(t * .9 + n)) * k; float2 l = p - float2(hx + .06 * p.y * (hx > 0 ? 1. : -1.), 0);
        float a = l.y / high; if (a < 0 || a > 1) continue;
        float wide = 6. * k * (1 - a * a), v = l.x / wide, on = smoothstep(1.1, .85, abs(v)), husk = .6 + .4 * step(.5, fract(a * 4. + abs(v) * .35));
        c = over(float4(mix(float3(.40, .52, .44), samuraiGold, .35) * husk * (.5 + .7 * exp(-pow((v + .3) * 2., 2.))), 1) * on, c);
    }
    return c;
}
fragment float4 samuraiPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], SamuraiSheets strips [[texture(1)]], SamuraiSheets things [[texture(2)]], texture2d<float> signs [[texture(3)]]) {
    float2 size = u.frame.zw, p = in.at * size; float k = min(size.x / 1920., size.y / 1080.), px = 1. / u.frame.w / u.time.w, t = u.time.z;
    float fold = size.x / 6., id = floor(p.x / fold), f = fract(p.x / fold); bool odd = fmod(id, 2.) > .5;
    float2 q = float2(p.x / size.y, in.at.y);
    // Sun or moon on their way over the hills.
    float hour = u.origin.w; bool isDay = hour >= 6 && hour < 18; float way = isDay ? (hour - 6.) / 12. : fract((hour + 6.) / 12.);
    float left = 4.12 * fold / size.y, right = 5.88 * fold / size.y;
    float2 star = float2(mix(left, right, way), .765 + .155 * sin(way * 3.14159));
    float3 c = float3(.017, .030, .072) * (.75 + .9 * fbm2(q * 2.3 + 3.));
    // The land in silver, strong on the right, only a breath under the words.
    float open = smoothstep(3.75 * fold, 4.25 * fold, p.x), low = smoothstep(.34, .0, in.at.y);
    float mist = noise2(float2(q.x * 1.3 - t * .008, q.y * 4.)) * .6 + noise2(float2(q.x * 3.1 + t * .011, q.y * 9.)) * .4;
    bool alone = u.count.y == 0; float strength = mix(alone ? .95 : .18 + .55 * low, 1., open);
    float2 d = q - star; float r = length(d);
    c += (isDay ? float3(.15, .040, .018) : float3(.055, .070, .090)) * exp(-r * 5.) * open;
    float arc = abs(length((q - float2((left + right) * .5, .765)) / float2((right - left) * .5, .155)) - 1.) * .155;
    c += samuraiGold * smoothstep(.0016, .0004, arc) * step(.765, q.y) * open * .45 * step(.4, fract(atan2(q.y - .765, (q.x - (left + right) * .5) * .4) * 14.));
    float disc = smoothstep(.0385, .0365, r + (noise2(d * 90.) - .5) * .0008);
    c = mix(c, isDay ? samuraiRed * (.82 + .3 * noise2(float2(d.x * 30., d.y * 260.))) : float3(.74, .77, .76) * (.78 + .3 * noise2(d * 60.)), disc);
    for (int i = 0; i < 2; i++) {
        float scale = open > .5 ? (i == 0 ? .50 : .42) : alone ? (i == 0 ? 1.25 : 1.) : (i == 0 ? .82 : .62), base = open > .5 ? (i == 0 ? .610 : .575) : (i == 0 ? .02 : -.06);
        float4 s = samuraiStrip(strips, i, q.x + float(i) * 1.7 + 1.3 + t / 7200. * 6144. * scale / 1080. * float(i + 1), q.y - base, scale, px);
        float foot = smoothstep(base + .01, base + .13, q.y + (mist - .5) * .12), on = strength * foot;
        c = mix(c, float3(.014, .022, .048) * (1 + .8 * s.r), s.b * foot * mix(.4, .93, open));
        c += samuraiSilver * (s.r * .17 + s.g * (i == 0 ? .26 : .50)) * on * (.6 + .7 * exp(-r * 3.));
    }
    if (alone && open < 1) {
        // Nobody works: only a tree, and somebody who looks at the hills.
        float4 s = samuraiThing(things, 3, (q - float2(.06, .0)) / .80, .80, px); c = mix(c, float3(.012, .018, .036) + samuraiSilver * .10, s.b * .6); c += samuraiSilver * saturate(s.r * .5 + s.g) * .30;
        float2 e = (q - float2(.98, .055)) / .44 + float2(.5, .045); e.y += smoothstep(.55, .95, e.x) * smoothstep(.3, .5, e.y) * .012 * sin(e.x * 17. - t * 2.1);
        s = samuraiThing(things, 0, e, .44, px); c = mix(c, float3(.006, .008, .016), saturate(s.b + s.g)); c += samuraiSilver * s.g * (1 - s.b) * .4 + samuraiSilver * smoothstep(.95, .5, s.g) * s.b * .22;
        s = samuraiThing(things, 9, e, .44, px); c = mix(c, samuraiRed * (.6 + .3 * s.g), saturate(s.g * 1.4) * .9);
    }
    // Bands of gold cloud with leaf that has cracked over the years.
    float y = in.at.y, band = smoothstep(.0, .012, .018 + .030 * noise2(float2(q.x * 2.1, 1.)) + .012 * sin(q.x * 9.) - min(y - .0, 1. - y)) ;
    float leaf = hash2(floor((turn(.02) * p + 3. * noise2(p * .05 / k)) / (34. * k))) * .32 + .68, crack = smoothstep(.0, .035, abs(fbm2(p * .022 / k) - .48)), glint = pow(noise2(float2(q.x * 3. - t * .05, q.y * 7.)), 3.);
    c = mix(c, samuraiGold * leaf * (.17 + .30 * glint + .10 * noise2(p * .5)) * (.55 + .45 * crack), band * .9);
    float flake = step(.985, hash2(floor(p / (3.5 * k)))) * smoothstep(.028, .0, min(y, 1 - y) - .04); c += samuraiGold * flake * (.12 + .5 * glint);
    // Reeds at the foot of the screen.
    float h = q.y * 1080. / 640. / .42;
    if (h < 1.) { float bend = samuraiGust(q.x, t * .5, .45) * h * h * .05; float4 s = samuraiStrip(strips, 3, q.x - bend, q.y, .42, px); c = mix(c, samuraiSilver * mix(.13, .07, open), (s.g + s.r) * .8); }
    // The AIs.
    for (int i = 0; i + 1 < u.count.y; i += 2) {
        float4 one = marks[i], two = marks[i + 1]; float2 o = p - two.yz;
        if (o.x < -90. * k || o.x > 200. * k || o.y < -20. * k || o.y > two.w + 60. * k) continue;
        float grown = two.w * (one.y < 0 ? .40 + .03 * sin(t * .5 + two.x * 9.) : max(one.y, .10));
        // It rises when the screen comes on.
        grown *= smoothstep(-.1, 1.6, u.time.x - .05 * float(i));
        c += float3(.035, .055, .075) * exp(-dot(o * float2(1, .35), o * float2(1, .35)) / (3600. * k * k)) * smoothstep(-20. * k, 30. * k, o.y) * smoothstep(-90. * k, -50. * k, o.x) * .6;
        float4 s = samuraiStalk(o, two.w, grown, one.x, two.x, one.w, t, k, things);
        c = c * (1 - s.a) + s.rgb;
    }
    // Two ink stones, seen from above. The ink stands as high as the processor and the memory are full.
    for (int i = 0; i < 2; i++) {
        float2 e = p - float2((4.5 + float(i)) * fold, 92. * k), box = float2(118., 44.) * k; if (abs(e.x) > box.x + 40. * k || abs(e.y) > box.y + 40. * k) continue;
        float out_ = toBox(e, box, 13. * k), in_ = toBox(e, box - 9. * k, 8. * k), stone = noise2(p * .09 / k) * .5 + noise2(p * .7 / k) * .5;
        c *= 1 - .7 * exp(-max(toBox(e - float2(4, -7) * k, box, 13. * k), 0.) / (9. * k)) * step(0., out_);
        float x = e.x / (box.x - 9. * k) * .5 + .5, full = i == 0 ? u.look.y : u.look.z, wave = .004 * sin(e.y * .16 / k + t * 1.3) + .003 * sin(t * .8 + e.y * .07 / k);
        float3 body = mix(float3(.070, .076, .088), float3(.125, .134, .150), stone) * (1 + .9 * smoothstep(-3. * k, 0., out_) * (e.y > 0 ? 1.4 : .3));
        if (in_ < 0) {
            body *= .62 + .40 * x; body *= 1 - .55 * smoothstep(-9. * k, 0., in_) * (e.y > 0 ? 1. : .35);
            float pool = smoothstep(.004, -.004, x - full - wave - .010 * noise2(float2(e.y * .1 / k, 3.)));
            float sky = noise2(float2(e.x * .018 / k + t * .05, e.y * .05 / k - t * .03));
            float3 ink = float3(.004, .006, .011) + float3(.16, .20, .26) * pow(sky, 3.) + float3(.55, .62, .70) * pow(max(0., 1. - length((e - float2(-box.x * .62, box.y * .30)) / (float2(30., 6.) * k))), 1.4) * step(.12, full);
            body = mix(body, ink, pool); float line_ = exp(-pow((x - full - wave) * 130., 2.));
            body += (full > .85 ? samuraiRed * 1.6 : samuraiGold) * line_ * .95;
            // Quarters, scratched in.
            body += .05 * smoothstep(.0035, .001, abs(fract(x * 4. + .5) - .5) * .25) * step(e.y, -box.y * .45) * step(.05, x) * step(x, .95);
        }
        c = mix(c, body, smoothstep(.8, -.8, out_));
    }
    c *= samuraiFibers(things, p * 1.02 / k) * 1.02;
    // Each leaf of the screen stands at its own angle to the lamp.
    float lean = odd ? 1 - f : f; c *= .80 + .30 * lean;
    float hinge = min(f, 1 - f) * fold / k; c *= 1 - .75 * exp(-hinge / 2.2) * step(.5, p.x / fold) * step(p.x / fold, 5.5); c += float3(.030, .036, .050) * exp(-abs(hinge - 4.) / 1.2) * (odd ? .6 : 1.);
    // The words lie on it as gold and white ink do.
    float4 w = sheet(words, in.at); float worn = .93 + .07 * noise2(p * .8);
    c *= 1 - .55 * saturate(sheet(words, in.at + float2(-1.5, 1.5) / size).a * 1.) * (1 - w.a);
    c = c * (1 - w.a) + w.rgb * worn;
    // Black lacquer around it.
    float rim = min(min(p.x, size.x - p.x), min(p.y, size.y - p.y)) / k;
    c = mix(c, float3(.010, .009, .010) + float3(.26, .20, .15) * exp(-pow((rim - 6.) * .8, 2.)) * (.3 + .7 * noise2(q * 3. + t * .02)), smoothstep(9., 8., rim));
    c += samuraiGold * exp(-pow((rim - 10.) * 1.1, 2.)) * .30;
    return float4(c, 1);
}

// MARK: Ink and petals that fly
vertex Dust samuraiDust(uint v [[vertex_id]], uint i [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    float n = float(i), a = hash1(n * .013 + 1.), b = hash1(n * .017 + 2.), e = hash1(n * .019 + 3.), f = hash1(n * .023 + 4.), t = u.time.x, h = u.frame.w;
    float4 none = float4(0); float2 at = float2(0), way = float2(1, 0), big = float2(1); float4 color = none; int kind = u.kind.x;
    bool here = all(abs(u.frame.xy + u.frame.zw * .5 - u.origin.xy) <= u.frame.zw * .5 + 1.);
    float3 inkOver = float3(-.74, -.70, -.61), redOver = float3(-.02, -.66, -.68);
    if (kind == enter) {
        if (i < 900) {
            // The first drop's splash.
            float age = t - .95; if (samuraiRow(u) == 0 && age > 0 && age < 2.6) {
                float an = a * 6.283 + .5 * sin(a * 40.), far = (.05 + .55 * pow(b, 2.2)) * (.75 + .5 * noise2(float2(a * 30., 2.))); float2 g = float2(cos(an), sin(an)), run = g * far * (1 - exp(-age * 13.));
                at = u.origin.xy - u.frame.xy + float2(0, .03 * h) + run * h; way = g;
                float s = (.0007 + .0042 * pow(e, 4.)) * h * (1.3 - b * .6); big = float2(s * (1.15 + 3.5 * exp(-age * 12.)), s); color = float4(float3(-.72, -.68, -.60), .9) * smoothstep(2.6, 1.9, age);
            }
        } else {
            // Along the cut, when the halves part.
            float age = t - 7.02 - .12 * a; if (age > 0 && age < 1.45) {
                float slope = min(.36, .30 / max(samuraiHalf(u), .5)), x = b * u.frame.z, gx = (x + u.frame.x - u.all.x - u.all.z * .5) / h; float2 dir = normalize(float2(1, slope));
                float y = .47 + gx * slope; bool petal = i % 9 == 0;
                float side = e < .5 ? -1. : 1., sp = (petal ? .06 + 1.1 * f * f : .18 + 1.0 * pow(f, 2.)) * side; float2 vel = float2(-dir.y, dir.x) * sp + dir * (a - .5) * .5 + (petal ? float2(.25, .18) : float2(0));
                float2 g = vel * (1 - exp(-age * (petal ? 1.4 : .9))) - float2(0, petal ? .10 : .85) * age * age;
                at = float2(x, y * h) + g * h; way = petal ? float2(cos(age * 7. * (e + .3) + n), sin(age * 7. * (e + .3) + n)) : vel - float2(0, 1.7) * age;
                float part = 1.42 * pow(saturate((t - 7.32) / 1.02), 2.3), off = dot((at - float2(x, y * h)) / h, float2(-dir.y, dir.x)); bool onPaper = off > part || off < -part * 1.05;
                float s = petal ? (.0035 + .011 * a * a) * h : (.0009 + .0036 * pow(e, 3.)) * h; big = petal ? float2(s, s * (.25 + .5 * abs(sin(age * 9. + n)))) : float2(s * (1 + length(way) * .7), s);
                float gone = smoothstep(1.4, 1.0, age);
                color = petal ? (onPaper ? float4(redOver, .001) : float4(samuraiRed * (.8 + .5 * a), .98)) : float4(inkOver, .92); color *= gone; color.a = max(color.a, gone > 0 ? .001 : 0.);
            }
        }
    } else if (kind == ping && i < 700) {
        float age = t - .18; if (age > 0 && age < .8) {
            float2 half_ = max(u.from.zw, 60.); float side = floor(a * 4.); float2 s = side < 2. ? float2(b * 2 - 1, side * 2 - 1) : float2(side * 2 - 5, b * 2 - 1); float2 out_ = side < 2. ? float2(0, s.y) : float2(s.x, 0);
            float sp = (.04 + .26 * e * e) * h; at = u.origin.xy - u.frame.xy + s * half_ + (out_ * sp + float2(f - .5, .3) * sp * .8) * (1 - exp(-age * 5.)) - float2(0, .22 * h) * age * age;
            way = out_ + float2(f - .5, .3 - age); float z = (.0008 + .0022 * f * f) * h; big = float2(z * 1.8, z); color = i % 5 == 0 ? float4(samuraiRed, .9) : float4(samuraiInk, .8); color *= smoothstep(.8, .3, age);
        }
    } else if (kind == act && here && (u.from.z <= 0 || u.from.z >= 2.) && i < 1400) {
        float age = t - .06 - .09 * a - .16 * e * e * f; if (age > 0 && age < .8) {
            float2 dir = normalize(float2(.94, -.36)), up = float2(-dir.y, dir.x); float side = e < .5 ? -1. : 1.;
            float2 vel = up * side * (.02 + .75 * pow(f, 3.)) + dir * (.15 + 1.1 * b * b); at = u.frame.zw * .5 + dir * (a - .5) * 2.1 * h + (vel * (1 - exp(-age * 3.)) - float2(0, .35) * age * age) * h;
            way = vel - float2(0, .7 * age); float s = (.0005 + .0019 * a * f) * h; big = float2(s * (1 + 3. * exp(-age * 9.)), s); color = i % 3 == 0 ? float4(samuraiRed * 1.1, .8) : float4(float3(.85, .92, 1.) * 1.8 * exp(-age * 6.), .02); color *= smoothstep(.8, .3, age);
        }
    } else if (kind == done && here && i < 420) {
        float age = t - .20; if (age > 0 && age < .7) {
            float an = a * 6.283; float2 s = float2(cos(an), sin(an)); s /= max(abs(s.x), abs(s.y)); float2 out_ = normalize(s); at = u.origin.xy - u.frame.xy + (s * .135 + out_ * (.02 + .16 * b * b) * (1 - exp(-age * 8.)) - float2(0, .02 + .25 * age * age * b)) * h;
            way = out_; float z = (.0008 + .0028 * e * e) * h; big = float2(z * 1.5, z); color = float4(samuraiRed, .9) * smoothstep(.7, .25, age);
        }
    } else if (kind == alert && here && i < 700) {
        float age = t - .30; if (age > 0 && age < 1.1) {
            float an = (a - .5) * 2.6 + (b < .5 ? 0. : 3.14159); float2 s = float2(cos(an), sin(an) + .25); float sp = .10 + .75 * e * e; at = u.origin.xy - u.frame.xy + (s * sp * (1 - exp(-age * 2.6)) - float2(0, .55 * age * age)) * h;
            way = s * sp * exp(-age * 2.6) - float2(0, .42 * age); float z = (.0009 + .0045 * f * f * f) * h; big = float2(z * 2.2, z); color = float4(i % 4 == 0 ? samuraiInk : samuraiRed, .92) * smoothstep(1.1, .6, age);
        }
    }
    return piece(v, at, big * 1.25, way, color, u);
}
fragment float4 samuraiDustLight(Dust in [[stage_in]]) {
    float r = length(in.at), on = smoothstep(1., .72, r);
    return in.color * on;
}
"""

// MARK: The live screen's words

@MainActor private enum SamuraiBoard {
    /// Where each AI has its place: on the four left leaves of the folding screen.
    static func cells(_ count: Int, _ size: CGSize) -> [CGRect] {
        let k = min(size.width / 1920, size.height / 1080), fold = size.width / 6, rows = count > 8 ? 3 : count > 4 ? 2 : 1, first = count == 1 ? 1 : count == 2 ? 1 : 0
        let low = 64 * k, high = size.height - 112 * k, tall = (high - low) / CGFloat(rows)
        return (0..<count).map { CGRect(x: CGFloat($0 % 4 + first) * fold, y: high - CGFloat($0 / 4 + 1) * tall, width: fold, height: tall) }
    }
    static func stalk(_ cell: CGRect, _ k: CGFloat) -> (foot: CGPoint, tall: CGFloat) {
        (CGPoint(x: cell.minX + 50 * k, y: cell.minY + 14 * k), cell.height - 40 * k)
    }
    /// Breaks words over a few lines and cuts off the rest. Returns where the next line would stand.
    static func lines(_ canvas: Canvas, _ words: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, wide: CGFloat, most: Int, step: CGFloat) -> CGFloat {
        let maker = CTTypesetterCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: font])), all = words as NSString
        var from = 0, y = y
        for number in 1...most where from < all.length {
            let count = number == most ? all.length - from : max(1, CTTypesetterSuggestLineBreak(maker, from, Double(wide)))
            canvas.text(all.substring(with: NSRange(location: from, length: count)).trimmingCharacters(in: .whitespaces), font, color, x: x, y: y, wide: wide)
            from += count
            y -= step
        }
        return y
    }
    static func seal(_ context: CGContext, _ character: String, _ box: CGRect, _ color: NSColor, isFull: Bool) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: character, attributes: [.font: SamuraiArt.face(box.width * 0.66), .foregroundColor: isFull ? NSColor(white: 0.97, alpha: 1) : color]))
        let size = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.saveGState()
        context.translateBy(x: box.midX, y: box.midY)
        context.rotate(by: 0.035)
        let shape = CGPath(roundedRect: CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height), cornerWidth: box.width * 0.09, cornerHeight: box.width * 0.09, transform: nil)
        context.addPath(shape)
        if isFull { context.setFillColor(color.cgColor); context.fillPath() } else { context.setStrokeColor(color.cgColor); context.setLineWidth(box.width * 0.05); context.strokePath() }
        context.textPosition = CGPoint(x: -size.midX, y: -size.midY)
        CTLineDraw(line, context)
        context.restoreGState()
    }
    static let ivory = NSColor(red: 0.95, green: 0.93, blue: 0.87, alpha: 1), pale = NSColor(red: 0.74, green: 0.78, blue: 0.82, alpha: 1), gold = NSColor(red: 0.93, green: 0.74, blue: 0.42, alpha: 1)
    static let red = NSColor(red: 0.84, green: 0.19, blue: 0.09, alpha: 1), soft = NSColor(red: 1, green: 0.56, blue: 0.43, alpha: 1)

    static func write(_ canvas: Canvas, _ content: Board.Content) {
        let k = canvas.unit, size = canvas.size, fold = size.width / 6, now = content.now
        let title = Canvas.font(25 * k, .semibold, design: .serif), body = Canvas.font(18.5 * k, .medium), strong = Canvas.font(19 * k, .semibold)
        canvas.text(Say.summary(content), Canvas.font(25 * k, .semibold, design: .serif), gold, x: 30 * k, y: size.height - 84 * k, wide: fold * 4 - 60 * k)
        let shown = Array(content.sessions.prefix(12))
        for (one, cell) in zip(shown, cells(shown.count, size)) {
            let (foot, tall) = stalk(cell, k), x = cell.minX + 98 * k, wide = cell.maxX - x - 14 * k, isLow = cell.height < 400 * k
            var y = cell.maxY - 40 * k
            y = lines(canvas, one.title, title, ivory, x: x, y: y, wide: wide, most: isLow ? 2 : 4, step: 30 * k) - 2 * k
            canvas.text(one.project, body, gold, x: x, y: y, wide: wide)
            y -= 26 * k
            let state: NSColor = one.state == .stopped ? soft : one.isWaiting ? gold : one.state == .finished ? pale : ivory
            y = lines(canvas, Say.state(one, at: now), strong, state, x: x, y: y, wide: wide, most: isLow ? 2 : 3, step: 24 * k)
            if let doing = one.doing, one.state == .working { y = lines(canvas, doing, body, pale, x: x, y: y, wide: wide, most: isLow ? 1 : 3, step: 24 * k) }
            // How far it is, beside the top of its stalk if there is room, or below the words.
            if let progress = one.progress, one.state == .working {
                let tip = foot.y + tall * CGFloat(progress) - 8 * k
                canvas.text(Say.percent(progress), Canvas.font(24 * k, .semibold, design: .serif), gold, x: x + 2 * k, y: tip < y - 14 * k ? tip : y - 6 * k)
            }
            guard one.state != .working || one.isWaiting else { continue }
            let side = (isLow ? 58 : 82) * k
            seal(canvas.context, one.isWaiting ? "待" : one.state == .finished ? "完" : "止", CGRect(x: x + 2 * k, y: max(cell.minY + 14 * k, y - side - (one.isWaiting ? 34 : 4) * k), width: side, height: side), one.isWaiting ? gold : red, isFull: !one.isWaiting)
        }
        if shown.count < content.sessions.count { canvas.text("and \(content.sessions.count - shown.count) more", body, pale, x: fold * 4 - 24 * k, y: size.height - 84 * k, .right) }

        let x = fold * 4 + 34 * k, wide = fold * 2 - 68 * k
        canvas.text(Say.clock(now), Canvas.font(150 * k, .medium, design: .serif), ivory, x: x - 6 * k, y: 478 * k)
        canvas.text(Say.day(now), Canvas.font(30 * k, .semibold, design: .serif), gold, x: x, y: 428 * k, wide: wide)
        var y = 366 * k
        if content.events.isEmpty {
            canvas.text(content.knowsCalendar ? "No appointments ahead" : "Calendar is not allowed", Canvas.font(22 * k, .medium), pale, x: x, y: y, wide: wide)
        }
        for event in content.events.prefix(3) {
            let far = Calendar.current.isDate(event.start, inSameDayAs: now) ? "" : "Tomorrow "
            let long = canvas.text(far + Say.time(event.start), Canvas.font(22 * k, .semibold), gold, x: x, y: y)
            canvas.text(event.title, Canvas.font(24 * k, .semibold, design: .serif), ivory, x: x + max(long + 20 * k, 130 * k), y: y, wide: wide - max(long + 20 * k, 130 * k))
            y -= 44 * k
        }
        for (index, words) in ["Processor \(Say.percent(content.processor))", "Memory \(Say.percent(content.memory))"].enumerated() {
            canvas.text(words, Canvas.font(23 * k, .semibold, design: .serif), ivory, x: (4.5 + CGFloat(index)) * fold, y: 156 * k, .center)
        }
    }
}

// MARK: What it does: one cut clears a screen

@MainActor private final class SamuraiPower: Power {
    private var art: SamuraiArt?
    private var isCutting = false, turn = 0
    private var dummy: Int?

    override func start() { if art == nil, let device = Painter.shared?.device { art = SamuraiArt(device) } }
    override func stop() { art = nil; turn += 1; isCutting = false }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        if art == nil { art = SamuraiArt(device) }
        return art?.all ?? []
    }
    private func windows(on screen: Int) -> Int {
        let frame = host.screens[screen].frame
        return Show.openWindows().filter { frame.contains(CGPoint(x: Double($0.x), y: Double($0.y))) }.count
    }
    private func middle(_ screen: Int) -> CGPoint { let frame = host.screens[screen].frame; return CGPoint(x: frame.midX, y: frame.midY) }
    /// This small a size tells the shader that there is only wind.
    private func wind(_ screen: Int) {
        host.effect(.act, at: middle(screen), from: nil, size: CGSize(width: 2, height: 2))
        host.sound("wind", volume: 0.35)
    }
    private func strike(_ screen: Int, then: @escaping (Int) -> Void) {
        host.effect(.act, at: middle(screen), from: nil, size: .zero)
        host.sound("cut", volume: 0.7)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.host.clearScreen(screen, then: then) }
    }
    private static func words(_ count: Int) -> String { count == 1 ? "1 window put away. Undo brings it back" : "\(count) windows put away. Undo brings them back" }

    override func down(on screen: Int) -> Bool { clear(screen); return true }
    private func clear(_ screen: Int) {
        guard !isCutting, host.screens.indices.contains(screen) else { return }
        guard windows(on: screen) > 0 else { return wind(screen) }
        let mine = begin()
        strike(screen) { [weak self] count in
            guard let self, self.turn == mine else { return }
            self.isCutting = false
            if count > 0 { self.host.tell(Self.words(count)) }
        }
    }
    /// The app does not answer if it is busy with another screen, so nobody waits for longer than this.
    private func begin(_ seconds: Double = 5) -> Int {
        turn += 1
        isCutting = true
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if let self, self.turn == mine { self.isCutting = false } }
        return mine
    }
    private func clearAll() {
        guard !isCutting else { return }
        let all = host.screens.indices.filter { windows(on: $0) > 0 }
        guard !all.isEmpty else { return wind(host.looked ?? 0) }
        next(all[...], done: 0, screens: 0)
    }
    private func next(_ rest: ArraySlice<Int>, done: Int, screens: Int) {
        guard let screen = rest.first else {
            isCutting = false
            if done > 0 { host.tell(screens == 1 ? Self.words(done) : "\(done) windows put away. Undo \(screens) times brings all back") }
            return
        }
        let mine = begin(), began = CACurrentMediaTime()
        strike(screen) { [weak self] count in
            // The halves should fall before the next cut.
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, 0.95 - (CACurrentMediaTime() - began))) {
                guard let self, self.turn == mine else { return }
                self.next(rest.dropFirst(), done: done + count, screens: screens + (count > 0 ? 1 : 0))
            }
        }
    }
    override var commands: [Command] {
        [Command(title: "Clear This Screen", heard: ["clear this screen", "clear the screen"]) { [weak self] in
            guard let self else { return }
            guard let screen = self.host.looked else { return self.host.tell("Look at the screen to clear first") }
            self.clear(screen)
        }, Command(title: "Clear All Screens", heard: ["clear all screens", "clear every screen"]) { [weak self] in self?.clearAll() }]
    }

    override func pretend(_ what: String) { dummy = ["none": 0, "one": 1, "two": 2, "eight": 8, "twelve": 12][what] }
    /// Made-up AIs, for pictures in a check.
    func shown(_ content: Board.Content) -> Board.Content {
        guard let dummy else { return content }
        var new = content
        new.sessions = (0..<dummy).map { var one = content.sessions[$0 % max(content.sessions.count, 1)]; if $0 > 4 { one.progress = Double($0 * 37 % 100) / 100; one.helpers = $0 % 4 }; if $0 == 6 { one.progress = nil }; return one }
        if dummy == 0 { new.events = [] }
        return new
    }
}

// MARK: Sounds

private enum SamuraiSound {
    static func mix(_ out: inout [Float], _ part: [Float], at: Double, _ gain: Float = 1) {
        let from = Int(at * Tone.rate)
        for i in part.indices where from + i < out.count { out[from + i] += part[i] * gain }
    }
    static func empty(_ length: Double) -> [Float] { [Float](repeating: 0, count: Int(length * Tone.rate)) }
    static func finish(_ all: [Float], size: Double = 1.8, wet: Float = 0.3, to length: Double, peak: Float = 0.86) -> [Float] {
        var out = Array(Tone.room(all, size: size, wet: wet).prefix(Int(length * Tone.rate)))
        let most = max(out.map(abs).max() ?? 1, 0.001), fade = 2600
        for i in out.indices { out[i] *= min(peak / most, 1.6) * min(1, Float(out.count - i) / Float(fade)) }
        return out
    }
    /// A big drum with a skin.
    static func drum(_ low: Double, _ length: Double = 1.4, seed: UInt64 = 5) -> [Float] {
        var a = Tone.Voice(), b = Tone.Voice(), noise = Tone.Noise(seed), skin = Tone.Filter()
        return Tone.make(length) { t in
            let bend = 1 + 0.9 * exp(-t * 26)
            return 1.1 * a.next(low * bend) * exp(-t * 3.4) + 0.35 * b.next(low * 1.59 * bend) * exp(-t * 7) + 1.3 * skin.next(noise.next(), 900) * exp(-t * 60)
        }
    }
    /// A brush over paper: `up` seconds to its loudest.
    static func brush(_ length: Double, up: Double, _ pitch: Double, seed: UInt64) -> [Float] {
        var noise = Tone.Noise(seed), body = Tone.Filter(), hair = Tone.Filter(), slow = Tone.Filter()
        return Tone.make(length) { t in
            let shape = pow(min(t / up, 1), 1.6) * exp(-max(0, t - up) * 7), x = noise.next()
            _ = hair.next(x, pitch * 2.6 * (0.8 + 0.4 * shape), ring: 0.35)
            let low = body.next(x, pitch * (0.5 + 0.9 * shape), ring: 0.2), rough = 0.7 + 6 * abs(slow.next(noise.next(), 40))
            return (low * 0.75 + hair.middle * 0.5) * shape * rough
        }
    }
    static func steel(_ base: Double, _ length: Double, slide: Double = 0) -> [Float] {
        let parts: [(Double, Double, Double)] = [(1, 0.5, 1.1), (1.503, 0.34, 1.6), (2.76, 0.40, 1.9), (3.98, 0.22, 2.6), (5.40, 0.26, 3.1), (6.71, 0.12, 4.2), (8.93, 0.10, 5.5)]
        var voices = parts.map { _ in Tone.Voice() }, twins = voices, noise = Tone.Noise(77), high = Tone.Filter()
        return Tone.make(length, fade: 0.2) { t in
            var sum = 0.0
            for i in parts.indices { let (f, g, d) = parts[i], tone = base * f * (1 + slide * (1 - exp(-t * 14))); sum += g * exp(-t * d) * (voices[i].next(tone) + 0.8 * twins[i].next(tone * 1.0031)) * 0.5 }
            _ = high.next(noise.next(), 5200, ring: 0.6)
            return sum * min(t / 0.004, 1) + high.middle * exp(-t * 26) * 0.55
        }
    }
    /// Wind over a field, with a breathy bamboo flute in it if `tones` are given: when, how high, how long.
    static func wind(_ length: Double, _ strength: Double, tones: [(Double, Double, Double)] = [], seed: UInt64 = 9) -> [Float] {
        var noise = Tone.Noise(seed), low = Tone.Filter(), whistle = Tone.Filter(), breath = Tone.Filter(), voice = Tone.Voice(), second = Tone.Voice()
        return Tone.make(length, fade: min(1.2, length * 0.3)) { t in
            let x = noise.next(), gust = 0.55 + 0.28 * sin(t * 1.3 + 1) + 0.17 * sin(t * 2.9)
            _ = whistle.next(x, 420 + 380 * gust, ring: 0.72)
            var out = (low.next(x, 260 + 300 * gust) * 1.1 + whistle.middle * 0.16) * gust * strength
            for (at, pitch, long) in tones where t >= at && t < at + long {
                let s = t - at, shape = min(s / 0.13, 1) * min((long - s) / 0.35, 1), swell = min(s / 0.9, 1)
                let tone = pitch * (1 - 0.055 * exp(-s * 9) + 0.007 * swell * sin(2 * .pi * 4.6 * s))
                _ = breath.next(x, pitch * 2, ring: 0.6)
                out += shape * (0.24 * voice.next(tone) + 0.07 * second.next(tone * 2) + breath.middle * 0.11 * (1 + 2.6 * exp(-s * 12)))
            }
            return out * min(t / min(0.7, length * 0.2), 1)
        }
    }
    /// A plucked string of silk.
    static func string(_ pitch: Double, _ length: Double = 2.4, seed: UInt64 = 3) -> [Float] {
        var noise = Tone.Noise(seed), line = (0..<Int(Tone.rate / pitch)).map { _ in noise.next() }, last = 0.0
        for i in 1..<line.count { line[i] = line[i] * 0.45 + line[i - 1] * 0.55 }
        let count = line.count
        return (0..<Int(length * Tone.rate)).map { i in
            let k = i % count, old = line[k]
            line[k] = (old * 0.52 + last * 0.48) * 0.9975
            last = old
            return Float(old * min(1, (length - Double(i) / Tone.rate) / 0.3)) * 0.8
        }
    }
    static func drop() -> [Float] {
        var a = Tone.Voice(), b = Tone.Voice()
        return Tone.make(0.7) { t in 0.75 * a.next(620 + 900 * (1 - exp(-t * 34))) * Tone.pluck(t, up: 0.003, down: 0.055) + 0.35 * b.next(340 + 200 * exp(-t * 20)) * Tone.pluck(t, up: 0.004, down: 0.11) }
    }
    static func click(_ pitch: Double) -> [Float] {
        var noise = Tone.Noise(31), f = Tone.Filter(), a = Tone.Voice(), b = Tone.Voice()
        return Tone.make(0.3) { t in
            _ = f.next(noise.next(), 3100, ring: 0.7)
            return f.middle * exp(-t * 170) * 1.1 + 0.3 * a.next(pitch) * exp(-t * 46) + 0.2 * b.next(pitch * 2.37) * exp(-t * 60)
        }
    }

    static let enter: @Sendable () -> [Float] = {
        var all = empty(9)
        mix(&all, drop(), at: 0.95, 0.95)
        mix(&all, drum(44, 1.6), at: 0.96, 0.35)
        // One brush for each stroke of the storm, and drums that get closer together.
        for k in 0..<9 {
            let at = 1.80 + 0.27 * Double(k) + 0.1 * 0.5
            mix(&all, brush(0.75, up: 0.24, [900, 640, 1150, 520, 820, 1300, 600, 980, 420][k], seed: UInt64(k + 40)), at: at, 0.62)
            mix(&all, drum(k % 3 == 0 ? 58 : 82, 0.9, seed: UInt64(k + 2)), at: at + 0.16, Float(0.34 + 0.05 * Double(k)))
        }
        for k in 0..<7 { mix(&all, drum(96 + Double(k) * 3, 0.5, seed: UInt64(k + 20)), at: 3.75 + 0.085 * Double(k), Float(0.12 + 0.05 * Double(k))) }
        mix(&all, drum(38, 2.4), at: 4.33, 1.25)
        mix(&all, drum(61, 1.5, seed: 8), at: 4.33, 0.6)
        mix(&all, wind(1.95, 0.62, tones: [(0.35, 440, 1.25)]), at: 4.45, 0.9)
        // The thumb on the guard, the blade on its way out, and then only the cut.
        mix(&all, click(1240), at: 5.48, 0.75)
        var noise = Tone.Noise(12), thin = Tone.Filter()
        let draw = Tone.make(0.72) { t in _ = thin.next(noise.next(), 2600 + 2900 * t / 0.72, ring: 0.8); return thin.middle * 0.30 * pow(t / 0.72, 1.5) }
        mix(&all, draw, at: 5.56, 0.8)
        mix(&all, brush(0.34, up: 0.035, 2300, seed: 90), at: 6.36, 2.6)
        mix(&all, steel(1180, 0.9, slide: 0.02), at: 6.385, 0.95)
        // Paper, torn and falling.
        mix(&all, brush(1.3, up: 0.45, 700, seed: 91), at: 7.05, 2.2)
        mix(&all, brush(0.9, up: 0.3, 1700, seed: 92), at: 7.32, 0.4)
        mix(&all, drum(41, 1.5, seed: 14), at: 7.42, 0.95)
        mix(&all, string(220, 1.4), at: 7.65, 0.4)
        return finish(all, size: 1.7, wet: 0.24, to: 9, peak: 0.9)
    }
    static let away: @Sendable () -> [Float] = {
        var all = empty(8.5)
        mix(&all, wind(8.4, 0.5, tones: [(4.6, 293.66, 2.6)], seed: 21), at: 0, 0.7)
        for (at, pitch) in [(0.5, 146.83), (1.15, 220.0), (1.6, 233.08), (2.5, 293.66), (3.05, 329.63), (3.9, 220.0), (6.6, 146.83)] { mix(&all, string(pitch, 2.8, seed: UInt64(pitch)), at: at, 0.55) }
        return finish(all, size: 2.6, wet: 0.35, to: 9.5, peak: 0.55)
    }
    static let wake: @Sendable () -> [Float] = {
        var all = empty(3)
        mix(&all, drop(), at: 0.02, 0.8)
        mix(&all, brush(2, up: 1.0, 480, seed: 61), at: 0.15, 0.8)
        for (at, pitch) in [(0.25, 220.0), (0.55, 293.66), (0.85, 329.63), (1.25, 440.0)] { mix(&all, string(pitch, 2, seed: UInt64(pitch)), at: at, 0.6) }
        return finish(all, size: 1.8, wet: 0.3, to: 3.4, peak: 0.7)
    }
    static let done: @Sendable () -> [Float] = {
        var all = empty(2)
        mix(&all, brush(0.24, up: 0.17, 900, seed: 64), at: 0, 0.5)
        mix(&all, click(640), at: 0, 0.25)
        mix(&all, drum(74, 0.9), at: 0.19, 0.95)
        mix(&all, click(420), at: 0.19, 0.4)
        for (at, pitch) in [(0.42, 293.66), (0.60, 440.0)] { mix(&all, string(pitch, 1.6, seed: UInt64(pitch)), at: at, 0.6) }
        return finish(all, size: 1.4, wet: 0.24, to: 2.6, peak: 0.75)
    }
    static let alert: @Sendable () -> [Float] = {
        var all = empty(2.4)
        mix(&all, brush(0.4, up: 0.1, 1500, seed: 66), at: 0, 0.9)
        // Bamboo that splits.
        for k in 0..<5 { mix(&all, click(260 + Double(k) * 70), at: 0.28 + 0.028 * Double(k * k) * 0.5, Float(1.1 - 0.17 * Double(k))) }
        mix(&all, drum(49, 1.8), at: 0.29, 1.1)
        mix(&all, drum(46, 1.8, seed: 3), at: 1.34, 0.8)
        for pitch in [146.83, 155.56] { mix(&all, string(pitch, 2, seed: UInt64(pitch)), at: 0.34, 0.55) }
        return finish(all, size: 1.5, wet: 0.26, to: 3, peak: 0.82)
    }
    static let ping: @Sendable () -> [Float] = {
        var all = empty(1)
        mix(&all, brush(0.4, up: 0.15, 1250, seed: 71), at: 0, 0.9)
        mix(&all, click(760), at: 0, 0.3)
        mix(&all, drum(92, 0.6), at: 0.18, 0.7)
        mix(&all, brush(0.45, up: 0.2, 2100, seed: 72), at: 0.2, 0.35)
        return finish(all, size: 0.8, wet: 0.2, to: 1.4, peak: 0.7)
    }
    static let cut: @Sendable () -> [Float] = {
        var all = empty(1.5)
        mix(&all, brush(0.26, up: 0.06, 2400, seed: 81), at: 0, 1.1)
        mix(&all, steel(1320, 1.1, slide: 0.02), at: 0.06, 0.42)
        mix(&all, brush(0.8, up: 0.22, 800, seed: 82), at: 0.26, 0.75)
        mix(&all, drum(56, 0.9), at: 0.42, 0.55)
        return finish(all, size: 1.2, wet: 0.22, to: 1.9, peak: 0.78)
    }
    static let lock: @Sendable () -> [Float] = {
        var all = empty(1)
        mix(&all, brush(0.24, up: 0.17, 1800, seed: 84), at: 0, 0.8)
        mix(&all, click(980), at: 0.21, 0.9)
        mix(&all, drum(52, 0.9), at: 0.21, 0.9)
        return finish(all, size: 0.9, wet: 0.2, to: 1.5, peak: 0.8)
    }
    static let on: @Sendable () -> [Float] = { var all = empty(0.8); mix(&all, click(1240), at: 0, 0.8); mix(&all, steel(1480, 0.7), at: 0.03, 0.2); return finish(all, size: 0.8, wet: 0.2, to: 1.1, peak: 0.55) }
    static let breeze: @Sendable () -> [Float] = { finish(wind(1.7, 0.9, seed: 33), size: 0.8, wet: 0.15, to: 1.9, peak: 0.5) }
}

extension World {
    static var samurai: World {
        World(key: "samurai", color: NSColor(red: 0.84, green: 0.20, blue: 0.09, alpha: 1), second: NSColor(red: 0.93, green: 0.90, blue: 0.82, alpha: 1),
              hello: "One stroke at a time.", voice: (0.86, 0.44), board: "Folding Screen", shader: samuraiShader,
              enter: 9, wake: 3.4, done: 3.3, alert: 3.3, ping: 1.6, act: 1.55, opens: 5, backRate: 15, panelRate: 24,
              glow: ([0.10, 0.05], [0.25, 0.25], [0.18, 0.12]), dust: [.show: 4500],
              sounds: ["enter": SamuraiSound.enter, "away": SamuraiSound.away, "wake": SamuraiSound.wake, "done": SamuraiSound.done, "alert": SamuraiSound.alert, "ping": SamuraiSound.ping,
                       "cut": SamuraiSound.cut, "lock": SamuraiSound.lock, "on": SamuraiSound.on, "wind": SamuraiSound.breeze],
              marks: { place, content, power, size in
                  guard place == .panel else { return [] }
                  let content = (power as? SamuraiPower)?.shown(content) ?? content, k = min(size.width / 1920, size.height / 1080)
                  let pairs = World.marks(content), cells = SamuraiBoard.cells(pairs.count / 2, size)
                  return cells.indices.flatMap { index -> [SIMD4<Float>] in
                      let (foot, tall) = SamuraiBoard.stalk(cells[index], k)
                      return [pairs[index * 2], SIMD4(pairs[index * 2 + 1].x, Float(foot.x), Float(foot.y), Float(tall))]
                  }
              },
              write: { canvas, content, power in SamuraiBoard.write(canvas, (power as? SamuraiPower)?.shown(content) ?? content) },
              power: { SamuraiPower($0) })
    }
}
