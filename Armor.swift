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
    func next(_ most: Int) -> [Item] {
        guard isAllowed else { return [] }
        let now = Date()
        return store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(36 * 3600), calendars: nil))
            .filter { !$0.isAllDay && $0.startDate > now.addingTimeInterval(-600) }.sorted { $0.startDate < $1.startDate }
            .prefix(most).map { Item(title: $0.title ?? "Busy", start: $0.startDate) }
    }
}

/// Lines, rings and words on one screen. Only layers, so that macOS turns the rings and the app rests.
@MainActor class Hud {
    let root = CALayer(), size: CGSize, unit: CGFloat
    init(size: CGSize, scale: CGFloat) {
        self.size = size
        unit = min(size.width / 1920, size.height / 1080)
        root.frame = CGRect(origin: .zero, size: size)
        root.masksToBounds = true
        root.contentsScale = scale
    }
    func sharpen() {
        func go(_ layer: CALayer) { layer.contentsScale = root.contentsScale; layer.sublayers?.forEach(go) }
        go(root)
    }
    /// In units, from the lower left.
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * unit, y: y * unit, width: w * unit, height: h * unit) }
    /// How wide and high the screen is in units.
    var wide: CGFloat { size.width / unit }
    var high: CGFloat { size.height / unit }

    func font(_ points: CGFloat, _ weight: NSFont.Weight = .light) -> NSFont {
        let font = NSFont.systemFont(ofSize: points * unit, weight: weight, width: .condensed)
        // Numbers that change must not make the others jump.
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]]), size: 0) ?? font
    }
    @discardableResult
    func write(_ text: String, _ points: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular, in frame: CGRect, _ side: CATextLayerAlignmentMode = .left, on parent: CALayer? = nil) -> CATextLayer {
        let layer = CATextLayer(), font = font(points, weight)
        layer.font = font
        layer.fontSize = font.pointSize
        layer.foregroundColor = color.cgColor
        layer.string = text
        layer.contentsScale = root.contentsScale
        layer.actions = ["contents": NSNull(), "string": NSNull(), "foregroundColor": NSNull()]
        layer.frame = frame
        layer.alignmentMode = side
        layer.truncationMode = .end
        (parent ?? root).addSublayer(layer)
        return layer
    }
    func set(_ layer: CATextLayer, _ text: String) { if layer.string as? String != text { layer.string = text } }

    func spin(_ layer: CALayer, _ seconds: Double) {
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.byValue = seconds > 0 ? 2 * Double.pi : -2 * Double.pi
        spin.duration = abs(seconds)
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        // Slow turns look the same with fewer pictures.
        spin.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        layer.add(spin, forKey: "spin")
    }
    /// `dashes`: parts of the whole round. `turn`: seconds for one round. `middle` in points.
    @discardableResult
    func ring(_ radius: CGFloat, _ width: CGFloat, _ color: NSColor, dashes: [Double]? = nil, turn: Double = 0, at middle: CGPoint, on parent: CALayer? = nil) -> CAShapeLayer {
        let layer = CAShapeLayer(), r = radius * unit
        layer.bounds = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        layer.position = middle
        layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
        layer.fillColor = nil
        layer.strokeColor = color.cgColor
        layer.lineWidth = width * unit
        if let dashes { layer.lineDashPattern = dashes.map { NSNumber(value: $0 * 2 * .pi * Double(r)) } }
        if turn != 0 { spin(layer, turn) }
        (parent ?? root).addSublayer(layer)
        return layer
    }
    /// Starts at the top and fills clockwise, by `strokeEnd`.
    func gauge(_ radius: CGFloat, _ width: CGFloat, _ color: NSColor, at middle: CGPoint, on parent: CALayer? = nil) -> CAShapeLayer {
        ring(radius, width, color.withAlphaComponent(0.14), at: middle, on: parent)
        let layer = CAShapeLayer(), path = CGMutablePath()
        path.addArc(center: middle, radius: radius * unit, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        layer.path = path
        layer.fillColor = nil
        layer.strokeColor = color.cgColor
        layer.lineWidth = width * unit
        layer.strokeEnd = 0
        (parent ?? root).addSublayer(layer)
        return layer
    }
    func bar(_ frame: CGRect, _ color: NSColor, on parent: CALayer? = nil) -> CALayer {
        let layer = CALayer()
        layer.frame = frame
        layer.backgroundColor = color.cgColor
        (parent ?? root).addSublayer(layer)
        return layer
    }
    func shape(_ frame: CGRect, _ line: NSColor?, _ width: CGFloat = 1.5, fill: NSColor? = nil, on parent: CALayer? = nil) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = frame
        layer.fillColor = fill?.cgColor
        layer.strokeColor = line?.cgColor
        layer.lineWidth = width * unit
        layer.lineJoin = .round
        (parent ?? root).addSublayer(layer)
        return layer
    }
    func glow(_ radius: CGFloat, _ color: NSColor, at middle: CGPoint, on parent: CALayer? = nil) {
        let layer = CAGradientLayer(), r = radius * unit
        layer.type = .radial
        layer.frame = CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r)
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 1)
        layer.colors = [1, 0.45, 0.12, 0].map { color.withAlphaComponent(color.alphaComponent * $0).cgColor }
        layer.locations = [0, 0.3, 0.65, 1]
        (parent ?? root).addSublayer(layer)
    }
    /// Very faint, so that the black is not empty.
    func honeycomb() {
        let path = CGMutablePath(), r = 46 * unit, w = r * 1.7320508
        for row in 0...Int(size.height / (r * 1.5)) + 1 {
            for column in 0...Int(size.width / w) + 1 {
                let c = CGPoint(x: CGFloat(column) * w + (row % 2 == 0 ? 0 : w / 2), y: CGFloat(row) * r * 1.5)
                // Three sides each. The neighbours have the others.
                path.addLines(between: (0...3).map { let a = CGFloat($0) * .pi / 3 + .pi / 6; return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) })
            }
        }
        shape(root.bounds, Armor.ice.withAlphaComponent(0.045), 1).path = path
    }
    /// A title with a line below it, which begins thick.
    @discardableResult
    func head(_ title: String, x: CGFloat, y: CGFloat, w: CGFloat) -> CATextLayer {
        write(title, 32, .white, .light, in: box(x, y, w, 44))
        _ = bar(box(x, y - 8, w, 1.5), Armor.ice.withAlphaComponent(0.40))
        _ = bar(box(x, y - 9, 54, 4), Armor.gold)
        return write("", 19, Armor.ice, in: box(x + w * 0.42, y + 6, w * 0.58, 28), .right)
    }
    /// How something went, in a frame.
    static func line(_ values: [Double], most: Int, in size: CGSize) -> CGPath {
        let path = CGMutablePath()
        for (index, value) in values.enumerated() {
            let p = CGPoint(x: size.width * CGFloat(index + most - values.count) / CGFloat(most - 1), y: size.height * min(max(value, 0), 1))
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }
    static func color(_ one: Agents.Session) -> NSColor { one.state == .stopped ? Armor.red : one.state == .working ? Armor.gold : Armor.ice }
    /// "1.2 MB/s"
    static func speed(_ bytes: Double) -> String {
        bytes < 1000 ? "0 KB/s" : bytes < 1e6 ? "\(Int(bytes / 1000)) KB/s" : String(format: bytes < 1e8 ? "%.1f MB/s" : "%.0f MB/s", bytes / 1e6)
    }
    /// "in 50 min"
    static func until(_ date: Date, from now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded())
        return minutes < 1 ? "now" : minutes < 60 ? "in \(minutes) min" : minutes % 60 == 0 || minutes >= 600 ? "in \(minutes / 60) h" : "in \(minutes / 60) h \(minutes % 60) min"
    }
    /// "2 days, 3 h"
    static func span(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60), hours = minutes / 60, days = hours / 24
        return days > 0 ? "\(days) day\(days == 1 ? "" : "s"), \(hours % 24) h" : hours > 0 ? "\(hours) h \(minutes % 60) min" : "\(minutes) min"
    }
    static func heat(_ state: ProcessInfo.ThermalState) -> (String, NSColor) {
        switch state {
        case .nominal: ("Cool", .white)
        case .fair: ("Warm", .white)
        case .serious: ("Hot", Armor.gold)
        case .critical: ("Too hot", Armor.red)
        @unknown default: ("Unknown", .white)
        }
    }
}

/// The screen with everything on it.
@MainActor final class Board: Hud, Panel {
    /// Something an AI did, for the list of those.
    struct Step: Equatable { let date: Date; let project: String; let text: String; let state: Agents.State }
    struct Content {
        var sessions: [Agents.Session] = []; var events: [Agenda.Item] = []; var knowsCalendar = false; var processor = 0.0; var memory = 0.0; var now = Date()
        /// Only filled for Iron Man:
        var day: [Agenda.Item] = [], machine = Machine.State(), steps: [Step] = [], sky = Sky.State()
        /// In AppKit's coordinates.
        var screens: [CGRect] = [], windows: [CGRect] = [], looked: Int?
    }
    enum Part { case windows, sessions, calendar, weather, mac }

    let view: NSView = BoardView()
    /// macOS moves it, and only while it is seen.
    func run(_ isRunning: Bool) {}
    /// Something on it was clicked.
    var onClick: ((Part) -> Void)?
    /// It lies over a picture that moves.
    private let isOver: Bool
    /// It is behind the windows, where nothing can be clicked.
    private let isBack: Bool
    private var clock = CATextLayer(), date = CATextLayer(), seconds = CAShapeLayer()
    private var many = CATextLayer(), next = CATextLayer(), map = CATextLayer()
    private let list = CALayer(), side = CALayer(), apps = CALayer(), sky = CALayer()
    private var town = CATextLayer(), weather: Sky.State?
    private var gauges: [CAShapeLayer] = [], values: [CATextLayer] = [], facts: [CATextLayer] = []
    private var trace = CAShapeLayer(), cores: [CALayer] = [], strip = CGRect.zero
    private var frames = CAShapeLayer(), looked = CAShapeLayer(), windows = CAShapeLayer(), area = CGRect.zero
    private var past: [Double] = []
    private var shown: (sessions: [String]?, events: [String]?, apps: [Machine.App]?, map: [CGRect]?) = (nil, nil, nil, nil)
    private static let rows = 6

    init(size: CGSize, scale: CGFloat, over isOver: Bool = false, isBack: Bool = false) {
        (self.isOver, self.isBack) = (isOver, isBack)
        super.init(size: size, scale: scale)
        root.backgroundColor = isOver ? NSColor(red: 0.004, green: 0.010, blue: 0.020, alpha: 0.42).cgColor : NSColor(red: 0.010, green: 0.018, blue: 0.030, alpha: 1).cgColor
        build()
        sharpen()
        view.frame = root.frame
        view.wantsLayer = true
        view.layer?.addSublayer(root)
        (view as? BoardView)?.onClick = { [weak self] in self?.click($0) }
    }
    private func click(_ point: CGPoint) {
        let x = point.x / unit, y = point.y / unit
        if x > wide - 510, y > high - 84 { onClick?(.windows) }
        else if x < 510, y > 300 { onClick?(.sessions) }
        else if x > wide - 510 { onClick?(y > high - 360 ? .calendar : y > high - 536 ? .weather : .mac) }
        else if x < 510 { onClick?(.mac) }
    }

    private func build() {
        let ice = Armor.ice, gold = Armor.gold, u = unit, right = wide - 510, top = high - 150
        let m = CGPoint(x: size.width / 2, y: (high - 456) * u)
        if !isOver { honeycomb() }
        // The rings around the clock.
        glow(520, ice.withAlphaComponent(isOver ? 0.12 : 0.20), at: m)
        ring(336, 1, ice.withAlphaComponent(0.25), at: m)
        ring(320, 9, ice.withAlphaComponent(0.45), dashes: [1.0 / 900, 1.0 / 180 - 1.0 / 900], turn: 240, at: m)
        ring(300, 2, ice.withAlphaComponent(0.8), dashes: [0.21, 0.04, 0.02, 0.0633], turn: -90, at: m)
        ring(281, 5, gold.withAlphaComponent(0.85), dashes: [0.055, 0.945], turn: 34, at: m)
        ring(281, 1, gold.withAlphaComponent(0.25), at: m)
        ring(259, 1.5, ice.withAlphaComponent(0.6), dashes: [0.012, 0.008], turn: -160, at: m)
        // The seconds.
        seconds = gauge(226, 15, ice, at: m)
        let round = 2 * Double.pi * 226 * Double(u)
        seconds.lineDashPattern = [NSNumber(value: round / 60 - 3 * Double(u)), NSNumber(value: 3 * Double(u))]
        ring(203, 1, ice.withAlphaComponent(0.5), at: m)
        clock = write("00:00", 120, .white, .ultraLight, in: CGRect(x: m.x - 200 * u, y: m.y - 52 * u, width: 400 * u, height: 146 * u), .center)
        date = write("", 25, ice, in: CGRect(x: m.x - 190 * u, y: m.y - 92 * u, width: 380 * u, height: 36 * u), .center)

        // Left: the AIs, and what keeps the Mac busy.
        many = head("Your AIs", x: 60, y: top, w: 450)
        list.frame = box(60, top - 20 - CGFloat(Self.rows) * 104, 450, CGFloat(Self.rows) * 104)
        root.addSublayer(list)
        head("Busiest apps", x: 60, y: 226, w: 450)
        apps.frame = box(60, 44, 450, 164)
        root.addSublayer(apps)

        // Right: the day and the Mac.
        next = head("Coming up", x: right, y: top, w: 450)
        side.frame = box(right, top - 20 - 3 * 64, 450, 3 * 64)
        root.addSublayer(side)
        sky.frame = box(right, high - 526, 450, 108)
        root.addSublayer(sky)
        town = head("Weather", x: right, y: high - 412, w: 450)
        let mac = high - 594
        head("This Mac", x: right, y: mac, w: 450)
        for (index, name) in ["Processor", "Memory", "Graphics", "Disk"].enumerated() {
            let c = CGPoint(x: (right + 50 + CGFloat(index) * 117) * u, y: (mac - 82) * u)
            ring(52, 1.2, ice.withAlphaComponent(0.4), dashes: [0.18, 0.07], turn: index % 2 == 0 ? 50 : -70, at: c)
            gauges.append(gauge(43, 6, ice, at: c))
            values.append(write("", 24, .white, .light, in: CGRect(x: c.x - 44 * u, y: c.y - 16 * u, width: 88 * u, height: 32 * u), .center))
            write(name, 18, ice, in: CGRect(x: c.x - 58 * u, y: c.y - 86 * u, width: 116 * u, height: 26 * u), .center)
        }
        strip = box(right, mac - 262, 450, 70)
        _ = bar(CGRect(x: strip.minX, y: strip.minY - 3 * u, width: strip.width, height: max(1, u)), ice.withAlphaComponent(0.3))
        trace = shape(strip, gold.withAlphaComponent(0.95), 1.8)
        for (index, name) in ["Network", "Battery", "Heat", "Running for"].enumerated() {
            let y = mac - 312 - CGFloat(index) * 36
            write(name, 21, ice, in: box(right, y, 180, 30))
            facts.append(write("", 21, .white, in: box(right + 130, y, 320, 30), .right))
        }
        if !isOver, !isBack {
            let pill = shape(box(wide - 224, high - 82, 164, 36), ice.withAlphaComponent(0.55), 1.2, fill: ice.withAlphaComponent(0.08))
            pill.path = CGPath(roundedRect: pill.bounds, cornerWidth: 18 * u, cornerHeight: 18 * u, transform: nil)
            write("Show my windows", 19, ice, in: box(wide - 224, high - 76, 164, 26), .center)
        }

        // Below the clock: all screens as they stand, with their windows.
        area = box(wide / 2 - 330, 44, 660, 172)
        windows = shape(area, ice.withAlphaComponent(0.55), 1, fill: ice.withAlphaComponent(0.13))
        frames = shape(area, ice.withAlphaComponent(0.75), 1.6)
        looked = shape(area, gold, 3.2, fill: gold.withAlphaComponent(0.10))
        map = write("", 19, ice, in: box(wide / 2 - 330, 14, 660, 26), .center)
    }
    func update(_ content: Content) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let mac = content.machine
        set(clock, Say.clock(content.now))
        set(date, Say.day(content.now))
        seconds.strokeEnd = CGFloat(Calendar.current.component(.second, from: content.now) + 1) / 60
        for (index, value) in [content.processor, content.memory, mac.graphics, mac.disk].enumerated() {
            gauges[index].strokeEnd = value ?? 0
            gauges[index].strokeColor = ((value ?? 0) > 0.85 ? Armor.gold : Armor.ice).cgColor
            set(values[index], value.map(Say.percent) ?? "\u{2013}")
        }
        past = past.suffix(89) + [content.processor]
        trace.path = Self.line(past, most: 90, in: trace.bounds.size)
        if cores.count != mac.cores.count {
            cores.forEach { $0.removeFromSuperlayer() }
            let step = strip.width / CGFloat(max(mac.cores.count, 1))
            cores = mac.cores.indices.map { index in
                let one = CALayer()
                one.frame = CGRect(x: strip.minX + (CGFloat(index) + 0.14) * step, y: strip.minY, width: step * 0.72, height: 0)
                root.insertSublayer(one, below: trace)
                return one
            }
        }
        for (one, value) in zip(cores, mac.cores) {
            one.frame.size.height = max(strip.height * value, 2 * unit)
            one.backgroundColor = (value > 0.85 ? Armor.gold : Armor.ice).withAlphaComponent(0.38).cgColor
        }
        let heat = Self.heat(mac.heat)
        set(facts[0], "\(Self.speed(mac.down)) in, \(Self.speed(mac.up)) out")
        set(facts[1], mac.battery.map { Say.percent($0) + (mac.isPlugged ? ", plugged in" : "") } ?? "None")
        set(facts[2], heat.0)
        facts[2].foregroundColor = heat.1.cgColor
        set(facts[3], Self.span(mac.uptime))

        let working = content.sessions.filter { $0.state == .working }.count
        set(many, content.sessions.isEmpty ? "" : "\(working) working, \(content.sessions.count) today")
        write(content)
        let day = Array((content.day.isEmpty ? content.events : content.day).prefix(3))
        set(next, day.first.map { Self.until($0.start, from: content.now) } ?? "")
        write(day, content)
        write(content.sky)
        if shown.apps != mac.busiest {
            shown.apps = mac.busiest
            apps.sublayers = nil
            if mac.busiest.isEmpty { write("All quiet", 21, Armor.ice.withAlphaComponent(0.8), in: box(0, 126, 450, 30), on: apps) }
            let most = max(mac.busiest.first?.cores ?? 1, 1)
            for (index, one) in mac.busiest.prefix(4).enumerated() {
                let y = 128 - CGFloat(index) * 40
                write(one.name, 21, .white, in: box(0, y, 330, 30), on: apps)
                write(one.cores < 0.95 ? "\(Int((one.cores * 100).rounded()))% of a core" : String(format: "%.1f cores", one.cores), 19, Armor.ice, in: box(290, y, 160, 28), .right, on: apps)
                _ = bar(box(0, y - 3, 450, 2), Armor.ice.withAlphaComponent(0.12), on: apps)
                _ = bar(box(0, y - 3, 450 * min(one.cores / most, 1), 2), Armor.ice.withAlphaComponent(0.8), on: apps)
            }
        }
        draw(content)
    }
    private func write(_ content: Content) {
        let rows = content.sessions.prefix(Self.rows)
        let texts = rows.map { "\($0.title)|\($0.project)|\($0.state)|\(Self.ago($0, at: content.now))|\($0.doing ?? "")|\($0.progress ?? -1)" } + ["\(content.sessions.count)"]
        guard texts != shown.sessions else { return }
        shown.sessions = texts
        list.sublayers = nil
        if rows.isEmpty { write("No Claude Code sessions today", 23, Armor.ice.withAlphaComponent(0.8), in: box(0, CGFloat(Self.rows) * 104 - 46, 450, 34), on: list) }
        for (index, one) in rows.enumerated() {
            let y = CGFloat(Self.rows - index - 1) * 104, color = Self.color(one)
            let mark = shape(box(0, y + 66, 22, 22), color, 3, fill: one.state == .working ? nil : color, on: list)
            mark.path = CGPath(ellipseIn: mark.bounds.insetBy(dx: 2 * unit, dy: 2 * unit), transform: nil)
            if one.state == .working {
                mark.lineDashPattern = [NSNumber(value: 14 * Double(unit)), NSNumber(value: 14.27 * Double(unit))]
                spin(mark, -2.4)
            }
            write(one.title, 25, .white, in: box(38, y + 60, 412, 34), on: list)
            write("\(one.project), \(Self.ago(one, at: content.now))", 19, color, in: box(38, y + 34, 412, 27), on: list)
            if let doing = one.doing { write(doing, 18, NSColor.white.withAlphaComponent(0.62), in: box(38, y + 11, 412, 25), on: list) }
            if let progress = one.progress, one.state == .working {
                _ = bar(box(38, y + 5, 412, 3), color.withAlphaComponent(0.18), on: list)
                _ = bar(box(38, y + 5, 412 * min(max(progress, 0), 1), 3), color, on: list)
            }
        }
    }
    private func write(_ day: [Agenda.Item], _ content: Content) {
        let texts = day.map { "\($0.title)|\(Self.until($0.start, from: content.now))" } + ["\(content.knowsCalendar)"]
        guard texts != shown.events else { return }
        shown.events = texts
        side.sublayers = nil
        if day.isEmpty { write(content.knowsCalendar ? "Nothing in the next day and a half" : "Calendar is not allowed", 23, Armor.ice.withAlphaComponent(0.8), in: box(0, 3 * 64 - 46, 450, 34), on: side) }
        for (index, one) in day.enumerated() {
            let y = CGFloat(2 - index) * 64
            _ = bar(box(0, y + 8, 3, 46), index == 0 ? Armor.gold : Armor.ice.withAlphaComponent(0.5), on: side)
            write(one.title, 24, .white, in: box(16, y + 28, 434, 33), on: side)
            write("\(Say.time(one.start)), \(Self.until(one.start, from: content.now))", 19, index == 0 ? Armor.gold : Armor.ice, in: box(16, y + 4, 434, 27), on: side)
        }
    }
    private func write(_ state: Sky.State) {
        guard state != weather else { return }
        weather = state
        sky.sublayers = nil
        set(town, state.trouble == nil ? state.place : "")
        if let trouble = state.trouble {
            let words = switch trouble { case .waiting: "Looking for your weather"; case .notAllowed: "Location is not allowed"; case .noAnswer: "No answer from the weather service" }
            write(words, 23, Armor.ice.withAlphaComponent(0.8), in: box(0, 62, 450, 34), on: sky)
            return
        }
        let picture = CALayer(), place = box(0, 24, 84, 76)
        let form = NSImage.SymbolConfiguration(pointSize: 52 * unit, weight: .light).applying(.init(paletteColors: [.white, Armor.gold]))
        if let image = NSImage(systemSymbolName: state.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(form) {
            // As large as it is, so that it is not stretched.
            let part = min(1, place.width / image.size.width, place.height / image.size.height), size = CGSize(width: image.size.width * part, height: image.size.height * part)
            picture.frame = CGRect(x: place.midX - size.width / 2, y: place.midY - size.height / 2, width: size.width, height: size.height)
            picture.contentsScale = root.contentsScale
            picture.contents = image.layerContents(forContentsScale: root.contentsScale * 2)
            sky.addSublayer(picture)
        }
        write(Sky.degrees(state.now), 66, .white, .ultraLight, in: box(98, 18, 130, 84), on: sky)
        write(state.words, 24, .white, in: box(226, 66, 224, 33), on: sky)
        write("High \(Sky.degrees(state.high)), low \(Sky.degrees(state.low))", 19, Armor.ice, in: box(226, 39, 224, 27), on: sky)
        write(state.wet.map { "Rain or snow likely from \(Say.time($0))" } ?? "Feels like \(Sky.degrees(state.feels))", 19, state.wet == nil ? Armor.ice : Armor.gold, in: box(226, 13, 224, 27), on: sky)
    }
    private func draw(_ content: Content) {
        let all = content.screens + content.windows + [CGRect(x: content.looked ?? -1, y: content.screens.count, width: 0, height: 0)]
        guard all != shown.map else { return }
        shown.map = all
        let whole = content.screens.dropFirst().reduce(content.screens.first ?? .zero) { $0.union($1) }
        guard whole.width > 0, whole.height > 0 else { return }
        let part = min(area.width / whole.width, area.height / whole.height)
        func small(_ frame: CGRect) -> CGRect {
            CGRect(x: area.width / 2 + (frame.minX - whole.midX) * part, y: area.height / 2 + (frame.minY - whole.midY) * part, width: frame.width * part, height: frame.height * part).insetBy(dx: 2 * unit, dy: 2 * unit)
        }
        func path(_ all: [CGRect], _ corner: CGFloat) -> CGPath {
            let path = CGMutablePath()
            for one in all where one.width > 2 * corner * unit && one.height > 2 * corner * unit { path.addRoundedRect(in: one, cornerWidth: corner * unit, cornerHeight: corner * unit) }
            return path
        }
        frames.path = path(content.screens.map(small), 4)
        // Each window only where it is on a screen.
        windows.path = path(content.windows.flatMap { window in content.screens.map { $0.intersection(window) }.filter { !$0.isNull && $0.width > 60 && $0.height > 60 }.map(small) }, 2)
        looked.path = path(content.looked.flatMap { content.screens.indices.contains($0) ? [small(content.screens[$0])] : nil } ?? [], 4)
        set(map, "\(content.screens.count) screen\(content.screens.count == 1 ? "" : "s"), \(content.windows.count) window\(content.windows.count == 1 ? "" : "s") open")
    }
    nonisolated static func ago(_ one: Agents.Session, at now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(one.date) / 60)), hours = minutes / 60
        let ago = minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago" : hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        switch one.state {
        case .working:
            if one.isWaiting { return "waiting for a command" }
            let who = one.helpers == 0 ? "working" : "\(one.helpers) sub-agent\(one.helpers == 1 ? "" : "s") working"
            return who + (one.left.map { ", ETA " + Plan.spoken($0) } ?? "")
        case .finished: return "finished \(ago)"
        case .stopped: return "stopped with an error \(ago)"
        }
    }
}

/// Takes clicks, so that they do not go to windows that nobody sees.
private final class BoardView: NSView {
    var onClick: ((CGPoint) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?(convert(event.locationInWindow, from: nil)) }
}
/// A screen that can be clicked without taking the keyboard from the app that has it.
final class Stage: NSPanel {
    init(_ frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .black
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    }
    override var canBecomeKey: Bool { false }
    // It covers the whole screen, also below the menu bar.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Puts the board on one screen, over its windows. Most step aside while the pointer is there. Iron Man's stays.
@MainActor final class BoardKeeper {
    private var sheet: NSWindow?
    private var board: Panel?
    private var timer: Timer?
    private let agents = Agents(), agenda = Agenda()
    private let queue = DispatchQueue(label: "look.board", qos: .utility)
    private var vitals = Vitals(), watch = Watch()
    private var content = Board.Content()
    private var count = 0
    private var hiddenUntil = Date.distantPast
    /// It is a screen of its own, which the pointer does not send away.
    private var stays = false
    private let machine = Machine()
    private var isRich = false, reads = false
    /// Made when it is first needed.
    private var sky: Sky?
    /// What only the app knows: its screens, and which one is looked at.
    var onFill: ((inout Board.Content) -> Void)?
    private var isShown = false
    private(set) var screen: NSScreen?
    /// AIs that finished after a long time, or stopped.
    var onNews: (([Agents.Session]) -> Void)?
    var onContent: ((Board.Content) -> Void)?

    /// `screen`: nil keeps it hidden, but it still watches the AIs.
    func start(_ style: Style, on screen: NSScreen?, world: WorldState? = nil) {
        stop()
        agenda.ask()
        self.screen = screen
        if let screen {
            let sheet: NSWindow = style == .ironMan ? Stage(screen.frame) : Overlay(screen.frame, fontSize: 10), scale = screen.backingScaleFactor
            let own: Panel? = world.flatMap { WorldPanel($0, frame: screen.frame, scale: scale) }
            let board: Panel = own ?? (style == .batman ? Radar(size: screen.frame.size, scale: scale) : Board(size: screen.frame.size, scale: scale))
            // Over the windows, under everything else that this app shows.
            sheet.level = .floating
            sheet.contentView = board.view
            (self.sheet, self.board) = (sheet, board)
            (board as? Board)?.onClick = { [weak self] in self?.click($0) }
        }
        stays = style == .ironMan
        // The mask does not show any of it.
        isRich = style == .ironMan && onFill != nil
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
        board?.run(false)
        sheet?.close()
        isShown = false
        (sheet, board, screen) = (nil, nil, nil)
        hiddenUntil = .distantPast
    }
    private func click(_ part: Board.Part) {
        func open(_ name: String) {
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) else { return }
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
        switch part {
        // Until the pointer has left the screen.
        case .windows: hiddenUntil = Date().addingTimeInterval(8); isAside = true; place()
        case .sessions: open("com.anthropic.claudefordesktop")
        case .calendar: open("com.apple.iCal")
        case .weather: open("com.apple.weather")
        case .mac: open("com.apple.ActivityMonitor")
        }
    }
    private var isAside = false
    /// Something was put on its screen, so it has to be seen.
    func giveWay(on screen: NSScreen, for seconds: Double = 20) {
        guard screen == self.screen else { return }
        hiddenUntil = max(hiddenUntil, Date().addingTimeInterval(seconds))
        place()
    }

    /// Nobody is there, and something else covers it.
    var isResting = false { didSet { if isResting != oldValue { place() } } }

    private func place() {
        guard let sheet, let screen else { return }
        if Date() > hiddenUntil { isAside = false }
        if !stays || isAside, screen.frame.contains(NSEvent.mouseLocation) { hiddenUntil = max(hiddenUntil, Date().addingTimeInterval(4)) }
        let isWanted = Date() > hiddenUntil && !isResting
        guard isWanted != isShown else { return }
        isShown = isWanted
        if isWanted { board?.run(true) }
        if isWanted, !sheet.isVisible { sheet.alphaValue = 0; sheet.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = isWanted ? 0.6 : 0.15
            sheet.animator().alphaValue = isWanted ? 1 : 0
        }, completionHandler: { MainActor.assumeIsolated { if !self.isShown { sheet.orderOut(nil); if self.sheet === sheet { self.board?.run(false) } } } })
    }

    private func tick() {
        content.now = Date()
        content.processor = vitals.processor()
        content.memory = Vitals.memory()
        if count % 60 == 0 || content.knowsCalendar != agenda.isAllowed { content.day = agenda.next(5); content.events = Array(content.day.prefix(3)); content.knowsCalendar = agenda.isAllowed }
        if count % 5 == 0 {
            queue.async { [agents] in
                let all = agents.sessions(since: Date().addingTimeInterval(-12 * 3600))
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard self.timer != nil else { return }
                    if self.isRich { self.content.steps = Self.steps(self.content.steps, from: self.content.sessions, to: all, at: Date()) }
                    self.content.sessions = all
                    let news = self.watch.see(all, at: Date())
                    if !news.isEmpty { self.onNews?(news) }
                } }
            }
        }
        if isRich {
            onFill?(&content)
            sky = sky ?? Sky()
            sky?.tick()
            content.sky = sky?.state ?? .init()
            if count % 2 == 0 { content.windows = Show.openWindows().map { CGRect(x: CGFloat($0.x - $0.z), y: CGFloat($0.y - $0.w), width: CGFloat($0.z * 2), height: CGFloat($0.w * 2)) } }
            // Not one on top of the other, if the Mac is slow.
            if !reads {
                reads = true
                queue.async { [machine] in
                    let state = machine.read()
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.reads = false; self.content.machine = state } }
                }
            }
        }
        count += 1
        onContent?(content)
        // First what is on it, so that it does not appear empty.
        if sheet?.isVisible == true || count == 1 { board?.update(content) }
        place()
    }

    /// The list of what the AIs did, with what is new. The latest last.
    nonisolated static func steps(_ steps: [Board.Step], from old: [Agents.Session], to new: [Agents.Session], at now: Date) -> [Board.Step] {
        var all = steps
        for one in new.reversed() {
            let before = old.first { $0.id == one.id }
            if one.state != .working {
                // Those that were over before are no news, but better than an empty list.
                if before?.state != one.state { all.append(.init(date: one.date, project: one.project, text: (one.state == .finished ? "Finished: " : "Stopped with an error: ") + one.title, state: one.state)) }
            } else if let doing = one.doing, doing != before?.doing || before?.state != .working {
                all.append(.init(date: now, project: one.project, text: doing, state: .working))
            }
        }
        return Array(all.sorted { $0.date < $1.date }.suffix(40))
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
