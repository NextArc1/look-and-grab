import AppKit
import MetalKit

// Batman's places: the bunker behind the windows, and the city as sonar sees it, with the AIs in it.

enum Cave {
    /// Goes before the common part in Show.swift, which draws the bat on the clouds.
    static let bat = """
    // An own bat, 2 wide. How far a point is from its edge, less than 0 inside.
    float bat(float2 p) {
        const int n = 17;
        const float2 v[n] = {
            float2(0, .125), float2(.036, .125), float2(.066, .235), float2(.098, .095), float2(.170, .060), float2(.250, .105),
            float2(.335, .300), float2(.560, .262), float2(.790, .150), float2(1., -.060),
            float2(.800, -.030), float2(.655, -.150), float2(.520, -.060), float2(.350, -.215), float2(.235, -.120), float2(.095, -.215), float2(0, -.400) };
        p.x = abs(p.x);
        float d = 1e9; bool in = false;
        for (int i = 0; i < n; i++) {
            float2 a = v[i], b = v[(i + 1) % n], e = b - a, w = p - a;
            // Not the line in the middle.
            if (i < n - 1) d = min(d, length_squared(w - e * clamp(dot(w, e) / dot(e, e), 0., 1.)));
            if ((a.y > p.y) != (b.y > p.y) && p.x < e.x * (p.y - a.y) / e.y + a.x) in = !in;
        }
        return in ? -sqrt(d) : sqrt(d);
    }

    // The signal on the clouds, for a while every now and then. s: from the middle of the screen, in screen heights.
    float3 signal(float2 s, float fog, float time) {
        float turn = fmod(time + 36., 42.);
        float on = smoothstep(0., .5, turn) * (1 - smoothstep(16., 17.5, turn)) * (turn < 1.2 ? .6 + .4 * sin(turn * 46.) : 1.);
        if (on <= 0) return float3(0);
        float2 m = float2(.36, .29), lamp = float2(-.10, -.34), way = m - lamp, q = s - m;
        float along = clamp(dot(s - lamp, way) / dot(way, way), 0., 1.2), off = abs(dot(s - lamp, normalize(float2(-way.y, way.x))));
        float wide = mix(.012, .125, along);
        float beam = smoothstep(wide, wide * .35, off) * smoothstep(1.05, .75, along) * smoothstep(0., .04, along) * mix(.30, .07, along);
        // The clouds bend it a little.
        q += (float2(soft(s * 9. + time * .05), soft(s * 9. + 40.)) - .5) * .005;
        q = float2(q.x * .985 - q.y * .17, q.x * .17 + q.y * .985) * float2(1., 1.22);
        float r = length(q) / .165;
        float dark = smoothstep(.022, -.022, bat(q / .150 + float2(0, -.06)));
        float disc = smoothstep(1.03, .93, r) * (1 - .93 * dark) * (.30 + .95 * smoothstep(.2, .8, cloud(s * 6. + time * .03))) * (1 - .25 * r * r);
        return float3(.90, .92, .82) * on * (disc * .85 + exp(-max(r - .9, 0.) * 2.6) * .10 + beam * (.4 + fog));
    }
    """

    /// Goes after everything else.
    static let shader = """
    // One light in the ceiling. g: where, in lights. blur: how soft its edge is.
    float panel(float2 g, float blur) {
        float2 e = .5 - abs(fract(g) - .5) - .07;
        blur = max(blur, .004);
        float sharp = smoothstep(-blur, blur, e.x) * smoothstep(-blur, blur, e.y);
        // Far away they run together.
        return mix(sharp, .74, smoothstep(.25, .9, blur));
    }
    // Rows come on one after the other, from the far end.
    float lit(float z, float time) {
        float t = time - .25 - (30. - z) * .052;
        return t <= 0 ? 0. : t < .16 ? .35 + .3 * step(.5, fract(t * 17.)) : mix(1.25, 1., smoothstep(.16, .6, t));
    }

    fragment float4 bunker(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float2 size = u.frame.zw, q = (in.at - .5) * size / size.y;
        float time = u.look.x;
        const float high = 3., wide = 9.75, deep = 30., cell = 1.5;
        float3 eye = float3(u.way.x, 1.35, 0), d = normalize(float3(q.x, q.y + .035, .78));
        float up = d.y > 0 ? (high - eye.y) / d.y : 1e6, down = d.y < 0 ? -eye.y / d.y : 1e6;
        float side = d.x > 0 ? (wide - eye.x) / d.x : d.x < 0 ? (-wide - eye.x) / d.x : 1e6, end = deep / d.z;
        float t = min(min(up, down), min(side, end)), px = t / size.y * 1.3;
        float3 h = eye + d * t, white = float3(.86, .94, 1.), c;
        // How much light there is around here.
        float around = 0;
        for (int i = -2; i < 3; i++) around += lit(clamp((floor(h.z / cell) + .5 + float(i) * 1.6) * cell, 0., deep), time) * .2;
        float grit = cloud(h.xz * 3.1 + h.y * 2.7), stain = cloud(h.xz * .45 + h.y * .3 + 9.);
        if (t == up) {
            float2 g = h.xz / cell;
            float z = (floor(g.y) + .5) * cell, blur = px / cell / max(abs(d.y), .02) * .7;
            float dull = spark(floor(g)) > .965 ? .25 : .90 + .1 * spark(floor(g) + 3.);
            c = white * (panel(g, blur) * lit(z, time) * mix(dull, .92, smoothstep(.2, .8, blur)) * 1.35 + .05 * around);
            // Each light is a little brighter in its middle.
            float2 m = abs(fract(g) - .5); c *= 1.06 - .5 * dot(m, m);
        } else if (t == down) {
            c = float3(.105, .114, .124) * (.45 + .5 * grit + .7 * stain) * around;
            // Plates, 3 by 3.
            float2 j = abs(fract(h.xz / 3.) - .5) * 3.;
            float seam = smoothstep(1.485 - px * 2., 1.5, max(j.x, j.y));
            c *= 1 - .55 * seam * smoothstep(.12, .02, px);
            // The polished floor shows the ceiling again.
            float2 g = (h.xz + d.xz / -d.y * high) / cell + (float2(grit, cloud(h.xz * 3.1 + 40.)) - .5) * .05;
            float rough = .20 + .10 * stain + px / cell / -d.y * .9, shine = .055 + .42 * pow(1 + d.y, 4.);
            c += white * panel(g, rough) * lit((floor(g.y) + .5) * cell, time) * smoothstep(deep + 9., deep - 9., g.y * cell) * shine * (.30 + 1.1 * stain);
        } else {
            float along = t == end ? h.x : h.z;
            float top = h.y / high;
            c = float3(.27, .295, .32) * (.62 + .35 * cloud(float2(along * 2.3, h.y * 2.9)) + .35 * cloud(float2(along * .5, h.y * .35 + 4.))) * around * (.22 + .95 * top * top);
            float2 j = abs(fract(float2(along / 3., h.y / 1.5)) - .5) * float2(3., 1.5);
            c *= 1 - .5 * max(smoothstep(1.48 - px, 1.5, j.x), smoothstep(.735 - px, .75, j.y));
            // The marks of the bolts that held the mould.
            float2 bolt = abs(j - float2(.9, .45));
            c *= 1 - .45 * smoothstep(.035, .02, length(bolt));
        }
        // The desk with its screens at the far end.
        float zd = 24., td = zd / d.z;
        if (td < t) {
            float2 m = eye.xy + d.xy * td;
            float2 g = float2((m.x + 3.6) / 1.2, (m.y - .92) / .72);
            float on = smoothstep(2.0, 2.5, time);
            if (g.x > 0 && g.x < 6 && g.y > 0 && g.y < 2) {
                float2 f = fract(g), id = floor(g), e = min(f, 1 - f);
                float glass = smoothstep(.03, .06, min(e.x, e.y * .7));
                float show = .25 + .75 * soft(f * float2(9., 7.) + id * 17.) * step(.35, spark(floor(f * float2(14., 9.)) + id * 5.));
                c = mix(float3(.008), float3(.30, .52, .70) * (.35 + show) * on * (.6 + .4 * spark(id)), glass);
            } else if (abs(m.x) < 4.4 && m.y < .86 && m.y > .74) c = float3(.05) * around;
            else if (abs(abs(m.x) - 4.1) < .10 && m.y < .8 && m.y > 0) c = float3(.02) * around;
            c += float3(.20, .36, .50) * exp(-length(max(abs(float2(m.x, m.y - 1.6)) - float2(3.6, .7), 0.)) * 1.7) * .22 * on;
        }
        // It stays behind what is written on the screen.
        float2 v = in.at - .5;
        c *= .92 * (1 - dot(v, v) * .85);
        c = c / (1 + .35 * c);
        c += (spark(floor(in.at * size)) - .5) * .008;
        return float4(max(c, 0.), 1);
    }

    float tower(float2 id) {
        float r = spark(id), far = length(id + .5);
        if (r < .10) return .04;
        return (.22 + 3.1 * r * r * r * r) * (.35 + .9 * exp(-far * far / 60.)) + .25 * spark(id + 7.);
    }

    fragment float4 sonar(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *marks [[buffer(1)]]) {
        float2 size = u.frame.zw, local = in.at * size, q = (local - size * .5) / size.y;
        float time = u.look.x;
        float3 eye = u.wave.xyz, ahead = normalize(u.way.xyz - eye), right = normalize(cross(ahead, float3(0, 1, 0))), up = cross(right, ahead);
        float3 d = normalize(ahead * u.wave.w + right * q.x + up * q.y), cold = float3(.62, .80, .92);
        float3 c = float3(.006, .010, .014) + float3(.03, .05, .065) * exp(-abs(q.y - .30) * 6.);
        const float tall = 3.6, edge = 17.;
        float light = 0;
        if (d.y < 0) {
            float t = max((tall - eye.y) / d.y, 0.), floorAt = -eye.y / d.y;
            float2 cell = floor(eye.xz + d.xz * t), way = sign(d.xz), step2 = abs(1 / d.xz);
            float2 next = (cell + max(way, 0.) - eye.xz) / d.xz;
            float3 n = float3(0, 1, 0);
            float hit = floorAt;
            bool ground = true;
            for (int i = 0; i < 64 && t < floorAt; i++) {
                if (length(cell + .5) < edge) {
                    float h = tower(cell), narrow = .10 + .14 * spark(cell + 3.);
                    float3 low = float3(cell.x + narrow, 0, cell.y + narrow), top = float3(cell.x + 1 - narrow, h, cell.y + 1 - narrow);
                    float3 a = (low - eye) / d, b = (top - eye) / d, lo = min(a, b), hi = max(a, b);
                    float enter = max(max(lo.x, lo.y), lo.z), leave = min(min(hi.x, hi.y), hi.z);
                    if (enter < leave && enter > 0) {
                        hit = enter; ground = false;
                        n = enter == lo.x ? float3(1, 0, 0) : enter == lo.y ? float3(0, 1, 0) : float3(0, 0, 1);
                        break;
                    }
                }
                if (next.x < next.y) { t = next.x; next.x += step2.x; cell.x += way.x; } else { t = next.y; next.y += step2.y; cell.y += way.y; }
            }
            float3 p = eye + d * hit;
            float px = hit / (u.wave.w * size.y), r = length(p.xz);
            float2 id = floor(p.xz - n.xz * sign(-d.xz) * -.001);
            if (!ground) id = cell;
            // The wave from the middle, and what still rings behind it.
            float wave = fmod(time * 2.6, 26.), f = r - wave;
            float ring = exp(-abs(f) * 6.), rest = f < 0 ? exp(f * .42) : 0;
            float line = 0, face = 0;
            float2 uv;
            if (ground) {
                uv = p.xz;
                float2 s = min(fract(p.xz), 1 - fract(p.xz));
                line = smoothstep(px * 1.5, 0., min(s.x, s.y)) * .25;
            } else {
                float h = tower(id), narrow = .10 + .14 * spark(id + 3.);
                float2 s = min(fract(p.xz) , 1 - fract(p.xz)) - narrow;
                if (n.y > 0) { uv = p.xz; line = smoothstep(px * 1.8, px * .3, min(s.x, s.y)); face = .34; }
                else {
                    float a = n.x > 0 ? s.y : s.x;
                    uv = float2(n.x > 0 ? p.z : p.x, p.y);
                    line = max(smoothstep(px * 1.8, px * .3, a), smoothstep(px * 1.8, px * .3, h - p.y));
                    face = n.x > 0 ? .17 : .09;
                    face *= .35 + .65 * p.y / max(h, .3);
                }
            }
            // What sonar finds is made of points.
            float2 g = fract(uv / .115) - .5;
            float fine = smoothstep(.05, .018, px), dot1 = mix(.22, smoothstep(.30, .16, length(g)), fine);
            dot1 *= .45 + .55 * spark(floor(uv / .115) + floor(time * 5.));
            light = line * (.24 + 1.0 * rest + ring) + face * (.16 + .55 * rest + .7 * ring) + dot1 * (ground ? .10 : .30) * (.18 + 1.5 * rest + 2. * ring);
            light *= smoothstep(edge, edge * .55, r) * (1.25 - .55 * smoothstep(8., 26., hit));
            c = mix(c, float3(.004, .007, .010), smoothstep(edge, edge * .8, r));
        }
        c += cold * light;
        // The AIs: a line from the street to a mark over the roofs.
        for (int i = 0; i < u.count.x; i++) {
            float4 at = marks[i * 2], how = marks[i * 2 + 1];
            float3 color = how.x < .5 ? float3(1., .66, .22) : how.x < 1.5 ? float3(.78, .92, 1.) : float3(1., .25, .18);
            float2 foot = at.xy, head = at.zw, e = head - foot, w = local - foot;
            float along = clamp(dot(w, e) / max(dot(e, e), 1.), 0., 1.), off = length(w - e * along);
            float m = smoothstep(1.3, .4, off) * (.35 + .65 * along) * .75;
            float beat = how.x < .5 ? fract(time * .55 + float(i) * .3) : .35;
            float r = length(w * float2(1., 2.1));
            m += smoothstep(1.8, .5, abs(r - 6. - beat * 34.)) * (how.x < .5 ? 1 - beat : .6);
            float2 k = abs(local - head);
            float box = max(k.x, k.y);
            m += smoothstep(1.4, .5, abs(box - 10.)) * step(5., min(k.x, k.y)) + smoothstep(3.2, 2., length(k));
            m += exp(-length(k) / 14.) * .28;
            c = mix(c, color, min(m, 1.) * how.y);
        }
        float2 v = in.at - .5;
        c *= 1 - dot(v, v) * .9;
        c += (spark(floor(local) + floor(time * 12.)) - .5) * .014;
        return float4(max(c, 0.), 1);
    }
    """
}

/// The bunker, behind all windows and the icons of the desktop. The user's own wallpaper stays as it is, underneath.
@MainActor final class Backdrop: NSObject, MTKViewDelegate {
    private let painter = Painter.shared
    private var sheets: [NSWindow] = []
    private var views: [MTKView] = []
    private var began = 0.0
    private var turn = 0
    private(set) var isOn = false
    /// For checks.
    var isInvisible = false
    private(set) var count = 0
    static let level = Int(CGWindowLevelForKey(.desktopWindow)) + 1
    /// Until all lights are on. Then nothing moves, and it costs nothing.
    static let length = 4.0

    func use(_ screens: [NSScreen]) {
        let wasOn = isOn
        off()
        sheets.forEach { $0.close() }
        views = []
        sheets = painter == nil ? [] : screens.map { screen in
            let sheet = Overlay(screen.frame, fontSize: 10)
            sheet.level = NSWindow.Level(rawValue: Self.level)
            sheet.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            sheet.backgroundColor = .black
            let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: painter!.device)
            view.delegate = self
            view.isPaused = true
            view.enableSetNeedsDisplay = false
            view.autoResizeDrawable = false
            view.preferredFramesPerSecond = 30
            view.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
            sheet.contentView = view
            views.append(view)
            return sheet
        }
        if wasOn { lightUp() }
    }
    /// The lights come on, row after row.
    func lightUp(after wait: Double = 0) {
        guard painter != nil else { return }
        isOn = true
        turn += 1
        let mine = turn
        began = CACurrentMediaTime() + wait
        for (index, view) in views.enumerated() {
            view.isPaused = false
            view.draw()
            sheets[index].alphaValue = isInvisible ? 0 : 1
            sheets[index].orderFrontRegardless()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + Self.length) { [weak self] in
            guard let self, self.turn == mine else { return }
            // A last one, with everything on.
            self.views.forEach { $0.isPaused = true; $0.draw() }
        }
    }
    func off() {
        turn += 1
        isOn = false
        views.forEach { $0.isPaused = true }
        sheets.forEach { $0.orderOut(nil) }
    }

    /// Each screen looks into it from another place.
    static func uniforms(_ size: CGSize, screen: Int, time: Double) -> Uniforms {
        var all = Uniforms()
        all.frame = SIMD4(0, 0, Float(size.width), Float(size.height))
        all.look = SIMD4(Float(max(time, 0)), 0, 1, 0)
        all.way = SIMD4([0, -4.6, 4.6, -2.3, 2.3, -6.5, 6.5][screen % 7], 0, 0, 0)
        return all
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard isOn, let painter, let index = views.firstIndex(of: view), let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        painter.draw("bunker", Self.uniforms(view.bounds.size, screen: index, time: CACurrentMediaTime() - began), windows: [], to: pass) { $0.present(drawable) }
        count += 1
    }
}

/// What a screen can show in place of its windows.
@MainActor protocol Panel: AnyObject {
    var view: NSView { get }
    func update(_ content: Board.Content)
    /// Whether anybody can see it.
    func run(_ isRunning: Bool)
}

/// The city as sonar sees it. Each AI is a mark over the roofs.
@MainActor final class Radar: NSObject, Panel, MTKViewDelegate {
    struct Mark { var foot: CGPoint; var head: CGPoint; var strength: Double }
    static let most = 6

    let view = NSView()
    private let size: CGSize, unit: CGFloat, scale: CGFloat
    private let picture: MTKView?
    private let painter = Painter.shared
    private let clock: CATextLayer, date: CATextLayer, summary: CATextLayer, mac: CATextLayer
    private var events: [CATextLayer] = []
    private var names: [(title: CATextLayer, state: CATextLayer)] = []
    private var shown: [Agents.Session] = []
    /// A session keeps its place in the city.
    private var slots: [String: Int] = [:]
    private var began = CACurrentMediaTime()
    private(set) var count = 0

    init(size: CGSize, scale: CGFloat) {
        self.size = size
        self.scale = scale
        unit = min(size.width / 1920, size.height / 1080)
        let u = unit, w = size.width, h = size.height
        func text(_ points: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ frame: CGRect, _ side: CATextLayerAlignmentMode = .left) -> CATextLayer {
            let layer = CATextLayer(), font = NSFont.systemFont(ofSize: points * u, weight: weight)
            layer.font = font
            layer.fontSize = font.pointSize
            layer.foregroundColor = color.cgColor
            layer.frame = frame
            layer.alignmentMode = side
            layer.truncationMode = .end
            layer.contentsScale = scale
            return layer
        }
        let white = NSColor.white, cold = Show.cold
        clock = text(104, .thin, white, CGRect(x: 64 * u, y: h - 190 * u, width: 560 * u, height: 126 * u))
        date = text(25, .regular, cold, CGRect(x: 70 * u, y: h - 226 * u, width: 560 * u, height: 34 * u))
        summary = text(25, .regular, white, CGRect(x: 70 * u, y: 60 * u, width: 900 * u, height: 34 * u))
        mac = text(25, .regular, cold, CGRect(x: w - 770 * u, y: 60 * u, width: 700 * u, height: 34 * u), .right)
        for index in 0..<3 { events.append(text(25, .regular, index == 0 ? white : cold, CGRect(x: w - 770 * u, y: h - (112 + CGFloat(index) * 42) * u, width: 700 * u, height: 34 * u), .right)) }
        for _ in 0..<Self.most {
            names.append((text(23, .medium, white, CGRect(x: 0, y: 0, width: 330 * u, height: 30 * u)), text(18, .regular, cold, CGRect(x: 0, y: 0, width: 330 * u, height: 25 * u))))
        }
        picture = painter.map { MTKView(frame: CGRect(origin: .zero, size: size), device: $0.device) }
        super.init()
        view.frame = CGRect(origin: .zero, size: size)
        view.wantsLayer = true
        view.layer?.backgroundColor = .black
        if let picture {
            picture.delegate = self
            picture.isPaused = true
            picture.enableSetNeedsDisplay = false
            picture.autoResizeDrawable = false
            picture.preferredFramesPerSecond = 24
            picture.drawableSize = size
            view.addSubview(picture)
        }
        // In a view of their own, to be over the picture.
        let front = NSView(frame: view.frame)
        front.wantsLayer = true
        view.addSubview(front)
        for layer in [clock, date, summary, mac] + events + names.flatMap({ [$0.title, $0.state] }) {
            layer.actions = ["position": NSNull(), "opacity": NSNull(), "contents": NSNull(), "string": NSNull(), "hidden": NSNull(), "foregroundColor": NSNull()]
            front.layer?.addSublayer(layer)
        }
        words = front
        names.forEach { $0.title.isHidden = true; $0.state.isHidden = true }
    }
    private var words = NSView()

    func run(_ isRunning: Bool) { picture?.isPaused = !isRunning }

    private static let dayForm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f }()
    private static let timeForm: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jmm"); return f }()

    func update(_ content: Board.Content) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let time = Self.timeForm.string(from: content.now).replacingOccurrences(of: "\u{202f}", with: " ")
        clock.string = time.split(separator: " ").first.map(String.init) ?? time
        date.string = Self.dayForm.string(from: content.now)
        mac.string = "Processor \(Int((content.processor * 100).rounded()))%   Memory \(Int((content.memory * 100).rounded()))%"
        for (index, layer) in events.enumerated() {
            layer.string = content.events.indices.contains(index) ? "\(content.events[index].title)   \(Self.timeForm.string(from: content.events[index].start))" : ""
        }
        func many(_ state: Agents.State) -> Int { content.sessions.filter { $0.state == state }.count }
        let parts = [(many(.working), "working"), (many(.finished), "finished"), (many(.stopped), "stopped with an error")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        let helpers = content.sessions.reduce(0) { $0 + $1.helpers }
        summary.string = parts.isEmpty ? "No Claude Code sessions today" : "Claude Code: " + parts.joined(separator: ", ") + (helpers == 0 ? "" : ", with \(helpers) sub-agent\(helpers == 1 ? "" : "s")")

        shown = Array(content.sessions.prefix(Self.most))
        slots = slots.filter { slot in shown.contains { $0.id == slot.key } }
        for one in shown where slots[one.id] == nil { slots[one.id] = (0..<Self.most).first { !slots.values.contains($0) } }
        for slot in names.indices {
            let one = shown.first { slots[$0.id] == slot }
            names[slot].title.isHidden = one == nil
            names[slot].state.isHidden = one == nil
            guard let one else { continue }
            names[slot].title.string = one.title
            names[slot].state.string = Board.ago(one, at: content.now)
            names[slot].state.foregroundColor = (one.state == .working ? Show.amber : one.state == .stopped ? Armor.red : Show.cold).cgColor
        }
    }

    // MARK: The camera flies around the middle of the city

    private static let focal: Float = 1.35, middle = SIMD3<Float>(0, 0.9, 0)
    private static func eye(_ time: Double) -> SIMD3<Float> {
        let a = Float(time * 0.045)
        return SIMD3(cos(a) * 15.5, 9.6 + 1.2 * sin(a * 1.7), sin(a) * 15.5)
    }
    /// Where a place in the city is on the screen.
    static func project(_ point: SIMD3<Float>, time: Double, size: CGSize) -> CGPoint {
        let from = eye(time), ahead = normalize(middle - from), right = normalize(cross(ahead, SIMD3(0, 1, 0))), up = cross(right, ahead), to = point - from
        let far = dot(to, ahead) / focal
        return CGPoint(x: size.width / 2 + CGFloat(dot(to, right) / far) * size.height, y: size.height / 2 + CGFloat(dot(to, up) / far) * size.height)
    }
    static func mark(_ slot: Int, time: Double, size: CGSize) -> Mark {
        let a = Float(slot) * 2 * .pi / Float(most), r: Float = slot % 2 == 0 ? 6.2 : 4.4
        let x = (cos(a) * r).rounded(.down), z = (sin(a) * r).rounded(.down)
        // On a crossing. The ones in the back are fainter.
        let from = eye(time), depth = simd_distance(from, SIMD3(x, 0, z))
        return Mark(foot: project(SIMD3(x, 0, z), time: time, size: size), head: project(SIMD3(x, 3.7 + Float(slot % 3) * 0.75, z), time: time, size: size),
                    strength: Double(min(max(1.55 - depth / 26, 0.45), 1)))
    }
    func uniforms(_ time: Double) -> (Uniforms, [SIMD4<Float>]) {
        var all = Uniforms(), marks: [SIMD4<Float>] = []
        let from = Self.eye(time)
        all.frame = SIMD4(0, 0, Float(size.width), Float(size.height))
        all.look.x = Float(time)
        all.wave = SIMD4(from.x, from.y, from.z, Self.focal)
        all.way = SIMD4(Self.middle.x, Self.middle.y, Self.middle.z, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for one in shown {
            guard let slot = slots[one.id] else { continue }
            let mark = Self.mark(slot, time: time, size: size), u = unit
            marks.append(SIMD4(Float(mark.foot.x), Float(mark.foot.y), Float(mark.head.x), Float(mark.head.y)))
            marks.append(SIMD4(one.state == .working ? 0 : one.state == .finished ? 1 : 2, Float(mark.strength), 0, 0))
            names[slot].title.position = CGPoint(x: (mark.head.x + (22 + 165) * u).rounded(), y: (mark.head.y + 4 * u).rounded())
            names[slot].state.position = CGPoint(x: (mark.head.x + (22 + 165) * u).rounded(), y: (mark.head.y - 21 * u).rounded())
            names[slot].title.opacity = Float(mark.strength)
            names[slot].state.opacity = Float(mark.strength)
        }
        CATransaction.commit()
        all.count.x = Int32(marks.count / 2)
        return (all, marks)
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let painter, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        let (all, marks) = uniforms(CACurrentMediaTime() - began)
        painter.draw("sonar", all, windows: marks, to: pass) { $0.present(drawable) }
        count += 1
    }
    /// The words alone, for a picture in a check.
    func write(in context: CGContext) { words.layer?.render(in: context) }
}

/// Pictures of the bunker and the sonar city.
@MainActor func checkCave(_ folder: String) {
    guard let painter = Painter.shared else { print("cannot draw"); exit(1) }
    let size = CGSize(width: 1920, height: 1080), now = Date()
    for (name, screen, time) in [("bunker-0", 0, 9.0), ("bunker-1", 1, 9.0), ("bunker-on", 2, 1.1)] {
        let (image, cost) = snapshot(painter, "bunker", Backdrop.uniforms(size, screen: screen, time: time), [], size)
        save(image, "\(folder)/\(name).png")
        print(String(format: "%@: %.2f ms", name, cost * 1000))
    }
    let radar = Radar(size: size, scale: 1)
    var content = Board.Content(knowsCalendar: true, processor: 0.44, memory: 0.62, now: now)
    content.sessions = [
        .init(id: "1", title: "Fix the login screen", project: "shop", state: .working, date: now, left: 1300),
        .init(id: "2", title: "Invoices as PDF files with the new logo", project: "billing", state: .finished, date: now.addingTimeInterval(-240)),
        .init(id: "3", title: "Faster search", project: "shop", state: .stopped, date: now.addingTimeInterval(-4000)),
        .init(id: "4", title: "Photos for the front page", project: "site", state: .working, date: now, helpers: 3, left: 280),
        .init(id: "5", title: "Clean up old tests", project: "shop", state: .finished, date: now.addingTimeInterval(-9000)),
    ]
    content.events = [.init(title: "Call with the studio", start: now.addingTimeInterval(3000)), .init(title: "Dentist", start: now.addingTimeInterval(9000))]
    radar.update(content)
    for (name, time) in [("sonar-1", 3.6), ("sonar-2", 47.0)] {
        let (all, marks) = radar.uniforms(time)
        let (image, cost) = snapshot(painter, "sonar", all, marks, size)
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(origin: .zero, size: size))
        radar.write(in: context)
        save(context.makeImage()!, "\(folder)/\(name).png")
        print(String(format: "%@: %.2f ms", name, cost * 1000))
    }
    exit(0)
}
