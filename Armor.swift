import AppKit
import EventKit

// What Iron Man draws: the power-up and the night flight, and the board with what the Mac is doing.

enum Armor {
    static let ice = NSColor(red: 0.45, green: 0.86, blue: 1, alpha: 1), gold = NSColor(red: 1, green: 0.74, blue: 0.30, alpha: 1)
    static let red = NSColor(red: 1, green: 0.25, blue: 0.18, alpha: 1)

    /// Goes after the common part in Show.swift.
    static let shader = """
    float4 hexagon(float2 p) {
        float2 s = float2(1, 1.7320508);
        float4 c = floor(float4(p, p - float2(.5, 1)) / s.xyxy) + .5;
        float4 h = float4(p - c.xy * s, p - (c.zw + .5) * s);
        return dot(h.xy, h.xy) < dot(h.zw, h.zw) ? float4(h.xy, c.xy) : float4(h.zw, c.zw + 9.3);
    }
    float thin(float x, float w) { return smoothstep(w + 1., w, abs(x)); }

    // Rings that fly in from different depths, lock, and leave again. s: their size, t: since they began.
    float3 rings(float2 q, float t, float s, float leave, float3 cold, float3 gold) {
        float3 c = float3(0);
        if (t <= 0) return c;
        float r = length(q), a = atan2(q.y, q.x) / 6.2831853 + .5;
        float out = max(0., t - leave), gone = 1 - smoothstep(0., .55, out);
        for (int k = 0; k < 9; k++) {
            float fk = float(k), u = t - .07 * fk;
            if (u <= 0) continue;
            float zoom = 1 + (1.4 + .55 * fk) * exp(-u * 5.) + out * out * (2. + fk);
            float R = s * (.15 + .058 * fk + .012 * float(k % 3)) * zoom, way = k % 2 == 0 ? 1. : -1.;
            float turn = a + way * (.035 * u * (3. + float(k % 4)) - .55 * exp(-u * 3.2)) + fk * .137;
            float light = smoothstep(0., .3, u) * gone;
            float n = float(int4(3, 5, 2, 7)[k % 4]), part = fract(turn * n), full = step(part, .62 + .07 * float(k % 3));
            float line = 0;
            if (k == 2 || k == 6) {
                // Fine ticks, every tenth a long one.
                float g = turn * 180., long10 = step(fract(turn * 18.), .1);
                float deep = s * (k == 2 ? .017 : .024) * (1 + long10 * .8) * zoom;
                line = step(abs(r - R), deep * .5) * smoothstep(.30, .16, abs(fract(g) - .5));
            } else if (k == 4) {
                line = thin(r - R, s * .007 * zoom) * full * .55 + thin(r - R - s * .015 * zoom, .4);
            } else {
                line = thin(r - R, .7) * full + .16 * thin(r - R, .3);
            }
            c += (k == 4 || k == 7 ? gold : cold) * line * light;
            c += cold * exp(-abs(r - R) / (s * .02)) * .05 * light;
        }
        // The core.
        float on = smoothstep(0., .35, t) * gone, beat = .85 + .15 * sin(t * 9.);
        c += (cold * .6 + .4) * (smoothstep(s * .05, s * .042, r) * 1.1 + exp(-r / (s * .055)) * .9) * on * beat;
        float cell = abs(fract(a * 10. + t * .06) - .5);
        c += cold * step(abs(r - s * .085), s * .014) * step(cell, .36) * on * .9;
        c += cold * thin(r - s * .108, 1.) * on;
        return c;
    }

    float spark(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
    // Round tops with sharp valleys, as clouds have.
    float puffs(float2 p) {
        return abs(2 * soft(p) - 1) * .52 + abs(2 * soft(p * 2.1 + 5.) - 1) * .27 + abs(2 * soft(p * 4.3 + 9.) - 1) * .14 + abs(2 * soft(p * 8.9 + 3.) - 1) * .07;
    }

    // Above the clouds at night.
    float3 flight(float2 p, float2 size, float2 local, float time, float4 span, float2 moonAt) {
        float unit = size.y, h = local.y / unit, x = (p.x - moonAt.x) / unit, hor = .40;
        float3 c = mix(float3(.075, .135, .20), float3(.004, .008, .020), smoothstep(hor, 1.05, h));
        c += float3(.10, .20, .26) * exp(-abs(h - hor) * 13.);
        // Stars.
        float2 g = local / 3., id = floor(g);
        float star = step(.9978, spark(id)) * smoothstep(hor + .06, .9, h) * smoothstep(.5, .1, length(fract(g) - .5));
        c += float3(.8, .9, 1.) * star * (.45 + .4 * sin(time * (.6 + 2. * spark(id + 4.)) + 80. * spark(id + 2.)));
        // The moon, on the screen where the user was.
        float2 m = float2(x - .42, h - .80);
        float md = length(m), disc = smoothstep(.052, .049, md);
        c = mix(c, float3(.80, .87, .92) * (.80 + .28 * cloud(m * 38. + 7.)), disc);
        c += float3(.30, .42, .50) * (exp(-md * 9.) * .42 + exp(-md * 2.6) * .16) * (1 - disc);
        // Thin high clouds.
        float high = cloud(float2(x * 1.3 + time * .008, h * 7.));
        c += float3(.10, .15, .19) * smoothstep(.52, .85, high) * smoothstep(hor, .62, h) * .55;

        // The one that flies past, on every screen in turn.
        float every = 19., lap = fract((time + 13.) / every) * every, wide = span.y - span.x;
        float X = span.x - 500. + (wide + 1000.) * lap / 6.5, dx = X - p.x;
        float Y = unit * (.60 + .085 * sin(p.x / 1500. + floor((time + 13.) / every) * 2.));
        float there = step(lap, 11.);
        float near = 0;
        if (there > 0) {
            float2 to = float2(dx, local.y - Y);
            float tail = dx > 0 ? exp(-dx / 1300.) : 0, w = 1.1 + max(dx, 0.) * .0045;
            float wobble = (soft(float2(p.x / 70., time * .6)) - .5) * min(max(dx, 0.) * .012, 12.);
            float line = exp(-abs(local.y - Y + wobble) / w);
            c += float3(.55, .85, 1.) * line * tail * .85;
            float d = length(to);
            c += (float3(1., .80, .46) * exp(-d / 5.) * 1.6 + float3(.45, .82, 1.) * exp(-d / 34.) * .55);
            near = exp(-dx * dx / 160000.) * .7;
        }

        // The sea of clouds below: banks behind each other, the near ones larger and faster.
        float moonlit = .35 + .75 * exp(-x * x * .7);
        for (int k = 0; k < 7; k++) {
            float f = float(k) / 6., many = mix(9., 1.5, sqrt(f)), tall = mix(.016, .15, f);
            float base = hor - .012 - .40 * pow(f, 1.25);
            float2 q = float2(x * many + time * mix(.012, .05, f) + float(k) * 13.7, h * many * 1.15 + float(k) * 3.1);
            float top = base + tall * (puffs(q) * 1.25 + .55 * (soft(float2(q.x * .37, float(k))) - .5));
            float d = top - h;
            if (d < 0) continue;
            float cover = smoothstep(0., mix(.004, .028, f), d);
            // The light comes from above: thin tops shine, folds stay dark.
            float body = puffs(q * 1.7 + float2(2.3, 7.1)), rim = exp(-d / mix(.010, .060, f));
            float3 deep = mix(float3(.080, .145, .205), float3(.012, .022, .038), f);
            float3 bright = mix(float3(.24, .36, .45), float3(.50, .62, .72), f);
            float3 white = mix(deep, bright, clamp(rim * (.35 + .95 * body) + .16 * body, 0., 1.) * moonlit);
            white += float3(.35, .65, .95) * near * (rim * .6 + body * .25) * (1 - .5 * f);
            // A town far below shines up through the clouds here and there.
            float town = smoothstep(.60, .85, soft(float2(x * 1.7 + time * .02 + float(k) * 5.3, float(k) * 2.7)));
            white += float3(1., .55, .20) * town * exp(-pow((d - tall * .9) / (tall * .6), 2.)) * .15;
            c = mix(c, white, cover);
        }
        float2 v = local / size - .5;
        return c * (1 - dot(v, v) * .9);
    }

    fragment float4 armor(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *windows [[buffer(1)]]) {
        float2 size = u.frame.zw, local = in.at * size, p = u.frame.xy + local, mid = u.frame.xy + size * .5;
        float3 cold = float3(.45, .86, 1.), gold = float3(1., .74, .30), red = float3(1., .20, .13);
        float time = u.look.x;
        int kind = u.count.y;
        // Only a sign over the screens: something landed, or something went wrong.
        if (kind == 3 || kind == 5) {
            float3 light = float3(0);
            if (kind == 3) {
                float go = clamp(time / .42, 0., 1.);
                go = 1 - pow(1 - go, 3.);
                float2 from = u.way.xy, to = u.wave.xy, head = mix(from, to, go), line = to - from;
                float len = max(length(line), 1.), along = dot(p - from, line) / len, off = abs(dot(p - from, float2(-line.y, line.x) / len));
                float back = go * len - along;
                float tail = back > 0 && along > 0 ? exp(-back / 420.) : 0;
                float fade = 1 - smoothstep(.42, .85, time);
                light += (cold * exp(-off / 2.2) + cold * .25 * exp(-off / 16.)) * tail * fade * step(4., len);
                light += (gold * .5 + .5) * exp(-length(p - head) / 13.) * fade * step(4., len);
                // The frame of the window closes in and locks.
                float u2 = time - .30;
                if (u2 > 0) {
                    float zoom = 1 + .55 * exp(-u2 * 9.);
                    float2 half2 = u.way.zw * zoom, q = abs(p - to) - half2, k = abs(q);
                    float e = max(q.x, q.y), out = length(max(q, 0.)) + min(e, 0.);
                    float gone = 1 - smoothstep(.55, 1.0, u2);
                    light += (gold * step(max(k.x, k.y), 46.) * thin(out, 1.6) + cold * .35 * thin(out, .4)) * gone;
                    light += rings(p - to, u2 + .25, min(size.y * .34, 330.), .75, cold, gold) * .55 * gone;
                }
            } else {
                float on = smoothstep(0., .25, time) * (1 - smoothstep(2.0, 2.9, time));
                float2 q = min(local, size - local);
                float edge = min(q.x, q.y);
                light += red * (exp(-edge / 60.) * .55 + thin(edge - 7., 1.) * .8) * on * (.72 + .28 * cos(time * 5.));
                if (length(u.wave.xy - mid) < 4) light += rings(p - mid, time, size.y * .62, 2.1, red, red) * .75;
            }
            light = min(light, 1.);
            return float4(light, max(light.r, max(light.g, light.b)));
        }

        float2 to = p - u.wave.xy;
        bool runs = u.wave.z >= 0;
        float f = length(to) - u.wave.z;
        float3 back = float3(.004, .008, .014);
        if (u.look.y > 0) back = flight(p, size, local, time, u.span, u.wave.xy) ;
        float cover = u.look.z;
        float3 light = float3(0);
        if (u.look.w > 0 && runs) {
            // Tiles that shrink away behind the wave.
            float4 hx = hexagon(p / 74.);
            float2 cell = p - hx.xy * 74.;
            float late = length(cell - u.wave.xy) - u.wave.z + rnd(hx.zw) * 260.;
            float open = smoothstep(0., 330., -late);
            float2 q = abs(hx.xy);
            float d = max(dot(q, float2(.5, .8660254)), q.x), rim = .5 * (1 - open);
            float tile = 1 - smoothstep(rim - .008, rim + .004, d);
            cover *= open >= 1 ? 0 : tile;
            float glow = open > 0 && open < 1 ? smoothstep(.022, .0, abs(d - rim)) : 0;
            light += cold * glow * (1 - open) * .95;
            // The front, with a few arcs that run ahead of it.
            light += cold * (thin(f, 1.2) + exp(-abs(f) / 26.) * .35) * .9;
            float behind = f < 0 ? exp(f / 480.) : 0;
            for (int i = 0; i < u.count.x; i++) {
                float4 w = windows[i];
                float2 e2 = abs(p - w.xy) - w.zw, k = abs(e2);
                float e = max(e2.x, e2.y), out = length(max(e2, 0.)) + min(e, 0.);
                light += (gold * step(max(k.x, k.y), 40.) * thin(out, 1.5) + cold * .30 * thin(out, .3)) * behind;
            }
        }
        // Its rings begin as the wave gets to this screen.
        if (kind == 0 || kind == 2) light += rings(p - mid, time - u.span.z, size.y * .92, kind == 0 ? 1.75 : .95, cold, gold) * .95;
        if (kind == 4) {
            // Everything falls into the core.
            float s = size.y * .5 * (1 - smoothstep(.05, .5, time));
            light += rings(p - mid, 1.2, s + 2., 9., cold, gold) * (1 - smoothstep(.35, .55, time));
        }
        light = min(light, 1.);
        float3 c = back * cover + light;
        float alpha = max(cover, max(light.r, max(light.g, light.b)));
        return float4(min(c, alpha), alpha);
    }
    """
}

/// How busy the Mac is, and how full its memory.
struct Vitals {
    private var last: (busy: Double, all: Double)?

    mutating func processor() -> Double {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3].map(Double.init)
        let now = (busy: ticks[0] + ticks[1] + ticks[3], all: ticks.reduce(0, +))
        defer { last = now }
        guard let last, now.all > last.all else { return 0 }
        return min(max((now.busy - last.busy) / (now.all - last.all), 0), 1)
    }
    /// The part that is in use and cannot simply be given up.
    static func memory() -> Double {
        var info = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pages = Double(info.internal_page_count) - Double(info.purgeable_count) + Double(info.wire_count) + Double(info.compressor_page_count)
        return min(pages * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory), 1)
    }
}

/// The next appointments, if the user allows it.
final class Agenda {
    struct Item: Equatable { let title: String; let start: Date }
    private let store = EKEventStore()
    private(set) var isAllowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess

    func ask() {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return }
        store.requestFullAccessToEvents { [weak self] isAllowed, _ in DispatchQueue.main.async { self?.isAllowed = isAllowed } }
    }
    func next() -> [Item] {
        guard isAllowed else { return [] }
        let now = Date()
        return store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(36 * 3600), calendars: nil))
            .filter { !$0.isAllDay && $0.startDate > now.addingTimeInterval(-600) }.sorted { $0.startDate < $1.startDate }
            .prefix(3).map { Item(title: $0.title ?? "Busy", start: $0.startDate) }
    }
}

/// One screen's board. It is only layers, so that macOS turns the rings and the app rests.
@MainActor final class Board {
    struct Content { var sessions: [Agents.Session] = []; var events: [Agenda.Item] = []; var knowsCalendar = false; var processor = 0.0; var memory = 0.0; var now = Date() }

    let root = CALayer()
    private let size: CGSize
    private let unit: CGFloat
    private let clock = CATextLayer(), date = CATextLayer(), seconds = CAShapeLayer(), core = CAShapeLayer()
    private let list = CALayer(), side = CALayer()
    private var gauges: [CAShapeLayer] = [], values: [CATextLayer] = []
    private let trace = CAShapeLayer()
    private var past: [Double] = []
    private var shown: (sessions: [String], events: [String]) = ([], [])

    init(size: CGSize, scale: CGFloat) {
        self.size = size
        unit = min(size.width / 1920, size.height / 1080)
        root.frame = CGRect(origin: .zero, size: size)
        root.backgroundColor = NSColor(red: 0.008, green: 0.016, blue: 0.028, alpha: 0.97).cgColor
        root.masksToBounds = true
        build()
        func sharpen(_ layer: CALayer) { layer.contentsScale = scale; layer.sublayers?.forEach(sharpen) }
        sharpen(root)
    }

    private func font(_ points: CGFloat, _ weight: NSFont.Weight = .light) -> NSFont { .systemFont(ofSize: points * unit, weight: weight, width: .condensed) }
    private func write(_ text: String, _ points: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular, in frame: CGRect, _ side: CATextLayerAlignmentMode = .left, on parent: CALayer) -> CATextLayer {
        let layer = CATextLayer()
        style(layer, text, points, color, weight)
        layer.frame = frame
        layer.alignmentMode = side
        layer.truncationMode = .end
        parent.addSublayer(layer)
        return layer
    }
    private func style(_ layer: CATextLayer, _ text: String, _ points: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) {
        let font = font(points, weight)
        layer.font = font
        layer.fontSize = font.pointSize
        layer.foregroundColor = color.cgColor
        layer.string = text
        layer.contentsScale = root.contentsScale
        layer.actions = ["contents": NSNull(), "string": NSNull(), "foregroundColor": NSNull()]
    }

    private func ring(_ radius: CGFloat, _ width: CGFloat, _ color: NSColor, dashes: [Double]? = nil, turn: Double = 0, at middle: CGPoint) -> CAShapeLayer {
        let layer = CAShapeLayer(), r = radius * unit
        layer.bounds = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        layer.position = middle
        layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
        layer.fillColor = nil
        layer.strokeColor = color.cgColor
        layer.lineWidth = width * unit
        // Parts of the whole round.
        if let dashes { layer.lineDashPattern = dashes.map { NSNumber(value: $0 * 2 * .pi * Double(r)) } }
        if turn != 0 {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = turn > 0 ? 2 * Double.pi : -2 * Double.pi
            spin.duration = abs(turn)
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            // Slow turns look the same with fewer pictures.
            spin.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            layer.add(spin, forKey: "spin")
        }
        root.addSublayer(layer)
        return layer
    }

    private func build() {
        let ice = Armor.ice, gold = Armor.gold, m = CGPoint(x: size.width / 2, y: size.height * 0.53), u = unit
        // The rings around the clock.
        _ = ring(390, 1, ice.withAlphaComponent(0.25), at: m)
        _ = ring(372, 10, ice.withAlphaComponent(0.45), dashes: [1.0 / 900, 1.0 / 180 - 1.0 / 900], turn: 240, at: m)
        _ = ring(348, 2, ice.withAlphaComponent(0.8), dashes: [0.21, 0.04, 0.02, 0.0633], turn: -90, at: m)
        _ = ring(326, 5, gold.withAlphaComponent(0.85), dashes: [0.055, 0.945], turn: 34, at: m)
        _ = ring(326, 1, gold.withAlphaComponent(0.25), at: m)
        _ = ring(300, 1.5, ice.withAlphaComponent(0.6), dashes: [0.012, 0.008], turn: -160, at: m)
        _ = ring(262, 16, ice.withAlphaComponent(0.10), at: m)
        for (layer, radius, width, color) in [(seconds, 262.0, 16.0, ice), (core, 236.0, 1.0, ice.withAlphaComponent(0.5))] {
            let r = radius * u
            let path = CGMutablePath()
            path.addArc(center: m, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
            layer.path = path
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width * u
            root.addSublayer(layer)
        }
        seconds.lineDashPattern = [NSNumber(value: 2 * .pi * 262 * Double(u) / 60 - 3 * Double(u)), NSNumber(value: 3 * Double(u))]
        clock.frame = CGRect(x: m.x - 230 * u, y: m.y - 62 * u, width: 460 * u, height: 170 * u)
        clock.alignmentMode = .center
        style(clock, "00:00", 140, .white, .ultraLight)
        root.addSublayer(clock)
        date.frame = CGRect(x: m.x - 220 * u, y: m.y - 104 * u, width: 440 * u, height: 40 * u)
        date.alignmentMode = .center
        style(date, "", 27, ice, .regular)
        root.addSublayer(date)

        // Left: the AIs. Right: the day and the Mac.
        _ = write("Your AIs", 34, .white, .light, in: CGRect(x: 60 * u, y: size.height - 150 * u, width: 440 * u, height: 48 * u), on: root)
        _ = write("Coming up", 34, .white, .light, in: CGRect(x: size.width - 500 * u, y: size.height - 150 * u, width: 440 * u, height: 48 * u), on: root)
        _ = write("This Mac", 34, .white, .light, in: CGRect(x: size.width - 500 * u, y: 420 * u, width: 440 * u, height: 48 * u), on: root)
        for (x, y, w) in [(60 * u, size.height - 158 * u, 440 * u), (size.width - 500 * u, size.height - 158 * u, 440 * u), (size.width - 500 * u, 412 * u, 440 * u)] {
            let line = CALayer()
            line.frame = CGRect(x: x, y: y, width: w, height: max(1, 1.5 * u))
            line.backgroundColor = ice.withAlphaComponent(0.45).cgColor
            root.addSublayer(line)
        }
        list.frame = CGRect(x: 60 * u, y: 60 * u, width: 440 * u, height: size.height - 230 * u)
        side.frame = CGRect(x: size.width - 500 * u, y: 500 * u, width: 440 * u, height: size.height - 670 * u)
        root.addSublayer(list)
        root.addSublayer(side)

        for (index, name) in ["Processor", "Memory"].enumerated() {
            let c = CGPoint(x: size.width - (390 - CGFloat(index) * 230) * u, y: 300 * u)
            _ = ring(74, 8, ice.withAlphaComponent(0.12), at: c)
            _ = ring(90, 1.5, ice.withAlphaComponent(0.4), dashes: [0.18, 0.07], turn: index == 0 ? 50 : -70, at: c)
            let gauge = CAShapeLayer(), path = CGMutablePath()
            path.addArc(center: c, radius: 74 * u, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
            gauge.path = path
            gauge.fillColor = nil
            gauge.lineWidth = 8 * u
            gauge.strokeEnd = 0
            root.addSublayer(gauge)
            gauges.append(gauge)
            values.append(write("0%", 40, .white, .light, in: CGRect(x: c.x - 70 * u, y: c.y - 25 * u, width: 140 * u, height: 52 * u), .center, on: root))
            _ = write(name, 21, ice, in: CGRect(x: c.x - 90 * u, y: c.y - 130 * u, width: 180 * u, height: 30 * u), .center, on: root)
        }
        trace.frame = CGRect(x: size.width - 500 * u, y: 60 * u, width: 440 * u, height: 80 * u)
        trace.fillColor = nil
        trace.strokeColor = gold.withAlphaComponent(0.9).cgColor
        trace.lineWidth = 1.5 * u
        root.addSublayer(trace)
    }

    private static let dayForm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f }()
    private static let timeForm: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jmm"); return f }()

    func update(_ content: Content) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let time = Self.timeForm.string(from: content.now).replacingOccurrences(of: "\u{202f}", with: " ")
        clock.string = time.split(separator: " ").first.map(String.init) ?? time
        date.string = Self.dayForm.string(from: content.now)
        seconds.strokeEnd = CGFloat(Calendar.current.component(.second, from: content.now) + 1) / 60
        for (index, value) in [content.processor, content.memory].enumerated() {
            gauges[index].strokeEnd = value
            gauges[index].strokeColor = (value > 0.85 ? Armor.gold : Armor.ice).cgColor
            values[index].string = "\(Int((value * 100).rounded()))%"
        }
        past = past.suffix(89) + [content.processor]
        let path = CGMutablePath()
        for (index, value) in past.enumerated() {
            let p = CGPoint(x: trace.bounds.width * CGFloat(index + 90 - past.count) / 89, y: trace.bounds.height * value)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        trace.path = path

        let rows = content.sessions.prefix(8)
        let texts = rows.map { "\($0.title)|\($0.project)|\($0.state)|\(Self.ago($0, at: content.now))" }
        if texts != shown.sessions || list.sublayers == nil {
            shown.sessions = texts
            list.sublayers = nil
            if rows.isEmpty { _ = write("No Claude Code sessions today", 24, Armor.ice.withAlphaComponent(0.8), in: CGRect(x: 0, y: list.bounds.height - 50 * unit, width: 440 * unit, height: 34 * unit), on: list) }
            for (index, one) in rows.enumerated() {
                let y = list.bounds.height - CGFloat(index + 1) * 100 * unit
                let color = one.state == .stopped ? Armor.red : one.state == .working ? Armor.gold : Armor.ice
                let mark = CAShapeLayer(), box = CGRect(x: 0, y: y + 42 * unit, width: 22 * unit, height: 22 * unit)
                mark.frame = box
                mark.path = CGPath(ellipseIn: mark.bounds.insetBy(dx: 2 * unit, dy: 2 * unit), transform: nil)
                mark.fillColor = one.state == .working ? nil : color.cgColor
                mark.strokeColor = color.cgColor
                mark.lineWidth = 3 * unit
                if one.state == .working {
                    mark.lineDashPattern = [NSNumber(value: 14 * Double(unit)), NSNumber(value: 14.27 * Double(unit))]
                    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                    spin.byValue = -2 * Double.pi
                    spin.duration = 2.4
                    spin.repeatCount = .infinity
                    mark.add(spin, forKey: "spin")
                }
                list.addSublayer(mark)
                _ = write(one.title, 26, .white, in: CGRect(x: 40 * unit, y: y + 34 * unit, width: 400 * unit, height: 36 * unit), on: list)
                _ = write("\(one.project), \(Self.ago(one, at: content.now))", 20, color, in: CGRect(x: 40 * unit, y: y + 6 * unit, width: 400 * unit, height: 28 * unit), on: list)
            }
        }
        let days = content.events.map { "\(Self.timeForm.string(from: $0.start))|\($0.title)" }
        if days != shown.events || side.sublayers == nil {
            shown.events = days
            side.sublayers = nil
            if days.isEmpty {
                let text = content.knowsCalendar ? "Nothing in the next day and a half" : "Calendar is not allowed"
                _ = write(text, 24, Armor.ice.withAlphaComponent(0.8), in: CGRect(x: 0, y: side.bounds.height - 50 * unit, width: 440 * unit, height: 34 * unit), on: side)
            }
            for (index, one) in content.events.enumerated() {
                let y = side.bounds.height - CGFloat(index + 1) * 84 * unit
                _ = write(one.title, 26, .white, in: CGRect(x: 0, y: y + 32 * unit, width: 440 * unit, height: 36 * unit), on: side)
                _ = write(Self.timeForm.string(from: one.start), 20, Armor.gold, in: CGRect(x: 0, y: y + 4 * unit, width: 440 * unit, height: 28 * unit), on: side)
            }
        }
    }
    static func ago(_ one: Agents.Session, at now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(one.date) / 60)), hours = minutes / 60
        let ago = minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago" : hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        switch one.state {
        case .working: return "working"
        case .finished: return "finished \(ago)"
        case .stopped: return "stopped with an error \(ago)"
        }
    }
}

/// Puts the board on one screen, over its windows, and takes it away while the pointer is there.
@MainActor final class BoardKeeper {
    private var sheet: Overlay?
    private var board: Board?
    private var timer: Timer?
    private let agents = Agents(), agenda = Agenda()
    private let queue = DispatchQueue(label: "look.board", qos: .utility)
    private var vitals = Vitals(), watch = Watch()
    private var content = Board.Content()
    private var count = 0
    private var hiddenUntil = Date.distantPast
    private var isShown = false
    private(set) var screen: NSScreen?
    /// AIs that finished after a long time, or stopped.
    var onNews: (([Agents.Session]) -> Void)?

    /// `screen`: nil keeps it hidden, but it still watches the AIs.
    func start(on screen: NSScreen?) {
        stop()
        agenda.ask()
        self.screen = screen
        if let screen {
            let sheet = Overlay(screen.frame, fontSize: 10), board = Board(size: screen.frame.size, scale: screen.backingScaleFactor)
            // Over the windows, under everything else that this app shows.
            sheet.level = .floating
            sheet.contentView?.layer?.addSublayer(board.root)
            (self.sheet, self.board) = (sheet, board)
        }
        content = Board.Content()
        watch = Watch()
        count = 0
        _ = vitals.processor()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer?.tolerance = 0.1
        tick()
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        sheet?.close()
        isShown = false
        (sheet, board, screen) = (nil, nil, nil)
    }
    /// Something was put on its screen, so it has to be seen.
    func giveWay(on screen: NSScreen, for seconds: Double = 20) {
        guard screen == self.screen else { return }
        hiddenUntil = max(hiddenUntil, Date().addingTimeInterval(seconds))
        place()
    }

    private func place() {
        guard let sheet, let screen else { return }
        if screen.frame.contains(NSEvent.mouseLocation) { hiddenUntil = max(hiddenUntil, Date().addingTimeInterval(4)) }
        let isWanted = Date() > hiddenUntil
        guard isWanted != isShown else { return }
        isShown = isWanted
        if isWanted, !sheet.isVisible { sheet.alphaValue = 0; sheet.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = isWanted ? 0.6 : 0.15
            sheet.animator().alphaValue = isWanted ? 1 : 0
        }, completionHandler: { MainActor.assumeIsolated { if !self.isShown { sheet.orderOut(nil) } } })
    }

    private func tick() {
        content.now = Date()
        content.processor = vitals.processor()
        content.memory = Vitals.memory()
        if count % 60 == 0 || content.knowsCalendar != agenda.isAllowed { content.events = agenda.next(); content.knowsCalendar = agenda.isAllowed }
        if count % 5 == 0 {
            queue.async { [agents] in
                let all = agents.sessions(since: Date().addingTimeInterval(-12 * 3600))
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard self.timer != nil else { return }
                    self.content.sessions = all
                    let news = self.watch.see(all, at: Date())
                    if !news.isEmpty { self.onNews?(news) }
                } }
            }
        }
        count += 1
        place()
        if sheet?.isVisible == true { board?.update(content) }
    }

    /// The one with the least on it, except the one that is looked at.
    static func emptiest(_ screens: [NSScreen], not looked: Int?) -> NSScreen? {
        let windows = Show.openWindows().map { CGRect(x: CGFloat($0.x - $0.z), y: CGFloat($0.y - $0.w), width: CGFloat($0.z * 2), height: CGFloat($0.w * 2)) }
        func covered(_ screen: NSScreen) -> Double {
            windows.reduce(0) { sum, one in
                let part = one.intersection(screen.frame)
                return sum + (part.isNull ? 0 : part.width * part.height)
            } / (screen.frame.width * screen.frame.height)
        }
        guard screens.count > 1 else { return nil }
        return screens.enumerated().filter { $0.offset != looked }.min { covered($0.element) < covered($1.element) }?.element
    }
}
