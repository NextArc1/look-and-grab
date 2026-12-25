import AppKit
import MetalKit

// Old magic as a craft: fire that is ground out of the air like sparks from steel, and an observatory by candle light.

extension World {
    static var sorcerer: World {
        var one = World(key: "sorcerer", color: NSColor(srgbRed: 1, green: 0.60, blue: 0.22, alpha: 1), second: NSColor(srgbRed: 0.36, green: 0.78, blue: 0.68, alpha: 1), board: "Study", shader: SorcererArt.common + SorcererArt.places + SorcererArt.show + SorcererArt.study)
        one.hello = "The fire is lit."
        one.voice = (0.86, 0.46)
        (one.enter, one.wake, one.done, one.alert, one.ping, one.act) = (8.6, 3.6, 3.6, 3.6, 1.6, 7)
        one.opens = 5.0
        (one.backRate, one.panelRate) = (20, 30)
        one.glow = (show: [0.75, 0.38], back: [0.45, 0.25], panel: [0.55, 0.22])
        one.dust = [.show: 16000, .back: 700, .panel: 1500]
        one.sounds = SorcererSound.all
        one.marks = { place, content, power, size in place == .panel ? SorcererDesk.marks((power as? SorcererPower)?.pretended ?? content, size) : [] }
        one.write = { canvas, content, power in SorcererDesk.write(canvas, (power as? SorcererPower)?.pretended ?? content) }
        one.power = { SorcererPower($0) }
        return one
    }
}

/// Opens a portal on the screen that is looked at, and says which AI is the closest to being done.
@MainActor final class SorcererPower: Power {
    private var content = Board.Content()
    private let room: SorcererRoom?
    /// Only in a check.
    fileprivate var pretended: Board.Content?
    private var opened: Double?, whole: Double?

    required init(_ host: Host) {
        room = WorldPainter.device.map { SorcererRoom($0, host.screens.map(\.frame), WorldPainter.tools) }
        super.init(host)
    }
    /// How bright the study is, on the screens and on the live screen. It comes slowly, once its picture is there.
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        func share(_ isReady: Bool?, _ since: inout Double?) -> Float {
            if since == nil, isReady == true { since = time }
            let x = room?.isChecked == true ? 1 : since.map { min(max((time - $0) / 1.2, 0), 1) } ?? 0
            return Float(x * x * (3 - 2 * x))
        }
        return (SIMD4(share(room?.isReady, &opened), share(room?.isWhole, &whole), 0, 0), SIMD4())
    }
    override func update(_ content: Board.Content) { self.content = content }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] { place == .show ? [] : room?.textures ?? [] }
    override var commands: [Command] {
        [Command(title: "Open a Portal", heard: ["open a portal", "open the portal", "open portal"]) { [weak self] in self?.open() }]
    }
    private func open() {
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.sound("open", volume: 0.7)
        host.speak(Self.answer(content))
    }
    static func answer(_ content: Board.Content) -> String {
        let busy = content.sessions.filter { $0.state == .working }
        // Seconds are the better measure, where they are known.
        if let one = busy.filter({ $0.left != nil }).min(by: { $0.left! < $1.left! }), let left = one.left {
            return "\(one.title) is the closest to being done, in \(spoken(minutes: left).map { "about " + $0 } ?? "less than a minute")."
        }
        if let one = busy.filter({ $0.progress != nil }).max(by: { $0.progress! < $1.progress! }), let progress = one.progress {
            return "\(one.title) is the closest to being done, at \(Say.percent(progress).dropLast()) percent."
        }
        if busy.count == 1 { return "Only \(busy[0].title) is still working." }
        return busy.isEmpty ? "No AI is working now." : "\(busy.count) AIs are working, and none says how far it is."
    }
    override func pretend(_ what: String) {
        switch what {
        case "say": open()
        case "none", "one", "twelve":
            var some = exampleContent()
            let all = some.sessions
            if what == "twelve" {
                some.sessions = (0..<13).map { index in
                    let one = all[index % 5]
                    return Agents.Session(id: "\(index)", title: ["", "Again: ", "Second try: "][index / 5] + one.title, project: one.project, state: one.state, date: one.date, helpers: index % 4 == 1 ? index : 0, left: one.left, isWaiting: one.isWaiting, progress: index % 5 == 0 ? nil : one.progress, doing: one.doing)
                }
            } else {
                some.sessions = what == "one" ? [all[1]] : []
                some.events = []
            }
            pretended = some
        default: break
        }
    }
}

private extension WorldPainter {
    static var device: MTLDevice? { Painter.shared?.device }
}

enum SorcererArt {
    /// Fire, engraved lines, and flames.
    static let common = """
    // How burning steel looks: 1 has just left, 0 is cold.
    float3 sorcererHeat(float k) {
        k = saturate(k);
        float3 c = mix(float3(.34, .03, .004), float3(1.0, .30, .045), smoothstep(.0, .42, k));
        c = mix(c, float3(1.25, .74, .27), smoothstep(.40, .74, k));
        return mix(c, float3(1.7, 1.45, 1.0), smoothstep(.74, 1., k)) * (.12 + 1.3 * k * k);
    }

    // What flies off a circle of radius R, on its tangents. `reach`: how far. `way`: 1 or -1, how it turns. `px`: a pixel. All in the same unit.
    float3 sorcererFire(float2 q, float R, float reach, float t, float px, float way, float seed) {
        float r = length(q);
        float3 c = float3(0);
        if (r > R + reach * 1.1 || r < R - reach * .62) return c;
        float2 dir = q / max(r, 1e-5);
        float d = r - R, wide = max(px, R * .0022);
        // The line itself lives: it is thin, torn, and never the same all around.
        float n = noise2(dir * 5. + float2(t * 2.3 * way, seed)), n2 = noise2(dir * 21. + float2(-t * 5., seed + 9.));
        // Four strands wind around each other.
        for (int i = 0; i < 4; i++) {
            float2 g = turn(float(i) * 1.7 + t * way * (.5 + .35 * float(i))) * dir;
            float off = (noise2(g * (2.3 + 1.6 * float(i)) + float2(seed, t * 1.3)) - .5) * .085 + (noise2(g * 13. + float2(t * 3., float(i) * 9.)) - .5) * .022 + (noise2(g * 47. - t * 4.) - .5) * .006;
            float live = noise2(g * 3.1 + float2(-t * 2.1, float(i) * 5.)); live = .10 + 1.5 * live * live;
            c += (float3(1.9, 1.35, .75) * exp(-abs(d + off * reach) / (wide * .8)) + float3(1., .36, .06) * exp(-abs(d + off * reach) / (wide * 5.)) * .22) * live;
        }
        c += float3(1., .32, .05) * exp(-abs(d) / (reach * .055 + wide)) * (.10 + .5 * n * n2 * 2.) * .55;
        // Inside only short ones.
        bool in = d < 0;
        float rr = in ? R - d * 1.9 : r;
        if (!in) { float2 fall = q; fall.y += d * d / reach * .16; rr = max(length(fall), R); dir = fall / max(length(fall), 1e-5); }
        float s = sqrt(max(rr * rr - R * R, 0.));
        float phi = atan2(dir.y, dir.x) - way * acos(clamp(R / rr, -1., 1.));
        // At a large circle the tangent is long before it is far.
        float far = sqrt(reach * reach + 2. * reach * R);
        for (int i = 0; i < 3; i++) {
            float N = i == 0 ? 190. : i == 1 ? 340. : 610.;
            float a = (phi / 6.2831853 + 2.) * N + float(i) * .37, id = fmod(floor(a), N), f = fract(a) - .5;
            float h = hash2(float2(id, float(i) * 13. + seed)), life = t * (.75 + 1.1 * h) + h * 31.;
            float turn = fmod(floor(life), 64.), k = fract(life);
            float2 g = hash22(float2(id + float(i) * 71., turn + seed));
            float most = far * (.10 + .95 * g.x * g.x * g.x * (i == 2 ? .5 : 1.));
            float head = most * (1 - exp(-3.2 * k)) / .96, tail = head - most * .42 * (1 - k * .7);
            float off = abs(f - (g.y - .5) * .55) * 6.2831853 / N * s;
            float w = px * (i == 0 ? 1.0 : .7);
            float line = smoothstep(w + px * .6, w * .15, off) * smoothstep(tail, head, s) * smoothstep(head + px * 2., head - px, s);
            if (line <= 0) continue;
            // Each leaves at its own moment, not all around at once.
            line *= step(g.y * .55, noise2(float2(cos(phi), sin(phi)) * 2.6 + float2(t * 1.7, seed)) + .12);
            // They are born thin, or the ring would be one white blot.
            line *= mix(.16, 1., smoothstep(0., .30, s / far * 2.2));
            c += sorcererHeat(1.08 - k * .95 - .2 * g.y) * line * (in ? .35 : 1.35);
        }
        return c;
    }

    // An engraved plate of my own: a graduated edge, a woven rose as planets draw it seen from here, and off-centre circles as on an astrolabe.
    // q: 1 at its edge. Returns how much line there is.
    float sorcererLines(float2 q, float seed, float px) {
        float r = length(q);
        if (r > 1.02) return 0;
        float th = atan2(q.y, q.x), w = max(px * 1.1, min(.006, px * 2.)), m = 0;
        m = max(m, stroke(r - .985, w * 1.4, px));
        m = max(m, stroke(r - .865, w, px));
        m = max(m, .7 * stroke(r - .835, w * .6, px));
        // 120 marks, each fifth is longer.
        float a = th / 6.2831853 * 120., at = abs(fract(a) - .5) - .5, five = step(abs(fmod(floor(a + .5) + 240., 5.)), .5);
        if (r > .865 && r < .985) m = max(m, stroke(at * r * 6.2831853 / 120., w * mix(.7, 1.3, five), px) * step(mix(.935, .895, five), r) * .85);
        bool large = px < .0016;
        // Finer marks, where there is room for them.
        if (large) {
            float b = th / 6.2831853 * 720., bt = abs(fract(b) - .5) - .5;
            if (r > .865 && r < .892) m = max(m, .55 * stroke(bt * r * 6.2831853 / 720., w * .6, px));
            m = max(m, .8 * stroke(r - .992, w * .6, px)); m = max(m, .5 * stroke(r - .892, w * .5, px));
            float e = th / 6.2831853 * 24. + .5 / 5.; m = max(m, .7 * stroke(length(float2((fract(e) - .5) * r * .2618, r - .943)) - .020, w * .7, px));
        }
        if (r < .865) {
            int pick = int(seed * 5.) % 5;
            float loops = pick == 0 ? 2. : pick == 1 ? 3. : pick == 2 ? 3. : pick == 3 ? 4. : 5., petals = pick == 0 ? 5. : pick == 1 ? 7. : pick == 2 ? 8. : pick == 3 ? 9. : 8.;
            float k = petals / loops;
            for (float j = 0; j < loops; j++) {
                float g = k * (th + 6.2831853 * j) + seed * 40., rr = .50 + .305 * cos(g), slope = .305 * k * sin(g) / max(r, .05);
                float e = (r - rr) / sqrt(1 + slope * slope);
                m = max(m, stroke(e, w * 1.2, px));
                if (large) { m = max(m, .5 * stroke(abs(e) - .011, w * .6, px)); m = max(m, .4 * stroke((abs(fract(th * 57.) - .5) - .5) * r / 57., w * .6, px) * step(abs(e), .011)); }
            }
            // Small circles where the rose is at its widest.
            float step1 = 6.2831853 / petals, b = th + seed * 40. / k; b = (fract(b / step1 + .5) - .5) * step1;
            float2 e = float2(cos(b), sin(b)) * r - float2(.72, 0);
            m = max(m, stroke(length(e) - .045, w, px));
            float2 c1 = float2(cos(seed * 17.), sin(seed * 17.));
            float l = length(q - c1 * .20);
            m = max(m, .85 * stroke(l - .63, w, px));
            float th2 = atan2(q.y - c1.y * .2, q.x - c1.x * .2) / 6.2831853 * 48.;
            if (l < .63 && l > .595) m = max(m, .6 * stroke((abs(fract(th2) - .5) - .5) * l * .131, w * .7, px));
            m = max(m, .55 * stroke(length(q - c1 * 1.02) - .80, w * .8, px));
            m = max(m, .45 * stroke(length(q - c1 * 1.45) - 1.12, w * .8, px));
            m = max(m, .35 * stroke(length(q + c1 * 1.30) - 1.02, w * .8, px));
            m = max(m, stroke(r - .115, w, px));
            float ray = abs(fract(th / 6.2831853 * 16.) - .5);
            if (r < .185 && !large) m = max(m, step(.115, r) * smoothstep(.5 * (1 - (r - .115) / .07), .0, ray * 1.4) * .8);
        }
        return m;
    }

    // One flame, q from its wick, `s` high. Light only.
    float3 sorcererFlame(float2 q, float s, float t, float seed) {
        q /= s;
        float lean = noise2(float2(t * 1.9, seed * 57.)) - .5, up = saturate(q.y);
        q.x += lean * .55 * up * up + .05 * sin(t * 7. + q.y * 5. + seed * 30.) * up;
        float high = .92 + .22 * noise2(float2(t * 3.1, seed * 91.)), y = q.y / high;
        float w = .21 * sqrt(saturate(y * 2.2 + .12)) * pow(saturate(1 - y), .72);
        float body = smoothstep(w + .05, w - .09, abs(q.x)) * smoothstep(-.08, .04, y) * step(y, 1.);
        float3 c = mix(float3(1.5, .95, .42), float3(1.4, .50, .10), smoothstep(.45, 1., y)) * body;
        c *= mix(.35, 1.35, smoothstep(.02, .32, y));
        c += float3(.10, .18, .5) * exp(-dot(q - float2(0, .02), q - float2(0, .02)) * 60.) * .5;
        float g = length(q - float2(0, .42));
        return c + float3(1., .43, .12) * (.20 / (1 + g * g * 5.5) * exp(-g * .32));
    }
    """
}

extension SorcererArt {
    /// Five places. Each lies along z, with nothing in the way near the middle. `s0`: where the ray comes in, `a`: a pixel as an angle.
    static let places = """
    float3 sorcererWay(float2 q) { return normalize(float3(sin(q.x), q.y, cos(q.x))); }

    // ---------------------------------------------------------------- 0: a library without end
    // A band with a raised rim on both sides.
    float sorcererBand(float3 p, float R, float w) {
        float2 e = float2(length(p.xy) - R, abs(p.z));
        return min(length(max(abs(e) - float2(.016, w), 0.)) - .006, length(e - float2(.012, w)) - .026);
    }
    // An instrument of rings, as large as a room. kind: 1 brass, 2 cut into it, 3 the globe in its middle.
    float sorcererRings(float3 p, float t, thread float &kind) {
        float3 a = p; a.xz = turn(.5 + t * .05) * a.xz;
        float3 b = a; b.yz = turn(1.15 + .25 * sin(t * .13)) * b.yz;
        float3 c = b; c.xz = turn(t * .16) * c.xz; c.yz = turn(.5) * c.yz;
        float3 e = c; e.yz = turn(1.0 + t * .11) * e.yz;
        float d1 = sorcererBand(a, 1.92, .13), d2 = sorcererBand(b, 1.70, .085), d3 = sorcererBand(c, 1.46, .06), d4 = sorcererBand(e, 1.22, .035);
        float rod = max(length(a.xz) - .022, abs(a.y) - 1.9), ball = length(p) - .40;
        // A small sun and a moon ride on the rings.
        float g = t * .21; float3 at = float3(cos(g), sin(g), 0);
        float ride = min(length(b - at * 1.70) - .115, length(c + at * 1.46) - .085);
        float d = min(min(min(d1, d2), min(d3, d4)), min(min(rod, ball), ride));
        kind = 1;
        if (d == ball) kind = 3;
        else if (d == d1 || d == d2) {
            float3 m = d == d1 ? a : b; float w = d == d1 ? .13 : .085, th = atan2(m.y, m.x) / 6.2831853, f = abs(fract(th * 180.) - .5), l = abs(fract(th * 36.) - .5), z = m.z / w;
            if ((f > .40 && z > .30 && z < .74) || (l > .47 && z > -.25 && z < .74) || abs(z + .32) < .05 || (abs(length(float2((fract(th * 36. + .5) - .5) * 1.4, z + .58)) - .13) < .05)) kind = 2;
        }
        return d;
    }
    float3 sorcererLibrary(float3 o, float3 d, float s0, float t, float a, float seed) {
        const float W = 5.6, Z = 6., Y = 5.2;
        float sx = d.x < 0 ? -1 : 1, slope = max(abs(d.x), 1e-4);
        float3 warm = float3(1., .56, .24);
        float T = clamp((W - .6 - sx * o.x) / slope, 0., 140.);
        float3 h = o + d * T;
        float px = T * a / max(slope, .12), side = sx * 37. + seed * 91.;
        float2 wall = float2(h.z, h.y + 2.4) / float2(Z, Y), id = floor(wall), f = (fract(wall) - .5) * float2(Z, Y);
        float open = f.y < .8 ? max(abs(f.x) - 2.3, -2.2 - f.y) : length(float2(f.x, (f.y - .8) * 1.75)) - 2.3;
        // Light of the two nearest wall candles.
        float3 c; float2 at = f; float deep = 0;
        float3 base; float shade = 1;
        if (open < 0) {
            float2 w2 = d.zy / slope;
            float sBack = .62, sSide = w2.x > 0 ? (2.3 - f.x) / w2.x : w2.x < 0 ? (-2.3 - f.x) / w2.x : 9., sLow = w2.y < 0 ? (-2.2 - f.y) / w2.y : 9.;
            float s = min(sBack, min(sSide, sLow));
            deep = s; at = f + w2 * s;
            if (s == sBack) {
                float row = (at.y + 2.2) / .56, ri = floor(row), rf = fract(row);
                float bx = at.x / .105 + hash2(float2(ri, id.x + side)) * 9., bi = floor(bx), bf = fract(bx) - .5;
                float hb = hash2(float2(bi + id.x * 47., ri + id.y * 11. + side)), hc = hash2(float2(bi + 5., ri + id.x * 13.));
                float fine = smoothstep(.075, .02, px);
                float top = .66 + .27 * hb;
                float3 leather = mix(float3(.20, .055, .028), float3(.045, .075, .06), step(.55, hc)); leather = mix(leather, float3(.24, .16, .075), step(.80, hc)); leather = mix(leather, float3(.05, .05, .09), step(.92, hc));
                base = leather * (.55 + .8 * hb) * (1 - 3.2 * bf * bf * fine);
                float band = max(stroke(rf - .24, .02, .012), stroke(rf - top + .10, .02, .012)) * step(.35, hc);
                base += float3(.55, .34, .11) * band * fine * .7;
                float up = step(rf, top);
                // A gap here and there.
                up *= step(.06, fract(hb * 17.));
                base = mix(float3(.012, .007, .004), base, mix(.80, up, fine));
                base = mix(base, float3(.13, .070, .032), step(rf, .085));
                shade = (.55 + .45 * smoothstep(1., .3, rf)) * smoothstep(0., .25, -open + .05);
            } else { base = float3(.12, .065, .030); shade = .55; }
        } else {
            // The pillars and arches between.
            float grain = noise2(float2(h.z * 3., h.y * 21.)) * .5 + noise2(float2(h.z * 9., h.y * 3.)) * .5;
            base = float3(.17, .098, .050) * (.65 + .6 * mix(.5, grain, smoothstep(.1, .02, px)));
            float x = Z * .5 - abs(f.x);
            base *= 1 - .45 * smoothstep(.6, .1, abs(sin(x * 15.))) * step(x, .55) * step(abs(f.y + .2), 1.9) * smoothstep(.10, .03, px);
            base *= 1 + 1.4 * stroke(open - .05, .05, .01 + px) - .5 * stroke(open - .12, .04, .01 + px);
            float ledge = Y * .5 - abs(f.y);
            base *= 1 + .9 * stroke(ledge - .16, .05, .01 + px) - .6 * stroke(ledge - .23, .04, .01 + px);
        }
        float light = 0;
        for (int i = -1; i < 2; i += 2) for (int j = -1; j < 2; j++) {
            float2 n = float2(id.x + (i > 0 ? 1 : 0), id.y + float(j));
            float on = step(.22, hash2(n + side)) * (.8 + .35 * noise2(float2(t * 2.3, dot(n, float2(7.3, 3.1)))));
            float2 e = at - float2(float(i) * Z * .5, float(j) * Y - .1);
            light += on / (.35 + dot(e, e) * .9 + deep * 1.2);
        }
        c = base * warm * light * shade * 3.1 + base * float3(.10, .16, .30) * (.45 + .55 * smoothstep(-2., 9., h.y));
        // Gold dust in the air; darker far down and far up.
        float3 haze = mix(float3(.115, .062, .030), float3(.012, .016, .030), smoothstep(0., 26., abs(h.y + 2.)));
        c = mix(haze, c, exp(-T * .024));
        // Its candles.
        float t1 = (W - .95 - sx * o.x) / slope;
        if (t1 > s0 && t1 < 90.) {
            float3 p = o + d * t1;
            float2 g = float2(p.z / Z, (p.y + 2.4) / Y), n = float2(floor(g.x + .5), floor(g.y)), e = float2((g.x - n.x) * Z, (fract(g.y) - .5) * Y + .1);
            if (hash2(n + side) > .22) c += (sorcererFlame(e, .36, t, hash2(n + side + 3.)) * float3(1, .85, .7) + step(abs(e.x), .05) * step(abs(e.y + .22), .20) * float3(.5, .3, .13)) * exp(-t1 * .03);
        }
        // The instruments hang left and right of the way.
        for (int k = 2; k >= 0; k--) {
            float j = floor((o.z + s0 * max(d.z, 0.) - 2.2) / 15.) + 1. + float(k), zc = j * 15. + 3., left = fmod(abs(j), 2.) < .5 ? -1. : 1.;
            float3 m = o - float3(left * 3.35, 1.1 * sin(j * 2.1 + seed * 9.), zc);
            float b = dot(m, d), q = dot(m, m) - 4.3, disc = b * b - q;
            if (disc < 0) continue;
            float s = max(-b - sqrt(disc), s0), e = -b + sqrt(disc), kind = 0, dd = 1, tt = t + j * 13.;
            if (e < s0) continue;
            for (int i = 0; i < 48 && s < e; i++) { dd = sorcererRings(m + d * s, tt, kind); if (dd < .002 + a * s * .5) break; s += dd * .95; }
            if (dd > .006 + a * s) continue;
            float3 p = m + d * s; float2 h2 = float2(.003, 0); float k0;
            float3 n = normalize(float3(sorcererRings(p + h2.xyy, tt, k0) - dd, sorcererRings(p + h2.yxy, tt, k0) - dd, sorcererRings(p + h2.yyx, tt, k0) - dd));
            float3 r = reflect(d, n), wallL = normalize(float3(left, .15, -.25));
            float env = .05 + 2.1 * pow(saturate(noise2(r.xy * 3.4 + r.z * 2.)), 3.) + 1.3 * pow(saturate(dot(r, wallL)), 14.) + .30 * saturate(dot(n, wallL)) + .5 * pow(saturate(-dot(r, wallL)), 20.); env *= .82;
            float3 brass = float3(.95, .56, .21) * env * (.45 + .55 * saturate(1 - dot(n, -d))) * 1.35;
            if (kind == 2) brass = brass * .16 + float3(.012, .006, .002);
            if (kind == 3) { float3 v = p; v.xz = turn(tt * .1) * v.xz; float land = fbm3(v * 5. + 3.); brass = mix(brass * .55, float3(.05, .11, .12) * (.4 + env), smoothstep(.50, .47, land)) * (1 - .6 * smoothstep(.025, 0., abs(land - .485))); }
            c = mix(haze, brass, exp(-s * .024)); T = min(T, s);
        }
        // Candles that float in the hall.
        float z0 = floor((o.z + s0 * d.z) / 2.6) + 14.;
        if (d.z > .02) for (int i = 0; i < 14; i++) {
            float z = (z0 - float(i)) * 2.6, tt = (z - o.z) / d.z;
            if (tt > T || tt < max(s0, .4)) continue;
            float2 p = (o + d * tt).xy, g = p / float2(2.3, 2.1), n = floor(g), hh = hash22(n + float2(z * 1.7, seed * 77.));
            if (hash2(n + z * .37 + seed) < .52) continue;
            float2 mid = (n + .3 + .4 * hh) * float2(2.3, 2.1) + float2(0, .12 * sin(t * .5 + hh.x * 20.));
            if (abs(mid.x) > W - 1.3 || (abs(mid.x) < 1.2 && abs(mid.y) < 1.)) continue;
            float2 e = p - mid; float fog = exp(-tt * .03) * smoothstep(.4, 2.5, tt);
            float wax = smoothstep(.055 + a * tt, .05 - a * tt, abs(e.x)) * step(e.y, 0.) * step(-.42, e.y);
            c = mix(c, float3(1., .52, .20) * (.12 + .95 * exp(e.y * 5.)) * (1.1 - 60. * e.x * e.x), wax * fog);
            c += sorcererFlame(e, .24, t, hh.y) * fog * .85;
        }
        return c;
    }

    // ---------------------------------------------------------------- 1: islands over the clouds
    float sorcererEgg(float3 p, float3 r) { return (length(p / r) - 1) * min(r.x, min(r.y, r.z)); }
    float sorcererMelt(float a, float b, float k) { float h = max(k - abs(a - b), 0.) / k; return min(a, b) - h * h * k * .25; }
    // kind: 1 rock, 2 leaves, 3 tower, 4 its roof, 5 wood and roots, 6 old stones. fall: how far from falling water, where across it, how deep it fell.
    float sorcererIsle(float3 p, float t, float seed, thread float &kind, thread float3 &fall) {
        const float2 cs = float2(13, 14);
        float2 id = floor(p.xz / cs), l = p.xz - (id + .5) * cs;
        float h = hash2(id + seed * 83.), h2 = hash2(id * 1.7 + seed * 31. + 9.);
        float border = min(cs.x * .5 - abs(l.x), cs.y * .5 - abs(l.y)) + .7;
        kind = 0; fall = float3(9, 0, 0);
        if (h > .80) return border;
        // Five kinds: two with a bridge, an arch, old ruins, ledges, and one with a tower.
        float form = fract(h * 19.7), R = 1.4 + 1.7 * h2, out = id.x < 0 ? -1 : 1; bool pair = form < .24;
        float3 q = float3(l.x - out * (h2 * 1.0 + .1), p.y - (-3.6 + 8.2 * fract(h * 7.3) + .16 * sin(t * .3 + h * 30.)), l.y - (fract(h * 13.) - .5) * 5.), whole = q;
        if (pair) { R = 1.35 + .45 * h2; whole.x = l.x; float side = l.x < 0 ? -1 : 1; q.x = l.x - side * 2.75; q.y += side * .30; if (side < 0) R *= .78; }
        float r = length(q.xz), deepest = 4.2 + 3. * fract(h * 23.); bool wet = fract(h * 37.) > .42 && !(form > .62 && form < .80);
        float groove = -9, under = wet ? max(R * 2.6, deepest) : R * 2.6;
        float wide2 = pair ? 1.4 : 1.0;
        if (r > R + wide2 + .8 || q.y > 4.4 || q.y < -under - .8) return min(border, max(max(r - R - wide2, q.y - 3.8), -under - .1 - q.y));
        if (wet) {
            float2 go = normalize(float2(-out * .62, -.78)); float across = dot(q.xz, float2(-go.y, go.x)), drop = max(.12 - q.y, 0.), wide1 = R * .085 + .035 * drop;
            float ahead = dot(q.xz, go) - R * .90 - .30 * sqrt(drop), fd = length(float2(max(abs(across) - wide1, 0.), ahead)); groove = min(wide1 + .12 - abs(across), ahead + .16); fall = float3(max(fd, max(q.y - .12, drop - deepest)), across / wide1, drop);
        }
        // Nothing fine has to be known far from the rock.
        if (q.y < -.6 && r > R * 1.5 + .9) return min(border, max(r - R * 1.5 - .3, .3));
        bool rock = q.y < .9 || (form >= .24 && form < .62);
        float rough = rock ? noise3(p * float3(.95, .50, .95)) - .5 : 0., fine = rock && r < R * 1.35 + .4 ? noise3(p * float3(3.7, 1.5, 3.7)) - .5 : 0.;
        // The rock: two roots of stone that lean, with layers that stick out.
        float y = min(q.y, 0.); float2 lean = (float2(fract(h * 43.), fract(h * 59.)) - .5) * 1.5, c2 = (q.xz + lean * y * .5) * float2(1, 1 + .35 * fract(h * 67.));
        float rr = length(c2), layer = y * 1.35 + rough * 1.3 + h * 9., f = fract(layer); f -= smoothstep(.80, 1., f);
        float ledge = (f - .3) * R * (form > .62 && form < .80 ? .50 : .20) * smoothstep(0., -.35, y);
        // Below its end nothing may be left over.
        float long2 = R * (1.5 + .9 * fract(h * 47.)), deep = saturate(1 + y / long2), d = 1.6 * max(-y - long2 * .86, 0.) + rr - R * pow(deep, .42 + .5 * fract(h * 29.)) - (ledge + rough * R * .75) * (.25 + .75 * deep) - fine * .30;
        float2 to = R * .52 * float2(cos(h * 80.), sin(h * 80.)); float deep2 = saturate(1 + y / (R * 2.35));
        d = sorcererMelt(d, 1.6 * max(-y - R * 2.0, 0.) + length(c2 - to) - R * .50 * pow(deep2, .55) - rough * .55 * deep2 - fine * .25, .35);
        d = max(d, q.y - .55 * rough - .12 * fine);
        float wood = 9, leaves = 9, stones = 9, tower = 9, roof = 9;
        if (form >= .24 && form < .44) {
            // An arch that the wind has left.
            float3 k = q; k.xz = turn(h * 60.) * k.xz; float bow = length(float2(length(k.xy * float2(1, .74)) - R * .60, k.z)) - R * (.13 + .05 * saturate(k.y / R)) - rough * .55 - fine * .16;
            d = sorcererMelt(d, max(bow, -q.y - .4), .25);
        }
        if (q.y > -.5) {
            float ground = q.y - .4 * rough;
            if (form >= .44 && form < .62) {
                // Columns in a ring, most of them broken, with what is left of the beams.
                float g = atan2(q.z, q.x) / .7853982 + h * 8., n = floor(g), hc = hash1(fmod(n + 16., 8.) + h * 50.), high = hc > .45 ? 1.45 : .35 + 1.3 * hc; float2 k = float2(r - R * .56, (fract(g) - .5) * .7853982 * r);
                stones = max(max(length(k) - .105 - .012 * cos(atan2(k.y, k.x) * 9.), ground - high), -ground - .3);
                stones = min(stones, max(max(abs(k.x), abs(k.y)) - .16, abs(ground - high) - .06));
                float hn = hash1(fmod(n + 17., 8.) + h * 50.), hb = hash1(fmod(n + 15., 8.) + h * 50.); bool on = hc > .45 && (k.y > 0 ? hn : hb) > .45;
                if (on) stones = min(stones, max(abs(k.x) - .12, abs(ground - 1.60) - .11 - .05 * fine));
                stones = max(stones, -.02 - (fine + .5) * .5) * .8;
                stones = min(stones, max(max(abs(q.x + R * .1) - .5, abs(q.z) - .4), abs(ground - .02) - .12));
            }
            if (form >= .80) {
                float2 b = q.xz - float2(.25, -.2) * R; float tall = 1.3 + 1.5 * fract(h * 31.), lb = length(b);
                tower = max(lb - .25 + .05 * saturate(q.y / tall) - .045 * smoothstep(tall - .32, tall - .26, q.y) - .10 * smoothstep(.25, .0, q.y), max(q.y - tall, -q.y - .4));
                roof = max((lb - (tall + .80 - q.y) * .46) * .9, tall - q.y);
                // A lower house leans on it.
                float3 k = q - float3(.25 * R + .42, 0, -.2 * R); tower = min(tower, max(max(abs(k.x) - .30, abs(k.z) - .22), abs(k.y - .2) - .32)); roof = min(roof, max(max(abs(k.x) - .35, abs(k.z) * .75 + (k.y - .52) * .8 - .20), .50 - k.y) * .8);
            }
            // The bend and the crowns are only worth it near them.
            int trees = q.y > 3.0 ? 0 : form < .24 ? 2 : form < .62 ? 2 : 4; float leaf = 9; bool flat1 = fract(h * 91.) > .45;
            for (int i = 0; i < trees; i++) {
                float hh = fract(h * 61. + float(i) * .618), g = fract(h * 97. + float(i) * .381) * 6.28, high = (.75 + .95 * hh) * (flat1 ? 1.15 : 1.);
                float3 e = q - float3(cos(g) * R * .62, .0, sin(g) * R * .52); float v = saturate(e.y / high); e.xz -= float2(.30, .10) * v * v * high * (hh - .2);
                if (dot(e.xz, e.xz) > 2.2) { leaves = min(leaves, length(e.xz) - 1.0); continue; }
                wood = min(wood, max(length(e.xz) - .055 * (1.25 - v), max(e.y - high * .9, -e.y - .35)));
                float3 u1 = float3(cos(hh * 50.), 0, sin(hh * 50.)) * high; float cr;
                if (flat1) cr = min(sorcererEgg(e - float3(0, high, 0), high * float3(.40, .12, .40)), min(sorcererEgg(e - u1 * .24 - float3(0, high * .80, 0), high * float3(.27, .085, .27)), sorcererEgg(e + u1 * .22 - float3(0, high * .66, 0), high * float3(.21, .07, .21))));
                else cr = min(sorcererEgg(e - float3(0, high * .84, 0), high * float3(.27, .28, .27)), min(sorcererEgg(e - u1 * .19 - float3(0, high * .66, 0), high * float3(.23, .19, .23)), sorcererEgg(e + u1 * .20 - float3(0, high * .60, 0), high * float3(.20, .17, .20))));
                if (cr < .35 && leaf > 8.) leaf = noise3(p * 6.5) - .5;
                leaves = min(leaves, cr - (leaf > 8. ? .3 : leaf) * (flat1 ? .12 : .20) * high - fine * .06);
            }
            leaves = trees == 0 ? q.y - 2.7 : leaves * .66;
        }
        if (q.y < .1) {
            // Roots hang from the edge.
            float g = atan2(c2.y, c2.x) / 6.2831853 * 13., n = floor(g), hr = hash1(n + h * 70.), long1 = R * (.45 + 1.5 * hr * hr), x = (fract(g) - .5 - (hr - .5) * .5) * .4833 * R * .85;
            float hang = length(float2(x + .10 * sin(q.y * 3.1 + hr * 40.), rr - R * (.90 - .22 * hr) - .09 * sin(q.y * 2.3 + hr * 20.))) - .034 * saturate(1 + q.y / long1) - .004;
            float2 go = normalize(float2(-out * .62, -.78)); bool under1 = wet && dot(q.xz, go) > 0 && abs(dot(q.xz, float2(-go.y, go.x))) < R * .085 + .30;
            if (!under1) wood = min(wood, max(hang, max(q.y + .30, -q.y - long1)) * .7);
        }
        if (pair) {
            // Planks and ropes between the two.
            float x = whole.x / 1.5, sag = .42 * (1 - x * x), yb = whole.y + .06 + .15 * x + sag, zz = abs(whole.z);
            float plank = max(max(zz - .17, abs(yb) - .022), abs(whole.x) - 1.5); plank = max(plank, .012 - abs(fract(whole.x * 6.) - .5) / 6.);
            float rope = max(length(float2(zz - .18, yb - .34 + .06 * x * x)) - .014, abs(whole.x) - 1.5), hold = max(max(length(float2((fract(whole.x * 2.) - .5) * .5, zz - .18)) - .010, abs(yb - .17) - .17), abs(whole.x) - 1.5);
            wood = min(wood, min(plank, min(rope, hold)) * .8);
        }
        // The water has cut its own way into the rock.
        if (wet) d = max(d, groove);
        d *= .64;
        float m = min(min(d, wood), min(min(leaves, stones), min(tower, roof)));
        kind = m == d ? 1 : m == leaves ? 2 : m == tower ? 3 : m == roof ? 4 : m == wood ? 5 : 6;
        return min(m, border);
    }
    float3 sorcererDusk(float3 d, float t, float a, thread float3 &sun) {
        sun = normalize(float3(-.34, .10, 1.));
        float y = d.y, s = max(dot(d, sun), 0.);
        float3 c = mix(float3(.45, .215, .215), float3(.10, .15, .28), smoothstep(-.05, .30, y));
        c = mix(c, float3(.012, .026, .075), smoothstep(.22, .85, y));
        c += float3(1., .42, .12) * (pow(s, 6.) * .30 + pow(s, 60.) * .5) + float3(1.6, 1.1, .6) * smoothstep(.9994, .9997, s);
        // Another world, large and near.
        float3 mc = normalize(float3(.50, .36, 1.)); float3 mr = normalize(cross(mc, float3(0, 1, 0))), mu = cross(mr, mc);
        float2 m = float2(dot(d, mr), dot(d, mu)) / .235; float r = length(m);
        if (dot(d, mc) > 0) {
            if (r < 1.) {
                float z = sqrt(1 - r * r), lit = saturate(dot(float3(m.x, m.y, z), normalize(float3(-.80, -.34, .36))));
                float band = fbm2(float2(m.x * 1.2, m.y * 7. + .6 * noise2(m * 3.)) + 4.);
                float3 g = mix(float3(.55, .36, .30), float3(.80, .66, .54), band) * (lit * 1.05 + .015);
                c = mix(c, g * .9 + c * (.80 - .15 * lit), smoothstep(1., 1 - a * 6., r));
            }
            // Its ring, seen from below.
            float2 e = turn(.42) * m; e.y /= .20; float q = length(e);
            float ring = smoothstep(1.34, 1.38, q) * smoothstep(2.15, 2.05, q) * (.35 + .65 * noise2(float2(q * 34., 1.))) * (1 - .9 * smoothstep(1.70, 1.72, q) * smoothstep(1.77, 1.75, q));
            if (!(r < 1. && e.y > 0)) c += float3(.62, .46, .36) * ring * .42;
        }
        float2 st = float2(atan2(d.x, d.z), y) / max(a * 2.4, .0012); float hs = hash2(floor(st) + 300.);
        c += step(.9975, hs) * smoothstep(.5, .1, length(fract(st) - .5)) * smoothstep(.25, .6, y) * (.5 + .5 * sin(t * 2. + hs * 9000.)) * .9;
        // Thin clouds, high up.
        if (y > .02) { float2 w = d.xz / (y + .12); float cl = smoothstep(.45, .85, fbm2(w * float2(.55, 1.5) + t * .012)); c = mix(c, float3(.85, .38, .27) * (.35 + .6 * s), cl * .40 * smoothstep(.02, .18, y)); }
        return c;
    }
    // How high the clouds are.
    float sorcererPuff(float2 w, float t) {
        w += float2(t * .10, 0); float r = 0, a = .55; float2 p = w * .13;
        for (int i = 0; i < 3; i++) { float n = noise2(p) * 2 - 1; r += a * sqrt(n * n + .02) * 1.55; p = turn(.9) * p * 2.1 + 11.; a *= .44; }
        return -9.0 + 3.9 * r * smoothstep(.15, .75, noise2(w * .055 + 40.) + .28);
    }
    float3 sorcererIslands(float3 o, float3 d, float s0, float t, float a, float seed) {
        float3 sun = normalize(float3(-.34, .10, 1.)), c = float3(0), fall;
        float s = s0 + .02, far = 76., kind = 0, water = 0, m = 1;
        float floor1 = -10.5, ts = d.y < 0 ? (floor1 - o.y) / d.y : 1e5;
        // Nothing is higher or lower than this.
        if (d.y > .001) far = min(far, (9. - o.y) / d.y);
        // Deeper than this the clouds hide them.
        if (d.y < 0) far = min(far, (-8.7 - o.y) / d.y);
        bool hit = false;
        for (int i = 0; i < 84 && s < far; i++) {
            float3 p = o + d * s;
            m = sorcererIsle(p, t, seed, kind, fall);
            float step1 = max(m * ((kind == 1 || kind == 2) && m > .12 ? 1.18 : 1.), .022 + s * a * 2.4);
            if (fall.x < 8.) {
                step1 = min(step1, max(fall.x * .85, .10 + s * a * 1.5));
                if (fall.x < .4) {
                    // Threads of water that fall apart into mist.
                    float z = fall.z, loose = saturate(z / 5.), run = sqrt(z + .1) * 3.2 - t * 1.9;
                    float thread1 = noise2(float2(fall.y * 5. + 9., run * .8)) * .55 + noise2(float2(fall.y * 13., run * 1.7 + 30.)) * .45;
                    float body = exp(-fall.x * fall.x / (.004 + .030 * loose)) * mix(smoothstep(.22, .62, thread1), .25 + thread1 * .8, loose * .6);
                    water += step1 * body * mix(9., 1.6, loose) * smoothstep(1., .55, loose) * smoothstep(1.15, .7, abs(fall.y));
                }
            }
            if (water > 4.) break;
            if (m < .002 + s * a * 1.1 && kind > .5) { hit = true; break; }
            s += step1;
        }
        // Out of steps right at an edge: it is there.
        if (!hit && s < far && m < .12 && kind > .5) hit = true;
        if (!hit && d.y > -.02) c = sorcererDusk(d, t, a, sun);
        float3 mist = mix(float3(.45, .215, .215), float3(.10, .15, .28), smoothstep(-.05, .30, max(d.y, 0.))) + float3(1., .42, .12) * pow(max(dot(d, sun), 0.), 6.) * .30;
        if (hit) {
            float3 p = o + d * s, f0; float e = .028 + s * a, k0;
            const float2 k = float2(1, -1);
            float3 n = normalize(k.xyy * sorcererIsle(p + k.xyy * e, t, seed, k0, f0) + k.yyx * sorcererIsle(p + k.yyx * e, t, seed, k0, f0) + k.yxy * sorcererIsle(p + k.yxy * e, t, seed, k0, f0) + k.xxx * sorcererIsle(p + k.xxx * e, t, seed, k0, f0));
            float dif = saturate(dot(n, sun)), rim = pow(saturate(1 + dot(n, d)), 3.), up = n.y * .5 + .5, grain = noise2(float2(p.x + p.z, p.y * 2.) * 3.7);
            float3 base = mix(float3(.13, .10, .10), float3(.33, .22, .17), noise2(float2(p.y * 4.2 + grain, (p.x - p.z) * .5))) * (.6 + .8 * grain);
            if (kind < 1.5) base = mix(base, float3(.10, .16, .055) * (.6 + .8 * noise2(p.xz * 9.)), smoothstep(.45, .8, n.y + (grain - .5) * .5));
            else if (kind < 2.5) base = mix(float3(.045, .085, .035), float3(.17, .19, .06), noise3(p * 5.)) + float3(.25, .16, .04) * pow(saturate(dot(d, sun)), 3.) * .5;
            else if (kind < 3.5) base = float3(.26, .22, .19) * (.7 + .5 * grain); else if (kind < 4.5) base = float3(.20, .075, .055); else if (kind < 5.5) base = float3(.10, .065, .045); else base = float3(.36, .30, .26) * (.6 + .7 * grain);
            c = base * (float3(1.5, .72, .34) * dif * 1.6 + float3(.20, .30, .50) * up * .95 + float3(.55, .24, .17) * (1 - up) * .6) + float3(1., .50, .22) * rim * (kind < 2.5 ? .10 : .22) * (.3 + saturate(dot(d, sun)));
            // Small cracks in the rock, and gaps between the leaves.
            float bits = noise3(p * (kind == 2 ? 19. : 11.)), near1 = smoothstep(.10, .02, s * a); c *= mix(1., kind == 2 ? .45 + 1.1 * bits : .62 + .75 * bits, near1);
            if (kind == 3) { float2 g = float2(atan2(n.x, n.z) * 3., p.y * 2.6); float2 q = abs(fract(g) - .5); if (hash2(floor(g) + 7.) > .62 && q.x < .16 && q.y < .25) c = float3(1.7, .95, .36); }
            c = mix(mist, c, exp(-s * .021));
        }
        c = mix(c, mix(mist, float3(.88, .80, .86), .62), (1 - exp(-water)) * .92 * exp(-s0 * .02));
        // The clouds below have no surface: they get thicker, and their edges are torn into threads.
        float low = d.y < 0 ? (-4.6 - o.y) / d.y : 1e5, end = min(ts, hit ? s : 420.);
        if (low < end) {
            low = max(low, s0 + .05); float left = 1; float3 sum = float3(0); const int many = 25;
            float beat = floor(t / 5.), fl = hash1(beat + seed * 9.); float2 fc = (hash22(float2(beat, seed * 50.)) - float2(.5, -.3)) * float2(50, 60) + float2(0, o.z);
            float ft = fract(t / 5.) * 5., flash = step(.45, fl) * exp(-ft * 5.) * (.6 + .4 * sin(ft * 60.));
            float ratio = pow(max(ts, low * 1.01) / low, 1. / float(many)), e = low, shift = fract(52.9829189 * fract(dot(floor(float2(atan2(d.x, d.z), d.y) / a), float2(.06711056, .00583715))));
            for (int i = 0; i < many && left > .02; i++) {
                float next = e * ratio, de = next - e, at = e + de * shift; e = next; if (at > end) break;
                float3 v = o + d * at; float top = sorcererPuff(v.xz, t), over = v.y - top;
                if (over > 1.5) continue;
                float px = at * a, soft = max(.55, -d.y * de * 1.2);
                // Torn by a finer wind.
                float3 w3 = v * float3(.95, 1.25, .95) + float3(t * .16, -t * .05, 0); float seen = px / max(-d.y, .02);
                // What is smaller than a pixel would only be noise.
                float k1 = smoothstep(.75, .25, seen), k2 = smoothstep(.28, .09, seen), k3 = smoothstep(.10, .03, seen);
                float tear = (k1 > 0 ? mix(.5, noise3(w3), k1) : .5) * .6 + (k2 > 0 ? mix(.5, noise3(w3 * 2.7 + 9.), k2) : .5) * .28 + (k3 > 0 ? mix(.5, noise3(w3 * 6.6), k3) : .5) * .16;
                float dens = saturate((-over + (tear - .56) * 2.6) / soft); if (dens <= 0) continue;
                float take = 1 - exp(-dens * de * .95 * (1 + 2. * saturate(-over * .45))); take *= left; if (take < .004) continue;
                float toSun = sorcererPuff(v.xz + sun.xz * 1.3, t), deep = saturate(-over * .45), high = saturate((v.y + 9.) / 3.4);
                float lit = saturate(.52 + (top - toSun) * .62 + (tear - .5) * .9 - deep * .55);
                float3 cl = mix(float3(.125, .105, .205), float3(1.10, .63, .47), lit * (.4 + .6 * lit)) * (.42 + .72 * high);
                cl += float3(1., .50, .24) * pow(saturate(dot(d, sun)), 5.) * (1 - dens) * .55;
                cl += float3(.45, .55, 1.) * flash * exp(-length(v.xz - fc) * .13) * (.5 + tear) * 1.6;
                sum += mix(mist, cl, exp(-at * .014)) * take; left -= take;
            }
            if (!hit && d.y < -.02) c = mix(mist, float3(.15, .11, .20), exp(-min(ts, 400.) * .014));
            c = sum + c * left;
        }
        return c;
    }

    // ---------------------------------------------------------------- 2: stones in a still sea, under the turning sky
    float3 sorcererNight(float3 d, float t, float a, float trails) {
        float y = max(d.y, 0.);
        float3 c = mix(float3(.040, .125, .165), float3(.007, .013, .045), smoothstep(0., .42, y)) + float3(.10, .13, .10) * exp(-y * 16.);
        // As a camera sees the stars in one hour: arcs around one point.
        const float3 pole = normalize(float3(.10, .40, 1.));
        const float3 pr = normalize(cross(pole, float3(0, 1, 0))), pu = cross(pr, pole);
        float rho = acos(clamp(dot(d, pole), -1., 1.)), psi = atan2(dot(d, pu), dot(d, pr)) / 6.2831853 + .5;
        if (trails > 0) for (int i = 0; i < 2; i++) {
            float size = max(i == 0 ? .0042 : .0085, a * 3.2), n = floor(rho / size), f = fract(rho / size) - .5;
            float h = hash2(float2(n, 3. + float(i) * 9.)), parts = 3. + floor(h * 5.);
            float g = (psi + t * .0022 + h * 7.) * parts, id = fmod(floor(g), parts), u = fract(g), h2 = hash2(float2(n * 1.3, id + 40. * float(i)));
            float len = .22 + .6 * h2, arc = smoothstep(0., .02, u) * smoothstep(len, len * .55, u) * step(.42, fract(h2 * 7.));
            float w = clamp(a / size, .10, .5) * (.7 + fract(h2 * 31.));
            float b = pow(fract(h2 * 13.), 3.) * 1.3 + .12;
            float3 tint = mix(float3(1., .62, .36), float3(.55, .74, 1.), fract(h2 * 23.));
            c += trails * tint * arc * b * smoothstep(w, w * .3, abs(f)) * smoothstep(.0, .12, d.y) * (i == 0 ? .75 : 1.);
        }
        // Green curtains of light.
        float2 q = float2(d.x / (d.z + 1.35), d.y);
        for (int i = 0; i < 2; i++) {
            float x = q.x * 5. + float(i) * 3.3, wave = noise2(float2(x * .8 + t * .035, float(i) * 7.)) * .34 + noise2(float2(x * 2.6 - t * .05, 4.)) * .07;
            float low = -.02 + wave * .85, up = q.y - low;
            float rays = .35 + .9 * noise2(float2(x * 16. + noise2(float2(x * 3., t * .12)) * 3., t * .14 + float(i) * 5.)) * noise2(float2(x * 3.1 - t * .1, 9.));
            float g = smoothstep(-.012, .03, up) * exp(-max(up, 0.) * 5.2) * rays * smoothstep(.1, .55, noise2(float2(x * .7 - t * .02, 20. + float(i))));
            c += mix(float3(.10, .95, .52), float3(.42, .20, .85), smoothstep(.03, .36, up)) * g * .55;
        }
        // Something falls from the sky.
        float beat = floor(t / 6.5), k = fract(t / 6.5) * 6.5; float2 from = (hash22(float2(beat, 5.)) - float2(.5, .0)) * float2(1.6, .35) + float2(0, .22), go = normalize(float2(hash1(beat) - .5, -.35));
        float2 e = q - from - go * k * .55; float al = dot(e, go);
        c += float3(.8, .95, 1.) * smoothstep(1.1, .7, k) * smoothstep(-.26, 0., al) * step(al, 0.) * smoothstep(a * 1.6, a * .3, abs(e.x * go.y - e.y * go.x)) * 1.6;
        return c;
    }
    // Hexagonal pillars on a grid. Returns how far, how high, and which.
    float4 sorcererStones(float3 o, float3 d, float s0, float far, float seed, int most, thread float3 &nor) {
        const float C = 1.42;
        float3 p = o + d * s0;
        float2 cell = floor(p.xz / C), way = float2(d.x < 0 ? -1 : 1, d.z < 0 ? -1 : 1), inv = 1 / max(abs(d.xz), 1e-5);
        float2 next = s0 + ((cell + max(way, 0.)) * C - p.xz) * way * inv;
        for (int i = 0; i < most; i++) {
            float2 h = hash22(cell + seed * 67.);
            float2 mid = (cell + .5 + float2(0, .25 * (fmod(abs(cell.x), 2.) < .5 ? 1. : -1.))) * C;
            float gap = abs(mid.x) - 3.9;
            // They grow in groups, high in the middle, broken off at different heights.
            float group = noise2(cell * .19 + seed * 31. + 5.), tall = -3.2 + smoothstep(.36, .82, group) * min(4.5 + gap * .55, 13.) + (h.y - .5) * 1.5;
            if (gap > 0 && tall > -1.45) {
                float R = .69;
                float3 q = o - float3(mid.x, 0, mid.y);
                float in = -1e5, out = 1e5; float3 n = float3(0);
                for (int k = 0; k < 3; k++) {
                    float g = float(k) * 1.0471976; float2 m = float2(cos(g), sin(g));
                    float dn = dot(d.xz, m), on = dot(q.xz, m), v = 1 / (abs(dn) < 1e-5 ? 1e-5 : dn), s = v < 0 ? -1 : 1;
                    float lo = (-R * s - on) * v, hi = (R * s - on) * v;
                    if (lo > in) { in = lo; n = float3(-m.x * s, 0, -m.y * s); }
                    out = min(out, hi);
                }
                if (d.y < 0) { float lo = (tall - o.y) / d.y; if (lo > in) { in = lo; n = float3(0, 1, 0); } } else if (d.y > 1e-5) out = min(out, (tall - o.y) / d.y); else if (o.y > tall) in = 1e6;
                if (in < out && in > s0 && in < far) { nor = n; return float4(in, tall, cell); }
            }
            float edge = min(next.x, next.y);
            if (edge > far) break;
            if (next.x < next.y) { next.x += C * inv.x; cell.x += way.x; } else { next.y += C * inv.y; cell.y += way.y; }
        }
        return float4(far, 0, 0, 0);
    }
    float3 sorcererStoneColor(float3 p, float3 d, float4 s, float3 n, float t, float a) {
        float px = s.x * a, h = hash2(s.zw + 3.);
        float rough = noise2(float2(p.x + p.z, p.y * .6) * 5.) * .5 + noise2(float2((p.x - p.z) * 13., p.y * 1.7)) * .5;
        float fineS = smoothstep(.10, .02, px), chip = hash2(floor(float2((p.x + p.z) * 3.1, p.y * 2.3) + h * 9.)); float3 r = reflect(d, normalize(n + (rough - .5) * .035 + (chip - .5) * .012));
        float grain = mix(.5, noise2(float2((p.x + p.z) * 41., p.y * 6.)) * .6 + noise2(float2((p.x - p.z) * 90., p.y * 31.)) * .4, fineS); rough = mix(rough, grain, .45);
        float3 c = float3(.022, .034, .044) * (.5 + rough) + sorcererNight(float3(r.x, abs(r.y) + .02, r.z), t, a * 3., 0.) * (.45 + 1.3 * pow(saturate(1 + dot(d, n)), 3.));
        c += float3(.05, .30, .23) * saturate(n.y) * .8 * (.5 + rough) + float3(.03, .10, .12) * saturate(n.z * -.5 + .5) * (.3 + rough) * .55;
        // Wet at the foot, and light where it meets the sea.
        c += float3(.02, .16, .14) * exp(-(p.y + 1.55) * 2.2);
        // Joints, where the stone broke straight.
        float j = p.y / (.8 + h * .7) + h * 7., cut = abs(fract(j) - .5);
        if (n.y < .5) c *= 1 - .65 * smoothstep(.47, .5, cut) * smoothstep(.2, .03, px);
        // Fire shines in a few of them.
        if (h > .70 && n.y < .5) {
            float2 q = turn(.7 + h * 3.) * float2(p.y * 1.5 + h * 50., (p.x + p.z) * 2.4); q += (float2(noise2(q * 2.7 + 5.), noise2(q * 2.7 + 45.)) - .5) * .75 + (float2(noise2(q * 9.), noise2(q * 9. + 31.)) - .5) * .16; float v = noise2(q), g = length(float2(noise2(q + float2(.05, 0)) - v, noise2(q + float2(0, .05)) - v)) * 20., e = abs(v - .5) / max(g, .25), line = smoothstep(.055 + px * 1.5, .0, e);
            c += float3(1.5, .52, .11) * (line * 1.3 * smoothstep(.25, .6, noise2(q * 1.3 + 70.)) + exp(-e * 11.) * .16) * (.35 + .65 * noise2(float2(p.y * .9 - t * .5, h * 90.))) * smoothstep(2.4, -1.4, p.y - s.y + 1.2) * 1.3;
        }
        return c;
    }
    float3 sorcererStill(float3 o, float3 d, float s0, float t, float a, float seed) {
        const float sea = -1.55;
        float3 fog = float3(.050, .135, .165), n;
        float ts = d.y < 0 ? (sea - o.y) / d.y : 1e5, far = min(ts, 70.);
        float4 s = sorcererStones(o, d, s0, far, seed, 74, n);
        if (s.x < far) return mix(fog, sorcererStoneColor(o + d * s.x, d, s, n, t, a), exp(-s.x * .040));
        if (ts > 400.) return sorcererNight(d, t, a, 1.);
        // The sea: slow long waves and small ones, calmer far away.
        float3 p = o + d * ts; float px = ts * a / -d.y, fade = 1 / (1 + ts * .09);
        float2 w = p.xz;
        float2 e = float2(noise2(w * 1.1 + t * .16) - noise2(w * 1.1 + float2(3.1, 7.7) - t * .13), noise2(w * float2(.9, 2.3) + t * .2 + 11.) - noise2(w * float2(1., 2.1) - t * .17 + 31.));
        e += (float2(noise2(w * 6. + t * .8), noise2(w * 6. - t * .7 + 9.)) - .5) * .5 * smoothstep(.3, .03, px);
        // Rings from drops.
        float2 rc = floor(w / 3.), rh = hash22(rc + seed * 9.); float rt = fract(t * .13 + rh.x) * 7.6, rd = length(w - (rc + .3 + .4 * rh) * 3.);
        e += (w - (rc + .5) * 3.) * sin((rd - rt * .32) * 30.) * exp(-abs(rd - rt * .32) * 11.) * exp(-rt * .6) * .5 * smoothstep(.12, .02, px);
        float3 m = normalize(float3(e.x * .036 * fade, 1, e.y * .060 * fade)), r = reflect(d, m); r.y = abs(r.y) + .002;
        float3 c; float4 s2 = sorcererStones(p, r, .02, 60., seed, 44, n);
        c = s2.x < 60. ? mix(fog, sorcererStoneColor(p + r * s2.x, r, s2, n, t, a * 2.), exp(-(s2.x + ts) * .040)) : sorcererNight(r, t, a * 1.5, .22);
        float fres = .45 + .55 * pow(1 - saturate(-d.y), 4.);
        c = c * fres + float3(.002, .010, .014);
        c = mix(fog + float3(.09, .12, .10) * smoothstep(20., 200., ts), c, exp(-max(ts - 12., 0.) * .010));
        return c;
    }
    float3 sorcererMirror(float3 o, float3 d, float s0, float t, float a, float seed) {
        const float sea = -1.55;
        float3 far1 = sorcererStill(o, d, s0, t, a, seed);
        if (d.z < .02) return far1;
        // Small fires drift on the water.
        for (int i = 0; i < 15; i++) {
            float z = (floor((o.z + s0 * d.z) / 2.3) + 15. - float(i)) * 2.3, tt = (z - o.z) / d.z;
            if (tt < max(s0, .6)) continue;
            float2 w = (o + d * tt).xy; float n = floor(w.x / 2.4), h = hash2(float2(n, z * .9 + seed * 60.)); if (h < .56) continue;
            float x = w.x - (n + .3 + .4 * fract(h * 17.)) * 2.4 - .2 * sin(t * .13 + h * 60.); if (abs(w.x - x) < 1.1) continue;
            float y = w.y - sea - .06 - .02 * sin(t * .9 + h * 40.), fog = exp(-tt * .030) * smoothstep(.6, 3., tt);
            float bowl = smoothstep(.085 + a * tt, .085 - a * tt, length(float2(x, y * 1.6 + .015))) * step(y, .0);
            far1 = mix(far1, float3(.55, .20, .06) * (1.1 + 6. * y), bowl * fog * step(-.06, y));
            if (y > -.08) far1 += sorcererFlame(float2(x, y), .15, t, h) * fog;
            else { float wob = x + (noise2(float2(y * 26., t * 1.2 + h * 30.)) - .5) * .16 * saturate(-y * 5.); far1 += float3(1., .42, .11) * exp(-wob * wob * 420.) * exp(y * 2.6) * .75 * (.4 + .9 * noise2(float2(y * 34. + t, h * 30.))) * fog; }
        }
        return far1;
    }

    // ---------------------------------------------------------------- 3: a forest as high as towers
    // Trunks as wide as houses. Returns how far, and the middle, width and number of the one that was hit; no width if none.
    float sorcererTrunks(float3 o, float3 d, float s0, float T, float seed, int most, thread float2 &mid, thread float &R, thread float &id) {
        const float C = 6.4, ground = -2.0; float3 q = o + d * s0;
        float2 cell = floor(q.xz / C), way = float2(d.x < 0 ? -1 : 1, d.z < 0 ? -1 : 1), inv = 1 / max(abs(d.xz), 1e-5), next = s0 + ((cell + max(way, 0.)) * C - q.xz) * way * inv;
        float hit = T; id = 0; mid = float2(0); R = 0;
        for (int i = 0; i < most; i++) {
            float2 h = hash22(cell + seed * 59.), m = (cell + .5) * C + (h - .5) * 1.8;
            float r0 = .55 + .95 * h.x;
            if (abs(m.x) - r0 * 1.5 > 2.9 && fract(h.y * 19.) > .16) {
                // Wider at the foot: once more with the width at the height that was hit.
                float2 e = o.xz - m; float A = dot(d.xz, d.xz), B = dot(e, d.xz), wide = r0, th = -1;
                for (int k = 0; k < 3; k++) {
                    float disc = B * B - A * (dot(e, e) - wide * wide);
                    if (disc < 0) { th = -1; break; }
                    th = (-B - sqrt(disc)) / A;
                    wide = r0 * (1 + .85 * exp(-max(o.y + d.y * th - ground, 0.) * .85));
                }
                if (th > s0 && th < hit) { hit = th; mid = m; R = wide; id = h.x + h.y; break; }
            }
            float edge = min(next.x, next.y);
            if (edge > hit) break;
            if (next.x < next.y) { next.x += C * inv.x; cell.x += way.x; } else { next.y += C * inv.y; cell.y += way.y; }
        }
        return hit;
    }
    float3 sorcererMist(float3 d, float t, thread float3 &sun, thread float &s) {
        sun = normalize(float3(.34, .92, 1.));
        s = max(dot(d, sun), 0.); float ahead = saturate(d.z);
        float3 mist = mix(float3(.024, .080, .092), float3(.36, .36, .19), pow(s, 4.) * .9 + .30 * pow(ahead, 5.)) * (.50 + .7 * smoothstep(-.35, .55, d.y));
        // Shafts of light through the leaves.
        float3 sr = normalize(cross(sun, float3(0, 1, 0))), su = cross(sr, sun);
        float ang = atan2(dot(d, su), dot(d, sr));
        float shaft = pow(noise2(float2(cos(ang), sin(ang)) * 9. + t * .03) * noise2(float2(cos(ang), sin(ang)) * 23. - t * .05) * 1.5, 1.4);
        mist += float3(1., .86, .42) * shaft * pow(s, 3.) * 1.1 * smoothstep(-.35, .2, d.y);
        return mist;
    }
    float3 sorcererForest(float3 o, float3 d, float s0, float t, float a, float seed) {
        const float ground = -2.0;
        float3 sun; float s; float3 mist = sorcererMist(d, t, sun, s);
        float T = d.y < 0 ? min((ground - o.y) / d.y, 90.) : 90.;
        float3 c = mist; float2 mid; float R, id; float hit = sorcererTrunks(o, d, s0, T, seed, 24, mid, R, id);
        float3 p = o + d * hit; float px = hit * a;
        if (R > 0) {
            float2 e = (p.xz - mid) / R; float th = atan2(e.y, e.x), high = p.y - ground;
            float fine = smoothstep(.10, .015, px);
            // Bark in long torn ridges that wind up.
            float g = th * 9. + high * .22 + noise2(float2(th * 3., high * .5 + id * 30.)) * 3.4;
            float ridge = abs(fract(g / 3.1416) - .5) * 2.; ridge = mix(.5, ridge, .4 + .6 * fine);
            float grit = noise2(float2(th * 26., high * 3.3)) * .6 + noise2(float2(th * 60., high * 9.)) * .4;
            float3 n = normalize(float3(e.x, 0, e.y) + float3(-e.y, 0, e.x) * (ridge - .5) * .9);
            float3 bark = float3(.115, .078, .048) * (.35 + .95 * ridge) * (.6 + .8 * mix(.5, grit, fine));
            float moss = smoothstep(.42, .70, noise2(float2(th * 2.6 + 3., high * .42 + id * 9.)) + .35 * exp(-high * .5) + .12 * n.x);
            bark = mix(bark, float3(.060, .125, .030) * (.6 + 1.1 * grit), moss * .85);
            float rim = pow(saturate(1 + dot(d, float3(e.x, 0, e.y))), 2.2);
            c = bark * (float3(.24, .42, .40) * (.5 + .5 * n.y + .4 * exp(-high * .15)) + float3(1.6, 1.35, .62) * saturate(dot(n, sun)) * 1.1) + float3(.75, .80, .36) * rim * (.05 + .38 * pow(s, 2.)) * (.3 + ridge);
            // Shelves of small lights that grow on some of them.
            float2 sh = float2(th * 3.8, high * 1.7), si = floor(sh); float hh = hash2(si + id * 77.);
            if (hh > .86) { float2 k = fract(sh) - float2(.5, .4); float cap = smoothstep(.02, -.02, max(length(k * float2(1., 2.1)) - .36, -k.y - .05)); c += float3(.16, .85, .72) * cap * (.45 + .3 * sin(t * .8 + hh * 90.)) * (.4 + k.y * 2.5) + float3(.05, .30, .26) * exp(-dot(k, k) * 9.) * .5; }
        } else if (T < 89.) {
            float fine = smoothstep(.09, .02, px / -d.y), big = noise2(p.xz * .21 + 9.), n1 = fbm2(p.xz * .8), n2 = noise2(p.xz * 5.3), n3 = noise2(turn(.6) * p.xz * 19.), n4 = noise2(turn(1.1) * p.xz * 43.);
            float height = big * .8 + n1 * .5 + (n2 - .5) * .10 * fine;
            // Moss, and what fell from the trees.
            float3 soil = mix(float3(.050, .036, .022), float3(.044, .060, .030), smoothstep(.50, .66, height)) * (.45 + .9 * n2 + mix(.4, n3 * .8 + n4 * .5, fine));
            float slope = noise2((p.xz + sun.xz * .10) * 5.3) - n2; soil *= 1 - slope * 1.4 * fine;
            float spot = smoothstep(.50, .80, noise2(p.xz * .38 + float2(t * .02, 40.)));
            soil *= float3(.75, 1., .95) + float3(2.5, 1.95, 1.05) * spot;
            // Still water between.
            float wet = smoothstep(.60, .565, height);
            float2 e = float2(noise2(p.xz * 2.1 + t * .12), noise2(p.xz * 2.1 + 30. - t * .10)) - .5; float rd = length(fract(p.xz / 2.6) - .5) * 2.6, rh = hash2(floor(p.xz / 2.6)), rt = fract(t * .16 + rh);
            float ring = sin((rd - rt * 1.4) * 34.) * exp(-abs(rd - rt * 1.4) * 14.) * (1 - rt);
            float3 r = normalize(float3(d.x + e.x * .035 + ring * .02, -d.y, d.z + e.y * .035)), sun2; float s2; float3 sky = sorcererMist(r, t, sun2, s2) * 1.25;
            float2 m2; float R2, id2; float h2 = sorcererTrunks(p, r, .02, 50., seed, 12, m2, R2, id2); if (R2 > 0) sky = mix(sky, float3(.012, .020, .014), exp(-h2 * .050));
            float fres = .22 + .78 * pow(1 - saturate(-d.y), 3.);
            c = mix(soil, float3(.006, .012, .010) + sky * fres, wet) * (1 - .55 * smoothstep(.05, .0, abs(height - .615)));
        }
        // Low fog that moves.
        float low = fbm2(float2(atan2(d.x, d.z) * 3. + t * .015, d.y * 6.)) * .8 + .4;
        c = mix(mist, c, exp(-hit * .030 * mix(1.5, .75, smoothstep(-1.5, 5., p.y)) * (.55 + low * .55)));
        // Roof of leaves.
        float leaf = d.y > .1 ? fbm2(d.xz / d.y * 2.2 + float2(0, o.z * .06)) : 0;
        c = mix(c, c * float3(.10, .20, .10), smoothstep(.42, .62, leaf) * smoothstep(.22, .75, d.y));
        // Seeds of light that drift.
        if (d.z > .02) for (int i = 0; i < 16; i++) {
            float z = (floor((o.z + s0 * d.z) / 1.7) + 16. - float(i)) * 1.7, tt = (z - o.z) / d.z;
            if (tt > hit || tt < max(s0, .3)) continue;
            float2 w = (o + d * tt).xy, g = w / 1.5, n = floor(g), h = hash22(n + float2(z * 2.3, seed * 41.));
            if (h.x < .50) continue;
            float2 e = w - (n + .3 + .4 * float2(h.y, fract(h.x * 9.))) * 1.5 - .22 * float2(sin(t * .37 + h.y * 40.), cos(t * .29 + h.x * 70.));
            float size = .018 + .02 * h.y, l = length(e), wink = .5 + .5 * sin(t * (.6 + h.y) + h.x * 200.);
            c += mix(float3(1., .82, .30), float3(.40, 1., .62), step(.8, h.y)) * wink * (smoothstep(size + tt * a, size * .3, l) * 1.6 + .10 * exp(-l * 7.)) * exp(-tt * .05) * smoothstep(.3, 2., tt);
        }
        // Vines hang from trunk to trunk, with small flowers that shine.
        if (d.z > .02) for (int i = 0; i < 7; i++) {
            float z = (floor((o.z + s0 * d.z) / 4.6) + 7. - float(i)) * 4.6, tt = (z - o.z) / d.z;
            if (tt > hit + .5 || tt < max(s0, .5)) continue;
            float2 w = (o + d * tt).xy; float n = floor(w.x / 5.2 + hash1(z)), h = hash2(float2(n, z * .7 + seed * 40.)), x = (fract(w.x / 5.2 + hash1(z)) - .5) * 5.2, fog = exp(-tt * .034);
            for (int k = 0; k < 2; k++) {
                // Both ends are held where the next one begins, so none hangs in the air.
                float f = x / 5.2 + .5, h0 = hash2(float2(n * 1.7 + 40. * float(k), z * .7 + seed * 40.)), h1 = hash2(float2((n + 1) * 1.7 + 40. * float(k), z * .7 + seed * 40.)), sag = 2.2 + 2.2 * fract(h * (7. + 6. * float(k)));
                float y = mix(h0, h1, f) * 2.6 + 5.4 - sag * 4. * f * (1 - f) + .05 * sin(x * 3.1 + h * 50.) * f * (1 - f) * 4. + .04 * sin(t * .4 + h * 20.);
                float slope = (h1 - h0) * .5 - sag * .77 * (1 - 2. * f), e = abs(w.y - y) / sqrt(1 + slope * slope), leaf = .012 + .010 * noise2(float2(x * 3., h * 90.));
                // Moss hangs from it in threads.
                float hx = x * 9. + h * 30., thread1 = hash2(float2(floor(hx), h * 70. + float(k))), down = y - w.y, long1 = .42 * thread1 * thread1 * thread1;
                float moss = smoothstep(.34, .10, abs(fract(hx) - .5) + .22 * saturate(down / max(long1, .01))) * step(0., down) * smoothstep(long1, long1 * .5, down) * smoothstep(.09, .02, a * tt * 2.);
                c = mix(c, mix(mist * .5, float3(.012, .024, .012), fog), max(smoothstep(leaf + a * tt, leaf - a * tt, e), moss * .75) * smoothstep(.5, 2.5, tt));
                float g = x / .62 + h * 5., q = (fract(g) - .5) * .62; if (hash2(float2(floor(g), h * 90.)) > .62) { float l = length(float2(q, w.y - y + .13)); c += float3(1., .60, .30) * (smoothstep(.045, .012, l) * .9 + .16 * exp(-l * 9.)) * fog * (.7 + .3 * sin(t * .7 + g * 3.)); }
            }
        }
        return c;
    }

    // ---------------------------------------------------------------- 4: a clock without end
    // How far from the edge of a wheel, less than 0 on it.
    float sorcererWheel(float2 p, float R, float teeth, float turned, float hole, float arms) {
        float r = length(p), th = atan2(p.y, p.x) + turned, deep = 6.2831853 * R / teeth * .30;
        float tooth = clamp((abs(fract(th * teeth / 6.2831853) - .5) - .25) * 6.2831853 / teeth * r * 2.6, -deep, deep);
        float d = r - R - tooth;
        d = max(d, hole - r);
        if (arms > 0) {
            float rim = R - deep - R * .15, hub = R * .24, g = 6.2831853 / arms, u = (fract(th / g) - .5) * g;
            // The gap between two arms, with round corners.
            float gap = max(max(r - rim, hub - r), -(abs(r * sin((abs(u) - g * .5))) - R * .065));
            d = max(d, -gap);
        }
        return d;
    }
    // One layer of wheels. x: distance, y: which metal, z: distance from the middle of the wheel, w: angle.
    float4 sorcererWork(float2 p, float k, float t, float seed) {
        float h = hash1(k + seed * 13. + 1.), way = fmod(k, 2.) < .5 ? 1. : -1.;
        // One large ring around the way.
        float R = 5.3 + h * .8, sp = way * t * (.05 + .05 * h), d = sorcererWheel(p, R, 60., sp, R - .75 - .3 * h, 0);
        float4 best = float4(d, h, length(p), atan2(p.y, p.x) + sp);
        // Wheels it drives, and everything around in a grid of others.
        float n = 3. + floor(h * 3.), g = 6.2831853 / n, th = atan2(p.y, p.x) + h * 9., u = (fract(th / g) - .5) * g, id = floor(th / g), r = length(p);
        float r2 = 2.2 + .8 * fract(h * 7.), teeth = floor(60. * r2 / R); float2 q = float2(cos(u), sin(u)) * r - float2(R + r2 + .10, 0);
        float sp2 = -sp * 60. / teeth + id;
        float d2 = sorcererWheel(q, r2, teeth, sp2, .22, 5.);
        if (d2 < best.x) best = float4(d2, fract(h * 3. + id * .37), length(q), atan2(q.y, q.x) + sp2);
        if (r > R + 2. * r2) {
            float2 cs = float2(7.4, 7.4), c = floor(p / cs), m = p - (c + .5) * cs; float hh = hash2(c + k * 7. + seed * 5.), r3 = 2.3 + 1.2 * hh, tt = floor(r3 * 11.), s3 = t * (.1 + .3 * hh) * (hh > .5 ? 1. : -1.);
            if (length((abs(c + .5) + .5) * cs) > R + 2. * r2 + 7.) { float d3 = sorcererWheel(m, r3, tt, s3, .3, 4. + floor(hh * 4.)); if (d3 < best.x) best = float4(d3, hh, length(m), atan2(m.y, m.x) + s3); }
        }
        return best;
    }
    float3 sorcererClock(float3 o, float3 d, float s0, float t, float a, float seed) {
        const float Z = 4.2;
        float3 lamp = float3(0, 0, 1);
        float s = max(dot(d, lamp), 0.);
        float3 fog = mix(float3(.016, .040, .056), float3(.60, .36, .14), pow(s, 26.) * .9) + float3(.022, .050, .066) * (1 - abs(d.y));
        float beat = fract(t * .5), tick = exp(-beat * 6.);
        // The wheels move as clocks do, a little at each beat.
        float run = floor(t * .5) + 1 - exp(-beat * 9.) * cos(beat * 26.); run = mix(t * .5, run, .8) * 2.;
        float3 c = fog; float dz = max(d.z, .02);
        float k0 = floor((o.z + s0 * d.z) / Z) + 1.;
        if (d.z < .02) return fog;
        for (int i = 0; i < 9; i++) {
            float k = k0 + float(i), tt = (k * Z - o.z) / dz;
            if (tt < s0) continue;
            if (tt > 60.) break;
            float kk = fmod(k, 97.);
            float2 p = (o + d * tt).xy; float px = tt * a / dz * 1.2;
            float4 w = sorcererWork(p, kk, run, seed);
            float near = smoothstep(.2, 1.8, tt), thick = .42;
            float2 p2 = p + d.xy / dz * thick;
            bool front = w.x < 0, side = false;
            if (!front && w.x < 3.) {
                // The thickness: the same shape further back.
                float4 b = sorcererWork(p2, kk, run, seed), b2 = sorcererWork(mix(p, p2, .5), kk, run, seed);
                side = b.x < 0 || b2.x < 0;
                if (side) w = b.x < 0 ? b : b2;
            }
            if (!front && !side) continue;
            float3 metal = w.y < .45 ? float3(.72, .45, .17) : w.y < .75 ? float3(.42, .46, .50) : float3(.62, .29, .14);
            float edge = smoothstep(0., -.10, w.x), rough = noise2(float2(w.z * 60., w.w * 2.)) * .6 + noise2(p * 3. + kk) * .4;
            float lit;
            if (front) {
                // Turned metal shines in two wedges.
                float2 gl = float2(cos(w.w * 2. + kk - run * .1), 0); lit = .10 + .50 * pow(saturate(gl.x * .5 + .5), 5.) + .9 * (1 - edge) * smoothstep(-.10 - px, -.06, w.x);
                lit *= .55 + .75 * rough;
                float groove = abs(fract(w.z * 2.2) - .5); lit *= 1 - .35 * smoothstep(.44, .5, groove) * smoothstep(.2, .02, px);
            } else lit = .13 + .5 * exp(-length(p) * .16);
            float3 b = metal * lit * (.45 + .8 * float(front)) + metal * float3(1., .55, .22) * exp(-length(p) * .22) * (.45 + .4 * tick);
            // Rubies in the middle.
            if (front && w.z < .5) b += float3(1.2, .10, .10) * smoothstep(.34, .26, w.z) * (.5 + .6 * tick);
            // The layer in front keeps the light from it.
            b *= mix(.35, 1., smoothstep(0., 1.1, abs(sorcererWork(p + float2(.5, -.7), fmod(k + 96., 97.), run, seed).x)));
            c = mix(c, mix(fog, b, exp(-tt * .040)), near);
            break;
        }
        c += float3(1.5, 1.15, .62) * (pow(s, 420.) * .55 + pow(s, 60.) * .22);
        // Light falls through the wheels.
        float ang = atan2(d.y, d.x); float ray = noise2(float2(cos(ang + t * .06), sin(ang + t * .06)) * 4.) * noise2(float2(cos(ang - t * .04), sin(ang - t * .04)) * 9.);
        c += float3(1., .60, .22) * ray * pow(s, 9.) * .30 * smoothstep(1., .985, s) * (.8 + .4 * tick);
        return c;
    }

    float3 sorcererPlace(int which, float3 o, float3 d, float s0, float t, float a, float seed) {
        return which == 0 ? sorcererLibrary(o, d, s0, t, a, seed) : which == 1 ? sorcererIslands(o, d, s0, t, a, seed) : which == 2 ? sorcererMirror(o, d, s0, t, a, seed) : which == 3 ? sorcererForest(o, d, s0, t, a, seed) : sorcererClock(o, d, s0, t, a, seed);
    }
    """
}

extension SorcererArt {
    /// What is drawn over all screens.
    static let show = """
    constant float sorcererSpin = 1.55, sorcererTear = 4.3, sorcererRun = 5.5;
    constant float2 sorcererHits[3] = { float2(-210, 60), float2(190, -110), float2(-20, 175) };
    constant float sorcererWhen[3] = { .25, .80, 1.25 };

    // Each screen has strikes of its own, at its own places and moments. x, y: where from its middle, z: how much later.
    float3 sorcererStrike(int i, float screen) { float2 h = hash22(float2(screen * 7.3 + 1., float(i) * 5.1 + 2.)); return float3(sorcererHits[i] * 1.6 * (screen > 1.5 && screen < 3.5 ? float2(-1, 1) : float2(1)) + (h - .5) * float2(760, 380), .34 * hash1(screen * 1.7 + float(i) * 3.)); }

    // The start: where the point of fire is, how large the ring is, and the second edge that leaves the desktop.
    float sorcererTurned(float t) { float x = max(t - sorcererSpin, 0.); return 1.2 + 6.2831853 * (.42 * x + .30 * x * x + .22 * x * x * x); }
    float sorcererRim(float t, float reach) {
        float x = t - sorcererTear, y = max(t - sorcererRun, 0.) / 2.0;
        return 285. - 40. * smoothstep(-.35, 0., x) * step(x, 0.) + (x > 0 ? 75. * (1 - exp(-x * 5.) * cos(x * 11.)) - 40. * exp(-x * 9.) + 22. * x : 0.) + (reach + 700.) * y * y * (.35 + .65 * y);
    }
    float sorcererBehind(float t, float reach) { float y = max(t - 6.75, 0.) / 1.55; return (reach + 700.) * y * y * (.45 + .55 * y); }

    // ---- The walk-away
    constant float sorcererLeg = 40., sorcererWay1 = 46., sorcererHole = 3.35;
    float sorcererGone(float ph) { float x = ph / sorcererLeg; return sorcererWay1 * (x + .62 * sin(6.2831853 * x) / 6.2831853); }
    float2 sorcererSway(float t) { return float2(.42 * sin(t * .13) + .2 * sin(t * .31), .30 * sin(t * .17 + 1.) + .1 * sin(t * .41)); }
    float sorcererYaw(float t) { return .13 * sin(t * .071) + .05 * sin(t * .19); }
    float sorcererWide(constant World &u) { return max(1000., u.all.z * .385); }
    float sorcererOpen(float ph) { float x = ph - 23.; return x < 0 ? 0. : .30 * smoothstep(0., .8, x) + .70 * smoothstep(1.6, 4.2, x) + .035 * sin(x * 3.) * exp(-max(x - 4., 0.) * .5) * smoothstep(3., 4., x); }

    // light.a: how much of it is fire.
    float3 sorcererJourney(float2 p, constant World &u) {
        float wide = sorcererWide(u), t = u.time.z, a = 1 / wide;
        float leg = floor(t / sorcererLeg), ph = t - leg * sorcererLeg, gone = sorcererGone(ph);
        float3 d = sorcererWay((p - u.all.xy - u.all.zw * .5) / wide + float2(0, .02));
        d.xz = turn(-sorcererYaw(t)) * d.xz;
        float2 sway = sorcererSway(t);
        float3 o = float3(sway, gone);
        int which = int(leg) % 5;
        float seed = hash1(leg * .37 + 2.), next = hash1((leg + 1) * .37 + 2.);
        float open = sorcererOpen(ph) * sorcererHole, D = sorcererWay1 - gone;
        float3 c; float2 q = float2(1e4); float tp = 1e4;
        if (open > 0 && d.z > .001) { tp = D / d.z; q = (o + d * tp).xy; }
        float r = length(q);
        // The edge is torn, not cut.
        float torn = open * (1 + .05 * (noise2(q / max(r, 1e-4) * 6. + t * 2.) - .5));
        if (r < torn) c = sorcererPlace((which + 1) % 5, float3(sway, gone - sorcererWay1), d, tp, t, a, next);
        else c = sorcererPlace(which, o, d, 0., t, a, seed);
        if (open > 0 && r < open * 3.6 + 2.) {
            float hot = smoothstep(0., .5, ph - 23.);
            c += sorcererFire(q, max(open, .05), 2.3, t, max(tp * a / max(d.z, .3), .004), 1., 3.) * hot * smoothstep(0., 2.2, D);
        }
        if (open > 0) c += float3(1., .38, .09) * .16 * exp(-max(r - open, 0.) * .55) * smoothstep(0., 3., D);
        // Going through it is felt.
        c *= 1 + .55 * exp(-D * 1.6) + .55 * exp(-gone * 1.6);
        return c;
    }

    // From black glass to the fire in front of it: the place behind a flat portal over the desktop.
    float3 sorcererGlimpse(float2 q, int which, float focal, float ahead, float t, float seed) {
        float3 d = sorcererWay(q / focal);
        return sorcererPlace(which, float3(.5 * sin(t * .5), .35 + .25 * sin(t * .37), ahead), d, 0., t, 1 / focal, seed);
    }

    // Very bright light keeps its color and its shape, instead of all turning white.
    float3 sorcererSoft(float3 c) { float m = max(c.r, max(c.g, c.b)); return m <= .6 ? c : c * (.6 + .75 * (1 - exp(-(m - .6) / 1.3))) / m; }
    float4 sorcererEnter(float2 p, constant World &u) {
        float t = u.time.x, reach = u.origin.z;
        float quake = exp(-max(t - sorcererTear, 0.) * 5.) * step(sorcererTear, t) * 13. + exp(-abs(t - sorcererRun - .15) * 5.) * 8.;
        p += quake * float2(sin(t * 91.), cos(t * 73.));
        float2 q = p - u.origin.xy; float r = length(q);
        float R = sorcererRim(t, reach), R2 = sorcererBehind(t, reach);
        float3 c = float3(0);
        float dark = .45 * smoothstep(0., .4, t) + .55 * smoothstep(1.3, 3.3, t);
        float smoke = fbm2(p / 330. + float2(t * .10, -t * .16)), fine = fbm2(p / 95. + smoke * 2. - float2(0, t * .3)); smoke = smoke * smoke * (.5 + fine) * 1.7;
        // Each screen has strikes of its own.
        bool home = u.count.z == 0 || length(u.frame.xy + u.frame.zw * .5 - u.origin.xy) < 5.;
        for (int i = 0; i < 3; i++) {
            float x = t - sorcererWhen[i] - (u.count.z == 0 ? 0. : sorcererStrike(i, float(u.count.z)).z); if (x < 0 || x > 1.6) continue;
            float2 e = home ? q - sorcererHits[i] * (u.count.z == 0 ? 1. : 1.6) : p - u.frame.xy - u.frame.zw * float2(.5, .55) - sorcererStrike(i, float(u.count.z)).xy; float l = length(e), I = exp(-x * 4.2) * (.75 + .25 * sin(x * 110.));
            c += float3(1., .56, .24) * I * smoke * 1.5 / (1 + l * l / 34000.) + float3(1.8, 1.5, 1.1) * exp(-x * 13.) * (exp(-l / 26.) + .5 * exp(-abs(e.y - e.x * .3) / 3.) * exp(-l / 150.));
        }
        float spin = smoothstep(sorcererSpin, sorcererTear, t);
        if (t > sorcererSpin && t < 7.2) {
            // The large plate, over all screens, drawn by the same turning.
            float big = max(reach * .88, 900.), fade = smoothstep(1.6, 1.8, t) * (1 - smoothstep(5.7, 6.7, t));
            if (fade > 0 && r > R * .9) {
                float2 g = q / big; float th = atan2(q.y, q.x) / 6.2831853 + .5;
                float front = (t - 1.65) / 2.1 - fract(th * 3. + r / big * .6) * .85, drawn = smoothstep(0., .02, front) * (1 + 5. * exp(-max(front, 0.) * 22.));
                float line = sorcererLines(turn(t * .035) * g, .31, 1.15 / big), near = sorcererLines(turn(-t * .06) * g * 3.1, .77, 3.1 * 1.05 / big);
                float beat = 1 + 2.4 * exp(-max(t - sorcererTear, 0.) * 3.) * step(sorcererTear, t);
                c += float3(1., .47, .13) * (line * .95 + near * .9) * drawn * fade * (.36 + .8 * smoke) * beat;
            }
            c += float3(1., .40, .10) * smoke * spin * (.62 * exp(-abs(r - R) / 330.) + .24 * exp(-r / 1500.)) * (1 - smoothstep(6., 7., t));
        }
        float alpha = dark;
        // The place behind.
        float tear = smoothstep(sorcererTear, sorcererTear + .42, t);
        if (tear > 0) {
            float2 dir = q / max(r, 1e-3);
            float rag = noise2(dir * 4. + 3.) * .55 + noise2(dir * 13.) * .3 + noise2(dir * 37.) * .15;
            float in = R * saturate(tear * 1.75 - rag * (1 - tear) * 1.4) * (1 + (rag - .5) * .02);
            if (r < in && r > R2 * .97) {
                float x = t - sorcererTear;
                float3 far = sorcererGlimpse(q, 1, max(820., min(reach * .55, 1900.)), 3. + 5.5 * x + 1.1 * x * x, 40. + t, .37);
                c = far * (1 + .9 * exp(-x * 4.));
                c += float3(1., .45, .12) * exp(-(in - r) / 40.) * .55;
                alpha = 1;
            } else if (r < R && t < 5.4) c += float3(1.7, 1.2, .7) * exp(-abs(r - in) / 7.) * tear * (1 - tear) * 4.;
        }
        // The point of fire, and what it has drawn so far.
        if (t > sorcererSpin) {
            float head = sorcererTurned(t), th = atan2(q.y, q.x), back = head - th; back -= 6.2831853 * floor(back / 6.2831853);
            float speed = (sorcererTurned(t) - sorcererTurned(t - .02)) / .02, late = back / max(speed, .5);
            bool was = head - 1.2 > back || t > sorcererTear;
            float hot = was ? mix(exp(-late * 2.4), 1., smoothstep(3.4, 4.3, t)) : 0.;
            float reach1 = t < sorcererRun ? mix(260., 760., spin) : 900.;
            if (hot > .01) c += sorcererFire(q, R, reach1, t, .95, 1., 1.) * hot * mix(1., 1.35, spin);
            float2 e = q - R * float2(cos(head), sin(head)); float l = length(e);
            c += (float3(2.4, 2.1, 1.6) * exp(-l / 7.) + float3(1., .5, .16) * exp(-l / 60.) * .8) * (1 - smoothstep(3.9, 4.4, t));
            if (r < R * .96 && tear <= 0) c *= 1 - .4 * spin;
        }
        c += float3(1.5, .95, .45) * exp(-max(t - sorcererTear, 0.) * 9.) * step(sorcererTear, t) * (.12 + .75 * exp(-r / 420.)) * (.45 + 1.1 * smoke);
        if (R2 > 0) {
            if (r < R2) { alpha = 0; c = float3(0); }
            c += sorcererFire(q, R2, min(R2 * .6 + 30., 800.), t, .95, -1., 7.);
        }
        return float4(sorcererSoft(c), alpha);
    }

    // Something thrown goes in at one place and comes out at another.
    float4 sorcererPing(float2 p, constant World &u) {
        float t = u.time.x; float3 c = float3(0); float alpha = 0;
        // Where it was.
        {
            float2 q = p - u.from.xy; float r = length(q), R = clamp(min(u.from.z, u.from.w) * .85, 90., 330.) * (1 - pow(1 - saturate(t / .16), 3.)) * (1 - smoothstep(.36, .82, t) * smoothstep(.36, .82, t));
            if (R > 1.5 && r < R + 420.) {
                float2 dir = q / max(r, 1e-3); float in = R * (1 + .05 * (noise2(dir * 6. + t * 4.) - .5));
                alpha = .62 * exp(-max(r - R, 0.) / 60.) * smoothstep(0., 60., R);
                if (r < in) { c = sorcererGlimpse(q, 2, 700., 4. + 9. * t, 60. + t, .21) * 1.3; alpha = 1; c += float3(1., .42, .1) * exp(-(in - r) / 14.) * .5; }
                c += sorcererFire(q, R, 60. + R * .85, t * 1.25 + 3., 1., 1., 2.) * 1.15;
            }
        }
        // Where it lands: around the window, never over it for long.
        {
            float2 half1 = max(u.from.zw, 60.) * 1.22, q = p - u.origin.xy; float s = min(half1.x, half1.y);
            float2 e = q / half1 * s; float r = length(e), x = saturate((t - .04) / .34), R = s * (1 - pow(1 - x, 3.)) * (1 + .05 * smoothstep(.4, 1.5, t));
            float live = (1 - smoothstep(.62, 1.35, t)) * smoothstep(.03, .08, t);
            if (live > 0 && r < R + 460. && x > 0) {
                float edge = exp(-abs(r - R) / 46.) * live;
                alpha = max(alpha, edge * .60);
                c += sorcererFire(e, max(R, 2.), 80. + s * .55, t * 1.25 + 9., 1.15, -1., 5.) * live * 1.2;
                // A last bit of the other side is swept off the window.
                float veil = smoothstep(.30, .10, t) * step(r, R);
                alpha = max(alpha, veil * .5); c += float3(.05, .12, .15) * veil * .5;
            }
        }
        return float4(c, alpha);
    }

    float4 sorcererActs(float2 p, constant World &u) {
        float t = u.time.x, T = u.time.y; float2 q = p - u.origin.xy; float r = length(q);
        float full = min(u.frame.w, 1100.) * .335, x = max(t - .75, 0.), end = smoothstep(T - 1.15, T - .25, t);
        float R = full * (1 - exp(-x * 5.5) * cos(x * 9.)) * (1 - end * end) * step(.75, t);
        float3 c = float3(0); float alpha = 0;
        if (r > full * 3.6) return float4(0);
        alpha = max(.66 * exp(-max(r - R, 0.) / (full * .55)) * smoothstep(.75, .95, t), .5 * exp(-abs(r - full * .92) / (full * .22)) * smoothstep(0., .2, t) * (1 - smoothstep(.75, 1.1, t))) * (1 - end);
        if (t < 1.6) {
            // First a point runs around once and a half.
            float head = 1.57 + 9.42 * smoothstep(.0, .85, t), th = atan2(q.y, q.x), back = head - th; back -= 6.2831853 * floor(back / 6.2831853);
            float draw = full * .92, live = (1 - smoothstep(.75, 1.1, t)) * smoothstep(0., .1, t) * step(back, head - 1.57);
            c += sorcererFire(q, draw, 190., t, 1., 1., 4.) * live * exp(-back * .35);
            float2 e = q - draw * float2(cos(head), sin(head)); c += float3(2.2, 1.7, 1.) * exp(-length(e) / 7.) * live;
        }
        if (R > 2) {
            float2 dir = q / max(r, 1e-3); float in = R * (1 + .03 * (noise2(dir * 6. + t * 2.) - .5));
            if (r < in) {
                int which = int(fmod(floor(u.time.z / 60.), 5.));
                c = sorcererGlimpse(q, which, 760., 3. + 2.4 * x + 6. * exp(-x * 2.), u.time.z, fract(floor(u.time.z / 60.) * .173)) * (1 + 1.6 * exp(-x * 4.));
                c += float3(1., .42, .1) * exp(-(in - r) / 16.) * .5; alpha = 1;
            } else {
                float line = sorcererLines(turn(-t * .12) * q / (full * 1.62), .43, 1.1 / (full * 1.62)) * step(R * 1.05, r);
                c += float3(1., .50, .15) * line * .75 * smoothstep(.9, 1.9, t) * (1 - end);
            }
            c += sorcererFire(q, R, 60. + full * .75, t, 1., 1., 6.) * (1 - .5 * end);
        }
        return float4(c, alpha);
    }

    // An AI is done: its plate is drawn to the end, glows, and goes up in sparks.
    float4 sorcererDone(float2 p, constant World &u) {
        float t = u.time.x, S = min(u.frame.w, 1100.) * .30; float2 q = (p - u.origin.xy) / S; float r = length(q);
        if (r > 2.6) return float4(0);
        float fade = 1 - smoothstep(2.3, 3.3, t), in = smoothstep(0., .35, t);
        float alpha = .74 * smoothstep(1.75, .55, r) * in * fade; float3 c = float3(0);
        float head = 6.2831853 * (1 - pow(1 - saturate(t / 1.15), 2.2)), back = 1.5708 - atan2(q.y, q.x); back -= 6.2831853 * floor(back / 6.2831853);
        float2 k = turn(.25 * (1 - exp(-t * 1.2))) * q * (1 + .05 * exp(-max(t - 1.15, 0.) * 7.) * step(1.15, t));
        float line = sorcererLines(k, .11, 1.15 / S), drawn = smoothstep(0., .03, head - back);
        float up = exp(-max(t - 1.15, 0.) * 2.6) * step(1.15, t), burn = fbm2(q * 7. + float2(0, -t * .6)), gone = smoothstep(burn * 1.2 - .12, burn * 1.2 + .12, smoothstep(2.0, 3.2, t) * 1.25);
        float3 gold = mix(float3(1., .60, .20), float3(1.4, 1.1, .62), up);
        c += gold * line * drawn * (.75 + 1.7 * up + .9 * exp(-max(head - back, 0.) * 2.5)) * (1 - gone);
        c += float3(1.5, .55, .12) * line * drawn * gone * (1 - gone) * 5.;
        c += float3(1., .55, .18) * up * exp(-r * 1.7) * .55;
        float run = 1 - smoothstep(1.1, 1.5, t);
        if (run > 0) {
            float2 e = q - .985 * float2(sin(head), cos(head)); c += float3(2.2, 1.7, 1.) * exp(-length(e) * S / 8.) * run;
            c += sorcererFire(q, .985, .55, t, 1. / S, -1., 3.) * exp(-back * .1 - max(head - back, 0.) * 1.6) * drawn * run * 1.4;
        }
        c += sorcererFire(q, .985 + .10 * max(t - 1.15, 0.), .7, t, 1. / S, 1., 4.) * up * 1.4;
        return float4(c * fade, alpha);
    }

    // An AI stopped: the plate breaks.
    float4 sorcererAlert(float2 p, constant World &u) {
        float t = u.time.x, S = min(u.frame.w, 1100.) * .30; float2 q = (p - u.origin.xy) / S;
        q += .02 * exp(-abs(t - .55) * 7.) * float2(sin(t * 83.), cos(t * 97.));
        float r = length(q); if (r > 3.4) return float4(0);
        float fade = 1 - smoothstep(2.5, 3.5, t), smoke = fbm2(q * 1.9 + float2(sin(q.y * 2.) * .2, -t * .55)), fine = fbm2(q * 6. + smoke * 2. + float2(0, -t * .9));
        float alpha = (.72 * smoothstep(1.9, .5, r) + .35 * smoothstep(2.8, .6, r) * smoke) * smoothstep(0., .25, t) * fade; float3 c = float3(0);
        float x = max(t - .55, 0.), broke = step(.55, t);
        float line = 0, crack = 0;
        // Nine pieces without order. Each slides, tips over and falls.
        for (int i = 0; i < 9; i++) {
            float h = hash1(float(i) + 9.); float2 core = float(i > 0) * (.42 + .42 * hash1(float(i) + 31.)) * float2(cos(float(i) * .785 + h * .5), sin(float(i) * .785 + h * .5)) + float2(.08, -.06), out = normalize(core + .001);
            float2 at = out * (.05 + .17 * h) * (1 - exp(-x * 5.)) - float2(0, .17 * x * x * (.25 + h)), k = q - at * broke;
            k = turn((h - .5) * .7 * (1 - exp(-x * 2.5)) * broke) * (k - core) + core;
            float l = length(k); if (l > 1.) continue;
            float2 bent = k + .06 * (float2(noise2(k * 6. + 3.), noise2(k * 6. + 50.)) - .5) + .022 * (float2(noise2(k * 23.), noise2(k * 23. + 9.)) - .5);
            float own = length(bent - core), gap = 9;
            for (int j = 0; j < 9; j++) {
                if (j == i) continue;
                float hj = hash1(float(j) + 9.); float2 cj = float(j > 0) * (.42 + .42 * hash1(float(j) + 31.)) * float2(cos(float(j) * .785 + hj * .5), sin(float(j) * .785 + hj * .5)) + float2(.08, -.06);
                gap = min(gap, (dot(bent - cj, bent - cj) - own * own) / (2 * length(cj - core)));
            }
            if (gap > 0) { line = max(line, sorcererLines(k, .63, 1.15 / S)); crack = max(crack, exp(-gap * 30.) * broke * smoothstep(1., .93, l)); }
        }
        float hit = exp(-x * 5.) * broke, flick = .7 + .3 * noise2(float2(t * 14., 2.));
        c += mix(float3(1., .52, .16), float3(1., .12, .025), smoothstep(.45, .75, t)) * line * (.9 + 2. * hit) * flick;
        c += float3(1.5, .34, .05) * crack * (.45 + 1.6 * fine) * exp(-x * .55);
        c += float3(1., .11, .02) * smoke * fine * exp(-r * .9) * .9 * smoothstep(.4, .9, t);
        c += float3(1.7, .8, .4) * hit * exp(-r * 3.) * .8;
        c += sorcererFire(q, .7 + .5 * (1 - exp(-x * 4.)), .9, t, 1. / S, 1., 8.) * float3(1., .55, .4) * hit * 1.5;
        return float4(c * fade, saturate(alpha));
    }

    fragment float4 sorcererShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]]) {
        float2 p = globalPoint(in, u); float t = u.time.x; int kind = u.kind.x;
        if (kind == enter) return sorcererEnter(p, u);
        if (kind == ping) return sorcererPing(p, u);
        if (kind == act) return sorcererActs(p, u);
        if (kind == done) return sorcererDone(p, u);
        if (kind == alert) return sorcererAlert(p, u);
        float2 q = p - u.origin.xy; float r = length(q), reach = u.origin.z;
        if (kind == cut) {
            float x = saturate(t / .27), R = (reach + 200.) * pow(1 - x, 1.6);
            float3 c = x < 1 ? sorcererFire(q, max(R, 2.), 40. + R * .25, t, 1., -1., 3.) * (1 - x * x) + float3(1.6, .9, .4) * exp(-r / 30.) * smoothstep(.6, .95, x) * (1 - smoothstep(.95, 1., x)) : float3(0);
            return float4(c, r > R ? 1. : 0.);
        }
        if (kind == wake) {
            // The place opens up, and the desktop is behind it.
            float x = max(t - .35, 0.), R = 230. * smoothstep(0., .5, x) + (reach + 500.) * pow(max(t - .75, 0.) / 1.95, 2.3), rag = noise2(q / max(r, 1.) * 9. + t) - .5;
            float3 c = float3(0); float alpha = 0;
            if (r > R * (1 + .03 * rag) || t < .35) { c = sorcererJourney(p, u); alpha = 1; c += float3(1., .42, .11) * exp(-(r - R) / 120.) * .35 * step(.35, t); }
            if (t > .35) c += sorcererFire(q, max(R, 2.), 90. + min(R * .8, 700.), t, 1., 1., 3.) * (1 - smoothstep(2.9, 3.3, t));
            else c += float3(2., 1.5, .9) * exp(-r / (4. + 30. * t));
            return float4(c, alpha);
        }
        // Walk-away: it grows from the screen that was looked at last.
        if (t < 2.7) {
            float R = 200. * smoothstep(.05, .5, t) + (reach + 500.) * pow(max(t - .3, 0.) / 2.1, 2.2), rag = noise2(q / max(r, 1.) * 9. + t) - .5;
            float3 c = float3(0); float alpha = .5 * smoothstep(0., .8, t);
            if (r < R * (1 + .03 * rag)) { c = sorcererJourney(p, u); alpha = 1; c += float3(1., .42, .11) * exp(-(R - r) / 60.) * .4; }
            c += sorcererFire(q, max(R, 2.), 90. + min(R * .8, 700.), t, 1., 1., 3.);
            return float4(c, alpha);
        }
        return float4(sorcererJourney(p, u), 1);
    }

    // ---- Sparks that fall, bounce and burst
    // Where one is `a` seconds after it left. Air slows it down.
    float2 sorcererPath(float2 v, float a, float drag, float g) { float e = (1 - exp(-drag * a)) / drag; return v * e - float2(0, g * (a - e) / drag); }
    float2 sorcererPace(float2 v, float a, float drag, float g) { return v * exp(-drag * a) - float2(0, g * (1 - exp(-drag * a)) / drag); }
    // Moves from p with v for `a` seconds, and bounces on the lower edge of this screen.
    void sorcererFly(thread float2 &p, thread float2 &v, float a, float drag, float g, float low, float h) {
        for (int k = 0; k < 3; k++) {
            float2 e = p + sorcererPath(v, a, drag, g);
            if (e.y > low || p.y < low - .5) { v = sorcererPace(v, a, drag, g); p = e; return; }
            float lo = 0, hi = a;
            for (int i = 0; i < 11; i++) { float m = (lo + hi) * .5; if (p.y + sorcererPath(v, m, drag, g).y > low) lo = m; else hi = m; }
            p += sorcererPath(v, lo, drag, g); p.y = low + .01; v = sorcererPace(v, lo, drag, g);
            float k2 = hash1(h * 91. + float(k)); v = float2(v.x * (.45 + .5 * k2) + (k2 - .5) * 160., abs(v.y) * (.22 + .28 * fract(k2 * 7.)));
            a -= lo;
        }
        p.y = low + 1.; v = float2(v.x * .1, 0);
    }

    vertex Dust sorcererDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        const float4 none = float4(0);
        const uint many = 5;
        // Five belong together: the first bursts into the others.
        float n = float(iid / many), part = float(iid % many), i = float(iid);
        float2 h = hash22(float2(n, 7.)), g = hash22(float2(n, 31.)), m = hash22(float2(i, 63.));
        float t = u.time.x; float2 size = u.frame.zw;
        if (u.kind.y == 1) {
            // Behind windows: dust in the light, and once in a while a spark that falls.
            float2 a = hash22(float2(i, 3.)), b = hash22(float2(i, 17.)); float T = u.time.z, depth = .4 + 1.2 * b.x;
            float2 at = fract(a + float2(.006, .0035) * depth * T / 1. + .02 * float2(sin(T * .11 + a.y * 40.), sin(T * .13 + b.y * 50.)) ) * (size + 60.) - 30.;
            float lit = .5 + .5 * sin(T * (.2 + b.y * .4) + a.x * 60.); float s = .8 + depth * (b.y > .95 ? 2.6 : .9);
            return piece(vid, at, float2(s), float2(1, 0), float4(float3(1., .62, .30) * (.035 + .16 * lit * lit) * (b.y > .95 ? .35 : 1.), 1), u);
        }
        if (u.kind.y == 2) {
            // On the live screen: what falls from the plates that burn. Three numbers sets: see marks.
            int most = u.count.y / 2; if (most == 0) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            int one = int(iid) % most; float4 at = marks[one * 2], how = marks[one * 2 + 1]; float number = floor(i / float(most));
            float unit = min(size.x / 1920., size.y / 1080.), T = u.time.z * (.55 + .5 * h.x) + m.x * 60., k = fract(T), turned = fmod(floor(T), 64.);
            float2 r1 = hash22(float2(i * .37 + turned, 5.)), r2 = hash22(float2(turned * 3.1, i * .53 + 9.));
            bool burns = how.x < .5, broken = how.x > 1.5 && how.x < 2.5;
            if (!(burns || broken) || number > (burns ? 190. : 26.)) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float life = k * (burns ? .95 : 1.7), age = k;
            float head = how.y >= 0 ? how.y * 6.2831853 : u.time.z * .5 + at.w * 6.; if (how.y < 0) head -= life * .5;
            float2 dir = float2(sin(head), cos(head)), out = float2(cos(head), -sin(head));
            float2 p = at.xy + dir * at.z * .985, v = (out * (40. + 330. * r1.x * r1.x) + dir * (r1.y - .35) * 130. + (r2 - .5) * 70.) * unit;
            if (broken) { float w = r1.x * 6.28; p = at.xy + float2(cos(w), sin(w)) * at.z * .7 * r1.y; v = (r2 - .5) * 30. * unit; }
            float2 pos = p + sorcererPath(v, life, 1.6, (broken ? 130. : 330.) * unit), pace = sorcererPace(v, life, 1.6, 330. * unit);
            float3 c = sorcererHeat(1.05 - age * 1.0) * (broken ? .5 : .95);
            return piece(vid, pos, float2(clamp(length(pace) * .02, 1.3, 9. * unit), 1.0) * u.time.w, pace, float4(c, 1), u);
        }
        int kind = u.kind.x; float reach = u.origin.z, low = u.frame.y + 3.;
        float2 p = float2(0), v = float2(0); float a = -1, life = 1, drag = .95, fall = 760., bright = 1;
        float burst = .35 + .75 * g.x; bool bursts = g.y > .66;
        // In the others each goes its own way.
        if (!bursts && part > 0 && kind == enter) { h = hash22(float2(i * .37, 91.)); g = hash22(float2(i * .53, 113.)); g.y *= .66; part = 0; }
        if (kind == enter) {
            float2 O = u.origin.xy;
            if (n < 420.) {
                int k = int(n) % 3; a = t - sorcererWhen[k]; life = .5 + 1.3 * h.x;
                float w = (k == 0 ? .5 : k == 1 ? 2.4 : 1.5) + (h.y - .5) * 2.8; // Each screen has strikes of its own.
                bool own = u.count.z != 0 && length(O - u.frame.xy - size * .5) >= 5.; float3 at = sorcererStrike(k, float(u.count.z)); a -= u.count.z == 0 ? 0. : at.z; p = own ? u.frame.xy + size * float2(.5, .55) + at.xy : O + sorcererHits[k] * (u.count.z == 0 ? 1. : 1.6);
                v = float2(cos(w), sin(w)) * (160. + 1900. * g.x * g.x + 260. * g.x); burst = .2 + .4 * g.x;
            } else {
                float share = (n - 420.) / 2780., born, way = 1;
                float R;
                if (share < .60) { born = sorcererSpin + 2.85 * pow(h.x, .55); R = sorcererRim(born, reach); }
                else if (share < .78) { born = sorcererTear + .12 * h.x * h.x; R = sorcererRim(born, reach); }
                else if (share < .92) { born = sorcererRun - .1 + 1.5 * sqrt(h.x); R = sorcererRim(born, reach); }
                else { born = 6.8 + 1.0 * h.x; R = sorcererBehind(born, reach); way = -1; }
                a = t - born; life = .8 + 2.2 * h.y * h.y + .5 * g.x;
                float spin = smoothstep(sorcererSpin, sorcererTear, born), w = share < .60 ? sorcererTurned(born) : g.y * 6.2831853 * 3.;
                float2 dir = float2(cos(w), sin(w)), out = float2(-dir.y, dir.x) * way;
                p = O + dir * R;
                float hurry = share < .60 ? mix(320., 1500., spin) + 6800. * smoothstep(.15, .8, spin) * pow(g.x, 2.2) * max(reach / 3500., .22) : 600. + 7800. * pow(g.x, 2.) * max(reach / 3500., .35);
                float side = share < .60 ? .12 + (h.y - .5) * .5 : share < .78 ? .9 + h.y * 1.4 : .5;
                v = normalize(out + dir * side) * hurry * (.35 + .65 * hash1(n + 5.));
                burst = .25 + .9 * hash1(n + 8.);
                drag = .8 + .5 * h.x;
            }
        } else if (kind == ping) {
            bool first = n < 500.; if (n > 1700.) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float w = h.x * 6.2831853; float2 dir = float2(cos(w), sin(w));
            if (first) { float R = clamp(min(u.from.z, u.from.w) * .85, 90., 330.); float born = .02 + .6 * h.y; R *= 1 - smoothstep(.36, .82, born) * smoothstep(.36, .82, born); a = t - born; p = u.from.xy + dir * R; v = (float2(-dir.y, dir.x) + dir * .3) * (120. + 900. * g.x * g.x); }
            else { float born = .16 + .5 * h.y * h.y; a = t - born; p = u.origin.xy + dir * max(u.from.zw, 60.) * 1.2; v = (float2(dir.y, -dir.x) + dir * .75) * (120. + 1050. * g.x * g.x); }
            life = .35 + .6 * h.y; burst = .15 + .25 * g.x; fall = 900.;
        } else if (kind == act) {
            float full = min(size.y, 1100.) * .335; if (u.look.x < -1) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float born = .1 + (u.time.y - 1.0) * h.x, w = born < .8 ? 1.57 + 9.42 * smoothstep(.0, .85, born) : g.y * 40.; float2 dir = float2(cos(w), sin(w));
            a = t - born; p = u.origin.xy + dir * full * .95; v = (float2(-dir.y, dir.x) + dir * (.1 + .4 * h.y)) * (180. + 1100. * g.x * g.x * g.x); life = .6 + 1.3 * h.y;
        } else if (kind == done || kind == alert) {
            if (n > 1500.) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float S = min(size.y, 1100.) * .30, w = h.x * 6.2831853; float2 dir = float2(cos(w), sin(w));
            if (kind == done && n > 700.) { float born = 1.9 + 1.0 * h.y; a = t - born; p = u.origin.xy + dir * S * sqrt(g.x); v = float2((g.y - .5) * 90., 20.); fall = -190. - 160. * g.y; drag = 1.3; life = .5 + .8 * g.x; bursts = false; bright = .8; if (part > 0) return piece(vid, float2(0), float2(1), float2(1, 0), none, u); }
            else if (kind == done) { float born = 1.15 + .1 * h.y; a = t - born; p = u.origin.xy + dir * S; v = (float2(-dir.y, dir.x) * .8 + dir) * (90. + 800. * g.x * g.x); life = .5 + .9 * h.y; }
            else { float born = .55 + .05 * h.y + (n > 900. ? 1.4 * g.y : 0.); a = t - born; p = u.origin.xy + dir * S * g.x * (n > 900. ? 1. : .5); v = dir * (60. + (n > 900. ? 60. : 1000.) * g.y * g.y); life = .6 + 1.3 * h.y; bright = .8; }
        } else if (kind == away || kind == wake) {
            // Off the ring that hangs in space.
            float T = u.time.z, ph = T - floor(T / sorcererLeg) * sorcererLeg;
            if (kind == wake || ph < 23. || n > 2600.) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float Lf = .9 + 1.5 * h.y, now = T / Lf + h.x * 9., k = fract(now), turned = fmod(floor(now), 64.), old = k * Lf, born = ph - old;
            if (born < 23.) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float2 r1 = hash22(float2(n + turned * 7., 11.)), r2 = hash22(float2(n, turned + 77.));
            float D = sorcererWay1 - sorcererGone(ph), R = sorcererOpen(born) * sorcererHole, w = born < 25. ? sorcererTurned(born - 23. + 1.55) : r1.x * 6.2831853;
            float2 dir = float2(cos(w), sin(w)), q0 = dir * R, v0 = (float2(-dir.y, dir.x) + dir * (.1 + .4 * r2.x)) * (1. + 8.5 * r1.y * r1.y * r1.y);
            float cut2 = burst * .8; bool child = part > 0; if (child && (!bursts || old < cut2)) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            if (!child && bursts && old > cut2) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float2 at = q0 + sorcererPath(v0, child ? cut2 : old, .8, 3.2), pace = sorcererPace(v0, child ? cut2 : old, .8, 3.2);
            if (child) { float2 v1 = pace * .5 + (m - .5) * 3.4; at += sorcererPath(v1, old - cut2, 1.6, 3.2); pace = sorcererPace(v1, old - cut2, 1.6, 3.2); }
            float2 sway = sorcererSway(T); float wide = sorcererWide(u); float z = D - (r2.y - .35) * 2.4 * old;
            if (z < .25) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
            float3 e = float3(at - sway, z), e2 = float3(at - pace * .035 - sway, z); float yaw = sorcererYaw(T); e.xz = turn(yaw) * e.xz; e2.xz = turn(yaw) * e2.xz;
            float2 s1 = float2(atan2(e.x, e.z), e.y / length(e.xz) - .02) * wide, s2 = float2(atan2(e2.x, e2.z), e2.y / length(e2.xz) - .02) * wide;
            float2 mid = u.all.xy + u.all.zw * .5 - u.frame.xy, way = s1 - s2;
            float3 c = sorcererHeat(1.08 - old / Lf) * 1.1 * (child ? .8 : 1.) * smoothstep(.25, 2., z);
            return piece(vid, mid + (s1 + s2) * .5, float2(clamp(length(way) * .5, 1., 60.), clamp(wide / z * .012, .75, 2.2)), way, float4(c, 1), u);
        }
        bool child = part > 0;
        if (a < 0 || a > life || (child && (!bursts || a < burst)) || (!child && bursts && a > burst)) return piece(vid, float2(0), float2(1), float2(1, 0), none, u);
        if (kind != enter) low = -1e6;
        sorcererFly(p, v, min(a, child ? burst : a), drag, fall, low, h.x);
        if (child) { v = v * .55 + (m - .5) * (260. + .45 * length(v)); sorcererFly(p, v, a - burst, drag * 1.7, fall, low, m.x); }
        float k = 1 - a / life, pace = length(v);
        float3 c = sorcererHeat(k * 1.08) * bright * (child ? .85 : 1.15); if (kind == enter) c *= 1 - smoothstep(7.9, 8.4, t);
        // As long as it moves in a thirtieth of a second.
        return piece(vid, p - v * .014 - u.frame.xy, float2(clamp(pace * .017, 1.4, 120.), (child ? .95 : 1.25) + .9 * smoothstep(1200., 4200., pace)), v, float4(c, 1), u);
    }
    fragment float4 sorcererDustLight(Dust in [[stage_in]]) {
        float x = in.at.x, y = in.at.y;
        // Bright at its head, and a thin tail.
        float along = smoothstep(-1., .75, x) * smoothstep(1., .82, x), w = mix(.35, 1., along);
        return float4(in.color.rgb * along * exp(-y * y * 4. / (w * w)), 0);
    }
    """
}

extension SorcererArt {
    /// Where the candles stand in the observatory, for its picture and for the flames in front of it.
    static let candles = """
    constant int sorcererCandles = 19;
    constant float3 sorcererWicks[19] = {
        float3(-.60, 1.36, 2.42), float3(-.74, 1.25, 2.56), float3(-.50, 1.17, 2.60), float3(1.42, 1.30, 2.45), float3(1.58, 1.18, 2.35),
        float3(2.86, 2.02, 3.5), float3(3.14, 2.20, 3.5), float3(3.42, 2.02, 3.5), float3(-3.35, 1.95, 3.15), float3(-3.10, 2.12, 3.3),
        float3(.95, 3.36, 4.2), float3(.475, 3.36, 5.02), float3(-.475, 3.36, 5.02), float3(-.95, 3.36, 4.2), float3(-.475, 3.36, 3.38), float3(.475, 3.36, 3.38),
        float3(-4.75, 1.86, .75), float3(4.85, 1.90, .55), float3(4.62, 1.74, .95) };
    constant float3 sorcererEye = float3(0, 1.65, 0);
    // How the live screen sees it.
    constant float3 sorcererEye2 = float3(1.2, 1.75, -.2);
    float3x3 sorcererTurn2() { float3 f = normalize(float3(-.62, .02, .80)), r = normalize(cross(float3(0, 1, 0), f)); return float3x3(r, cross(f, r), f); }
    float sorcererNear(constant World &u) { return max(1000., u.all.z * .32); }
    """

    /// The study behind all windows, and the plates of the AIs.
    static let study = candles + """

    // The picture of the room, with a little of the depth that it had.
    float3 sorcererRoomAt(texture2d_array<float> room, float2 at, uint which, float2 sway, float t, thread float &far) {
        float2 uv = float2(at.x, 1 - at.y), move = float2(-sway.x, sway.y);
        float e = room.sample(smooth, uv, which).a;
        for (int i = 0; i < 2; i++) e = room.sample(smooth, uv + move * (e * 3.4 - .45), which).a;
        uv += move * (e * 3.4 - .45);
        float4 a = room.sample(smooth, uv, which), other = room.sample(smooth, uv, which + room.get_array_size() / 2);
        far = 1 / max(a.a, .02) - 1; float3 b = other.rgb;
        float f1 = .86 + .20 * noise2(float2(t * 1.7, 3.)) + .07 * noise2(float2(t * 6., 8.)), f2 = .88 + .18 * noise2(float2(t * 1.3, 40.)) + .06 * noise2(float2(t * 5., 23.));
        float moon = .8 + .35 * noise2(float2(t * .045, 70.));
        return a.rgb * a.rgb * 2. * f1 + b * b * 2. * f2 + float3(.30, .46, .78) * other.a * other.a * 2. * moon;
    }

    fragment float4 sorcererBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d_array<float> room [[texture(0)]]) {
        float t = u.time.z, wide = sorcererNear(u), far; float2 px = 1 / u.frame.zw;
        float2 sway = float2(sin(t * .09) + .4 * sin(t * .053 + 2.), .55 * sin(t * .071 + 1.)) * 5.;
        uint which = min(uint(u.count.z), room.get_array_size() / 2 - 2);
        float3 c = sorcererRoomAt(room, in.at, which, sway * px, t, far) * u.values.x;
        float2 mid = u.all.xy + u.all.zw * .5, p = globalPoint(in, u);
        // The flames.
        for (int i = 0; i < sorcererCandles; i++) {
            float3 e = sorcererWicks[i] - sorcererEye; float l = length(e.xz), s = .085 / l * wide;
            float2 at = mid + float2(atan2(e.x, e.z), e.y / l) * wide + sway * (3.4 / (1 + length(e)) - .45), q = p - at;
            if (abs(q.x) > s * 9. || abs(q.y - s * .4) > s * 9.) continue;
            float2 uv = (at + float2(0, s * .3) - u.frame.xy) * px; float d = 1 / max(room.sample(smooth, float2(uv.x, 1 - uv.y), which).a, .02) - 1;
            if (d < length(e) - .35) continue;
            c += sorcererFlame(q, s, t, float(i) * .137) * smoothstep(9., 5., length(q / s)) * .62 * u.values.x;
        }
        // Lines of light turn slowly in the air, hardly to be seen.
        float big = max(u.all.w * .40, 430.); float2 q = (p - mid - float2(0, u.all.w * .06)) / big; q.y /= .93;
        float slow = .55 + .45 * sin(t * .05);
        c += float3(1., .52, .18) * sorcererLines(turn(t * .006) * q, .31, 1.1 / big) * .050 * slow;
        float2 v = in.at - .5;
        c *= .60 * (1 - dot(v, v) * .55);
        return float4(c, 1);
    }

    // One AI. q: 1 at the edge of its plate.
    float4 sorcererPlate(float2 q, float4 at, float4 how, float t, float px, float3 behind) {
        float state = how.x, seed = at.w; bool works = state < .5, whole = state > .5 && state < 1.5, broken = state > 1.5 && state < 2.5, waits = state > 2.5;
        // It hangs in the air and sways a little.
        float2 tilt = float2(.17 * sin(t * .31 + seed * 40.), .13 * sin(t * .23 + seed * 70.)) * (broken ? .3 : 1.);
        q.y -= .02 * sin(t * .5 + seed * 20.);
        q *= 1 + dot(q, tilt) * .55; q *= 1 + .5 * abs(tilt);
        float2 q0 = q; float gap = 1;
        if (broken) {
            // Three pieces.
            float a = atan2(q.y, q.x), jag = .22 * (noise2(float2(length(q) * 6., seed * 9.)) - .5);
            float w = (a + 6.2831853 + jag - seed * 6.) / 2.0944, id = floor(w), f = fract(w), mid = (id + .5) * 2.0944 + seed * 6.;
            gap = min(f, 1 - f) * 2.0944 * length(q);
            float2 out = float2(cos(mid), sin(mid)); q -= out * (.050 + .05 * hash1(fmod(id, 3.) + seed)); q = turn(.10 * (hash1(fmod(id, 3.) + 5.) - .5)) * q;
            gap -= .045;
        }
        float r = length(q), th = atan2(q.y, q.x); float3 c = float3(0); float alpha = 0;
        // Its shadow, and its thickness.
        float shadow = smoothstep(1.35, .8, length(q0 + float2(-.03, .10))) * .62;
        float2 qe = q + tilt * .22; float re = length(qe);
        if (re < 1 && (!broken || gap > -.03)) { c = float3(.30, .17, .065) * (.25 + .75 * saturate(dot(normalize(qe), normalize(float2(-.4, .8))))); alpha = smoothstep(1., 1 - px * 1.5, re); }
        if (r < 1 && (!broken || gap > 0)) {
            float cover = smoothstep(1., 1 - px * 1.5, r) * (broken ? smoothstep(0., px * 1.5, gap) : 1.);
            // Turned metal, old and dark, with the candle in it.
            float2 e = q / max(r, 1e-3), l1 = normalize(float2(-.55 + tilt.x * 2.5, .8)); float wedge = pow(abs(dot(e, l1)), 7.) * .85 + pow(abs(dot(e, float2(l1.y, -l1.x))), 18.) * .20;
            float grain = noise2(float2(r * 95., th * 1.3)) * .55 + noise2(q * 7. + seed * 30.) * .45, old = fbm2(q * 2.6 + seed * 50.);
            float3 brass = broken ? float3(.34, .20, .13) : float3(.62, .37, .15);
            float3 m = brass * (.060 + .42 * wedge * (.35 + .65 * grain) + .05 * grain) * mix(1.15, .55, smoothstep(.45, .7, old));
            m = mix(m, float3(.035, .085, .070) * (.4 + grain), smoothstep(.60, .78, old) * .5);
            m += brass * 1.0 * exp(-abs(r - .985) / .012) * (.25 + .75 * saturate(dot(e, float2(-.45, .85)))) ;
            float cut = sorcererLines(q, seed, px), cut2 = sorcererLines(q + float2(.012, -.014), seed, px);
            m = m * (1 - .75 * cut) + brass * .30 * cut2 * (1 - cut);
            c = mix(c, m, cover); alpha = max(alpha, cover);
            // The fire in the lines.
            float back = 1.5707963 - atan2(q.y, q.x); back -= 6.2831853 * floor(back / 6.2831853);
            float3 fire = float3(0);
            float live = .82 + .30 * noise2(q * 4. + float2(0, -t * .7));
            if (works) {
                bool knows = how.y >= 0; float head = knows ? how.y * 6.2831853 : fmod(t * .5 + seed * 6., 6.2831853);
                float late = head - back; if (!knows) late -= 6.2831853 * floor(late / 6.2831853);
                float on = knows ? smoothstep(-.01, .02, late) : exp(-late * .85);
                float fresh = exp(-max(late, 0.) * 3.2) * step(0., late);
                fire = mix(float3(1., .40, .085), float3(1.5, .95, .45), fresh) * cut * on * live * (.95 + 1.1 * fresh);
                fire += float3(1., .36, .07) * on * fresh * .10 * smoothstep(.1, .9, r);
                // A thin ray from the middle to where it burns.
                fire += float3(1., .5, .16) * exp(-abs(late) * r / (px * 1.4)) * step(.12, r) * step(r, .985) * .45;
            } else if (whole) {
                float breath = .80 + .12 * sin(t * .6 + seed * 9.);
                fire = float3(1., .74, .36) * cut * breath * .95 + float3(1., .62, .25) * exp(-r * r * 26.) * .8 * breath + float3(.9, .5, .18) * .045 * (1 - r);
            } else if (waits) {
                float breath = .42 + .20 * sin(t * .9 + seed * 9.), on = how.y >= 0 ? .28 + .72 * smoothstep(-.01, .02, how.y * 6.2831853 - back) : .7;
                fire = float3(.26, .86, .70) * cut * breath * on * 1.1 + float3(.1, .5, .4) * exp(-r * r * 40.) * breath;
            } else {
                float ember = noise2(q * 6. + float2(t * .22, -t * .3)) * noise2(q * 15. - t * .25);
                fire = float3(.85, .10, .025) * cut * .42 * (.4 + ember * 2.) + float3(1.25, .26, .04) * exp(-gap * 26.) * (.25 + 2.2 * ember);
            }
            c += fire * cover;
        }
        if (works && r > .4) {
            // The point where it burns.
            float head = how.y >= 0 ? how.y * 6.2831853 : t * .5 + seed * 6.; float2 e = q - .985 * float2(sin(head), cos(head)); float l = length(e);
            c += (float3(2., 1.6, 1.) * exp(-l / .020) + float3(1., .42, .10) * exp(-l / .10) * .55) * (.8 + .3 * noise2(float2(t * 9., seed * 9.)));
            float b = 1.5707963 - atan2(q.y, q.x), late = head - b; late -= 6.2831853 * floor(late / 6.2831853);
            if (r > .985) c += sorcererFire(float2(-q.x, q.y), .985, .34, t, px, 1., seed * 9.) * exp(-late * 2.6) * .9;
        }
        // Its sub-agents: small lights that circle around it.
        int many = min(int(how.z), 8);
        for (int i = 0; i < many; i++) {
            float a = -t * (.42 + .05 * float(i % 3)) + float(i) * 6.2831853 / float(many) + seed * 5., R = 1.17 + .035 * sin(t * .7 + float(i) * 2.); float2 e = q0 - R * float2(cos(a), sin(a) * .97); float l = length(e);
            float2 e2 = q0 / max(length(q0), .01); float trail = a - atan2(e2.y, e2.x); trail = -trail; trail -= 6.2831853 * floor(trail / 6.2831853);
            c += float3(1.9, 1.35, .7) * exp(-l / .020) + float3(1., .5, .16) * exp(-l / .075) * .45 + float3(1., .45, .12) * exp(-abs(length(q0) - R) / .009) * exp(-trail * 3.6) * .55;
        }
        // The stopped one smokes.
        if (broken) { float2 s = q0 - float2(.12 * sin(q0.y * 2.3 - t * .4), .4); float sm = fbm2(float2(s.x * 2.6, s.y * 1.3 - t * .20) + seed * 9.) * smoothstep(.75, 0., abs(s.x) / (.55 + .25 * max(s.y, 0.))) * smoothstep(-.6, .3, s.y) * smoothstep(1.35, .4, s.y); c += float3(.17, .115, .10) * sm * sm * 1.5; }
        return float4(c + behind * (1 - alpha) * (1 - shadow), 1);
    }

    fragment float4 sorcererPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture2d_array<float> room [[texture(1)]]) {
        float t = u.time.z, far; float2 size = u.frame.zw, p = in.at * size; float unit = min(size.x / 1920., size.y / 1080.), one = 1 / u.time.w;
        // The picture was made for 16 to 9.
        float wide = size.x / size.y * 9. / 16.; float2 at = wide > 1 ? float2(in.at.x, (in.at.y - .5) / wide + .5) : float2((in.at.x - .5) * wide + .5, in.at.y);
        float2 sway = float2(sin(t * .11), .5 * sin(t * .083 + 1.)) * .0035;
        float3 c = sorcererRoomAt(room, at, room.get_array_size() / 2 - 1, sway, t, far) * u.values.y;
        // Its flames, soft as everything there.
        float3x3 look = sorcererTurn2();
        for (int i = 0; i < 16; i++) {
            float3 e = sorcererWicks[i] - sorcererEye2; e = float3(dot(e, look[0]), dot(e, look[1]), dot(e, look[2])); if (e.z < .3) continue;
            float2 g = e.xy / e.z * 1.15 + sway * float2(1.7778, 1.) * (3.4 / (1 + length(e)) - .45), q = (at - .5) * float2(1.7778, 1) - g; float s = .085 / e.z * 1.15;
            if (abs(g.x) > .95 || abs(g.y) > .52 || length(q) > s * 9.) continue;
            float d = 1 / max(room.sample(smooth, float2(g.x / 1.7778 + .5, .5 - g.y - s * .4), room.get_array_size() / 2 - 1).a, .02) - 1; if (d < length(e) - .5) continue;
            c += sorcererFlame(q, s, t, float(i) * .137) * smoothstep(9., 5., length(q / s)) * .7 * u.values.y;
        }
        float2 v = in.at - .5; c *= .74 * (1 - dot(v, v) * .9);
        // Darker where words are.
        for (int i = 0; i < u.count.y / 2; i++) { float4 a = marks[i * 2]; float2 q = (p - a.xy - float2(a.z * 4., 0)) / float2(a.z * 4.4, a.z * 1.2); c *= 1 - .64 * smoothstep(1.3, .4, length(q)); }
        c *= 1 - .45 * smoothstep(.75, .97, in.at.y) - .45 * smoothstep(.20, .02, in.at.y);
        // Warm mist in front of it, in slow drifts.
        c += float3(.050, .025, .010) * fbm2(in.at * float2(2.6, 1.7) + float2(t * .012, t * .004));
        // One great plate far behind, that nobody has lit.
        float big = 520. * unit; float2 g = (p - size * float2(.5, .48)) / big;
        c += float3(.60, .33, .12) * sorcererLines(turn(t * .010) * g, .31, 1.2 / big) * (u.count.y == 0 ? .34 : .045);
        int many = u.count.y / 2;
        for (int i = 0; i < many; i++) {
            float4 a = marks[i * 2]; float2 q = (p - a.xy) / a.z;
            if (abs(q.x) > 1.75 || q.y > 2.0 || q.y < -1.6) continue;
            c = sorcererPlate(q, a, marks[i * 2 + 1], t, one / a.z, c).rgb;
        }
        // The processor is a flame, and the memory an hourglass that fills.
        {
            float2 q = (p - float2(size.x - 520. * unit, 62. * unit)) / unit; float high = 34.;
            if (abs(q.x) < 200. && q.y < 260. && q.y > -30.) {
                float wax = smoothstep(11.5, 10., abs(q.x)) * step(0., q.y) * smoothstep(high + 1., high - 1., q.y + 1.5 * cos(q.x * .3));
                c = mix(c, float3(1., .56, .25) * (.10 + .9 * exp((q.y - high) / 11.)) * (1 - .5 * pow(abs(q.x) / 11., 2.)) * (.8 + .3 * noise2(q * .15)), wax);
                float dish = smoothstep(27., 25.5, abs(q.x)) * smoothstep(5., 4., abs(q.y + 2. - q.x * q.x * .012));
                c = mix(c, float3(.55, .32, .12) * (.35 + .9 * exp(-abs(q.x + 12.) / 6.)), dish);
                c += sorcererFlame(q - float2(0, high + 2.), 24. + 62. * u.look.y, t, .4) * (.75 + .25 * u.look.y) * smoothstep(200., 90., length(q - float2(0, 60)));
            }
            q = (p - float2(size.x - 252. * unit, 112. * unit)) / unit;
            if (abs(q.x) < 60. && abs(q.y) < 70.) {
                float y = q.y / 46., glass = 3. + 23. * pow(saturate(abs(y)), .62) * sqrt(saturate(1.06 - pow(abs(y), 6.))), in2 = glass - abs(q.x), body = step(abs(y), 1.) ;
                float line = body * smoothstep(1.7, .3, abs(in2)); float full = u.look.z;
                float level = -1 + full * .92 - abs(q.x) * .010, top = (1 - full) * .92 + abs(q.x) * .012 - .03;
                float sand = body * step(1.5, in2) * (y < 0 ? smoothstep(.02, -.02, y - level) : smoothstep(.02, -.02, y - top));
                sand = max(sand, body * step(abs(q.x), .8) * step(y, .05) * step(level, y) * (.5 + .5 * noise2(float2(q.x, q.y * .4 + t * 14.))));
                float grain = .75 + .5 * hash2(floor(q * .9));
                c = mix(c, float3(1., .60, .24) * grain * (.42 + .4 * smoothstep(20., -20., q.x)), sand * .92);
                c += float3(.75, .66, .55) * line * (.30 + .6 * smoothstep(6., -20., q.x)) + float3(.8, .7, .6) * body * exp(-abs(q.x + glass * .62) / 1.2) * .22;
                float cap = smoothstep(33., 31.5, abs(q.x)) * smoothstep(4.6, 3.4, abs(abs(q.y) - 50.)), post = smoothstep(1.9, .9, abs(abs(q.x) - 29.)) * step(abs(q.y), 48.);
                c = mix(c, float3(.60, .36, .14) * (.30 + .9 * exp(-abs(q.x + 14.) / 7.)), max(cap, post));
            }
        }
        // The words burn a little.
        float4 w = sheet(words, in.at);
        c = c * (1 - w.a * .96) + w.rgb * (.97 + .06 * noise2(float2(p.x * .02, p.y * .02 - t * .4)));
        return float4(c, 1);
    }
    """

    /// The observatory itself. Too much for every picture, so it is made once.
    static let room = candles + """

    float sorcererCap(float3 p, float3 a, float3 b, float r) { float3 e = b - a, w = p - a; return length(w - e * saturate(dot(w, e) / dot(e, e))) - r; }
    float sorcererCube(float3 p, float3 b, float r) { float3 q = abs(p) - b + r; return length(max(q, 0.)) + min(max(q.x, max(q.y, q.z)), 0.) - r; }
    float sorcererTorus(float3 p, float R, float r) { return length(float2(length(p.xy) - R, p.z)) - r; }
    constant float sorcererBay = .39269908;
    // Windows are in some of the bays.
    bool sorcererIsWindow(float id) { return id == -1. || id == 3. || id == -4.; }
    float sorcererArch(float2 q) { return q.y < 3.3 ? max(abs(q.x) - .80, 1.0 - q.y) : length(q - float2(0, 3.3)) - .80; }
    float sorcererSphere(float3 p, float R) {
        float3 a = p, b = p, c = p; a.yz = turn(1.25) * a.yz; b.xz = turn(.7) * b.xz; c.yz = turn(.45) * c.yz; c.xz = turn(-.6) * c.xz;
        float d = min(sorcererTorus(a, R, R * .035), min(sorcererTorus(b, R * .93, R * .030), sorcererTorus(c, R * .86, R * .05)));
        d = min(d, max(abs(length(c.xy) - R * .72) - R * .02, abs(c.z) - R * .09));
        d = min(d, sorcererTorus(p, R * 1.08, R * .045));
        d = min(d, length(p) - R * .17);
        return min(d, sorcererCap(p, float3(0, -R, 0), float3(0, R, 0), R * .014));
    }
    float2 sorcererMin(float2 a, float d, float m) { return d < a.x ? float2(d, m) : a; }
    // How far, and what: 1 floor, 2 shelves, 3 brass, 4 wax, 5 paper, 6 polished wood, 7 stone, 8 globe, 9 leather, 10 sky.
    float2 sorcererRoom(float3 p) {
        float r = length(p.xz), th = atan2(p.x, p.z);
        float2 m = float2(p.y, 1);
        // Shelves and windows all around.
        float id = floor(th / sorcererBay + .5), x = (th - id * sorcererBay) * 5.6, half1 = sorcererBay * 2.8;
        if (r > 4.6) {
            if (p.y < 4.55) {
                if (sorcererIsWindow(id)) {
                    float2 q = float2(x, p.y); float hole = sorcererArch(q), wall = 5.35 - r;
                    float d = max(wall, -hole);
                    float frame = max(abs(hole + .0) - .07, abs(r - 5.32) - .06);
                    d = min(d, frame);
                    // Bars.
                    float bars = min(abs(x) - .022, abs(fract((p.y - 1.0) / .58 + .5) - .5) * .58 - .016);
                    d = min(d, max(max(bars, abs(r - 5.75) - .03), hole));
                    // Where the shelves beside it begin.
                    d = min(d, max(half1 - .01 - abs(x), 5.20 - r));
                    if (r > 6.3) return float2(.0, 10);
                    m = sorcererMin(m, d * .9, 7);
                } else {
                    float side = half1 - abs(x), front;
                    if (side < .13) front = 5.22 + .03 * cos((side - .02) * 110.);
                    else if (p.y < .22 || p.y > 4.28) front = 5.20;
                    else {
                        float row = (p.y - .22) / .41, ri = floor(row), rf = fract(row) * .41;
                        if (rf < .035) front = 5.30;
                        else {
                            float wide = .052, bx = x / wide + hash2(float2(ri, id + 40.)) * 5., bi = floor(bx), bf = fract(bx) - .5;
                            float h1 = hash2(float2(bi + id * 31. + 200., ri + 3.)), h2 = hash2(float2(bi + 7., ri + id * 5. + 90.));
                            float top = .035 + .22 + .11 * h1;
                            front = rf < top && h2 > .07 ? 5.36 + .07 * h2 + .055 * bf * bf * 4. : 5.62;
                        }
                    }
                    m = sorcererMin(m, (front - r) * .42, 2);
                }
                m = sorcererMin(m, max(5.10 - r, abs(p.y - 4.42) - .10) * .8, 6);
            }
        }
        // The dome with ribs.
        if (p.y > 4.2) {
            float3 q = p - float3(0, 4.2, 0); float l = length(q), rib = abs(fract(th / sorcererBay + .5) - .5) * sorcererBay * length(q.xz);
            float ring = abs(fract(asin(clamp(q.y / max(l, .01), -1., 1.)) / .2618) - .5) * .2618 * l;
            m = sorcererMin(m, (5.5 - l - .10 * smoothstep(.09, .06, rib) - .05 * smoothstep(.05, .03, .1309 * l - ring)) * .7, 7);
        }
        // The desk with what lies on it.
        float3 q = p - float3(0, .86, 2.5);
        float desk = sorcererCube(q, float3(1.95, .04, .68), .02);
        if (desk < 1.1) {
            m = sorcererMin(m, desk, 6);
            m = sorcererMin(m, sorcererCube(q + float3(0, .10, 0), float3(1.86, .07, .60), .01), 6);
            m = sorcererMin(m, sorcererCube(float3(abs(q.x) - 1.35, q.y + .48, q.z), float3(.42, .40, .52), .015), 6);
            // An open book.
            float3 b = q - float3(.02, .045, -.28); b.xz = turn(.10) * b.xz; float ax = abs(b.x);
            float page = .018 + .040 * sqrt(saturate(ax / .045)) * (1 - .55 * ax / .30);
            m = sorcererMin(m, max(max(ax - .30, abs(b.z) - .205), b.y - page) * .7, 5);
            m = sorcererMin(m, sorcererCube(b, float3(.315, .010, .22), .005), 9);
            // Books on a pile.
            for (int i = 0; i < 4; i++) { float3 k = q - float3(-1.12 + .02 * float(i % 2), .075 + .066 * float(i), .02); k.xz = turn(.5 * hash1(float(i) + 3.) - .1) * k.xz; float hh = .032; m = sorcererMin(m, max(sorcererCube(k, float3(.23 - .015 * float(i), hh, .165), .006), -sorcererCube(k - float3(.012, 0, -.02), float3(.235, hh - .007, .165), .002)), 9); m = sorcererMin(m, sorcererCube(k, float3(.22 - .015 * float(i), hh - .006, .155), .003), 5); }
            // Rolled maps.
            m = sorcererMin(m, max(sorcererCap(q, float3(.55, .075, .32), float3(1.18, .075, .12), .032), -sorcererCap(q, float3(.4, .075, .3676), float3(1.33, .075, .0724), .022)), 5);
            m = sorcererMin(m, sorcererCap(q, float3(.60, .075, .40), float3(1.22, .075, .22), .028), 5);
            // A small sphere of rings.
            float3 s = q - float3(.68, .46, .0); if (length(s) < .5) { m = sorcererMin(m, sorcererSphere(s, .23), 3); m = sorcererMin(m, max(length(s.xz) - .018 - .07 * smoothstep(-.33, -.42, s.y), s.y + .24), 3); }
            // Dividers and a lens.
            m = sorcererMin(m, sorcererCap(q, float3(-.42, .05, -.30), float3(-.62, .05, -.44), .008), 3); m = sorcererMin(m, sorcererCap(q, float3(-.42, .05, -.30), float3(-.68, .05, -.33), .008), 3);
            float3 le = q - float3(.52, .055, -.40); m = sorcererMin(m, sorcererTorus(le.xzy, .075, .010), 3); m = sorcererMin(m, sorcererCap(le, float3(.08, 0, .02), float3(.20, 0, .06), .010), 6);
        } else m = sorcererMin(m, desk - .9, 6);
        // The telescope.
        {
            const float3 c = float3(1.15, 1.95, 4.35), way = normalize(float3(-2.9, 1.25, .95)); float3 w = p - c; float al = dot(w, way), off = length(w - way * al), bound = length(w) - 1.9;
            if (bound < .6) {
                float R = al > .95 ? .155 : al > -.45 ? .118 : .085; float tube = max(off - R, abs(al - .10) - 1.25);
                tube = max(tube, -max(off - .13, .9 - al));
                m = sorcererMin(m, tube * .9, 3);
                for (int i = 0; i < 4; i++) { float a = -.95 + .47 * float(i); m = sorcererMin(m, max(off - (i < 1 ? .105 : .135), abs(al - a) - .022), 3); }
                m = sorcererMin(m, max(off - .045, abs(al + 1.30) - .13), 3);
                float3 up = normalize(float3(0, 1, 0) - way * way.y), f = w - up * .19; float al2 = dot(f, way); m = sorcererMin(m, max(length(f - way * al2) - .030, abs(al2 + .55) - .34), 3);
                m = sorcererMin(m, max(length(p.xz - c.xz) - .06, abs(p.y - 1.05) - .75), 6);
                m = sorcererMin(m, length(p - c + float3(0, .14, 0)) - .11, 3);
                for (int i = 0; i < 3; i++) { float a = 2.0944 * float(i) + .5; m = sorcererMin(m, sorcererCap(p, float3(c.x, 1.0, c.z), float3(c.x + cos(a) * .62, .02, c.z + sin(a) * .62), .032), 6); }
            } else m = sorcererMin(m, bound - .4, 3);
        }
        // The ring with candles that hangs from the dome.
        { float3 c = p - float3(0, 3.18, 4.2); float ring = sorcererTorus(c.xzy, .95, .030); m = sorcererMin(m, ring, 3); m = sorcererMin(m, sorcererTorus(c.xzy, .42, .02), 3);
          float a = atan2(c.z, c.x), g = fract(a / 1.0472 + .5) - .5; float3 s = float3(length(c.xz) * cos(g * 1.0472), c.y, length(c.xz) * sin(g * 1.0472)); m = sorcererMin(m, sorcererCap(s, float3(.42, 0, 0), float3(.95, 0, 0), .012), 3); m = sorcererMin(m, sorcererCap(s, float3(.95, 0, 0), float3(.03, 1.5, 0), .008), 3); }
        // Candles with what they stand on.
        for (int i = 0; i < sorcererCandles; i++) {
            float3 k = p - sorcererWicks[i]; float l = length(k.xz); if (l > .5 && l - .3 > m.x) continue;
            bool hangs = i > 9 && i < 16; float high = i < 5 ? sorcererWicks[i].y - .93 : hangs ? .15 : .24;
            m = sorcererMin(m, max(l - .024 + .003 * sin(k.y * 40. + float(i)), abs(k.y + .012 + high * .5) - high * .5), 4);
            m = sorcererMin(m, max(l - .06 - .02 * (k.y + high), abs(k.y + high + .015) - .008), 3);
            if (i > 4 && !hangs) { float b = sorcererWicks[i].y; m = sorcererMin(m, max(l - .014 - .015 * step(.94, cos((k.y) * 9.)), max(k.y + high, -(k.y + b))) * .9, 3); m = sorcererMin(m, max(l - .17 + (k.y + b) * 1.5, k.y + b - .11) * .8, 3); }
        }
        // A globe on the right, large rings on the left.
        { float3 k = p - float3(3.75, 1.12, 1.75); float l = length(k); if (l < 1.3) { m = sorcererMin(m, l - .52, 8); m = sorcererMin(m, sorcererTorus(k.xzy, .60, .03), 6); float3 e = k; e.xy = turn(.4) * e.xy; m = sorcererMin(m, sorcererTorus(e, .57, .016), 3); for (int i = 0; i < 4; i++) { float a = 1.5708 * float(i) + .6; m = sorcererMin(m, sorcererCap(k, float3(cos(a) * .6, 0, sin(a) * .6), float3(cos(a) * .42, -1.1, sin(a) * .42), .028), 6); } } else m = sorcererMin(m, l - 1.2, 6); }
        { float3 k = p - float3(-3.55, 1.45, 1.75); float l = length(k); if (l < 1.9) { m = sorcererMin(m, sorcererSphere(k, .68), 3); m = sorcererMin(m, max(length(k.xz) - .035 - .022 * step(.9, cos(k.y * 16.)), max(k.y + .70, -k.y - 1.45)), 6); m = sorcererMin(m, max(length(k.xz) - .30 + (k.y + 1.45) * .9, k.y + 1.2), 6); } else m = sorcererMin(m, l - 1.8, 3); }
        // A ladder at the shelves.
        { float a = -.98; float3 k = p; k.xz = turn(a) * k.xz; float3 e = float3(abs(k.x) - .24, k.y, k.z); m = sorcererMin(m, sorcererCap(e, float3(0, 0, 4.35), float3(0, 4.3, 5.05), .026), 6);
          float along = clamp(floor(k.y / .30 + .5), 1., 13.) * .30; m = sorcererMin(m, sorcererCap(k, float3(-.24, along, 4.35 + .7 * along / 4.3), float3(.24, along, 4.35 + .7 * along / 4.3), .016), 6); }
        return m;
    }
    float sorcererShade(float3 p, float3 d, float far) {
        float s = .015, c = 1;
        for (int i = 0; i < 46 && s < far; i++) { float2 h = sorcererRoom(p + d * s); if (h.y == 10.) return c; if (h.x < .0012) return 0; c = min(c, 26. * h.x / s); s += clamp(h.x, .012, .5); }
        return saturate(c);
    }
    constant float3 sorcererMoon = float3(-.4364, .4583, .7743);
    // Whether the moon shines there through a window, without what stands in the room.
    float sorcererBeam(float3 p) {
        float3 d = sorcererMoon; float A = dot(d.xz, d.xz), B = dot(p.xz, d.xz), C = dot(p.xz, p.xz) - 5.75 * 5.75, s = (-B + sqrt(max(B * B - A * C, 0.))) / A; float3 h = p + d * s;
        float th = atan2(h.x, h.z), id = floor(th / sorcererBay + .5), x = (th - id * sorcererBay) * 5.6;
        if (!sorcererIsWindow(id)) return 0;
        float bars = min(abs(x) - .022, abs(fract((h.y - 1.0) / .58 + .5) - .5) * .58 - .016);
        return step(sorcererArch(float2(x, h.y)), 0.) * smoothstep(0., .02, bars);
    }
    struct SorcererBaked { float4 a [[color(0)]]; float4 b [[color(1)]]; };
    fragment SorcererBaked sorcererTrace(Corner in [[stage_in]], constant World &u [[buffer(0)]]) {
        float pass = u.values.x; float2 seed = in.position.xy + pass * float2(17.3, 31.7);
        float2 j = hash22(seed) - .5, j2 = hash22(seed + 91.), j3 = hash22(seed + 171.); float spread = fract(hash2(in.position.xy + 7.) + floor(pass * .5) * .25);
        float2 p = (in.at * u.frame.zw + j) + u.frame.xy, mid = u.all.xy + u.all.zw * .5; float wide = sorcererNear(u);
        float2 g = (p - mid) / wide; float3 o = sorcererEye, d;
        bool live = u.values.y > .5;
        if (live) {
            // For the live screen: closer to the shelves, and out of focus as through a lens.
            o = sorcererEye2; float3x3 look = sorcererTurn2(); float2 q = (in.at - .5) * float2(1.7778, 1) + j / 1080.;
            float3 f = look[2], r = look[0], up = look[1]; d = normalize(f * 1.15 + r * q.x + up * q.y);
            float lens = sqrt(j2.x) * .055, a = j2.y * 6.2831853; float3 to = o + d * 3.2; o += (r * cos(a) + up * sin(a)) * lens; d = normalize(to - o);
        } else d = normalize(float3(sin(g.x), g.y, cos(g.x)));
        float s = .05; float2 h = float2(1, 0);
        for (int i = 0; i < 190 && s < 14.; i++) { h = sorcererRoom(o + d * s); if (h.x < .0008 * s || h.y == 10.) break; s += h.x; }
        float3 x = o + d * s, A = float3(0), B = float3(0); float M = 0;
        if (h.y == 10. || s >= 14.) {
            // The night outside: hills, stars, thin clouds. It counts as moonlight.
            float y = d.y; float cl = fbm2(d.xy / max(d.z, .2) * 4. + 7.); M = .10 * exp(-max(y, 0.) * 2.) + .13 * cl * cl; float2 st = float2(atan2(d.x, d.z), y) * 330.; float hs = hash2(floor(st) + 77.); M += step(.985, hs) * smoothstep(.5, .1, length(fract(st) - .5)) * fract(hs * 991.) * .9;
            float l = acos(clamp(dot(d, normalize(float3(-.42, .335, .92))), -1., 1.)); M += smoothstep(.050, .046, l) * (.85 + .3 * noise2(d.xy * 60.)) + .14 * exp(-l * 9.);
            if (y < .03 + .035 * noise2(float2(d.x * 6., 2.)) + .012 * noise2(float2(d.x * 40., 2.))) M = .012; s = 13.;
        } else {
            const float2 k = float2(1, -1); float e = .0012 * max(s, 1.);
            float3 n = normalize(k.xyy * sorcererRoom(x + k.xyy * e).x + k.yyx * sorcererRoom(x + k.yyx * e).x + k.yxy * sorcererRoom(x + k.yxy * e).x + k.xxx * sorcererRoom(x + k.xxx * e).x);
            int m = int(h.y + .5); float3 base = float3(.1); float shine = .08, hard = 18.; bool metal = false;
            float th = atan2(x.x, x.z);
            if (m == 1) { float2 b = float2(x.x / .16, x.z * .35 + hash1(floor(x.x / .16)) * 3.); float w = noise2(float2(x.x * 60., x.z * 2.)) * .6 + noise2(x.xz * float2(9., 1.) + hash1(floor(b.x)) * 30.) * .4; base = float3(.20, .105, .055) * (.45 + .8 * w) * (.75 + .4 * hash2(floor(b))) * (1 - .7 * smoothstep(.46, .5, abs(fract(b.x) - .5))); shine = .25; hard = 30.;
                float rr = length(x.xz - float2(0, 1.6)); if (rr < 3.0) { float ring = sorcererLines((x.xz - float2(0, 1.6)) / 3.0, .31, .004); base = mix(float3(.20, .035, .025), float3(.42, .25, .10), max(ring, smoothstep(.05, .0, abs(rr - 2.93)))) * (.6 + .6 * noise2(x.xz * 90.)); shine = .02; } }
            if (m == 2) {
                float id = floor(th / sorcererBay + .5), xx = (th - id * sorcererBay) * 5.6, r = length(x.xz), side = sorcererBay * 2.8 - abs(xx);
                float row = (x.y - .22) / .41, ri = floor(row), rf = fract(row) * .41, bx = xx / .052 + hash2(float2(ri, id + 40.)) * 5., bi = floor(bx), hc = hash2(float2(bi + 17., ri + id * 3. + 60.)), hd = hash2(float2(bi + 5., ri * 3. + id + 20.));
                base = float3(.14, .072, .036) * (.6 + .6 * noise2(float2(xx * 40., x.y * 3.)));
                if (side > .13 && x.y > .22 && x.y < 4.28 && rf > .036 && r > 5.33 && r < 5.56) {
                    base = hc < .35 ? float3(.23, .060, .032) : hc < .6 ? float3(.055, .095, .070) : hc < .78 ? float3(.30, .19, .085) : hc < .9 ? float3(.055, .060, .12) : float3(.38, .31, .21); base *= .55 + .8 * hd;
                    float line = max(max(stroke(rf - .085, .010, .002), stroke(rf - .20 - .05 * hd, .008, .002)), stroke(rf - .225 - .05 * hd, .004, .002)) * step(.4, hd); base = mix(base, float3(.75, .48, .18), line * .8); shine = .20 + line * .4; hard = 26.;
                }
            }
            if (m == 3) { base = float3(.80, .52, .22); metal = true; }
            if (m == 4) { base = float3(.80, .66, .44); shine = .15; }
            if (m == 5) { base = float3(.66, .53, .34) * (.85 + .2 * noise2(x.xz * 40.)); float3 q = x - float3(.02, .905, 2.22); q.xz = turn(.10) * q.xz; if (abs(q.x) < .30 && abs(q.z) < .2 && x.y < 1.) { float2 l = float2(abs(q.x), q.z); if (q.x < 0) { float b = step(.05, l.x) * step(l.x, .26) * step(abs(l.y), .165), w = abs(fract(l.y / .021) - .5); base *= 1 - .62 * b * smoothstep(.30, .16, w) * smoothstep(.25, .5, noise2(float2(l.x * 140., floor(l.y / .021) * 9.))); } else base *= 1 - .75 * sorcererLines((float2(q.x, q.z) - float2(.155, 0)) / .125, .43, .006); } }
            if (m == 6) { float w = noise2(float2(x.x * 3. + noise2(x.xz * 5.) * 2., x.z * 60. + x.y * 60.)); base = float3(.17, .070, .034) * (.5 + .85 * w); shine = .45; hard = 60.; }
            if (m == 7) base = float3(.20, .175, .155) * (.65 + .6 * fbm2(float2(th * 9., x.y * 2.5) * 2.)) * (x.y > 4.6 ? float3(.45, .50, .70) : float3(1));
            if (m == 8) { float3 q = normalize(x - float3(3.75, 1.12, 1.75)); q.xy = turn(.4) * q.xy; float land = fbm3(q * 2.3 + 5.); float2 l = float2(atan2(q.x, q.z), asin(clamp(q.y, -1., 1.))); base = mix(float3(.13, .17, .15), float3(.46, .31, .14), smoothstep(.46, .50, land)) * (.8 + .3 * noise2(q.xy * 30.)); base *= 1 - .45 * max(stroke(abs(fract(l.x / .2618) - .5) - .5, .03, .01), stroke(abs(fract(l.y / .2618) - .5) - .5, .03, .01)); base *= 1 - .6 * smoothstep(.02, .0, abs(land - .49)); shine = .4; hard = 70.; }
            if (m == 9) { float id = floor((x.y - .90) / .066); base = (hash1(id + 3.) < .5 ? float3(.22, .055, .035) : float3(.06, .10, .075)) * (.8 + .4 * noise2(x.xz * 60.)); shine = .25; hard = 24.; }
            float open = 1; for (int i = 1; i < 5; i++) { float l = .045 * float(i * i); open -= saturate(l - sorcererRoom(x + n * l).x) * .55 / l * .5; } open = saturate(open);
            float3 r = reflect(d, n);
            // Six places where candles are. Those near the middle throw shadows.
            // Each time only every other one, which counts twice: shadows are the dear part.
            for (int i = int(pass) & 1; i < 6; i += 2) {
                float3 at = i == 0 ? float3(-.61, 1.38, 2.52) : i == 1 ? float3(3.14, 2.20, 3.5) : i == 2 ? float3(1.50, 1.36, 2.4) : i == 3 ? float3(.95 * cos(spread * 6.2832), 3.50, 4.2 + .95 * sin(spread * 6.2832)) : i == 4 ? float3(-3.22, 2.12, 3.22) : x.x < 0 ? float3(-4.75, 1.95, .75) : float3(4.75, 1.95, .7);
                at += float3(j3.x - .5, j2.y - .5, j3.y - .5) * .10;
                float3 l = at - x; float far = length(l); l /= far; float power = 2. * (i == 0 ? 1.0 : i == 1 ? 1.7 : i == 2 ? .8 : i == 3 ? 5.2 : 1.5); float fall = power / (.05 + far * far);
                float dif = saturate(dot(n, l)), sp = pow(saturate(dot(r, l)), metal ? 30. : hard) * (metal ? 1.6 : shine);
                if (dif + sp < .001 || fall < .003) continue;
                float dark = sorcererShade(x + n * .004, l, far - .16);
                float3 c = float3(1., .56, .22) * fall * dark * (metal ? base * (dif * .22 + sp * 2.2) : base * dif + float3(sp));
                if (i < 3) A += c; else B += c;
            }
            // Light that comes back from everywhere.
            float3 all = base * open * (metal ? .3 : 1.); A += all * float3(1., .52, .24) * .035 / (1 + .10 * dot(x - float3(0, 1.2, 2.6), x - float3(0, 1.2, 2.6))) * 4.; B += all * float3(1., .55, .27) * .13;
            if (metal) { float env = pow(saturate(noise2(r.xy * 3.1 + r.z * 2.3)), 2.5); A += base * float3(1., .62, .30) * env * .16 * open; B += base * float3(1., .66, .36) * pow(saturate(r.y), 3.) * .20 * open; }
            if (m == 4) { float up = 9; for (int i = 0; i < sorcererCandles; i++) up = min(up, length((x - sorcererWicks[i]) * float3(1.6, 1, 1.6))); A += float3(1., .50, .20) * exp(-up * 11.) * .75; }
            float md = saturate(dot(n, sorcererMoon)); if (md > 0 && sorcererBeam(x) > 0) M += dot(base, float3(.3, .4, .3)) * md * 1.9 * sorcererShade(x + n * .004, sorcererMoon, 9.);
            M += dot(base, float3(.3, .4, .3)) * open * (.022 + .05 * saturate(n.y));
        }
        // Moonlight in the dust of the air.
        float beam = 0; for (int i = 0; i < 26; i++) { float w = (float(i) + j3.x) / 26. * min(s, 9.); beam += sorcererBeam(o + d * w); }
        M += beam / 26. * min(s, 9.) * .085; B += float3(1., .5, .2) * .0016 * min(s, 9.);
        SorcererBaked c; c.a = float4(min(A, 4.), 1 / (1 + s)); c.b = float4(min(B, 4.), min(M, 4.)); return c;
    }
    fragment float4 sorcererKeep(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        float4 c = t.sample(sharp, float2(in.at.x, 1 - in.at.y)) / u.values.x;
        float4 o = float4(sqrt(c.rgb * .5), u.values.y > .5 ? c.a : sqrt(c.a * .5));
        return o + (hash2(in.position.xy + u.values.y * 7.) - .5) / 255.;
    }
    """
}

/// The observatory as pictures: for each screen its part, and one for the live screen. Made on the graphics chip while the start runs.
/// Two pictures for each: light of the near candles with the depth, and light of the others with the moon.
final class SorcererRoom: @unchecked Sendable {
    private let device: MTLDevice, frames: [CGRect], ready = DispatchGroup(), lock = NSLock()
    private var made: MTLTexture?
    private var screensDone = false
    private static let passes = 8, strips = 24

    init(_ device: MTLDevice, _ frames: [CGRect], _ tools: String) {
        (self.device, self.frames) = (device, frames.isEmpty ? [CGRect(x: 0, y: 0, width: 1920, height: 1080)] : frames)
        nothing = Self.empty(device, 8, 8, (max(frames.count, 1) + 1) * 2, .rgba8Unorm, [.shaderRead])
        ready.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let one = paint(tools)
            lock.withLock { (made, screensDone, whole) = (one, one != nil, one != nil) }
            ready.leave()
        }
        // Or a check would measure this work, not its own.
        if isChecked { ready.wait() }
    }
    /// Only a check waits for it. Until it is there, everything is black.
    let isChecked = CommandLine.arguments.contains { $0.hasPrefix("--check-world") && $0 != "--check-world-load" }
    /// The screens come first, the live screen a little later.
    var isReady: Bool { lock.withLock { screensDone } }
    var isWhole: Bool { lock.withLock { made != nil && whole } }
    private var whole = false
    var textures: [MTLTexture] {
        if isChecked { ready.wait() }
        return [lock.withLock { made } ?? nothing].compactMap { $0 }
    }
    private let nothing: MTLTexture?
    private func paint(_ tools: String) -> MTLTexture? {
        let wide = 1920, high = 1080, many = frames.count + 1
        func empty(_ w: Int, _ h: Int, _ count: Int, _ format: MTLPixelFormat, _ usage: MTLTextureUsage) -> MTLTexture? { Self.empty(device, w, h, count, format, usage) }
        guard let queue = device.makeCommandQueue(), let all = empty(wide, high, many * 2, .rgba8Unorm, [.shaderRead, .renderTarget]),
              let a = empty(wide, high, 1, .rgba16Float, [.shaderRead, .renderTarget]), let b = empty(wide, high, 1, .rgba16Float, [.shaderRead, .renderTarget]) else { return nil }
        do {
            let library = try device.makeLibrary(source: tools + SorcererArt.common + SorcererArt.room, options: nil), form = MTLRenderPipelineDescriptor()
            form.vertexFunction = library.makeFunction(name: "worldCorner")
            form.fragmentFunction = library.makeFunction(name: "sorcererTrace")
            for index in 0..<2 {
                let target = form.colorAttachments[index]!
                target.pixelFormat = .rgba16Float
                target.isBlendingEnabled = true
                (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor, target.sourceAlphaBlendFactor, target.destinationAlphaBlendFactor) = (.one, .one, .one, .one)
            }
            let trace = try device.makeRenderPipelineState(descriptor: form), last = MTLRenderPipelineDescriptor()
            last.vertexFunction = form.vertexFunction
            last.fragmentFunction = library.makeFunction(name: "sorcererKeep")
            last.colorAttachments[0].pixelFormat = .rgba8Unorm
            let keep = try device.makeRenderPipelineState(descriptor: last), whole = frames.reduce(frames[0]) { $0.union($1) }
            var latest: MTLCommandBuffer?
            let pause = 1.2
            func draw(_ state: MTLRenderPipelineState, _ targets: [(MTLTexture, Int)], clear: Bool, _ uniforms: WorldUniforms, _ texture: MTLTexture? = nil, strip: Int = 0, of strips: Int = 1) {
                var uniforms = uniforms
                let pass = MTLRenderPassDescriptor()
                for (index, target) in targets.enumerated() {
                    pass.colorAttachments[index].texture = target.0
                    pass.colorAttachments[index].slice = target.1
                    pass.colorAttachments[index].loadAction = clear ? .clear : .load
                    pass.colorAttachments[index].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                    pass.colorAttachments[index].storeAction = .store
                }
                // Small bites, so that what is on the screens keeps moving.
                guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
                encoder.setRenderPipelineState(state)
                encoder.setScissorRect(MTLScissorRect(x: 0, y: high * strip / strips, width: wide, height: high * (strip + 1) / strips - high * strip / strips))
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WorldUniforms>.stride, index: 0)
                encoder.setFragmentTexture(texture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                buffer.commit()
                buffer.waitUntilCompleted()
                latest = buffer
                // And a pause after each. What it took itself counts, not how long it had to wait.
                let took = buffer.gpuEndTime - buffer.gpuStartTime
                if !isChecked { Thread.sleep(forTimeInterval: min(took * pause, 0.02)) }
            }
            for index in 0..<many {
                if index == frames.count {
                    lock.withLock { (made, screensDone) = (all, true) }
                }
                var uniforms = WorldUniforms()
                let frame = index < frames.count ? frames[index] : CGRect(x: 0, y: 0, width: wide, height: high)
                uniforms.frame = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
                uniforms.all = SIMD4(Float(whole.minX), Float(whole.minY), Float(whole.width), Float(whole.height))
                let passes = index < frames.count ? Self.passes : Self.passes * 3
                for pass in 0..<passes {
                    uniforms.values = SIMD4(Float(pass), index < frames.count ? 0 : 1, 0, 0)
                    for strip in 0..<Self.strips { draw(trace, [(a, 0), (b, 0)], clear: pass == 0 && strip == 0, uniforms, strip: strip, of: Self.strips) }
                }
                uniforms.values = SIMD4(Float(passes), 1, 0, 0)
                draw(keep, [(all, index)], clear: true, uniforms, a)
                uniforms.values.y = 0
                draw(keep, [(all, index + many)], clear: true, uniforms, b)
            }
            latest?.waitUntilCompleted()
            return all
        } catch {
            NSLog("The study cannot be drawn: \(error)")
            print("The study cannot be drawn: \(error)")
            return nil
        }
    }
    private static func empty(_ device: MTLDevice, _ w: Int, _ h: Int, _ count: Int, _ format: MTLPixelFormat, _ usage: MTLTextureUsage) -> MTLTexture? {
        let form = MTLTextureDescriptor()
        form.textureType = count > 1 ? .type2DArray : .type2D
        (form.pixelFormat, form.width, form.height, form.arrayLength, form.usage, form.storageMode) = (format, w, h, count, usage, .private)
        return device.makeTexture(descriptor: form)
    }
}

/// Where everything is on the live screen.
@MainActor enum SorcererDesk {
    private static let most = 12
    private struct Spot { var middle: CGPoint; var radius: CGFloat; var text: CGPoint; var wide: CGFloat }

    /// One spot for each AI. Few of them get larger plates.
    private static func spots(_ count: Int, _ size: CGSize) -> [Spot] {
        guard count > 0 else { return [] }
        let u = min(size.width / 1920, size.height / 1080), columns = count < 3 ? 1 : count < 9 ? 2 : 3, rows = (count + columns - 1) / columns
        let left = 84 * u, right = size.width - 60 * u, low = 196 * u, high = size.height - 236 * u
        let w = (right - left) / CGFloat(columns), h = min((high - low) / CGFloat(rows), 330 * u), radius = min(h * 0.425, count == 1 ? 150 * u : 128 * u)
        let top = (high + low) / 2 + h * CGFloat(rows) / 2
        return (0..<count).map { index in
            let row = index / columns, column = index % columns, inset = count < 3 ? 330 * u : 0
            // Every other row is moved a little, as things on a wall are.
            let x = left + inset + CGFloat(column) * w + radius * 1.25 + (columns == 2 && row % 2 == 1 ? 34 * u : 0), y = top - (CGFloat(row) + 0.5) * h
            let start = x + radius * 1.42 + 6 * u
            return Spot(middle: CGPoint(x: x, y: y), radius: radius, text: CGPoint(x: start, y: y), wide: left + inset + CGFloat(column + 1) * w - start - 22 * u)
        }
    }
    static func marks(_ content: Board.Content, _ size: CGSize) -> [SIMD4<Float>] {
        let plain = World.marks(content, most: most), all = spots(plain.count / 2, size)
        return all.enumerated().flatMap { index, spot in
            [SIMD4(Float(spot.middle.x), Float(spot.middle.y), Float(spot.radius), plain[index * 2 + 1].x),
             SIMD4(plain[index * 2].x, plain[index * 2].y, plain[index * 2].w, plain[index * 2].z)]
        }
    }

    private static let white = NSColor(srgbRed: 1, green: 0.94, blue: 0.84, alpha: 1), soft = NSColor(srgbRed: 0.86, green: 0.74, blue: 0.58, alpha: 1)
    private static func color(_ one: Agents.Session) -> NSColor {
        one.isWaiting ? NSColor(srgbRed: 0.50, green: 0.90, blue: 0.78, alpha: 1) : one.state == .working ? NSColor(srgbRed: 1, green: 0.70, blue: 0.33, alpha: 1)
            : one.state == .finished ? NSColor(srgbRed: 1, green: 0.88, blue: 0.58, alpha: 1) : NSColor(srgbRed: 1, green: 0.47, blue: 0.36, alpha: 1)
    }
    /// Two lines if one is not enough.
    private static func lines(_ title: String, _ font: NSFont, _ wide: CGFloat) -> [String] {
        func fits(_ words: String) -> Bool { (words as NSString).size(withAttributes: [.font: font, .kern: 0]).width <= wide - 1 }
        let words = title.split(separator: " ").map(String.init)
        guard !fits(title), let many = (1..<max(words.count, 1)).last(where: { fits(words.prefix($0).joined(separator: " ")) }) else { return [title] }
        return [words.prefix(many).joined(separator: " "), words.dropFirst(many).joined(separator: " ")]
    }
    static func write(_ canvas: Canvas, _ content: Board.Content) {
        let u = canvas.unit, w = canvas.size.width, h = canvas.size.height
        func serif(_ points: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { Canvas.font(points * u, weight, design: .serif) }
        canvas.context.setShadow(offset: .zero, blur: 10 * u * canvas.scale, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.95))
        canvas.text(Say.clock(content.now), serif(128, .light), white, x: 84 * u, y: h - 152 * u)
        canvas.text(Say.day(content.now), serif(30), soft, x: 90 * u, y: h - 198 * u)
        let events = content.events.prefix(3), edge = w - 84 * u
        if !events.isEmpty { canvas.text("Next", serif(24, .medium), soft, x: edge, y: h - 76 * u, .right) }
        for (index, one) in events.enumerated() {
            let y = h - (118 + CGFloat(index) * 40) * u, time = canvas.text(Say.time(one.start), serif(27, .medium), index == 0 ? white : soft, x: edge, y: y, .right)
            canvas.text(one.title, serif(27, index == 0 ? .medium : .regular), index == 0 ? white : soft, x: edge - max(time, 128 * u) - 22 * u, y: y, .right, wide: 620 * u)
        }
        let shown = Array(content.sessions.prefix(most)), few = shown.count < 3, small = shown.count > 8
        for (one, spot) in zip(shown, spots(shown.count, canvas.size)) {
            let name = few ? 42 : small ? 26 : 32, state = few ? 29 : small ? 20 : 24, more = few ? 25 : small ? 18.5 : 21.0
            let gap = CGFloat(state) * 1.42 * u
            let title = lines(one.title, serif(CGFloat(name), .semibold), spot.wide), line = CGFloat(name) * 1.14 * u, y = spot.text.y - (title.count > 1 ? line / 2 : 0)
            for (index, part) in title.reversed().enumerated() { canvas.text(part, serif(CGFloat(name), .semibold), white, x: spot.text.x, y: y + gap * 0.62 + CGFloat(index) * line, wide: spot.wide) }
            var words = Say.state(one, at: content.now)
            if let progress = one.progress, one.state == .working { words = Say.percent(progress) + ", " + words }
            // The narrow ones have no room for more.
            if small { words = words.replacingOccurrences(of: "agents working, ETA about", with: "agents, ETA").replacingOccurrences(of: "agent working, ETA about", with: "agent, ETA") }
            canvas.text(words.prefix(1).uppercased() + words.dropFirst(), serif(CGFloat(state), .medium), color(one), x: spot.text.x, y: y - gap * 0.40, wide: spot.wide)
            let doing = one.state == .working ? one.doing : nil
            canvas.text([one.project, doing].compactMap { $0 }.joined(separator: "  \u{00b7}  "), serif(CGFloat(more)), soft, x: spot.text.x, y: y - gap * 1.36, wide: spot.wide)
        }
        if shown.isEmpty {
            canvas.text("No Claude Code sessions today", serif(44, .medium), white, x: w / 2, y: h * 0.48 + 4 * u, .center)
            canvas.text("The plate waits for the first spark.", serif(26), soft, x: w / 2, y: h * 0.48 - 40 * u, .center)
        } else {
            let rest = content.sessions.count - shown.count
            canvas.text(Say.summary(content) + (rest > 0 ? ", \(rest) more not shown" : ""), serif(28), white, x: 90 * u, y: 72 * u, wide: w - 760 * u)
        }
        for (name, share, x) in [("Processor", content.processor, w - 476 * u), ("Memory", content.memory, w - 204 * u)] {
            canvas.text(Say.percent(share), serif(34, .medium), white, x: x, y: 92 * u)
            canvas.text(name, serif(22), soft, x: x, y: 62 * u)
        }
    }
}

private enum SorcererSound {
    /// Many short bright grains, as sparks sound. `rate` gives how many in a second.
    static func sparks(_ length: Double, _ seed: UInt64, tone: Double = 5200, _ rate: (Double) -> Double) -> [Double] {
        var noise = Tone.Noise(seed), dice = Tone.Noise(seed + 77), low = Tone.Filter(), level = 0.0, fall = 0.99, old = 0.0
        return (0..<Int(length * Tone.rate)).map { i in
            let t = Double(i) / Tone.rate
            if abs(dice.next()) < rate(t) / Tone.rate { let one = abs(dice.next()); level += 0.15 + one * one * one; fall = exp(-1 / (Tone.rate * (0.0006 + 0.005 * abs(dice.next())))) }
            level *= fall
            let x = low.next(noise.next() * min(level, 1.4), tone, ring: 0.3), high = x - old
            old = x
            return high * 1.5 + x * 0.35
        }
    }
    static func step(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }
    /// Metal that rings, at frequencies that do not fit each other.
    static func bell(_ t: Double, _ f: Double, _ down: Double) -> Double {
        t < 0 ? 0 : [(1.0, 1.0, 1.0), (2.76, 0.5, 0.6), (5.40, 0.25, 0.33), (8.93, 0.12, 0.2)].reduce(0) { $0 + sin(2 * .pi * f * $1.0 * t) * $1.1 * exp(-t / (down * $1.2)) } * min(t / 0.002, 1)
    }
    /// A deep hit that falls.
    static func drum(_ t: Double, _ from: Double, _ to: Double, _ down: Double) -> Double {
        guard t >= 0 else { return 0 }
        return sin(2 * .pi * (to * t + (from - to) / 14 * (1 - exp(-14 * t)))) * min(t / 0.004, 1) * exp(-t / down)
    }
    /// Air that is torn: noise with a pitch that `pitch` gives, as loud as `loud`.
    static func air(_ length: Double, _ seed: UInt64, ring: Double = 0.55, pitch: (Double) -> Double, loud: (Double) -> Double) -> [Double] {
        var noise = Tone.Noise(seed), filter = Tone.Filter()
        return (0..<Int(length * Tone.rate)).map { i in let t = Double(i) / Tone.rate; _ = filter.next(noise.next(), pitch(t), ring: ring); return filter.middle * loud(t) }
    }
    static func finish(_ length: Double, room: Double, wet: Float, gain: Double = 1, _ wave: (Int, Double) -> Double) -> [Float] {
        let dry = Tone.make(length) { t in wave(Int(t * Tone.rate + 0.5), t) * gain }, all = Tone.room(dry, size: room, wet: wet), peak = all.reduce(Float(0)) { max($0, abs($1)) }
        return peak > 0.93 ? all.map { $0 * 0.93 / peak } : all
    }

    static let all: [String: @Sendable () -> [Float]] = [
        "enter": {
            let length = 8.4, hits = [0.25, 0.80, 1.25], tear = 4.3, run = 5.5
            func turned(_ t: Double) -> Double { let x = max(t - 1.55, 0); return 0.42 * x + 0.30 * x * x + 0.22 * x * x * x }
            let grains = sparks(length, 3) { t in
                let strike = hits.reduce(0.0) { $0 + (t >= $1 ? 2600 * exp(-(t - $1) * 7) : 0) }, near = 0.55 + 0.45 * cos(2 * .pi * turned(t))
                return strike + (t < tear ? 2300 * step(1.5, 4.2, t) * near : t < run ? 1500 + 5000 * exp(-(t - tear) * 5) : 3200 * (1 - step(7.0, 8.3, t)))
            }
            let whirl = air(length, 11, ring: 0.80, pitch: { t in 240 + 1500 * pow(step(1.5, 4.3, t), 2) }, loud: { t in t < tear ? step(1.5, 4.2, t) * (0.55 + 0.45 * cos(2 * .pi * turned(t))) * 0.34 : 0.34 * exp(-(t - tear) * 14) })
            let rush = air(length, 21, ring: 0.45, pitch: { t in 180 + 2300 * exp(-pow((t - 6.9) / 0.6, 2)) }, loud: { t in 0.75 * exp(-pow((t - 6.85) / 0.66, 2)) + (t > tear ? 0.75 * exp(-(t - tear) * 4.5) : 0) })
            var low = Tone.Voice(), low2 = Tone.Voice(), high = Tone.Voice(), soft = Tone.Filter()
            return finish(length, room: 2.8, wet: 0.34, gain: 0.92) { i, t in
                let rise = step(1.6, 4.25, t) * (t < tear ? 1 : exp(-(t - tear) * 9)), f = 41 * pow(2, 1.0 * step(1.6, 4.3, t))
                let drone = soft.next(low.saw(f) + low2.saw(f * 1.503), 180 + 900 * rise, ring: 0.2) * 0.24 * rise + high.next(f * 12) * 0.025 * rise * rise
                let strikes = hits.enumerated().reduce(0.0) { $0 + bell(t - $1.element, 1900 + 330 * Double($1.offset), 0.09) * 0.11 + drum(t - $1.element, 160, 70, 0.10) * 0.22 }
                let boom = drum(t - tear, 120, 33, 0.95) * 0.95 + bell(t - tear, 131, 1.5) * 0.10, second = drum(t - 6.4, 72, 29, 0.8) * 0.55
                // It ends in the open: a wide chord of bowed metal.
                let calm = step(6.6, 7.9, t) * exp(-max(t - 7.6, 0) * 1.6), chord = [98.0, 146.8, 220.0, 293.7, 440.0].enumerated().reduce(0.0) { $0 + sin(2 * .pi * $1.element * t * (1 + 0.0004 * Double($1.offset))) / (1 + Double($1.offset) * 0.7) } * 0.075 * calm
                return grains[i] * 0.62 + whirl[i] + rush[i] + drone + strikes + boom + second + chord
            }
        },
        "wake": {
            let length = 3.2, grains = sparks(length, 5) { t in 2600 * step(0.3, 0.9, t) * (1 - step(1.9, 3.0, t)) + 1200 * exp(-t * 14) }
            let rush = air(length, 7, ring: 0.5, pitch: { t in 220 + 1700 * exp(-pow((t - 1.7) / 0.5, 2)) }, loud: { t in 0.65 * exp(-pow((t - 1.65) / 0.6, 2)) })
            return finish(length, room: 2.0, wet: 0.32) { i, t in
                grains[i] * 0.55 + rush[i] + drum(t - 0.35, 95, 45, 0.45) * 0.55 + [196.0, 293.7, 440.0].reduce(0.0) { $0 + sin(2 * .pi * $1 * t) } * 0.055 * step(0.9, 1.9, t) * exp(-max(t - 1.9, 0) * 1.8)
            }
        },
        "away": {
            let length = 5.0, grains = sparks(length, 9) { t in 2200 * step(0, 0.4, t) * (1 - step(1.6, 3.4, t)) }
            let rush = air(length, 13, ring: 0.5, pitch: { t in 160 + 900 * exp(-pow((t - 1.5) / 0.7, 2)) }, loud: { t in 0.6 * exp(-pow((t - 1.6) / 0.9, 2)) })
            return finish(length, room: 3.0, wet: 0.40) { i, t in
                grains[i] * 0.45 + rush[i] + drum(t - 0.1, 70, 36, 1.2) * 0.5 + [73.4, 110.0, 164.8, 220.0].reduce(0.0) { $0 + sin(2 * .pi * $1 * t + 0.4 * sin(2 * .pi * 0.3 * t)) } * 0.065 * step(0.3, 2.2, t) * (1 - step(3.0, 5.0, t))
            }
        },
        "done": {
            let grains = sparks(2.4, 15) { t in 900 * (1 - step(0.9, 1.2, t)) + (t > 1.15 ? 1700 * exp(-(t - 1.15) * 3.5) : 0) }
            return finish(2.6, room: 2.2, wet: 0.38) { i, t in
                (i < grains.count ? grains[i] * 0.34 : 0) + [(0.0, 293.7), (0.38, 440.0), (0.76, 587.3), (1.15, 880.0)].reduce(0.0) { $0 + bell(t - $1.0, $1.1, 0.85) * ($1.0 > 1 ? 0.15 : 0.11) } + drum(t - 1.15, 110, 73.4, 0.6) * 0.30
            }
        },
        "alert": {
            let grains = sparks(2.8, 19, tone: 3200) { t in (t > 0.5 ? 3600 * exp(-(t - 0.5) * 3) : 60) + 240 * step(0.6, 1.0, t) }, tear = air(2.8, 23, ring: 0.6, pitch: { t in 150 + 1500 * exp(-max(t - 0.5, 0) * 8) }, loud: { t in t < 0.5 ? 0.12 * t : 0.7 * exp(-(t - 0.5) * 5) })
            return finish(2.8, room: 2.0, wet: 0.34) { i, t in
                grains[i] * 0.55 + tear[i] + drum(t, 90, 58, 0.35) * 0.5 + drum(t - 0.52, 130, 31, 0.8) * 0.85 + (bell(t - 0.52, 117, 0.9) + bell(t - 0.55, 165.5, 0.7)) * 0.16
            }
        },
        "ping": {
            let grains = sparks(1.2, 25) { t in 3600 * exp(-t * 5) + (t > 0.14 ? 3200 * exp(-(t - 0.14) * 4.5) : 0) }, rush = air(1.2, 27, ring: 0.6, pitch: { t in 500 + 1500 * step(0, 0.3, t) }, loud: { t in 0.55 * min(t / 0.01, 1) * exp(-t * 6) })
            return finish(1.2, room: 1.1, wet: 0.26) { i, t in grains[i] * 0.55 + rush[i] + drum(t, 130, 62, 0.16) * 0.40 + drum(t - 0.18, 105, 49, 0.24) * 0.45 }
        },
        "on": {
            let grains = sparks(0.7, 29) { t in 3000 * exp(-t * 9) }
            return finish(0.7, room: 1.0, wet: 0.28) { i, t in grains[i] * 0.55 + bell(t, 740, 0.25) * 0.14 + drum(t, 140, 80, 0.09) * 0.3 }
        },
        "lock": {
            let rush = air(0.8, 31, ring: 0.5, pitch: { t in 1700 * exp(-t * 7) + 90 }, loud: { t in 0.7 * min(t / 0.01, 1) * exp(-t * 5) })
            return finish(0.8, room: 1.4, wet: 0.3) { i, t in rush[i] + drum(t - 0.24, 95, 36, 0.35) * 0.8 }
        },
        "open": {
            let length = 6.6, grains = sparks(length, 33) { t in 1500 * step(0, 0.5, t) * (0.6 + 0.4 * cos(t * 11)) + (t > 0.75 ? 3000 * exp(-(t - 0.75) * 4) : 0) - 600 * step(5.8, 6.6, t) }
            let rush = air(length, 35, ring: 0.5, pitch: { t in 260 + 900 * exp(-pow((t - 0.8) / 0.25, 2)) + 500 * exp(-pow((t - 6.0) / 0.3, 2)) }, loud: { t in 0.5 * exp(-pow((t - 0.8) / 0.25, 2)) + 0.06 + 0.3 * exp(-pow((t - 6.0) / 0.3, 2)) })
            return finish(length, room: 2.0, wet: 0.3, gain: 0.85) { i, t in grains[i] * 0.42 * (1 - step(6.0, 6.6, t)) + rush[i] + drum(t - 0.75, 110, 44, 0.5) * 0.7 + sin(2 * .pi * 73.4 * t) * 0.07 * step(0.8, 1.6, t) * (1 - step(5.4, 6.4, t)) }
        },
    ]
}
