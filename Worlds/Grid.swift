import AppKit

// A race at night through a canyon of leaning black glass, over a wet floor. Every racer is a needle of light with a wall of light behind it.

extension World {
    static var grid: World {
        var one = World(key: "grid", color: NSColor(red: 0.60, green: 0.52, blue: 1, alpha: 1), second: NSColor(red: 0.74, green: 1, blue: 0.10, alpha: 1),
                        hello: "The track is lit.", voice: (0.92, 0.5), board: "The Race", shader: gridShader)
        (one.enter, one.wake, one.done, one.alert, one.ping, one.act) = (8.6, 3.2, 3.2, 3.0, 1.3, 8.0)
        one.opens = 6.6
        (one.backRate, one.panelRate) = (20, 30)
        one.glow = ([0.75, 0.45], [0.35, 0.25], [0.55, 0.28])
        one.dust = [.show: 14000]
        one.writes = [.panel, .show]
        one.power = { GridRace($0) }
        one.marks = { place, content, power, size in (power as? GridRace)?.marks(place, content, size) ?? World.marks(content) }
        one.write = { canvas, content, power in
            guard let race = power as? GridRace else { return }
            if canvas.place == .panel { race.writeBoard(canvas, content) } else { race.writeNames(canvas, content) }
        }
        one.sounds = GridSound.all
        return one
    }
}

/// Each AI is a racer, and its trail is as long as its progress.
@MainActor final class GridRace: Power {
    /// The board's places, in points on a screen of 1920 x 1080. The shader has the same numbers.
    struct Track {
        let wide: CGFloat, high: CGFloat, left: CGFloat = 80, right: CGFloat, slab: CGFloat
        init(_ size: CGSize) {
            let unit = min(size.width / 1920, size.height / 1080)
            (wide, high) = (size.width / unit, size.height / unit)
            (right, slab) = (wide - 640, wide - 490)
        }
        func space(_ count: Int) -> CGFloat { min(150, (high * 0.80 - 24) / CGFloat(max(count, 1))) }
        /// Where the wall of light stands on the floor.
        func row(_ index: Int, of count: Int) -> CGFloat { high * 0.80 - max(0, high * 0.75 - space(count) * CGFloat(count)) * 0.3 - space(count) * (CGFloat(index) + (space(count) > 100 ? 0.66 : 0.82)) }
        func wall(_ index: Int, of count: Int) -> CGFloat { space(count) > 100 ? 26 + 10 * CGFloat(index) / CGFloat(max(count - 1, 1)) : space(count) * 0.24 }
    }
    static let most = 12
    private var fake: Board.Content?, wants: Set<String> = []
    private var widths: [String: CGFloat] = [:]

    private func shown(_ content: Board.Content) -> Board.Content {
        guard !wants.isEmpty else { return content }
        if let fake { return fake }
        var new = content
        let some = content.sessions
        if wants.contains("none") { (new.sessions, new.events) = ([], []) }
        if wants.contains("one") { new.sessions = Array(some.prefix(1)) }
        if wants.contains("many"), !some.isEmpty {
            new.sessions = (0..<14).map { i in
                let old = some[i % some.count]
                return .init(id: "m\(i)", title: old.title, project: old.project, state: old.state, date: old.date, helpers: i % 4, left: old.left, isWaiting: old.isWaiting, progress: i % 5 == 1 ? nil : old.progress.map { min(1, $0 * (0.6 + 0.05 * Double(i))) }, doing: old.doing)
            }
        }
        if wants.contains("open") { new.sessions = some.map { var one = $0; one.progress = nil; return one } }
        fake = new
        return new
    }
    override func pretend(_ what: String) { wants.insert(what); fake = nil }

    override var commands: [Command] {
        [Command(title: "Show the Race", heard: ["show the race", "show me the race", "start the race"]) { [weak self] in
            guard let host = self?.host else { return }
            host.sound("race", volume: 0.7)
            host.effect(.act, at: nil, from: nil, size: .zero)
        }]
    }

    private static func label(_ one: Agents.Session) -> String {
        let far = one.state == .finished ? "finished" : one.state == .stopped ? "stopped" : one.progress.map(Say.percent) ?? "no plan"
        return one.title + "   " + far
    }
    private static let nameFont = Canvas.font(34, .semibold)

    func marks(_ place: Place, _ content: Board.Content, _ size: CGSize) -> [SIMD4<Float>] {
        guard place != .back else { return [] }
        let content = shown(content)
        var all = World.marks(content, most: Self.most)
        let track = Track(size), many = all.count / 2
        for i in 0..<many {
            if place == .panel {
                all[2 * i + 1] = SIMD4(all[2 * i + 1].x, Float(track.row(i, of: many)), Float(track.wall(i, of: many)), Float(track.space(many)))
            } else {
                all[2 * i + 1].w = Float(wide(content.sessions[i]))
            }
        }
        return all
    }

    private func wide(_ one: Agents.Session) -> CGFloat {
        let words = Self.label(one)
        if let known = widths[words] { return known }
        if widths.count > 200 { widths = [:] }
        let new = min(900, ceil(NSAttributedString(string: words, attributes: [.font: Self.nameFont]).size().width))
        widths[words] = new
        return new
    }
    func writeNames(_ canvas: Canvas, _ content: Board.Content) {
        for (i, one) in shown(content).sessions.prefix(Self.most).enumerated() {
            canvas.text(Self.label(one), Self.nameFont, .white, x: 20, y: canvas.size.height - 70 * CGFloat(i + 1) + 22, wide: 900)
        }
    }

    private static let pearl = NSColor(red: 0.97, green: 0.95, blue: 1, alpha: 1), soft = NSColor(red: 0.74, green: 0.70, blue: 0.86, alpha: 1)
    private static let lime = NSColor(red: 0.80, green: 1, blue: 0.30, alpha: 1), ember = NSColor(red: 1, green: 0.50, blue: 0.38, alpha: 1), rest = NSColor(red: 0.96, green: 0.80, blue: 0.62, alpha: 1)

    func writeBoard(_ canvas: Canvas, _ real: Board.Content) {
        let content = shown(real), track = Track(canvas.size), sessions = content.sessions.prefix(Self.most), many = sessions.count
        canvas.context.saveGState()
        defer { canvas.context.restoreGState() }
        canvas.context.scaleBy(x: canvas.unit, y: canvas.unit)
        let headline = content.sessions.isEmpty ? "The track is empty" : Say.summary(content) + (content.sessions.count > many ? ", \(content.sessions.count - many) more not shown" : "")
        canvas.text(headline, Canvas.font(30, .semibold), Self.pearl, x: track.left, y: track.high - 74, wide: track.right - track.left + 60)
        if content.sessions.isEmpty { canvas.text("No Claude Code sessions today", Canvas.font(22, .medium), Self.soft, x: track.left, y: track.high - 110) }
        let roomy = track.space(many) > 100
        for (i, one) in sessions.enumerated() {
            let y = track.row(i, of: many), top = y + track.wall(i, of: many) + 13
            let tint = one.state == .finished ? Self.lime : one.state == .stopped ? Self.ember : one.isWaiting ? Self.rest : Self.pearl
            let state = canvas.text(Say.state(one, at: content.now), Canvas.font(20, .medium), tint, x: track.right, y: top, .right, wide: 440)
            let left = track.right - track.left - state - 30
            let title = canvas.text(one.title, Canvas.font(roomy ? 28 : 24, .semibold), Self.pearl, x: track.left, y: top, wide: left)
            if left - title > 60 { canvas.text(one.project, Canvas.font(19, .medium), Self.soft, x: track.left + title + 16, y: top, wide: left - title - 16) }
            if roomy, let doing = one.doing, one.state == .working { canvas.text(doing, Canvas.font(19), Self.soft, x: track.left, y: y - 31, wide: 760) }
            let far = one.progress.map { one.state == .finished ? "100%" : Say.percent($0) } ?? (one.state == .finished ? "100%" : one.state == .stopped ? "" : "no plan")
            canvas.text(far, Canvas.font(26, .bold), tint, x: track.right + 124, y: y + 2, .right)
        }
        let x = track.slab + 36, wide: CGFloat = 368, middle = x + wide / 2
        var y = track.high - 210
        canvas.text(Say.clock(content.now), Canvas.font(124, .thin), Self.pearl, x: middle, y: y, .center, spread: -3)
        canvas.text(Say.day(content.now), Canvas.font(24, .medium), Self.soft, x: middle, y: y - 48, .center, wide: wide)
        y -= 124
        canvas.text("Next", Canvas.font(20, .semibold), Self.soft, x: x, y: y)
        if content.events.isEmpty {
            canvas.text(content.knowsCalendar ? "Nothing planned" : "The calendar is not shared", Canvas.font(22, .medium), Self.pearl, x: x, y: y - 38, wide: wide)
        }
        for (i, event) in content.events.prefix(3).enumerated() {
            let line = y - 40 - CGFloat(i) * 72
            canvas.text(event.title, Canvas.font(24, .semibold), Self.pearl, x: x, y: line, wide: wide)
            canvas.text(Say.time(event.start), Canvas.font(20, .medium), Self.soft, x: x, y: line - 27, wide: wide)
        }
        for (name, share, at) in [("Processor", content.processor, CGFloat(236)), ("Memory", content.memory, CGFloat(136))] {
            canvas.text(name, Canvas.font(21, .medium), Self.soft, x: x, y: at + 26)
            canvas.text(Say.percent(share), Canvas.font(26, .bold), Self.pearl, x: x + wide, y: at + 26, .right)
        }
    }
}

// MARK: - Sounds

enum GridSound {
    static let all: [String: @Sendable () -> [Float]] = [
        "enter": { enter() }, "wake": { wake() }, "away": { away() }, "done": { done() }, "alert": { alert() }, "ping": { ping() },
        "on": { on() }, "lock": { lock() }, "race": { race() },
    ]
    /// A racer that goes by: a few buzzing tones, brighter and louder while it is near, lower after it has passed.
    struct Racer {
        var at: Double, pitch: Double, near: Double, loud: Double
        private var one = Tone.Voice(), two = Tone.Voice(), three = Tone.Voice(), soft = Tone.Filter(), air = Tone.Filter(), noise = Tone.Noise(7)
        init(at: Double, pitch: Double, near: Double, loud: Double) { (self.at, self.pitch, self.near, self.loud) = (at, pitch, near, loud); noise = Tone.Noise(UInt64(pitch * 10) + 3) }
        mutating func next(_ t: Double) -> Double {
            let far = (t - at) / near
            guard abs(far) < 9 else { return 0 }
            let close = 1 / (1 + far * far), f = pitch * (1 - 0.17 * tanh(far * 1.4))
            let buzz = one.saw(f) + two.saw(f * 1.007) * 0.8 + three.saw(f * 1.498) * 0.45
            return (soft.next(buzz, 260 + 3600 * close * close, ring: 0.35) * 0.42 + air.next(noise.next(), 500 + 2600 * close, ring: 0.3) * 0.5 * close) * loud * close
        }
    }
    static func hit(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        return sin(2 * .pi * (34 * t + 5.5 * (1 - exp(-t * 13)))) * exp(-t / 0.9) * min(1, t / 0.002)
    }
    /// Small pieces of glass that ring, more at first.
    static func glass(_ length: Double, _ many: Int, seed: UInt64) -> [Float] {
        var out = [Float](repeating: 0, count: Int(length * Tone.rate)), noise = Tone.Noise(seed)
        for _ in 0..<many {
            let a = abs(noise.next()), start = Int(a * a * (length - 0.3) * Tone.rate), f = 1300 + 3900 * abs(noise.next()), loud = 0.16 * (1 - 0.8 * a) * (0.4 + 0.6 * abs(noise.next()))
            let step = 2 * .pi * f / Tone.rate, fall = 0.03 + 0.09 * abs(noise.next())
            for i in 0..<Int(fall * 5 * Tone.rate) where start + i < out.count {
                let w = Double(i)
                out[start + i] += Float(loud * exp(-w / Tone.rate / fall) * (sin(step * w) + 0.5 * sin(step * w * 1.71)))
            }
        }
        return out
    }
    static func enter() -> [Float] {
        var racers = [Racer(at: 0.98, pitch: 92, near: 0.17, loud: 1.0)]
        for (i, one) in [(1.75, 110.0), (1.98, 73.5), (2.22, 146.8), (2.45, 98), (2.66, 130.8), (2.9, 87.3), (3.15, 164.8)].enumerated() { racers.append(Racer(at: one.0, pitch: one.1, near: 0.15, loud: 0.62 + 0.04 * Double(i))) }
        var noise = Tone.Noise(5), low = Tone.Filter(), rush = Tone.Filter(), wash = Tone.Filter(), rise = Tone.Voice(), rise2 = Tone.Voice(), chord = [Tone.Voice(), Tone.Voice(), Tone.Voice(), Tone.Voice(), Tone.Voice()], warm = Tone.Filter()
        let shards = glass(3.2, 150, seed: 11)
        let dry = Tone.make(8.4, fade: 0.5) { t in
            var x = 0.0
            for i in racers.indices { x += racers[i].next(t) }
            let n = noise.next()
            x += low.next(n, 70) * 1.5 * min(1, t / 0.4) * (t < 4.1 ? 1 : exp(-(t - 4.1) * 0.7))
            // All turn towards one point.
            let pull = min(max((t - 3.0) / 1.12, 0), 1)
            if t < 4.12, pull > 0 { x += (rise.saw(55 * pow(2, pull * 2.6)) + rise2.saw(55.6 * pow(2, pull * 2.6))) * 0.17 * pull * pull + rush.next(n, 300 + 4200 * pull * pull, ring: 0.5) * 0.35 * pull * pull }
            let a = t - 4.12
            if a > 0 {
                x += hit(a) * 1.15 + wash.next(n, 200 + 4200 * exp(-a * 2.6)) * 0.95 * exp(-a / 0.55)
                let i = Int(a * Tone.rate)
                if i < shards.count { x += Double(shards[i]) * 0.8 }
                // The world is there: a wide open chord.
                let up = min(a / 1.3, 1) * min(1, max(0, (4.3 - a) / 1.3))
                var c = 0.0
                for (k, f) in [55.0, 82.5, 110.4, 165, 247.5].enumerated() { c += chord[k].saw(f) * (k < 2 ? 0.30 : 0.17) }
                x += warm.next(c, 240 + 1500 * min(a / 2.6, 1)) * 0.62 * up
                // It opens.
                let o = a - 2.8
                if o > 0 { x += low.middle * 0.4 * exp(-o) + rush.next(n, 2600 * exp(-o * 1.3) + 200, ring: 0.2) * 0.34 * min(o / 0.12, 1) * exp(-o / 0.5) }
            }
            return x * 0.62
        }
        return Tone.room(dry, size: 1.9, wet: 0.36)
    }
    static func away() -> [Float] {
        var a = Racer(at: 0.9, pitch: 65.4, near: 0.42, loud: 1), b = Racer(at: 1.6, pitch: 98, near: 0.4, loud: 0.6), noise = Tone.Noise(3), low = Tone.Filter()
        return Tone.room(Tone.make(3.4, fade: 1.2) { t in (a.next(t) + b.next(t) + low.next(noise.next(), 90) * 1.2 * min(1, t)) * 0.6 }, size: 2.2, wet: 0.45)
    }
    static func wake() -> [Float] {
        var a = Racer(at: 0.35, pitch: 98, near: 0.16, loud: 0.8), voices = [Tone.Voice(), Tone.Voice(), Tone.Voice(), Tone.Voice()], warm = Tone.Filter()
        return Tone.room(Tone.make(2.4, fade: 0.9) { t in
            var c = 0.0
            for (k, f) in [110.0, 165, 220.7, 330].enumerated() { c += voices[k].saw(f) * 0.24 }
            return (a.next(t) + hit(t - 0.3) * 0.5 + warm.next(c, 200 + 1700 * exp(-abs(t - 0.6) * 1.6)) * 0.7 * min(1, t / 0.5)) * 0.62
        }, size: 1.7, wet: 0.36)
    }
    static func done() -> [Float] {
        var a = Racer(at: 0.42, pitch: 130.8, near: 0.15, loud: 0.75)
        return Tone.room(Tone.make(1.9, fade: 0.5) { t in
            var x = a.next(t) + hit(t - 0.42) * 0.35
            for (k, f) in [261.6, 392, 587.3].enumerated() { let s = t - 0.42 - 0.085 * Double(k); if s > 0 { x += (Tone.sine(f, s) + 0.28 * Tone.sine(f * 2.003, s)) * Tone.pluck(s, up: 0.006, down: 0.5) * 0.24 } }
            return x * 0.7
        }, size: 1.6, wet: 0.36)
    }
    static func alert() -> [Float] {
        var a = Racer(at: 0.5, pitch: 82.4, near: 0.2, loud: 0.9), noise = Tone.Noise(9), wash = Tone.Filter(), one = Tone.Voice(), two = Tone.Voice(), dull = Tone.Filter()
        let shards = glass(1.4, 60, seed: 23)
        return Tone.room(Tone.make(2.2, fade: 0.6) { t in
            var x = t < 0.5 ? a.next(t) * 1.1 : 0
            let s = t - 0.5
            if s > 0 {
                x += hit(s) * 0.95 + wash.next(noise.next(), 2600 * exp(-s * 5) + 120) * 0.8 * exp(-s / 0.22) + (Int(s * Tone.rate) < shards.count ? Double(shards[Int(s * Tone.rate)]) * 0.6 : 0)
                let f = 82.4 * exp(-s * 0.55)
                x += dull.next(one.saw(f) + two.saw(f * 1.06), 420) * 0.34 * exp(-s / 0.7)
            }
            return x * 0.68
        }, size: 1.5, wet: 0.34)
    }
    static func ping() -> [Float] {
        var a = Racer(at: 0.13, pitch: 174, near: 0.07, loud: 0.6)
        return Tone.room(Tone.make(0.7, fade: 0.2) { t in (a.next(t) + hit(t - 0.27) * 0.65 + (t > 0.27 ? Tone.sine(523, t) * Tone.pluck(t - 0.27, down: 0.09) * 0.16 : 0)) * 0.75 }, size: 0.8, wet: 0.26)
    }
    static func on() -> [Float] {
        Tone.room(Tone.make(0.45, fade: 0.15) { t in (Tone.sine(196, t) * Tone.pluck(t, down: 0.12) + Tone.sine(392.5, t) * Tone.pluck(t - 0.07, down: 0.15) * 0.7) * 0.42 }, size: 0.8, wet: 0.3)
    }
    static func lock() -> [Float] {
        var one = Tone.Voice(), two = Tone.Voice(), dull = Tone.Filter()
        return Tone.room(Tone.make(0.9, fade: 0.3) { t in
            let f = 220 * exp(-t * 6) + 36
            return dull.next(one.saw(f) + two.saw(f * 1.01), 1500 * exp(-t * 7) + 90) * 0.5 * exp(-t / 0.35) * min(1, t / 0.004) + hit(t - 0.24) * 0.6
        }, size: 1, wet: 0.28)
    }
    static func race() -> [Float] {
        var racers = [(0.5, 98.0), (0.75, 73.4), (1.05, 130.8), (1.5, 110), (2.1, 87.3)].map { Racer(at: $0.0, pitch: $0.1, near: 0.3, loud: 0.62) }
        var voices = [Tone.Voice(), Tone.Voice(), Tone.Voice(), Tone.Voice()], warm = Tone.Filter()
        return Tone.room(Tone.make(6.8, fade: 1.5) { t in
            var x = hit(t - 0.35) * 0.7, c = 0.0
            for i in racers.indices { x += racers[i].next(t) }
            for (k, f) in [55.0, 82.5, 110.3, 164.8].enumerated() { c += voices[k].saw(f) * 0.24 }
            x += warm.next(c * (0.7 + 0.3 * sin(2 * .pi * 3.5 * t)), 260 + 900 * min(t / 3.5, 1)) * 0.6 * min(1, t / 0.8)
            return x * 0.62
        }, size: 1.7, wet: 0.32)
    }
}

// MARK: - Pictures

private let gridShader = """
// One lap in z. All that repeats does so a whole number of times in a lap, so that nothing jumps when the clock starts again.
constant float gridLap = 4608.;
constant float gridK = .001363538;
constant float gridSlow = .000872665;
float4 gridWall(float4 v, float4 w);
constant float gridFog = .0085;
constant float3 gridUltra = float3(.34, .20, 1.), gridPeri = float3(.42, .56, 1.), gridPearl = float3(.95, .84, 1.), gridRose = float3(1., .24, .46);
constant float3 gridLime = float3(.74, 1., .10), gridEmber = float3(1., .20, .07);

struct GridScene {
    float3 ro; float yaw, roll, pitch;
    float4 headA, headB, gainA, gainB;
    float tail, start, rise, reach, time, sky, shift, blast;
    float3 from;
    int steps, near, towers;
    bool strips, isBack;
    float pass, passX, passY, passZ;
};

float gridBend(float z) { return 26. * sin(z * gridK * 7.) + 14. * sin(z * gridK * 17. + 1.); }
float4 gridBends(float4 z) { return 26. * sin(z * gridK * 7.) + 14. * sin(z * gridK * 17. + 1.); }
float gridSlope(float z) { return 26. * 7. * gridK * cos(z * gridK * 7.) + 14. * 17. * gridK * cos(z * gridK * 17. + 1.); }
float4 gridLaneA(float4 z) { return float4(-7.5, -2.6, 2.8, 7.2) + float4(2.6, 2.4, 3.2, 2.2) * sin(z * gridK * float4(23, 31, 37, 19) + float4(0, 2.1, 4.4, 1.2)); }
float4 gridLaneB(float4 z) { return float4(-11.5, 0, 11.5, -4) + float4(2, 5, 2, 6) * sin(z * gridK * float4(29, 13, 41, 17) + float4(3, .5, 5.2, 2.6)); }
float4 gridHighB(float4 z) { float4 s = max(sin(z * gridK * float4(11, 14, 9, 16) + float4(1, 3.6, .4, 5)), 0.); return float4(0, 6.5, 9., 4.) * s * s; }
float3 gridTint(int j, float shift) {
    float3 a[8] = { gridUltra, gridPeri, gridPearl, gridRose, float3(.26, .30, 1.), gridPearl, gridRose, float3(.62, .30, 1.) };
    float3 b[8] = { gridRose, gridPearl, gridUltra, float3(1., .46, .42), float3(.80, .22, .85), gridPeri, gridUltra, gridPearl };
    return mix(a[j], b[j], shift);
}
float3 gridMixA(float4 w, float s) { return gridTint(0, s) * w.x + gridTint(1, s) * w.y + gridTint(2, s) * w.z + gridTint(3, s) * w.w; }
float3 gridMixB(float4 w, float s) { return gridTint(4, s) * w.x + gridTint(5, s) * w.y + gridTint(6, s) * w.z + gridTint(7, s) * w.w; }
// Noise that repeats after `lap` steps in y.
float gridNoise(float2 p, float lap) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    float y0 = i.y - lap * floor(i.y / lap), y1 = i.y + 1 - lap * floor((i.y + 1) / lap);
    return mix(mix(hash2(float2(i.x, y0)), hash2(float2(i.x + 1, y0)), f.x), mix(hash2(float2(i.x, y1)), hash2(float2(i.x + 1, y1)), f.x), f.y);
}
// How bright the walls are at z.
float4 gridLit(float4 z, float4 head, float4 gain, float tail, float start, float time, bool isBack) {
    float4 d = head - z;
    float4 e = gain * smoothstep(0., .6, d) * exp(-max(d, 0.) / tail) * smoothstep(start - 1., start + 5., z);
    if (isBack) { float4 w = sin(z * gridK * float4(37, 29, 43, 31) - time * gridSlow * float4(170, 210, 150, 190) + float4(0, 2, 4, 1)); e *= .25 + .75 * smoothstep(.1, 1., w); }
    return e;
}

// ---- The camera: a ring of screens, so that a flat line gets a horizon on both ends.
// A screen that stands below the others shows the ground before them. Gives where the horizon is (from its lower end), and how long the lens is.
bool gridLow(constant World &u) { return u.frame.y + u.frame.w < u.all.y + u.all.w - 300.; }
float gridHigh(constant World &u) { return gridLow(u) ? u.all.y + u.all.w - u.frame.y - u.frame.w : u.frame.w; }
float gridLevel(constant World &u) { return gridHigh(u) * .44 + (gridLow(u) ? u.frame.w : 0.); }
float gridTall(constant World &u) { return gridHigh(u) * 1.3; }
float gridWide(constant World &u) { return min(u.all.z * .5 / gridTall(u), 1.45); }
constant float gridBowl = .75;
float3 gridRay(float2 local, constant World &u, thread const GridScene &s) {
    float a = (u.frame.x + local.x - u.all.x - u.all.z * .5) / (u.all.z * .5) * gridWide(u), v = (local.y - gridLevel(u)) / gridTall(u);
    // Further down the ground bends up a little, or that screen would only see what is under the feet.
    float below = -v - .44 / 1.3;
    if (below > 0) v = -.44 / 1.3 - gridBowl * (1. - exp(-below / gridBowl));
    v += s.roll * sin(a) + s.pitch * cos(a);
    return float3(sin(a + s.yaw), v, cos(a + s.yaw));
}
// Gives the place on this screen in points, and how far it is.
float3 gridSee(float3 p, constant World &u, thread const GridScene &s) {
    float3 d = p - s.ro;
    float r = max(length(d.xz), .05), a = atan2(d.x, d.z) - s.yaw;
    a -= 6.2831853 * round(a / 6.2831853);
    float v = d.y / r - s.roll * sin(a) - s.pitch * cos(a), below = -v - .44 / 1.3;
    if (below > 0) v = -.44 / 1.3 + gridBowl * log(max(1. - below / gridBowl, 1e-4));
    return float3(a / gridWide(u) * u.all.z * .5 + u.all.x + u.all.z * .5 - u.frame.x, v * gridTall(u) + gridLevel(u), r);
}

GridScene gridMake(constant World &u, int kind, int place) {
    GridScene s;
    float T = u.time.z, t = u.time.x;
    s.time = T; s.pass = -1; s.passX = 0; s.passY = 0; s.passZ = 0; s.strips = false; s.isBack = false; s.blast = -1; s.from = float3(0);
    s.steps = 14; s.near = 5; s.towers = 20; s.sky = 1; s.rise = 1e5; s.reach = 1e5; s.start = -1e5; s.tail = 130;
    s.shift = smoothstep(-.6, .6, sin(T * gridSlow * 9.));
    if (place == 1) {
        float z = T * .64;
        s.ro = float3(gridBend(z), 2.3, z); s.yaw = gridSlope(z + 20.) * .9; s.roll = 0; s.pitch = 0;
        s.headA = z + 900.; s.headB = z + 900.; s.gainA = float4(.5, .42, .30, .34); s.gainB = float4(.45, .25, .3, .4);
        s.tail = 3000; s.steps = 3; s.near = 1; s.towers = 10; s.isBack = true; s.shift = 0;
        return s;
    }
    if (kind == enter) {
        float z0 = 650., a = t - 4.12, b = max(a, 0.);
        float z = z0 + 9. * b * b + 6. * b, slope = gridSlope(z0);
        s.yaw = mix(slope, gridSlope(z + 20.), smoothstep(0., 1.5, b)); s.roll = 0; s.pitch = 0;
        float hit = a > 0 ? exp(-a * 3.2) : 0.;
        s.ro = float3(mix(gridBend(z0) + slope * (z - z0), gridBend(z), smoothstep(0., 1.8, b)), 2.6 + 2.4 * smoothstep(0., 2.6, b), z);
        s.from = float3(gridBend(z0) + sin(slope) * 18., 4., z0 + cos(slope) * 18.);
        // The ground shakes when they hit.
        s.pitch = hit * .035 * sin(t * 61.) + .02 * smoothstep(0., 2., b); s.roll = hit * .03 * sin(t * 47.);
        s.ro.x += hit * .25 * sin(t * 53.);
        s.strips = t < 4.8; if (s.strips) { s.steps = 9; s.near = 4; s.towers = 15; } s.blast = a;
        s.headA = s.from.z + b * float4(190, 150, 215, 165); s.headB = s.from.z + b * float4(175, 205, 160, 185);
        s.gainA = a > 0 ? 1.1 : 0.; s.gainB = s.gainA; s.tail = 160; s.start = s.from.z;
        s.reach = a > 0 ? 6. + 70. * b + 45. * b * b : -10.; s.rise = s.reach;
        s.sky = .10 + .22 * smoothstep(.5, 1.5, t) + .7 * smoothstep(.2, 2.2, a);
        s.shift = 0;
        return s;
    }
    float z = T * 57.6 + 40. * sin(T * gridSlow * 160.);
    float high = .5 + .5 * sin(T * gridSlow * 110.);
    // The way goes along close beside one trail, then over to the next, so there is always one below.
    float beside = mix(gridLaneA(z).y + 1.0, gridLaneA(z).z - 1.0, smoothstep(-.35, .35, sin(T * gridSlow * 130.)));
    s.ro = float3(gridBend(z) + beside, 1.7 + 6. * high * high * high, z);
    s.yaw = gridSlope(z + 24.) * .92;
    s.roll = (gridSlope(z + 34.) - gridSlope(z - 4.)) * .55;
    s.pitch = -(s.ro.y - 1.) * .014;
    s.headA = z + 9. + float4(64, 95, 52, 110) * (.5 + .5 * sin(T * gridSlow * float4(118, 91, 143, 77) + float4(0, 2, 4, 1)));
    s.headB = z + 30. + float4(120, 80, 100, 65) * (.5 + .5 * sin(T * gridSlow * float4(83, 127, 101, 137) + float4(3, 5, 1, 2)));
    s.gainA = float4(.85, .8, .55, .85); s.gainB = float4(.85, .55, .75, .6);
    float p = fract(T / 9.) * 9., turn_ = T / 9. - 2. * floor(T / 18.);
    if (p < 3.2) {
        s.pass = turn_ > 1. ? 1. : 0.; s.passZ = z - 5. + 11. * p + 16. * p * p;
        // Odd ones go over the eye, the others under it.
        s.passX = beside + (turn_ > 1. ? -.5 : .55) * (1. - .3 * p) + 1.5 * p * (turn_ > 1. ? 1. : -1.);
        s.passY = turn_ > 1. ? mix(s.ro.y + 1.5, 1.4, smoothstep(.2, 1.6, p)) : mix(s.ro.y * .42, 1., smoothstep(.4, 1.6, p));
    }
    // Each 75 seconds two of them crash.
    float c = fract(T / 75. + .85) * 75.;
    s.blast = c;
    float cz = (T - c) * 57.6 + 40. * sin((T - c) * gridSlow * 160.) + 44.;
    s.from = float3(gridBend(cz), 1.6, cz);
    float gone = smoothstep(0., .25, c) * smoothstep(17., 12., c);
    s.gainA.y *= 1 - gone; s.gainA.z *= 1 - gone;
    float pull = smoothstep(-1.5, 0., c - 75.);
    s.headA.y = mix(s.headA.y, z + 44., pull); s.headA.z = mix(s.headA.z, z + 44., pull);
    return s;
}

float gridLine(float d, float w, float px) { return saturate((max(w, px) - d) / px + .5) * min(1., w / px); }
// Bright light keeps its color, and only the hottest turns white. Then there is something to see in it.
float3 gridFilm(float3 c) {
    float m = max(c.r, max(c.g, c.b));
    if (m < .5) return c;
    float n = .5 + 1.15 * (1. - exp(-(m - .5) / 1.9));
    return mix(c / m, float3(1), .75 * smoothstep(1.4, 9., m)) * n;
}
// ---- Air, towers, gates
float3 gridSky(float3 rd, thread const GridScene &s) {
    float v = max(rd.y, 0.), front = .5 + .5 * rd.z;
    float2 at = float2(rd.x * 2.2 + rd.z * .7, v * 5.);
    float cloud = noise2(at * 1.7 + float2(s.time * .011, 0)) * .6 + noise2(at * 4.1 + float2(-s.time * .017, 3.)) * .4;
    float3 warm = mix(float3(.115, .055, .175), float3(.17, .050, .105), s.shift);
    float3 c = float3(.010, .008, .024) + warm * 1.5 * exp(-v * 2.3) * (.40 + 1. * cloud) + warm * float3(1.5, 1.25, 1.6) * exp(-v * 13.) * front * front * .8;
    return c * s.sky;
}
struct GridHit { float t; float3 n, q, half_; float seed, clear; };
// A block from the ground up. Gives how far, or -1.
float gridBlock(float3 o, float3 d, float3 m, float3 half_, thread float3 &n) {
    float3 a = -m * o, b = abs(m) * half_, t0 = a - b, t1 = a + b;
    float in = max(max(t0.x, t0.y), t0.z), out = min(min(t1.x, t1.y), t1.z);
    if (in >= out || in < 0) return -1.;
    n = in == t0.x ? float3(-sign(d.x), 0, 0) : in == t0.y ? float3(0, -sign(d.y), 0) : float3(0, 0, -sign(d.z));
    return in;
}
// The city: squares of 16 with one tower each, wherever the track is not. The look goes from square to square, so the first one that it meets is the nearest.
GridHit gridTowers(float3 ro, float3 rd, float most, thread const GridScene &s) {
    GridHit best; best.t = most; best.n = 0; best.q = 0; best.half_ = 1; best.seed = 0;
    float3 d = rd + (1. - step(1e-5, abs(rd))) * 1e-5, m = 1. / d;
    float2 at = floor(ro.xz / 16.), way = sign(d.xz), next = ((at + .5 + way * .5) * 16. - ro.xz) * m.xz, wide = 16. * abs(m.xz);
    float in = 0;
    for (int i = 0; i < s.towers; i++) {
        float2 c = (at + .5) * 16.;
        float off = abs(c.x - gridBend(c.y));
        if (off > 22.5) {
            float kz = at.y - 288. * floor(at.y / 288.);
            float2 h = hash22(float2(at.x + 60., kz)), g = hash22(float2(at.x + 160., kz + 31.));
            float back = smoothstep(26., 110., off), high = 8. + 14. * h.x * h.x + back * (26. + 66. * g.x * g.x) + step(.90 - .10 * back, g.y) * (24. + 95. * back) * (.6 + .5 * h.y);
            high *= .75 + .45 * sin(c.y * gridK * 5. + 1.8);
            if (s.rise < 9e4) high *= smoothstep(0., 90., s.rise - length(c - s.from.xz));
            if (high > .3 && ro.y + d.y * (d.y > 0 ? in : min(next.x, next.y)) < high) {
                float3 half_ = float3(3.4 + 4. * h.y, high * .5, 3.4 + 4. * fract(g.x * 5.)), o = ro - float3(c.x, 0, c.y), n;
                // Many get narrower once on their way up.
                float step_ = h.y > .35 ? high * (.25 + .4 * g.y) : high;
                float3 low = float3(half_.x, step_ * .5, half_.z);
                float t = gridBlock(o - float3(0, low.y, 0), d, m, low, n);
                float3 mid = float3(0, low.y, 0);
                if (step_ < high) {
                    float3 n2, upper = float3(half_.x * .66, (high - step_) * .5, half_.z * .72), up = float3((h.x - .5) * 3., step_ + upper.y, (g.x - .5) * 3.);
                    float t2 = gridBlock(o - up, d, m, upper, n2);
                    if (t2 > 0 && (t < 0 || t2 < t)) { t = t2; n = n2; low = upper; mid = up; }
                }
                if (t > 0) {
                    if (t < best.t) { best.t = t; best.n = n; best.q = o + d * t - mid; best.half_ = low; best.seed = h.x + g.y * 3.; }
                    break;
                }
            }
        }
        in = min(next.x, next.y);
        if (in > best.t || (d.y > 0 && ro.y + d.y * in > 190.)) break;
        if (next.x < next.y) { next.x += wide.x; at.x += way.x; } else { next.y += wide.y; at.y += way.y; }
    }
    // The last ones come out of the fog, so none appears at once.
    best.clear = smoothstep(1., .62, best.t * (abs(d.x) + abs(d.z)) / (16. * float(s.towers - 1)));
    // Bridges over the track.
    if (abs(d.z) > .08 && s.rise > 60.) {
        float first = floor(ro.z / 96.);
        for (int j = 0; j < (s.isBack ? 2 : 3); j++) {
            float k = first + way.y * float(j), kz = k - 48. * floor(k / 48.), one = hash1(kz + 3.);
            if (one < .35) continue;
            float z = (k + .5) * 96., high = 13.5 + 14. * hash1(kz + 71.);
            if (s.rise < 9e4) high += 60. * smoothstep(120., 0., s.rise - abs(z - s.from.z));
            float3 half_ = float3(40., 1.1 + .9 * one, 2.6 + 2.5 * one), o = ro - float3(gridBend(z), high, z), n;
            float t = gridBlock(o, d, m, half_, n);
            if (t > 0 && t < best.t) { best.t = t; best.n = n; best.q = o + d * t; best.half_ = half_; best.seed = 20. + one; best.clear = s.isBack ? smoothstep(96., 60., t) : smoothstep(192., 130., t); break; }
        }
    }
    return best;
}
float3 gridBlast(thread const GridScene &s) { return s.blast > 0 && s.blast < 3. ? mix(float3(1., .55, .80), gridUltra, saturate(s.blast * .7)) * exp(-s.blast * 2.1) * .55 : float3(0); }
float3 gridGlow(float3 p, thread const GridScene &s) {
    float bend = gridBend(p.z);
    float4 a = gridLit(p.z, s.headA, s.gainA, s.tail, s.start, s.time, s.isBack), b = gridLit(p.z, s.headB, s.gainB, s.tail, s.start, s.time, s.isBack);
    float4 xa = p.x - bend - gridLaneA(p.z), xb = p.x - bend - gridLaneB(p.z), yb = p.y - gridHighB(p.z) - .6;
    float y = max(p.y - .7, 0.);
    float3 d = p - s.from;
    return gridMixA(a / (xa * xa + y * y + .5), s.shift) + gridMixB(b / (xb * xb + yb * yb + .5), s.shift) + gridBlast(s) * 260. / (dot(d, d) + 60.);
}
// What a wall of glass mirrors of the trails: where the mirrored look meets each of them. The glass is not flat, so they are drawn out upwards.
float3 gridMirror(float3 p, float3 r, thread const GridScene &s) {
    if (abs(r.x) < .04) return 0;
    float bend = gridBend(p.z);
    float4 ta = clamp((bend + gridLaneA(p.z) - p.x) / r.x, 0., 90.), tb = clamp((bend + gridLaneB(p.z) - p.x) / r.x, 0., 90.);
    float4 za = p.z + r.z * ta, zb = p.z + r.z * tb;
    ta = (gridBends(za) + gridLaneA(za) - p.x) / r.x; tb = (gridBends(zb) + gridLaneB(zb) - p.x) / r.x;
    za = p.z + r.z * ta; zb = p.z + r.z * tb;
    float4 va = (p.y + r.y * ta) / 1.35, vb = (p.y + r.y * tb - gridHighB(zb)) / 1.35;
    float4 ea = gridWall(va, .10 + ta * .006) + .30 * exp(-abs(va - .5) * .22), eb = gridWall(vb, .10 + tb * .006) + .30 * exp(-abs(vb - .5) * .22);
    ea *= gridLit(za, s.headA, s.gainA, s.tail, s.start, s.time, false) * exp(-ta * .02) * step(0., ta) * step(ta, 160.);
    eb *= gridLit(zb, s.headB, s.gainB, s.tail, s.start, s.time, false) * exp(-tb * .02) * step(0., tb) * step(tb, 160.);
    return gridMixA(ea, s.shift) + gridMixB(eb, s.shift);
}
template <bool Still> float3 gridGlass(GridHit h, float3 p, float3 rd, float px, thread const GridScene &s) {
    bool side = abs(h.n.x) > .5, flat_ = abs(h.n.y) > .5, bridge = h.seed > 10.;
    float2 q = side ? h.q.zy : flat_ ? h.q.xz : h.q.xy, lim = side ? h.half_.zy : flat_ ? h.half_.xz : h.half_.xy;
    float e = min(lim.x - abs(q.x), lim.y - abs(q.y)), crown = lim.y - q.y, up = q.y + lim.y;
    float3 look = normalize(rd);
    // Panes of glass. Each one stands a little differently.
    float2 pane = float2(floor(q.x / .9), floor(up / 1.25)), in = float2(fract(q.x / .9), fract(up / 1.25));
    float tone = hash2(pane + h.seed * 31.), other = hash2(pane * 1.7 + h.seed * 57.), fine = smoothstep(.34, .06, px);
    float3 r = reflect(look, h.n);
    r += float3(0, (tone - .5) * .05, (other - .5) * .03) * fine;
    float grade = pow(saturate(1. - abs(dot(look, h.n))), 4.);
    float3 c = float3(.006, .005, .013) * (.7 + .6 * tone) + gridSky(float3(r.x, abs(r.y) * .7 + .03, r.z), s) * (.14 + .75 * grade) * (.72 + .5 * tone * fine);
    // Dark ribs between the panes give it a grain close by.
    float rib = smoothstep(.0, .07 + px, min(in.x, 1. - in.x) * .9) * mix(1., smoothstep(.0, .05 + px, min(in.y, 1. - in.y) * 1.25), .35);
    c *= mix(1., .72 + .28 * rib, fine);
    float3 light = Still ? float3(0) : min(gridGlow(p, s), 2.5);
    if (!Still && !flat_) c += gridMirror(p, r, s) * (.30 + .9 * grade) * (.8 + .3 * tone) * mix(1., rib, fine * .7);
    c += light * (.22 + .22 * tone);
    // Offices: few, small, warm and cold, in groups.
    float busy = smoothstep(.55, .95, noise2(pane * float2(.23, .31) + h.seed * 19.));
    float bar = smoothstep(.10 + px * .5, .06, abs(in.y - .62)) * smoothstep(.0, .06 + px, min(in.x, 1. - in.x)), lit = step(.90 - .62 * busy, other) * bar;
    float3 lamp = mix(float3(.55, .42, 1.), float3(1., .52, .62), step(.72, fract(tone * 7.)));
    if (!flat_) c += lamp * mix(.035 * (.15 + 1.6 * busy), lit * (.12 + .95 * tone * tone), fine) * s.sky;
    // Seams of light: up a corner, or all around where a tower gets narrower.
    float width = .05 + px * .7;
    float seam = fract(h.seed * 13.) > .62 ? exp(-abs(q.x - lim.x * (fract(h.seed * 5.) - .5) * 1.4) / width) * min(1., .10 / width) : 0.;
    float ring = fract(h.seed * 29.) > .45 ? exp(-abs(crown - .55) / width) * min(1., .12 / width) : 0.;
    if (bridge) { ring = (exp(-abs(q.y) / width) + (flat_ ? exp(-abs(abs(q.y) - lim.y * .7) / width) : 0.)) * min(1., .12 / width) * step(.25, fract(q.x / 5.)); seam = 0; }
    float3 hue = bridge ? mix(gridPearl, gridRose, .25) : mix(gridUltra, mix(gridPeri, gridRose, step(.6, fract(h.seed * 7.))), .7);
    if (!flat_ || bridge) c += hue * (seam * (.55 + .45 * sin(up * .25 - s.time * 2.)) + ring) * (bridge ? 1.1 : .75) * s.sky;
    // Light that comes around the edges from the fog behind.
    float3 fog = mix(float3(.30, .16, .52), float3(.46, .13, .30), s.shift);
    c += (fog * s.sky * .32 + light * .8) * (exp(-e * 1.6) * .22 + exp(-e / width) * .30 * min(1., .12 / width));
    return c;
}
float3 gridGates(float3 ro, float3 rd, float most, float tall, float rough, thread const GridScene &s) {
    if (rd.z < .12) return 0;
    float3 c = 0;
    float k = ceil((ro.z + .1) / 288.);
    for (int j = 0; j < 2; j++) {
        float z = (k + float(j)) * 288., t = (z - ro.z) / rd.z;
        if (t > most || t > 420.) break;
        float3 p = ro + rd * t;
        float x = abs(p.x - gridBend(z) - p.y * .12), px = t / tall + rough * t * 1.6;
        // Two blades that lean to each other.
        float y = clamp(p.y, 0., 21.) / 21., f = x / 15.5 + y * sqrt(y) - 1., slope = length(float2(1. / 15.5, 1.5 * sqrt(y) / 21.));
        float d = abs(f) / slope, e = abs(f - .10 - .10 * (1. - y)) / slope, w = max(.09, px);
        if (p.y > 21.) { d = length(float2(x, p.y - 21.)); e = 1e3; }
        float line = smoothstep(w * 1.6, w * .4, d) * min(1., .14 / w) * 2.6 + smoothstep(w * 1.4, w * .3, e) * min(1., .08 / w) + .22 / (1. + d * d * 3.) + .02 * exp(-d * .22);
        line *= exp(-max(p.y - 21., 0.) * .8) * (.8 + .2 * sin(p.y * 2.4 - s.time * 9.));
        line *= 1.7;
        bool last = fmod(k + float(j), 4.) < .5;
        c += mix(gridPearl * float3(.8, .75, 1.), gridLime, last ? 1. : 0.) * line * exp(-t * gridFog * 1.2);
    }
    return c * s.sky * (s.reach > 9e4 ? 1. : 0.);
}

// ---- Walls of light. Follows a look and adds what the walls and the lit fog around them send.
// How a wall looks across its height, `v` from 0 at the floor to 1. `w` is how thin the edges can be, in heights.
float4 gridRise(float4 v, float4 behind) { return (v - .48) / max(sqrt(saturate(behind / 9.)), .06) + .48; }
float4 gridWall(float4 v, float4 w) {
    float4 in = smoothstep(-w, 0., v) * smoothstep(1. + w, 1., v), top = (v - 1.) / (w + .035), low = v / (w + .02);
    return in * (.20 + .42 * v * v) + 2.5 * exp(-top * top) * (.045 / (w + .045)) * 1.4 + .8 * exp(-low * low) * (.03 / (w + .03));
}
float4 gridDim(float4 z, float4 head, float4 gain, float tail, float start, float time, bool isBack) { float4 d = head - z; return gain * saturate(d * .3) / (1. + max(d, 0.) / (tail * .7)) * step(start, z); }
template <bool Still> float3 gridTrails(float3 ro, float3 rd, float t0, float t1, float tall, float rough, int steps, thread const GridScene &s) {
    float4 wa = 0, wb = 0;
    const float high = 1.35;
    float g = log(1. + (t1 - t0) / 1.4);
    float3 p = ro + rd * t0;
    float bend = gridBend(p.z), t = t0;
    float4 fa = p.x - bend - gridLaneA(p.z), fb = p.x - bend - gridLaneB(p.z), yb = gridHighB(p.z);
    // Behind the windows the eye is above the low walls. What goes up from there never meets them.
    bool over_ = Still && ro.y > high && rd.y > .10;
    for (int i = 1; i <= steps; i++) {
        float next = t0 + 1.4 * (exp(g * float(i) / float(steps)) - 1.), dt = next - t;
        float3 q = ro + rd * next;
        bend = gridBend(q.z);
        float4 na = over_ ? fa : q.x - bend - gridLaneA(q.z), nb = q.x - bend - gridLaneB(q.z), y2 = gridHighB(q.z);
        float tm = (t + next) * .5, air = exp(-tm * gridFog);
        float3 m = (p + q) * .5;
        // Behind the windows the fog does not follow the slow waves of light. That saves a third.
        float4 la = Still ? s.gainA * .6 : gridDim(m.z, s.headA, s.gainA, s.tail, s.start, s.time, s.isBack), lb = Still ? s.gainB * .6 : gridDim(m.z, s.headB, s.gainB, s.tail, s.start, s.time, s.isBack);
        // The fog around a wall, added up exactly over this step.
        float4 ra = .5 + max(m.y - high, 0.) * 1.1, rb = .5 + max(max(m.y - (yb + y2) * .5 - high, (yb + y2) * .5 - m.y), 0.) * 1.1;
        float4 da = na - fa, db = nb - fb;
        da = select(da, float4(1e-3), abs(da) < 1e-3); db = select(db, float4(1e-3), abs(db) < 1e-3);
        float4 ga = (na / (ra * (ra + abs(na))) - (na - da) / (ra * (ra + abs(na - da)))) / da, gb = (nb / (rb * (rb + abs(nb))) - (nb - db) / (rb * (rb + abs(nb - db)))) / db;
        float haze = .016 * dt * air;
        // Only near the horizon they still light the fog, and it fades out above.
        wa += la * ga * haze * (Still ? smoothstep(.10, -.02, rd.y) : 1.); wb += lb * gb * haze;
        // Where the look goes through a wall.
        float4 ca = fa / (fa - na), cb = fb / (fb - nb);
        if (any(fa * na < 0.)) {
            float4 tc = t + dt * ca, zc = ro.z + rd.z * tc;
            tc -= clamp((ro.x + rd.x * tc - gridBends(zc) - gridLaneA(zc)) / da, -.5, .5) * dt; zc = ro.z + rd.z * tc;
            float4 v = (ro.y + rd.y * tc) / high;
            float4 w = (tc / tall + rough * (tc - t0)) / high;
            float4 e = gridWall(gridRise(v, s.headA - zc), w) * gridLit(zc, s.headA, s.gainA, s.tail, s.start, s.time, s.isBack) * min(1. / (abs(na - fa) / dt + .34), 1.45) * exp(-tc * gridFog);
            e *= .82 + .18 * sin(zc * 1.9 + v * 5.) * smoothstep(60., 10., tc);
            wa += select(float4(0), e, fa * na < 0.);
        }
        if (any(fb * nb < 0.)) {
            float4 tc = t + dt * cb, zc = ro.z + rd.z * tc;
            tc -= clamp((ro.x + rd.x * tc - gridBends(zc) - gridLaneB(zc)) / db, -.5, .5) * dt; zc = ro.z + rd.z * tc;
            tc -= clamp((ro.x + rd.x * tc - gridBends(zc) - gridLaneB(zc)) / db, -.5, .5) * dt; zc = ro.z + rd.z * tc;
            float4 v = (ro.y + rd.y * tc - gridHighB(zc)) / high;
            float4 w = (tc / tall + rough * (tc - t0)) / high;
            float4 e = gridWall(gridRise(v, s.headB - zc), w) * gridLit(zc, s.headB, s.gainB, s.tail, s.start, s.time, s.isBack) * min(1. / (abs(nb - fb) / dt + .34), 1.45) * exp(-tc * gridFog);
            wb += select(float4(0), e, fb * nb < 0.);
        }
        fa = na; fb = nb; yb = y2; p = q; t = next;
    }
    return gridMixA(wa, s.shift) + gridMixB(wb, s.shift);
}
// The nearest that a look comes to a line from a to b. Gives the distance, how far along the line, and how far away.
float3 gridNear(float3 ro, float3 rd, float3 a, float3 b, float t0, float t1) {
    float3 e = b - a, w = ro - a;
    float A = dot(rd, rd), B = dot(rd, e), C = dot(e, e) + 1e-6, D = dot(rd, w), E = dot(e, w), n = A * C - B * B;
    float k = saturate((A * E - B * D) / max(n, 1e-5)), t = clamp((k * B - D) / A, t0, t1);
    k = saturate((E + t * B) / C);
    return float3(length(w + rd * t - e * k), k, t);
}
// The racers: needles with two swept fins, brighter than anything else.
float gridHull(float3 p) {
    float3 q = float3(abs(p.x), p.y, p.z);
    float w = saturate((1.9 - p.z) / 3.4);
    // A keel with flat faces, sharp in front and cut off behind, and two thin wings that hang back from it.
    float keel = max((q.x * .75 + abs(p.y) * (p.y > 0 ? 1. : 1.6) - .34 * sqrt(w)) * .72, -(p.z + 1.6));
    float wing = max(max(p.z - (.75 - q.x * 1.45), -(p.z + 1.45 + q.x * .55)), max(q.x - 1.25, abs(p.y + .10 - q.x * .16) - .035)) * .62;
    float fin = max(max(p.z + .5 + (p.y - .1) * 1.3, -(p.z + 1.75 + p.y * .4)), max(p.y - .72, abs(q.x - .13 - p.y * .22) - .028)) * .6;
    return min(keel, min(wing, fin));
}
void gridDart(thread float3 &c, float3 ro, float3 rd, float t1, float3 end, float3 nose, float3 tint, float lean, float gain, float cover) {
    float3 f = normalize(float3(nose.x - end.x, 0, nose.z - end.z)), e = float3(f.z, 0, -f.x), w = ro - (end + float3(0, .02, 0) + f * 1.7), g = normalize(rd);
    float3 o = float3(dot(w, e), w.y, dot(w, f)) / 1.45, d = float3(dot(g, e), g.y, dot(g, f));
    o.xy = turn(lean) * o.xy; d.xy = turn(lean) * d.xy;
    float t = max(-dot(o, d) - 2.4, 0.), h = 1.;
    for (int k = 0; k < 20 && h > .004; k++) { h = gridHull(o + d * t); t += h; }
    if (h > .03 || t * 1.45 > t1 * length(rd)) return;
    float3 p = o + d * t; float2 b = float2(.012, -.012);
    float3 m = normalize(b.xyy * gridHull(p + b.xyy) + b.yyx * gridHull(p + b.yyx) + b.yxy * gridHull(p + b.yxy) + b.xxx * gridHull(p + b.xxx));
    float grade = pow(saturate(1. + dot(m, d)), 3.), above = saturate(m.y * .5 + .5);
    float3 r = reflect(d, m), body = float3(.016, .013, .028) + float3(.34, .24, .52) * smoothstep(-.1, .5, r.y) * (.12 + .9 * grade) + tint * (.05 + .55 * grade + .10 * (1. - above));
    // Light sits in its back, along the edges of the wings, and in the open end.
    float back = exp(-abs(p.x) / .025) * step(.1, p.y) * step(p.z, 1.2), rim = exp(-abs(p.z - (.75 - abs(p.x) * 1.45)) / .05) * step(.3, abs(p.x)), fire = smoothstep(-1.45, -1.58, p.z) * smoothstep(.24, .10, abs(p.x)) * step(p.y, .3);
    body += tint * (back * 1.2 + rim * 1.1) + mix(tint, float3(1), .35) * fire * 1.7;
    c = mix(c, body * gain, cover * smoothstep(.03, .004, h));
}
// Now and then one comes from behind, close under the eye or close over it, and shoots away.
void gridPass(thread float3 &c, float3 ro, float3 rd, float t0, float t1, thread const GridScene &s) {
    if (s.pass < 0) return;
    float z = s.passZ, one = s.pass;
    float3 end = float3(gridBend(z) + s.passX, s.passY, z), nose = float3(gridBend(z + 3.7) + s.passX, s.passY - .05, z + 3.7);
    float3 tint = one > .5 ? gridPeri : gridRose, tail = float3(gridBend(z - 16.) + s.passX, s.passY, z - 16.);
    float3 m = gridNear(ro, rd, tail, end, t0, t1);
    c += tint * (.010 / (m.x * m.x + .010) * (.15 + .85 * m.y * m.y) + .05 / (m.x + .4)) * exp(-m.z * .012);
    float3 n = gridNear(ro, rd, end, nose, t0, t1);
    if (n.x < 2.4) gridDart(c, ro, rd, t1, end, nose, tint, .25 * sin(z * .05), 1., smoothstep(110., 70., n.z));
}
// Up close a racer is a dark, glossy dart. Far away only its light is left.
void gridNeedles(thread float3 &c, float3 ro, float3 rd, float t0, float t1, float tall, float rough, thread const GridScene &s) {
    float4 xa = gridLaneA(s.headA), xb = gridLaneB(s.headB), yb = gridHighB(s.headB);
    for (int i = 0; i < 8; i++) {
        bool a = i < 4; int j = i & 3;
        float gain = a ? s.gainA[j] : s.gainB[j], z = a ? s.headA[j] : s.headB[j];
        if (gain < .02) continue;
        float x = a ? xa[j] : xb[j], y = a ? 0. : yb[j];
        float3 nose = float3(gridBend(z + 3.4) + x, y + .62, z + 3.4), end = float3(gridBend(z) + x, y + .70, z - .3);
        float3 n = gridNear(ro, rd, end, nose, t0, t1), tint = gridTint(i, s.shift);
        float px = n.z / tall + rough * (n.z - t0), air = exp(-n.z * gridFog * .8), close = rough > 0 ? 0. : smoothstep(75., 40., n.z);
        // It leans into the curve.
        if (close > 0 && n.x < 2.2) gridDart(c, ro, rd, t1, end, nose, tint, (gridSlope(z + 20.) - gridSlope(z)) * 2.2 + .12 * sin(s.time * gridSlow * 500. + float(i) * 2.), gain, close * air);
        float r = .17 * (1. - n.y) * smoothstep(0., .22, n.y) + .012;
        float spark = smoothstep(r + px, r - px * .5, n.x) * min(1., r / px) * 5. * (1. - close);
        float shine = (.035 / (n.x * n.x + .012 + px * px)) * (1. - close) + .022 / (n.x + .7);
        c += (mix(tint, float3(1), .55) * spark + tint * shine) * gain * air;
    }
}

// ---- The start: runs of light in front of a camera that stands still. Each one stays in an upright plane of its own and swoops up and down in it.
// First some go by from side to side, then others come in from both ends and all meet in one point.
struct GridRun { float z, skew, way, from, to, hump, wide, high; int tint; bool ends; };
GridRun gridRun(int j) {
    GridRun o; float2 h = hash22(float2(float(j) * 3.7 + 2., 5.1)), g = hash22(float2(float(j) * 2.9 + 6., 8.3));
    o.ends = j > 5; o.way = j == 0 || (j & 1) == 0 ? 1. : -1.;
    if (j == 0) { o.z = 9; o.skew = 0; o.from = .5; o.to = 1.55; o.hump = 0; o.wide = 6; o.high = 0; o.tint = 5; return o; }
    if (!o.ends) { o.z = 10. + 3.4 * float(j); o.skew = (h.x - .5) * .24; o.from = 1.25 + .2 * float(j); o.to = o.from + 1.15; }
    else { o.z = 11. + 2.1 * float(j - 6); o.skew = (h.x - .5) * .2; o.from = 2.45 + .07 * float(j - 6); o.to = 4.12; }
    o.hump = (g.x - .5) * o.z * 1.5 + (o.ends ? -o.way * o.z * .55 : 0.); o.wide = o.z * (.22 + .3 * h.y); o.high = o.z * (.12 + .40 * g.y);
    if (!o.ends && j % 2 == 1) o.high *= .25;
    o.tint = (j * 3 + 1) & 7;
    return o;
}
float2 gridSwoop(float x, thread const GridRun &o) {
    float a = (x - o.hump) / o.wide, e = o.high * exp(-a * a), slope = -2. * a / o.wide * e;
    if (o.ends) {
        float goal = 2.6 + 1.4 / 18. * o.z - .7, near = o.z * .8, k = saturate(1. - abs(x) / near), f = k * k * (3. - 2. * k);
        slope = mix(slope, 0., f) - sign(x) * (goal - e) * 6. * k * (1. - k) / near; e = mix(e, goal, f);
    }
    return float2(e, slope);
}
// Where it is after a share of its time. It crosses the screens at an even pace, and those that meet get faster.
float gridWhere(float share, thread const GridRun &o) { float a = o.ends ? mix(-1.5, 0., pow(share, 1.35)) : mix(-1.5, 1.5, share); return o.way * o.z * tan(a); }
float gridWhen(float x, thread const GridRun &o) { float a = atan(x * o.way / o.z); return mix(o.from, o.to, o.ends ? pow(saturate((a + 1.5) / 1.5), .7407) : saturate((a + 1.5) / 3.)); }
float3 gridRuns(float3 ro, float3 rd, float t1, float tall, float rough, float t, float yaw, float3 base) {
    float cy = cos(yaw), sy = sin(yaw);
    float3 w = ro - base;
    ro = float3(w.x * cy - w.z * sy, w.y, w.x * sy + w.z * cy); rd = float3(rd.x * cy - rd.z * sy, rd.y, rd.x * sy + rd.z * cy);
    float3 c = 0;
    const float high = 1.5;
    for (int j = 0; j < 15; j++) {
        GridRun o = gridRun(j);
        if (t < o.from) continue;
        float3 tint = gridTint(o.tint, 0);
        float share = saturate((t - o.from) / (o.to - o.from)), head = gridWhere(share, o), down = rd.z - o.skew * rd.x;
        float th = (o.z + o.skew * ro.x - ro.z) / (abs(down) < 1e-4 ? 1e-4 : down);
        if (th > 0 && th < t1) {
            float3 p = ro + rd * th;
            float behind = (head - p.x) * o.way;
            if (behind > -3.) {
                float2 y = gridSwoop(p.x, o);
                float age = max(t - gridWhen(p.x, o), 0.), lean = 1. / sqrt(1. + y.y * y.y), px = (th / tall + rough * th) / high * sqrt(1. + y.y * y.y);
                float v = (p.y - y.x) / high, off = max(max(-v, v - 1.), 0.) * high * lean;
                float shine = .55 * exp(-age * 1.0) + .9 * exp(-age * 9.) + .04;
                // The light is thinner in the middle, with fine threads along the way.
                float body = gridWall(gridRise(v, behind), px).x * (.75 + .25 * sin(v * 31. + p.x * .21)) * step(0., behind);
                c += tint * (body * 1.2 + .055 / (off + .30) * smoothstep(-4., 3., behind) + .02 / (off * off + .04) * smoothstep(0., 5., behind)) * shine * exp(-th * .007);
            }
        }
        if (share < 1.) {
            float2 y = gridSwoop(head, o);
            float3 tip = float3(head, y.x + .72, o.z + o.skew * head), along = normalize(float3(o.way, y.y * o.way, o.skew * o.way)) * 2.2;
            float3 m = gridNear(ro, rd, tip - along * .3, tip + along, 0., t1);
            float px = m.z / tall, r_ = .13 * (1. - m.y) * smoothstep(0., .25, m.y) + .01;
            c += (mix(tint, float3(1), .6) * smoothstep(r_ + px, r_ - px * .5, m.x) * 6. + tint * (.014 / (m.x * m.x + .010 + px * px) + .08 / (m.x + .5))) * exp(-m.z * .01);
        }
    }
    return c * (t > 4.12 ? exp(-(t - 4.12) * 4.) : 1.);
}
// Straight runs right across all screens, for news.
float3 gridStrips(float3 ro, float3 rd, float t1, float tall, float rough, float t, float3 paint) {
    float3 c = 0;
    for (int j = 0; j < 3; j++) {
        GridRun o; o.z = 6.2 + float(j) * 3.4; o.skew = 0; o.way = 1; o.from = .02 + float(j) * .15; o.to = o.from + 1.; o.ends = false; o.hump = float(j) * 7. - 9.; o.wide = 5. + float(j); o.high = j == 0 ? 0. : 1.4 + 2.2 * float(j); o.tint = 0;
        if (t < o.from) continue;
        float3 tint = j == 0 ? paint : mix(paint, gridPearl, .55);
        float share = saturate((t - o.from) / (o.to - o.from)), head = gridWhere(share, o), th = (o.z - ro.z) / (abs(rd.z) < 1e-4 ? 1e-4 : rd.z);
        if (th > 0 && th < t1) {
            float3 p = ro + rd * th;
            float behind = head - p.x;
            if (behind > -3.) {
                float2 y = gridSwoop(p.x, o);
                float age = max(t - gridWhen(p.x, o), 0.), px = (th / tall + rough * th) / 1.2, v = (p.y - y.x) / 1.2, off = max(max(-v, v - 1.), 0.) * 1.2;
                c += tint * (gridWall(gridRise(v, behind), px).x * step(0., behind) + .05 / (off + .3) * smoothstep(-4., 3., behind)) * (.8 * exp(-age * 1.5) + 0.6 * exp(-age * 10.)) * exp(-th * .007);
            }
        }
        if (share < 1.) {
            float3 tip = float3(head, gridSwoop(head, o).x + .6, o.z), m = gridNear(ro, rd, tip, tip + float3(1.5, gridSwoop(head, o).y * 1.5, 0), 0., t1);
            float px = m.z / tall, r_ = .085 * (1. - m.y) + .006;
            c += mix(tint, float3(1), .6) * smoothstep(r_ + px, r_ - px * .5, m.x) * 4. + tint * (.007 / (m.x * m.x + .008 + px * px) + .05 / (m.x + .4));
        }
    }
    return c;
}

// The collision: a small white heart in a cloud of colored light with threads in it, that grows and thins out.
float3 gridFire(float3 ro, float3 rd, float t0, float t1, thread const GridScene &s) {
    float a = s.blast;
    if (a <= 0 || a > 3.) return 0;
    float3 w = s.from - ro;
    float t = clamp(dot(w, rd) / dot(rd, rd), t0, t1);
    float3 d = ro + rd * t - s.from;
    float far = length(d), size = 1.6 + 15. * (1. - exp(-a * 2.2));
    if (far > size * 3.2) return 0;
    float3 way = d / max(far, .01);
    float thread_ = noise2(float2(way.x * 7. + way.z * 5., way.y * 8. + a * 1.5)) * .6 + noise2(float2(way.x * 19. - way.z * 11., way.y * 21.)) * .4;
    float reach = size * (.45 + 1.1 * thread_), cloud = exp(-far * far / (reach * reach)) * (.35 + 1.1 * thread_ * thread_);
    float3 c = float3(1., .93, 1.) * 3. * exp(-a * 9.) * .12 / (far * far + .12) + float3(1., .45, .72) * .7 * exp(-a * 4.) * exp(-far * far / (size * .5));
    c += mix(gridRose, gridUltra, saturate(far / size + a * .5)) * cloud * 1.0 * exp(-a * 1.7);
    // Where something is in front of it, only a part of the cloud is seen.
    return c * smoothstep(-size, size * .4, t1 - length(w.xz)) ;
}
// ---- All together

// `Still` is for the place behind the windows, which leaves out what it never shows.
template <bool Still> float3 gridAbove(float3 ro, float3 rd, float t0, float most, float tall, float rough, int steps, thread const GridScene &s, constant World &u) {
    GridHit h = gridTowers(ro, rd, min(most, 460.), s);
    float3 far = gridSky(float3(rd.x, max(rd.y, 0.) * .8, rd.z), s), c;
    // Banks of it, far and near.
    if (!Still) {
        float bank = noise2(float2(rd.x * 5. + s.time * .02 + ro.z * .004, rd.y * 16.));
        far *= .7 + .6 * bank;
    }
    bool hit = h.t < min(most, 460.) - .001;
    if (hit) {
        // Thick near the ground, thin above, so the towers stand out of it.
        float y = max(ro.y + rd.y * h.t, 0.), air = h.clear * exp(-h.t * gridFog * (.42 + .85 * exp(-y * .05)));
        c = mix(far, gridGlass<Still>(h, ro + rd * h.t, rd, h.t / tall + rough * h.t, s), air);
    } else c = most < 460. ? float3(0) : Still ? far : gridSky(rd, s);
    float end = min(h.t, min(most, Still ? 300. : 380.));
    if (s.gainA.x + s.gainB.x > .001) {
        c += gridTrails<Still>(ro, rd, t0, end, tall, rough, steps, s);
        if (!Still) { gridNeedles(c, ro, rd, t0, end, tall, rough, s); gridPass(c, ro, rd, t0, end, s); }
    }
    if (!Still) c += gridGates(ro, rd, end, tall, rough, s);
    if (!Still && s.strips) c += gridRuns(ro, rd, end, tall, rough, u.time.x, gridSlope(650.), float3(gridBend(650.), 0, 650.));
    if (!Still) c += gridFire(ro, rd, t0, end, s);
    return c;
}
// The ground right under the eye is glass: lines with light running through them, one more layer of them deeper down, and sparks and haze over it.
// `along` goes with the eye when it is fast, or nothing could be seen in it.
template <bool Still> float3 gridDeck(float2 g, float2 deep, float tf, float ripple, float px, thread const GridScene &s, float fast) {
    float T = s.time;
    float3 c = 0;
    for (int k = 0; k < 2; k++) {
        float2 p = k == 0 ? g : deep;
        float pitch = k == 0 ? .46 : .8;
        p.x += ripple * (k == 0 ? .03 : .16);
        // Traces step over to the next row at a slant.
        float cell = floor(p.y / 2.4), in = fract(p.y / 2.4) * 2.4;
        float2 was = float2(cell - 1., cell); was -= 1920. * floor(was / 1920.);
        float j0 = hash1(was.x + 3.) * pitch * 2., j1 = hash1(was.y + 3.) * pitch * 2., jog = mix(j0, j1, clamp(in / max(abs(j1 - j0), .01), 0., 1.));
        float x = p.x / pitch + (1. - fast) * jog / pitch, lane = floor(x), one = hash1(lane + 31. + 50. * float(k)), two = hash1(lane * 1.7 + 11.);
        if (one < .28) continue;
        float d = abs(fract(x) - .5) * pitch, w = k == 0 ? .006 : .022;
        float line = smoothstep(w + px * 1.5, w * .3, d) * min(1., w / px * 1.5), glow = (k == 0 ? .0011 : .0040) / (d * d + (k == 0 ? .0022 : .010)) * smoothstep(pitch * .5, pitch * .2, d);
        float len = 5. + 7. * two, way = two > .4 ? 1. : -1., rate = way * (Still ? floor(40. + 70. * one) : floor(500. + 700. * one)) * gridSlow;
        float at = fract(way * -p.y / len + abs(rate) * T * .25 + one * 7.), run = exp(-at * len * (Still ? 1.1 : .8)) * smoothstep(0., .02, at);
        float3 tint = one > .80 ? gridRose : one > .62 ? gridPearl : one > .45 ? gridPeri : gridUltra;
        c += tint * (line * (.10 + 1.5 * run) + glow * (.10 + 1.3 * run)) * (k == 0 ? 1. : .55);
    }
    return c;
}
// At the start racers shoot over the glass before the eye, before the others have met.
float3 gridShots(float2 p, float t, thread float &light) {
    float3 c = 0; light = 0;
    for (int i = 0; i < 9; i++) {
        float2 h = hash22(float2(float(i) * 5.3 + 1., 2.7));
        float from = i == 0 ? .74 : 1.05 + .36 * float(i - 1), way = i % 2 == 0 ? 1. : -1., head = way * (-3.4 + (t - from) * 17.);
        if (t < from) continue;
        float f = .9 + .8 * h.x, m = p.x * f + h.y * 6., y = i == 0 ? 4.5 - .28 * p.x : 3.3 + 2.6 * fract(h.x * 7.) + .35 * sin(m) + (h.y - .5) * .5 * p.x, slope = i == 0 ? -.28 : .35 * f * cos(m) + (h.y - .5) * .5;
        float d = (p.y - y) / sqrt(1. + slope * slope), behind = (head - p.x) * way, age = max(behind, 0.) / 17.;
        float gone = step(0., behind) * (.75 * exp(-age * 1.9) + 1.2 * exp(-age * 9.)), near = length(float2(behind * .5, p.y - y));
        float3 tint = i == 0 ? gridPearl : gridTint((i * 3 + 1) & 7, 0.);
        c += tint * ((smoothstep(.022, .008, abs(d)) * .9 + smoothstep(.012, .004, abs(d - .16)) * .35 + .10 * smoothstep(0., .02, d) * smoothstep(.17, .13, d) + .006 / (d * d + .012)) * gone + .05 / (near * near + .05) * exp(-max(age, 0.) * 5.) * step(-3., behind));
        light += .22 * exp(-near * .8) + .25 * exp(-abs(d) * 1.2) * gone;
    }
    float end = 1. - smoothstep(4.1, 5., t);
    light *= end;
    return c * end;
}
template <bool Still> float3 gridPicture(float3 rd, constant World &u, GridScene s) {
    float tall = gridTall(u);
    float tf = rd.y < -.0012 ? s.ro.y / -rd.y : 1e4;
    if (tf > 420.) tf = 1e4;
    // Over a tower's foot the floor is not seen.
    bool onFloor = tf < 1e3;
    // Between the towers and close by nothing can be in front of it.
    if (onFloor && (tf > 60. || abs(s.ro.x + rd.x * tf - gridBend(s.ro.z + rd.z * tf)) > 15.)) onFloor = !(gridTowers(s.ro, rd, tf, s).t < tf - .001);
    float3 q = s.ro + rd * min(tf, 420.);
    float x = q.x - gridBend(q.z), px = tf / tall, pz = min(tf * tf / (s.ro.y * tall), 9.);
    // Water stands in the low places. Between them the ground is rough, and breaks up what it mirrors.
    float2 g = float2(q.x, q.z);
    float wet = smoothstep(.36, .62, gridNoise(g * .125, 576.) * .7 + (Still ? .15 : gridNoise(g * .5, 2304.) * .3));
    float fine = smoothstep(.5, .06, pz), mid = smoothstep(2.4, .5, pz);
    float a0 = Still && -rd.y > .42 ? 0. : gridNoise(g * float2(1.5, 1.25), 5760.) - .5, a1 = Still ? 0. : gridNoise(g * 5. + 7., 23040.) - .5;
    float push = (a0 * mid * mix(.55, .10, wet) + a1 * fine * mix(.6, .03, wet));
    float3 r = normalize(float3(rd.x, 0, rd.z)); 
    r.y = max(-rd.y * (1. + push * .55) + push * .012, .0015);
    r.x += a1 * fine * mix(.018, .002, wet) + a0 * mid * .006;
    // Straight below, the glass would only mirror the empty sky. It is curved there, so the towers and trails around stand in it upside down.
    float deep = onFloor ? smoothstep(.30, .42, -rd.y) : 0., ripple = 0, fast = 0;
    float2 sheet_ = 0, right = float2(cos(s.yaw), -sin(s.yaw)), ahead_ = float2(sin(s.yaw), cos(s.yaw));
    if (deep > 0) {
        fast = !Still && s.ro.y > 0 && u.kind.x != enter ? 1. : 0.;
        sheet_ = float2(x, fast > 0 ? q.z - s.ro.z : q.z);
        float slow = s.time * (Still ? .10 : .9);
        float w0 = gridNoise(sheet_ * float2(1.75, 1.) + float2(slow, 0), 4608.), w1 = gridNoise(sheet_ * float2(5., 3.) - float2(slow * 1.3, 0), 13824.), w2 = Still ? w1 : gridNoise(sheet_ * float2(17., 8.) + float2(0., slow * 2.), 36864.);
        ripple = (w0 - .5) * 1.1 + (w1 - .5) * .5 + (w2 - .5) * .16;
        if (Still) ripple *= .6;
        float down = smoothstep(.32, .80, -rd.y), across = dot(rd.xz, right);
        r.y = mix(r.y, max(.34 - .29 * down + ripple * .075, .02), deep);
        r.xz += right * (across * 2.2 + (w1 - .5) * .12 + (w0 - .5) * .16) * deep;
    }
    float flat_ = -rd.y / sqrt(1. + rd.y * rd.y), mirror = (.09 + .80 * pow(saturate(1. - flat_), 5.)) * mix(.50, 1., wet);
    mirror = mix(mirror, .62 + .25 * ripple, deep);
    float rough = mix(.020, .003, wet) * (1. - .7 * deep);
    int often = onFloor ? (Still ? (-rd.y > .42 ? 1 : 2) : s.steps * 2 / 5) : tf < 1e3 ? s.near : s.steps, cities = s.towers;
    // In the water the far ones are not missed.
    if (onFloor) s.towers = Still ? (-rd.y > .42 ? 2 : 4) : 9;
    // All looks go through this one call, or the chip would have to hold it twice.
    float3 seen = gridAbove<Still>(onFloor ? float3(q.x, .002, q.z) : s.ro, onFloor ? r : rd, .01, onFloor ? 1e4 : tf, tall, onFloor ? rough + px / max(tf, 1.) : 0., often, s, u);
    s.towers = cities;
    if (!onFloor) return seen;
    float3 light = !Still && s.gainA.x + s.gainB.x > .001 ? min(gridGlow(q, s), 4.) : float3(0);
    // Long stones, each row set off from the next.
    float row = floor(x / 4.), cross_ = q.z + hash1(row + 40.) * 8., near = length(q.xz - s.from.xz);
    float lines = gridLine(abs(fract(x / 4. + .5) - .5) * 4., .022, px) + gridLine(abs(fract(cross_ / 8. + .5) - .5) * 8., .022, pz);
    lines *= mix(.30, 1., smoothstep(3., 14., tf)); lines *= smoothstep(2.2, .3, pz) * .8 + .2 * smoothstep(9., 2., pz);
    float grown = s.reach > 9e4 ? 1. : smoothstep(0., 5., s.reach - near);
    float stone = hash2(float2(row, floor(cross_ / 8.) - 576. * floor(cross_ / 4608.)));
    float3 c = float3(.0045, .0038, .0085) * (.6 + stone) * s.sky + light * (.018 + .022 * stone) * (.7 + .8 * a1 * fine);
    // Near the eye the racers would burn a hole into it.
    seen *= mix(1., 1. / (1. + 1.4 * max(seen.r, max(seen.g, seen.b))), deep);
    c += seen * mirror;
    if (deep > 0) {
        float2 rel = q.xz - s.ro.xz;
        float power = Still ? .55 : u.kind.x == enter ? 0. : 1.;
        if (u.kind.x == enter && !Still) {
            float light = 0;
            c += gridShots(float2(dot(rel, right), dot(rel, ahead_)), u.time.x, light) * deep;
            power = max(min(light, 1.2), smoothstep(4.1, 4.6, u.time.x));
        }
        // Panes with thin seams. Each one takes the light a little differently.
        float2 pane = float2(sheet_.x / 1.38, sheet_.y / 2.4), e = abs(fract(pane) - .5) * float2(1.38, 2.4);
        float seam = smoothstep(.012 + px, .003, .69 - e.x) + (1. - fast) * smoothstep(.012 + px, .003, 1.2 - e.y);
        c *= mix(1., .82 + .36 * (fast > 0 ? hash1(floor(pane.x) + 3.) : hash2(float2(floor(pane.x), floor(pane.y) - 1920. * floor(pane.y / 1920.)))), deep);
        float2 under = sheet_ + float2(dot(rd.xz, right), dot(rd.xz, ahead_)) * (.55 / max(-rd.y, .2));
        float haze = Still ? saturate(.5 + ripple * .9) : gridNoise(sheet_ * float2(.9, .5) + float2(-s.time * (Still ? .04 : .35), 0), 2304.);
        float3 mist = mix(gridUltra, gridRose, .25 + .45 * s.shift);
        c += (gridDeck<Still>(sheet_, under, tf, ripple, px, s, fast) * (Still ? .8 : .75) + seam * float3(.10, .08, .22) + mist * (.020 + .11 * haze * haze)) * deep * power;
        // Sparks that lie over it.
        float2 k = float2(sheet_.x * 2.2 + dot(rel, right) * .4, sheet_.y * 1.5 + s.time * (Still ? .02 : fast * 3.)), id = floor(k), f = fract(k) - .5;
        float2 h = hash22(float2(id.x, id.y - 6912. * floor(id.y / 6912.)));
        float size = .012 + .02 * h.x, far = length((f - (h - .5) * .7) / float2(2.2, 1.5) * float2(1., 1. - .6 * fast));
        c += mix(gridPeri, gridPearl, h.y) * step(.62, fract(h.x * 9.)) * (smoothstep(size, size * .3, far) * .8 + .0005 / (far * far + .0012)) * (.55 + .45 * sin(s.time * gridSlow * floor(700. + 900. * h.y) + h.x * 20.)) * deep * power * (Still ? .45 : .9);
    }
    // Small lights along both sides of the track. They tell how fast it goes.
    if (!Still) {
        float ax = abs(abs(x) - 14.6), dash = abs(fract(q.z / 12.) - .5) * 12.;
        c += (x < 0 ? gridPeri : gridRose) * smoothstep(px + .16, .05, ax) * min(1., .2 / px) * smoothstep(1.7 + pz, 1.4, dash) * grown * s.sky * 1.5 + (x < 0 ? gridPeri : gridRose) * .10 * exp(-ax * 1.1) * grown * s.sky;
    }
    if (!Still && tf < 30.) {
        float lane = floor(x / 2.), one = hash1(lane + 9.), dash = abs(fract(q.z / 24. + one) - .5) * 24.;
        c += mix(gridUltra, gridPearl, step(.8, one)) * smoothstep(.05, .015, abs(fract(x / 2.) - .2 - .6 * one)) * smoothstep(3.4, .4, dash) * step(.35, one) * smoothstep(30., 8., tf) * grown * s.sky * .55;
    }
    c += lines * grown * (float3(.050, .038, .115) * s.sky + light * .20);
    if (s.reach < 9e4 && s.reach > 0) {
        float d = s.reach - near;
        c += mix(gridPearl, gridUltra, saturate(d / 40.)) * (lines * 1.8 * exp(-abs(d) / 22.) + .16 * exp(-d * d / 9.) * smoothstep(3., .5, pz)) * step(-8., d) * exp(-near * .006);
    }
    float air = exp(-tf * gridFog * .8);
    float ahead = .5 + .5 * rd.z;
    c = mix(Still ? float3(.010, .008, .024) + float3(.115, .055, .175) * (.9 + 1.1 * ahead * ahead) : gridSky(float3(rd.x, 0, rd.z), s), c, air);
    // What is between the eye and the floor.
    if (s.gainA.x + s.gainB.x > .001) {
        c += gridTrails<Still>(s.ro, rd, .02, tf + .03 + .004 * tf, tall, 0, s.near, s);
        if (!Still) { gridNeedles(c, s.ro, rd, .02, tf, tall, 0, s); gridPass(c, s.ro, rd, .02, tf, s); }
    }
    if (!Still) c += gridGates(s.ro, rd, tf, tall, 0, s) + gridFire(s.ro, rd, .02, tf, s);
    if (!Still && s.strips) c += gridRuns(s.ro, rd, tf, tall, 0, u.time.x, gridSlope(650.), float3(gridBend(650.), 0, 650.));
    return c;
}

// The picture splits along the horizon and both halves slide away. Gives the shifted place, and the line's light. `open` is 0 to 1.
float4 gridSplit(float2 local, constant World &u, float open, float x, float time, thread float2 &moved) {
    float H = gridHigh(u), middle = gridLevel(u), y = local.y - middle, side = y < 0 ? -1. : 1.;
    float down = (H * .44 + (gridLow(u) ? u.frame.w : max(u.frame.y - u.all.y, 0.))) * 1.07;
    float far = open * (side < 0 ? down : H * .60) * (1. + .10 * (noise2(float2(x / 260., time * .7)) - .5));
    float d = abs(y) - far;
    moved = float2(local.x, middle + side * max(d, 0.));
    float edge = open > 0 && open < 1.05 ? exp(-abs(d) / 1.6) * 3. + exp(-abs(d) / 26.) * .55 : 0.;
    float rays = noise2(float2(x / 9., 3.)) * noise2(float2(x / 47., time));
    float inside = d < 0 ? exp(d / 60.) * rays * 1.2 : 0.;
    return float4(mix(gridPearl, gridUltra, saturate(abs(d) / 60.)) * (edge + inside) * smoothstep(1.02, .75, open) * smoothstep(0., .02, open), d >= 0 ? 1. : 0.);
}

// ---- A lane seen from the stand, for the board and the race.
// Slanted pieces of a broken wall, with gaps between them. Each has sunk or jumped a little: gives how bright, and by how many heights.
float2 gridBroken(float x, float v, float high, float seed) {
    float at = (x + v * high * .55) / 34., id = floor(at) + floor(seed * 90.), f = fract(at), cut_ = .25 + .5 * hash1(id + 3.);
    // Each one is broken once more, somewhere.
    bool second = f > cut_;
    float n = hash1(id * 2. + (second ? 1. : 0.)), edge = (second ? min(f - cut_, 1. - f) : min(f, cut_ - f)) * 34.;
    return float2(step(.30, n) * smoothstep(.6, 2., edge) * (.45 + .9 * n + .9 * exp(-edge / 1.6)), n * n * .7);
}
// `q` and all sizes in points of a screen of 1080. `m` as `World.marks` gives it. `far` is how much of its way it has done so far.
float3 gridLane(float2 q, float y, float x0, float x1, float high, float4 m, float seed, int index, float far, float time, float px, float ripple) {
    float up = q.y - y, reach = high * 3.4;
    if (up > reach || up < -reach || q.x < x0 - 260. || q.x > x1 + 260.) return 0;
    bool unknown = m.y < 0, finished = m.x == 1, stopped = m.x == 2, waits = m.x == 3;
    float3 set[4] = { gridPeri, float3(.60, .34, 1.), gridPearl, gridRose };
    float3 tint = finished ? gridLime : stopped ? gridEmber : waits ? float3(1., .66, .40) : set[index % 4];
    float share = finished ? 1. : unknown ? 1. : m.y;
    float head = mix(x0, x1 + (finished ? 14. : 0.), share * far);
    // The same wall again under the floor, longer and broken by the water.
    bool below = up < 0;
    float v = below ? -up / (high * 1.15) + ripple * .12 : up / high, x = q.x + (below ? ripple * 4. : 0.);
    float dim = below ? .42 * exp(-v * 1.5) : 1.;
    float w = (below ? .16 + .20 * v : 0.) + px / high, rim = smoothstep(reach, reach * .45, abs(up));
    float speed = finished || stopped ? 0. : waits ? 26. : 250.;
    float along = (x - x0) / max(head - x0, 1.);
    float light = 0, hot = 0;
    if (x > x0 && x < head) {
        float flow = noise2(float2((x - time * speed) / 70., seed * 40.)) * .65 + noise2(float2((x - time * speed * 1.3) / 19., seed * 40. + v * 1.5)) * .35;
        float loose = stopped ? (unknown ? 1. : smoothstep(.50, 1., along)) : 0.;
        float2 bits = stopped ? gridBroken(x, v, high, seed) : float2(1, 0);
        v += bits.y * loose;
        float grow = finished || unknown || stopped ? 1. : max(sqrt(saturate((head - x) / 70.)), .06);
        v = (v - .5) / grow + .5;
        light = (gridWall(v, w).x + .35 * exp(-abs(v - 1.16) * high / 1.1) * (below ? 0. : 1.)) * (finished ? 1.05 : .34 + .80 * along * along) * (finished ? .92 + .16 * flow : .45 + 1.1 * flow);
        if (unknown && !finished && !stopped) {
            // Nobody knows how far it is: beats run along the whole lane, without an end.
            float beat = fract((x - x0 - time * speed * .8) / 300.);
            light *= (.10 + 1.9 * beat * beat * beat * smoothstep(1., .93, beat)) * smoothstep(x1, x1 - 190., x) * smoothstep(x0, x0 + 60., x) * 1.4;
        }
        if (stopped) {
            light *= mix(.60, bits.x * 1.5, loose) * (.8 + .2 * sin(time * 2.1 + seed * 30.)) * (unknown ? .55 : 1.);
        }
        if (waits) light *= .62;
    }
    float ends = 0;
    if (!unknown || finished) {
        float d = x - head;
        if (stopped) {
            // Pieces where it hit.
            float2 c = float2(d, below ? -up : up), id = floor(c / 13.), f = fract(c / 13.) - .5;
            float n = hash2(id + seed * 77.);
            f = turn(n * 6.3) * (f - (hash22(id + seed * 31.) - .5) * .6);
            float piece_ = smoothstep(.10, .02, max(abs(f.x) * 1.3 + f.y * .5, -f.y) - .22 * n);
            light += piece_ * step(.40, n) * exp(-length(c * float2(d < 0 ? 1.6 : .7, 1.7)) / 40.) * 2.6 * (.5 + .5 * sin(time * (1. + n) + n * 40.));
            hot += exp(-length(c) / 9.) * .8;
        } else {
            // The needle and its fins.
            float middle = high * .55, long_ = finished ? 30. : 44., s = d / long_, across = abs((below ? -up : up) - middle);
            float body = s > -.5 && s < 1. ? smoothstep(1.2, -.2, across - high * .20 * (1. - s) * smoothstep(-.5, .1, s)) : 0.;
            float fin = s > -.9 && s < .35 ? smoothstep(1.6, .2, abs(across - high * .62 * (.35 - s) * .8)) * .9 : 0.;
            float quick = waits ? .55 : finished ? .8 : .9 + .1 * sin(time * 31. + seed * 9.);
            hot += (body * 2.6 + fin * .8 + .55 * exp(-length(float2(d * .5, across)) / (high * .33))) * quick;
            ends = exp(-length(float2(d * .35, across)) / (high * 1.1)) * .55 * quick;
        }
    }
    // Its helpers fly along in front of it.
    int few = min(int(m.w), 6);
    for (int k = 0; k < few && !finished && !stopped; k++) {
        float f = float(k);
        float hx = unknown ? x0 + fmod(time * 200. + f * 170. + seed * 900., x1 - x0) : max(head - 30. - f * 44. + 7. * sin(time * 1.3 + f * 2.), x0 + 8. + f * 5.), hy = y - 7. - 5. * fmod(f, 2.);
        float2 d = float2(q.x - hx, q.y - hy);
        hot += smoothstep(2.6, .4, abs(d.y) + max(d.x, 0.) * .22) * step(-7., d.x) * step(d.x, 12.) * 1.5;
        light += d.x < 0 && d.x > -34. ? smoothstep(2.2, .4, abs(d.y)) * exp(d.x / 15.) * 1.5 : 0.;
    }
    float glow = x > x0 - 60. && !unknown ? .10 * exp(-abs(up - high * .5) / (high * .8)) * smoothstep(x0 - 60., x0 + 60., x) * smoothstep(head + 60., head - 20., x) * (.3 + .7 * along) : 0.;
    return (tint * (light + glow + ends) + mix(tint, float3(1), .65) * hot) * dim * rim;
}
// The floor under the lanes: long stones that run away from the eye, wet in places. Gives the color, and how much the water moves in w.
float4 gridArena(float2 q, float2 size, float time, float sky) {
    float s = size.y * 1.75 - q.y, X = (q.x - size.x * .42) / s * 1500., Z = 2.4e6 / s;
    float pz = 2.4e6 / (s * s), pxx = 1500. / s;
    float2 low = turn(.7) * float2(X, Z * .8);
    float wet = smoothstep(.34, .66, noise2(low * .0046 + 4.) * .5 + noise2(low * .011 + 9.) * .3 + noise2(low * .037) * .2);
    float n = (noise2(float2(X * .09, Z * .16 + time * .05)) - .5) * smoothstep(5., 1.5, pz), m = (noise2(float2(X * .5, Z * .5)) - .5) * smoothstep(1.6, .6, pz);
    float row = floor(X / 60.), z = Z + hash1(row + 9.) * 180.;
    float lines = gridLine(abs(fract(X / 60. + .5) - .5) * 60., .8, pxx) + gridLine(abs(fract(z / 180. + .5) - .5) * 180., .8, pz);
    float stone = hash2(float2(row, floor(z / 180.)));
    float3 c = float3(.013, .010, .025) * (.65 + .6 * stone + .4 * m) + lines * float3(.030, .024, .062);
    // The haze of the horizon lies in the puddles.
    c += float3(.060, .032, .095) * pow(saturate(q.y / size.y), 2.) * (.35 + wet * (1. + n)) * sky;
    // Far lights are drawn out towards the eye in it.
    float at = q.x / size.x * 34., id = floor(at), one = hash1(id + 5.), away_ = size.y * .835 - q.y;
    float streak = step(.4, one) * exp(-abs(fract(at + n * .025) - .5 - (one - .5) * .5) * 20.) * exp(-away_ / (90. + 260. * fract(one * 7.)));
    c += mix(gridUltra, gridRose, step(.8, one)) * streak * (.03 + .13 * wet) * (.8 + .5 * n) * sky;
    return float4(c, mix(n + m * .8, n * .35, wet));
}

// ---- The three places
fragment float4 gridBack(Corner in [[stage_in]], constant World &u [[buffer(0)]]) {
    GridScene s = gridMake(u, away, 1);
    float3 c = gridPicture<true>(gridRay(in.at * u.frame.zw, u, s), u, s);
    c = c / (1. + max(c.r, max(c.g, c.b)) * 1.5) * .92;
    float v = in.at.y - .5;
    return float4(c * (1. - v * v * .9), 1);
}

fragment float4 gridPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]]) {
    float unit = min(u.frame.z / 1920., u.frame.w / 1080.), time = u.time.z, px = 1. / (unit * u.time.w);
    float2 size = u.frame.zw / unit, q = in.at * size;
    float right = size.x - 640., slab = size.x - 490., crest = size.y * .835;
    float3 c;
    GridScene s = gridMake(u, away, 1);
    s.sky = 1.15;
    float ripple = 0;
    if (q.y > crest) {
        // The city behind the track.
        float a = (q.x / size.x - .5) * 1.9;
        float3 rd = float3(sin(a + s.yaw), (q.y - crest) / size.x * 1.9 + .002, cos(a + s.yaw));
        s.ro.y = 3.; s.towers = 26; s.steps = 14; s.gainA *= 1.5; s.gainB *= 1.5;
        c = gridAbove<true>(s.ro, rd, .02, 1e4, size.x / 1.9, 0, s.steps, s, u);
        c = c / (1. + max(c.r, max(c.g, c.b)));
        c *= .85;
    } else {
        float4 f = gridArena(q, size, time, 1.);
        c = f.rgb; ripple = f.w;
        c += float3(.10, .055, .16) * exp((q.y - crest) / 26.) * (.6 + .8 * noise2(float2(q.x / 190. - time * .05, 2.)));
    }
    c += gridUltra * (exp(-abs(q.y - crest) / 1.1) * .30 + exp(-abs(q.y - crest) / 9.) * .06);
    // The start and the finish.
    if (q.y < crest) {
        float x = q.x - right;
        float gate = exp(-abs(x) / .9) * .85 + exp(-abs(x - 7.) / .8) * .35 + .10 * exp(-abs(x) / 15.) + .035 * exp(-abs(x) / 60.);
        c += gridLime * gate * (.72 + .28 * noise2(float2(q.y / 60. - time * .4, 1.))) * smoothstep(0., 60., q.y);
        c += gridPeri * exp(-abs(q.x - 80.) / .8) * .22;
        for (int k = 1; k < 4; k++) c += gridPeri * exp(-abs(q.x - mix(80., right, float(k) / 4.)) / .7) * .10;
    }
    int many = u.count.y / 2;
    for (int i = 0; i < many; i++) {
        float4 m = marks[2 * i], n = marks[2 * i + 1];
        float grow = 1. - pow(1. - saturate(u.time.x * .7 - float(i) * .08), 3.);
        c += gridLane(q, n.y, 80., right, n.z, m, n.x, i, grow, time, px, ripple);
        // The floor around it is lit.
        if (q.y < crest && m.y > -.5) {
            float3 tint = m.x == 1 ? gridLime : m.x == 2 ? gridEmber : m.x == 3 ? float3(1., .66, .40) : i % 4 == 0 ? gridPeri : i % 4 == 1 ? float3(.6, .34, 1.) : i % 4 == 2 ? gridPearl : gridRose;
            float dx = max(max(80. - q.x, q.x - mix(80., right, m.y)), 0.), dy = q.y - n.y;
            c += tint * exp(-(abs(dy) * (dy > 0 ? 1.6 : 1.)) / (n.w * .42) - dx / 130.) * .055 * (1. + ripple * 1.6);
        }
    }
    if (many == 0) {
        // One lonely light goes round.
        float4 m = float4(0, -1, 0, 0);
        c += gridLane(q, size.y * .42, 80., right, 26., m, .3, 0, 1., time * .35, px, ripple) * .5;
    }
    // A pane of black glass with the time on it.
    float2 mid = float2(slab + 220., size.y * .5 + 6.), half_ = float2(220., size.y * .5 - 48.);
    float2 p = q - mid;
    float d = toBox(p, half_, 3.);
    c *= 1. - .55 * exp(-max(d, 0.) / 26.);
    if (d < 0) {
        float slope = p.x * .5 + p.y;
        float3 glass = float3(.013, .010, .024) + float3(.030, .020, .055) * smoothstep(-420., 520., p.y) + float3(.022, .017, .038) * smoothstep(26., 0., abs(slope - 260.) - 90.) + float3(.014, .011, .026) * smoothstep(8., 0., abs(slope - 60.) - 26.);
        c = glass + c * .10;
        c += gridPearl * exp(d / 1.2) * (.30 + .34 * smoothstep(-.4, 1., p.y / half_.y)) + gridUltra * exp(d / 13.) * .10;
        c += gridPeri * .09 * exp(-abs(d + 7.) / .7);
    }
    float2 bar = float2(slab + 36., slab + 404.);
    for (int k = 0; k < 2; k++) {
        float y = k == 0 ? 236. : 136., share = saturate(k == 0 ? u.look.y : u.look.z);
        if (q.x > bar.x - 60. && q.x < bar.y + 60. && abs(q.y - y) < 44.) {
            c += gridPeri * smoothstep(1.2, .4, abs(q.y - y - 5.) - .2) * step(bar.x, q.x) * step(q.x, bar.y) * .16;
            c += gridLane(q, y, bar.x, bar.y, 11., float4(share > .92 ? 2. : 0., share, 0, 0), .2 + float(k) * .4, k * 1, 1., time * (.25 + share), px, 0.) * (q.y < y ? .5 : 1.);
        }
    }
    // The words stand in front of the light. A little dark around them keeps them clear.
    float2 e = 1. / size;
    float4 w = sheet(words, in.at);
    float around = 0;
    for (int k = 0; k < 8; k++) { float a = float(k) * .785; around += sheet(words, in.at + float2(cos(a), sin(a)) * e * (k % 2 == 0 ? 3. : 7.)).a; }
    c *= 1. - .72 * saturate(around * .22);
    c = c * (1 - w.a) + w.rgb * .96;
    float2 v = in.at - .5;
    c *= mix(1., 1. - dot(v, v) * .5, 1. - w.a);
    return float4(c, 1);
}


fragment float4 gridShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]]) {
    float2 size = u.frame.zw, local = in.at * size, g = u.frame.xy + local;
    float t = u.time.x, H = size.y;
    int kind = u.kind.x;
    if (kind == enter || kind == away || kind == wake) {
        GridScene s = gridMake(u, kind, 0);
        float open = kind == enter ? pow(saturate((t - 6.85) / 1.25), 2.) * 1.06 : kind == wake ? pow(saturate((t - .35) / 1.5), 2.) * 1.06 : 0.;
        float2 moved = local;
        float4 line = open > 0 ? gridSplit(local, u, open, g.x, t, moved) : float4(0, 0, 0, 1);
        if (kind == enter && t > 6.55 && t < 6.9) line.rgb += gridPearl * exp(-abs(local.y - gridLevel(u)) / 2.5) * smoothstep(6.55, 6.85, t) * 2.;
        if (open >= 1.05) return 0;
        float cover = line.a;
        if (kind == away) cover = smoothstep(0., 2.2, t);
        if (kind == enter) {
            // The dark comes up from the floor.
            cover *= smoothstep(0., .22, t * 2.6 - local.y / H * .8);
        }
        float3 c = 0;
        if (line.a > 0) {
            c = gridPicture<false>(gridRay(moved, u, s), u, s);
            // Never quite the same light.
            float2 v = in.at - .5;
            c = gridFilm(c) * (1. - v.y * v.y * .7);
            if (kind == enter && s.blast > 0) c += float3(1., .94, 1.) * float3(.42, .28, .62) * .8 * exp(-s.blast * 20.);
            if (kind == away) c *= smoothstep(.2, 2.4, t);
        }
        float last = kind == enter ? smoothstep(8.35, 8.0, t) : 1.;
        return float4(c * cover + line.rgb, cover) * last;
    }
    if (kind == cut) {
        // Both halves fall shut, and the light runs together in the middle.
        float a = saturate(t / .22), y = abs(local.y - H * .44), gap = H * .62 * (1. - a * a);
        float shut = smoothstep(gap - 30., gap, y);
        float x = abs(local.x - size.x * .5) / size.x, wide = .55 * smoothstep(.42, .16, t);
        float light = (exp(-abs(y - gap) / 2.) * 1.6 + exp(-abs(y - gap) / 30.) * .4) * smoothstep(wide, wide - .1, x) * smoothstep(.42, .2, t);
        return float4(gridPearl * light, t > .29 ? 1. : shut);
    }
    GridScene s;
    s.ro = float3(0, 1.3, 0); s.yaw = 0; s.roll = 0; s.pitch = 0;
    if (kind == done) {
        float3 rd = gridRay(local, u, s);
        float fade = smoothstep(u.time.y, u.time.y - 1.5, t), tall = gridTall(u);
        float3 c = gridStrips(s.ro, rd, 1e4, tall, 0, t * 1.15, gridLime);
        float floor_ = 0;
        if (rd.y < -.002) {
            float tf = s.ro.y / -rd.y; float3 q = s.ro + rd * tf;
            float n = noise2(q.xz * float2(1.5, 1.3)) - .5;
            float3 r = float3(rd.x, max(-rd.y * (1. + n * .5), .002), rd.z);
            c += gridStrips(float3(q.x, 0, q.z), r, 1e4, tall, .012, t * 1.15, gridLime) * .45;
            floor_ = smoothstep(0., .10, -rd.y);
        }
        // Darker under it, so that it is seen over white windows.
        float passed = smoothstep(0., .5, t - .05 - (g.x - u.all.x) / u.all.z * .85);
        return float4(c * fade, .62 * floor_ * passed * fade * smoothstep(1.7, .5, t));
    }
    if (kind == alert) {
        // One comes from the left on each screen, and does not get through.
        float y = H * .20, x = local.x, hit = size.x * .5, a = t - .5, fade = smoothstep(u.time.y, u.time.y - 1.2, t), high = H * .05;
        float head = hit * (a < 0 ? pow(saturate(t / .5), 1.4) : 1.), up = local.y - y;
        float n = noise2(float2(x * .06, local.y * .11)) - .5;
        bool below = up < 0;
        float v = below ? -up / (high * 1.2) + n * .4 : up / high, dim = below ? .4 * exp(-v) : 1.;
        float3 c = 0;
        if (x < head && abs(up) < high * 4.) {
            float broken = a > 0 ? mix(1., gridBroken(x, v, high, .3).x * (.7 + .3 * sin(t * 40. + x * .02)), smoothstep(hit * .3, hit, x)) : 1.;
            c += gridEmber * gridWall(v, 1.2 / high + (below ? .1 : 0.)).x * (.35 + 1.3 * smoothstep(head - size.x * .4, head, x)) * broken * dim * (a > 0 ? exp(-a * .9) + .12 : 1.);
        }
        float r = length(float2(x - hit, (local.y - y - high * .5)));
        if (a < 0) c += float3(1., .8, .7) * 1.6 * exp(-length(float2((x - head) * .3, up - high * .5)) / 9.);
        else {
            c += float3(1., .85, .75) * exp(-a * 9.) * 3. / (1. + r * r / 2600.) + gridEmber * exp(-a * 1.7) * 1.1 / (1. + r * r / 16000.);
            // The ground cracks, away from there.
            float angle = atan2((local.y - y) * 2.6, x - hit), jag = noise2(float2(r / 38., floor(angle * 3.)) * 1.) - .5;
            float cell = abs(fract((angle + jag * .5) * 1.9) - .5) / 1.9 * r;
            c += gridEmber * exp(-cell / 1.5) * smoothstep(a * 2400., a * 2400. - 200., r) * exp(-r / (size.x * .16)) * exp(-a * 1.1) * 1.3 * step(local.y, y + high * .2);
        }
        float2 e = min(in.at, 1 - in.at) * size;
        float rim = exp(-min(e.x, e.y) / 60.) * (a > 0 ? (.5 + .5 * cos(a * 7.)) * .30 + .20 : 0.) + (a > 0 ? exp(-min(e.x, e.y) / 7.) * .22 : 0.);
        c += gridEmber * rim;
        float dark = (.55 * smoothstep(.55, .10, in.at.y) + .12) * smoothstep(0., .4, t);
        return float4(c * fade, dark * fade);
    }
    if (kind == ping) {
        // A trail goes with the window, and then once around it.
        float a = saturate(t / .27), k = 1. - pow(1. - a, 2.2), s_ = t - .27, fade = smoothstep(1.3, .5, t);
        float2 from = u.from.xy, to = u.origin.xy, way = to - from, half_ = u.from.zw;
        float len = max(length(way), 1.); way /= len;
        float along = dot(g - from, way), side = dot(g - from, float2(-way.y, way.x));
        float3 c = 0; float dark = 0;
        if (along > 0 && along < len * k) {
            float gone = exp(-(len * k - along) / (len * .30 + 60.)) * exp(-max(s_, 0.) * 6.), wide = 5. + 15. * along / len;
            float v = abs(side) / wide;
            c += mix(gridUltra, gridPearl, along / len) * (exp(-abs(v - 1.) * wide / 1.4) * 1.5 + .22 * step(v, 1.) + .5 * exp(-abs(side) / 1.6) + .12 * exp(-v * .8)) * gone;
            dark = .55 * gone * exp(-v * v * .3);
        }
        c += gridPearl * (t < .3 ? 1.6 : 0.) * exp(-length(float2(along - len * k, side) * float2(.35, 1.)) / 9.);
        if (s_ > 0) {
            float2 p = g - to;
            float d = toBox(p, half_ + 4., 12.);
            // From the side where it came in, both ways around.
            float angle = abs(atan2(-way.x * p.y / half_.y + way.y * p.x / half_.x, -(way.x * p.x / half_.x + way.y * p.y / half_.y))) / 3.14159;
            float run = 1. - pow(1. - saturate(s_ / .34), 2.);
            float lit = step(angle, run) * (.45 + 2.2 * exp(-(run - angle) * 9.));
            c += mix(gridPeri, gridPearl, exp(-(run - angle) * 5.)) * (exp(-abs(d) / 1.5) * 1.3 + (d > 0 ? exp(-d / 20.) * .28 : 0.)) * lit;
            dark = max(dark, .5 * exp(-abs(d) / 12.) * min(lit, 1.));
        }
        return float4(c * fade, dark * fade);
    }
    if (kind == act) {
        // The race over all screens. Across is the same for all of them, so it goes on from one to the next.
        float fade = smoothstep(0., .45, t) * smoothstep(u.time.y - .1, u.time.y - .9, t), unit = H / 1080.;
        bool low = gridLow(u);
        if (low) unit = gridHigh(u) / 1080.;
        float2 q = local / unit, whole = float2(size.x / unit, 1080.);
        if (low) q.y -= H / unit;
        float4 f = gridArena(q, whole, u.time.z, 1.);
        float3 c = f.rgb * 1.1;
        float sky = smoothstep(880., 900., q.y);
        c = mix(c, float3(.012, .009, .026) + float3(.09, .045, .14) * exp(-(q.y - 890.) / 80.), sky);
        c += gridUltra * (exp(-abs(q.y - 890.) / 1.2) * .6 + exp(-abs(q.y - 890.) / 24.) * .10);
        float left = (u.all.x - u.frame.x) / unit, full = u.all.z / unit, x0 = left + 50., x1 = left + full - 130.;
        // A tenth of the way, each.
        float tenth = (q.x - x0) / (x1 - x0) * 10., dx = abs(fract(tenth + .5) - .5) / 10. * (x1 - x0);
        if (sky < .5 && tenth > -.1 && tenth < 10.1) c += (tenth > 9.8 ? gridLime * 1.5 : gridPeri * .28) * exp(-dx / 1.2) + (tenth > 9.8 ? gridLime * .3 : gridPeri * .02) * exp(-dx / 22.);
        int many = u.count.y / 2;
        float space = min(170., 800. / float(max(many, 1)));
        float4 text = 0;
        float shade = 0;
        for (int i = 0; i < many; i++) {
            float4 m = marks[2 * i], n = marks[2 * i + 1];
            float y = 880. - space * (float(i) + .80), high = min(space * .30, 40.);
            float a = saturate((t - .5 - .07 * float(i)) / 3.4), run = 1. - pow(1. - a, 2.6);
            if (low) {
                float3 tint = m.x == 1 ? gridLime : m.x == 2 ? gridEmber : m.x == 3 ? float3(1., .66, .40) : i % 4 == 0 ? gridPeri : i % 4 == 1 ? float3(.6, .34, 1.) : i % 4 == 2 ? gridPearl : gridRose;
                float d = q.x + f.w * 14. - mix(x0, x1, (m.x == 1 ? 1. : max(m.y, 0.)) * run), deep = -q.y / (300. + 90. * float(i % 5));
                if (m.y >= 0) c += tint * (.75 * exp(-abs(d) / (5. + 14. * deep)) + .20 * exp(-abs(d) / 70.) + (d < 0 ? .07 : 0.)) * exp(-deep * 1.5) * (1. + f.w);
                continue;
            }
            c += gridLane(q, y, x0, x1, high, m, n.x, i, run, u.time.z, 1. / unit, f.w) * 1.15;
            // Its name goes along behind the head.
            float share = m.x == 1 ? 1. : m.y < 0 ? 0. : m.y, scale = min(1., (space - high) / 46.);
            float end = max(mix(x0, x1, share * run), x0 + n.w * scale + 10.);
            float2 p = (q - float2(end - n.w * scale, y + high + 11. * scale)) / scale;
            if (p.x > -10. && p.x < n.w + 10. && p.y > -14. && p.y < 40.) {
                float2 at = float2(20. + p.x, H - 70. * float(i + 1) + 22. + p.y);
                float4 w = sheet(words, at / size);
                text = max(text, w);
                shade = max(shade, smoothstep(-14., 4., p.y) * smoothstep(40., 26., p.y) * .5);
            }
        }
        c = c * (1. - shade) * (1. - text.a) + text.rgb * .97;
        return float4(c, .95) * fade;
    }
    return 0;
}

// ---- Shards and sparks
Dust gridNone(uint v, constant World &u) { return piece(v, 0, 1, float2(1, 0), 0, u); }

vertex Dust gridDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    int kind = u.kind.x;
    float t = u.time.x, i = float(iid);
    float2 cell = float2(float(iid % 131), float(iid / 131));
    float2 h = hash22(cell + 1.3), k = hash22(cell + 47.1), m = hash22(cell + 91.7);
    if (kind == enter || kind == away || kind == wake) {
        if (kind == wake && t > .4) return gridNone(vid, u);
        GridScene s = gridMake(u, kind, 0);
        float tall = gridTall(u);
        bool isStart = kind == enter;
        if (iid >= 11500 && (!isStart || s.blast > .6)) {
            // Fine drops in the air. They stand still, and we fly through them.
            float3 box = float3(70, 16, 90), p = float3(h.x, k.x, h.y) * box;
            p = s.ro - box * float3(.5, 0, .5) + fract((p - s.ro) / box) * box;
            p.y = k.x * box.y + .1;
            float3 now = gridSee(p, u, s), was = gridSee(p + float3(gridSlope(s.ro.z), 0, 1.) * (isStart ? 1. : 1.1), u, s);
            float2 d = was.xy - now.xy;
            float air = smoothstep(45., 12., now.z) * smoothstep(1.2, 4., now.z);
            float light = .30 * air * (.3 + m.x) * (isStart ? smoothstep(6.9, 6.5, t) : smoothstep(1., 3., t + (kind == wake ? 9. : 0.)));
            if (light < .004 || length(d) > 400.) return gridNone(vid, u);
            return piece(vid, now.xy + d * .5, float2(max(length(d) * .55, 1.), max(.012 / now.z * tall, .75)), d, float4(mix(gridPeri, gridPearl, m.y) * light, .5), u);
        }
        float a = s.blast;
        if (isStart && a < 0) {
            // Sparks where the first one touches the ground.
            if (iid > 3500) return gridNone(vid, u);
            float born = mix(.5, 1.55, h.x), age = (t - born) * (1. + k.x);
            if (age < 0 || age > .9) return gridNone(vid, u);
            float x = 9. * tan(mix(-1.5, 1.5, h.x));
            float3 v = float3(4. + 9. * k.x, 1. + 5. * k.y * k.y, (m.x - .5) * 5.);
            float yaw = s.yaw, now_ = age, old = max(age - .035, 0.);
            float3 p = float3(x, .05, 9.) + v * now_ - float3(0, 9. * now_ * now_, 0), q = float3(x, .05, 9.) + v * old - float3(0, 9. * old * old, 0);
            p.y = abs(p.y); q.y = abs(q.y);
            float cy = cos(yaw), sy = sin(yaw);
            float3 base = float3(gridBend(650.), 0, 650.);
            p = base + float3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy); q = base + float3(q.x * cy + q.z * sy, q.y, -q.x * sy + q.z * cy);
            float3 one = gridSee(p, u, s), two = gridSee(q, u, s);
            float2 d = one.xy - two.xy;
            float light = pow(1. - age / .9, 2.) * 2.2;
            return piece(vid, one.xy - d * .5, float2(length(d) * .5 + 1.2, max(.012 / one.z * tall, .9)), d, float4(mix(gridPearl, gridRose, saturate(age * 1.6)) * light, .5), u);
        }
        float life = isStart ? 3.6 : 6.;
        uint many = isStart ? 11500 : 9000;
        if (a < 0 || a > life || iid >= many) return gridNone(vid, u);
        // Most stay near, a few go very far.
        float turn_ = h.x * 6.2831853, rise = k.y * 1.25 - .25, flat_ = sqrt(max(1. - rise * rise, 0.));
        float3 v = float3(cos(turn_) * flat_, rise, sin(turn_) * flat_) * (5. + 58. * pow(h.y, 2.6)) * (isStart ? 1. : .6);
        if (!isStart) v.z += 52. * (.15 + m.y * 1.05);
        float slow = 1.1 + m.x, floorAt = .03;
        float3 p[2];
        for (int j = 0; j < 2; j++) {
            float b = max(a - (j == 0 ? 0. : .03), 0.);
            float3 q = s.from + v * (1. - exp(-slow * b)) / slow;
            q.y -= 4.2 * b * b;
            if (q.y < floorAt) q.y = floorAt + abs(q.y) * .22 * exp(-b * 1.5) * step(k.x, .5);
            p[j] = q;
        }
        float3 one = gridSee(p[0], u, s), two = gridSee(p[1], u, s);
        if (one.z < .5 || abs(one.x - u.frame.z * .5) > u.frame.z) return gridNone(vid, u);
        float2 d = one.xy - two.xy;
        float light = pow(1. - a / life, 1.6) * exp(-one.z * .007);
        light *= .05 + .95 * smoothstep(.03, .65, a);
        if (isStart) light *= smoothstep(6.95, 6.6, t);
        float3 hue = mix(m.y < .45 ? gridUltra : m.y < .75 ? gridRose : gridPearl, float3(1., .95, 1.), exp(-a * 7.) * .7);
        if (m.x < .34) {
            // A shard that tumbles and catches the light now and then.
            float spin = m.y * 40. + a * (k.x - .5) * 26., flash = .28 + 1.9 * pow(abs(sin(spin * .7 + k.y * 6.)), 9.);
            float size = min((.03 + (isStart ? .16 : .26) * k.x * k.x * k.x) / one.z * tall, 34.);
            return piece(vid, one.xy, size * float2(1.5, .2 + .5 * abs(cos(spin * .53))), float2(cos(spin), sin(spin)), float4(hue * light * flash * 1.3, 2.), u);
        }
        float thin = max(.014 / one.z * tall, .8);
        return piece(vid, one.xy - d * .5, float2(min(length(d) * .5 + thin, 260.), thin), d, float4(hue * light * 1.5, .5), u);
    }
    if (kind == done) {
        if (iid > 5000) return gridNone(vid, u);
        GridScene s; s.ro = float3(0, 1.3, 0); s.yaw = 0; s.roll = 0; s.pitch = 0;
        float born = (.02 + h.x) / 1.15, age = t - born;
        if (age < 0 || age > 1.5) return gridNone(vid, u);
        float3 start = float3(6.2 * tan(mix(-1.5, 1.5, h.x)), .3 + .9 * k.x, 6.2), v = float3(2. + 6. * k.y, 4.5 * m.x * m.x, (m.y - .5) * 3.);
        float3 p = start + v * (1. - exp(-age * 2.)) * .5 - float3(0, 1.1 * age * age, 0);
        p.y = max(p.y, .02);
        float3 one = gridSee(p, u, s);
        float light = pow(1. - age / 1.5, 2.) * (.5 + .5 * sin(age * 30. + m.y * 40.)) * 1.5, size = max(.02 / one.z * gridTall(u), 1.) * (.6 + k.x);
        return piece(vid, one.xy, size * float2(1.7, 1.), float2(1, .3), float4(mix(gridLime, gridPearl, m.x * .6) * light, .5), u);
    }
    if (kind == alert) {
        float a = t - .5;
        if (iid > 1500 || a < 0) return gridNone(vid, u);
        float H = u.frame.w, turn_ = mix(.1, 3.04, h.x);
        float2 at = float2(u.frame.z * .5, H * .225), v = float2(cos(turn_), sin(turn_)) * H * (.15 + 1.5 * k.x * k.x), p = at + v * (1. - exp(-2.4 * a)) / 2.4 - float2(0, H * .42 * a * a);
        float ground = H * (.20 - .13 * k.y);
        if (p.y < ground) p.y = ground;
        float spin = m.y * 40. + a * (k.x - .5) * 24., light = pow(saturate(1. - a / 2.3), 1.5) * (.35 + 1.5 * pow(abs(sin(spin + k.y * 5.)), 7.));
        return piece(vid, p, (1.5 + 9. * m.x * m.x) * float2(1, .75), float2(cos(spin), sin(spin)), float4(mix(gridEmber, float3(1., .8, .7), exp(-a * 3.)) * light, 2.), u);
    }
    if (kind == ping) {
        float a = t - .27;
        if (iid > 700 || a < 0 || a > .8) return gridNone(vid, u);
        float2 half_ = u.from.zw, way = normalize(u.origin.xy - u.from.xy + float2(.01, 0));
        float2 edge = h.x < .5 ? float2(h.y * 2. - 1., k.x < .5 ? -1. : 1.) : float2(k.x < .5 ? -1. : 1., h.y * 2. - 1.), out = abs(edge.x) >= 1. ? float2(edge.x, 0) : float2(0, edge.y);
        float2 v = out * (60. + 260. * k.y) + way * 160. * m.x, p = u.origin.xy + edge * half_ + v * (1. - exp(-a * 5.)) / 5. - float2(0, 120. * a * a);
        float light = pow(1. - a / .8, 2.) * 1.2 * m.y;
        return piece(vid, p - u.frame.xy, float2(3. + 6. * (1. - a), 1.1), v, float4(mix(gridPeri, gridPearl, m.x) * light, .5), u);
    }
    return gridNone(vid, u);
}
fragment float4 gridDustLight(Dust in [[stage_in]]) {
    if (in.color.a > 1.) {
        // A splinter: brighter at its edges.
        float2 p = in.at;
        float d = max(max(p.x * .95 + p.y * .42, -p.x * .55 + p.y * .85), -p.y * .9 - p.x * .16) - .42, w = fwidth(d);
        float in_ = smoothstep(w, -w, d);
        return float4(in.color.rgb * in_ * (.35 + .9 * smoothstep(-.5, .5, p.x + p.y * .6) + .7 * smoothstep(-.10 - w, 0., d) * step(0., p.x)), 0);
    }
    float r = length(in.at);
    return float4(in.color.rgb * (exp(-r * r * 4.) * smoothstep(1., .8, r)), 0);
}
"""
