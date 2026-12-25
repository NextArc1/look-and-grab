import AppKit
import MetalKit

// What the styles draw over the screens. This part is for all, with Batman's pictures. It only runs while something moves, and lets every click through.

/// What the picture is made from. The same on all screens, so that a wave goes from one to the next.
struct Scene {
    /// `ping` is only a ring, over whatever is there.
    enum Kind: Int { case enter, away, wake, ping, cut, alert, done, act }
    var style = Style.batman
    var kind: Kind
    var began: Double
    var origin: CGPoint
    /// How far the wave has to go.
    var reach: Double
    /// For something that was thrown: where it was, and how large it is now.
    var from: CGPoint?
    var size = CGSize.zero
    /// The left and the right end of all screens.
    var ends = 0.0...1.0
    /// Only when Batman begins.
    var fling: Fling?
    var drawing: String { fling != nil ? "fling" : style == .ironMan ? "armor" : "paint" }

    /// When the wave starts, and how long it takes.
    var wave: (start: Double, length: Double) {
        switch (style, kind) {
        case (.ironMan, .enter): (1.35, 2.6)
        case (.ironMan, _): (0.1, 1.9)
        case (_, .enter): (1.1, 3.5)
        default: (0, 2.4)
        }
    }
    /// The wave starts slowly and gets faster, so that it is seen on the first screen too.
    func radius(at time: Double) -> Double {
        let share = (time - wave.start) / wave.length
        return share < 0 ? -1 : (reach + 900) * (0.35 * share + 0.65 * share * share)
    }
    /// When it gets that far.
    func arrival(at distance: Double) -> Double {
        let share = (-0.35 + sqrt(0.1225 + 2.6 * distance / (reach + 900))) / 1.3
        return wave.start + share * wave.length
    }

    var length: Double? {
        switch kind {
        case .enter: style == .ironMan ? 5.6 : Fling.length
        case .wake: style == .ironMan ? 3.4 : 2.4
        case .alert, .done, .act: 3
        case .ping: 1.3
        case .away, .cut: nil
        }
    }
}

struct Uniforms {
    var frame = SIMD4<Float>()
    /// The middle of the wave, how far it is, and how strong.
    var wave = SIMD4<Float>()
    /// How long it runs, how much of the city there is, how black it is, and whether the wave uncovers the screens.
    var look = SIMD4<Float>()
    var count = SIMD4<Int32>()
    /// Where something was thrown from, and half its size.
    var way = SIMD4<Float>()
    /// The ends of all screens, and when the wave gets to the middle of this one.
    var span = SIMD4<Float>()
}

final class Painter {
    /// One for all. Its pictures are made ready only once.
    static let shared = Painter()
    static let mostWindows = 64
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let states: [String: MTLRenderPipelineState]
    /// What the latest picture took on the graphics chip, in seconds.
    private(set) var cost = 0.0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let form = MTLRenderPipelineDescriptor()
        do {
            let library = try device.makeLibrary(source: Self.source.replacingOccurrences(of: "// The bat goes here.", with: Cave.bat) + Armor.shader + Cave.shader + Helmet.shader + Fling.shader, options: nil)
            var states: [String: MTLRenderPipelineState] = [:]
            for name in ["paint", "armor", "bunker", "sonar", "helmet", "fling", "visor", "shrink", "trace"] {
                form.vertexFunction = library.makeFunction(name: name == "trace" ? "trail" : "corner")
                form.fragmentFunction = library.makeFunction(name: name)
                let target = form.colorAttachments[0]!
                // The mask's display can be brighter than white, and lines are added to it.
                target.pixelFormat = ["visor", "shrink", "trace"].contains(name) ? .rgba16Float : .bgra8Unorm
                target.isBlendingEnabled = name == "trace"
                (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (.one, .one)
                states[name] = try device.makeRenderPipelineState(descriptor: form)
            }
            self.states = states
        } catch {
            NSLog("The effects cannot be drawn: \(error)")
            return nil
        }
        (self.device, self.queue) = (device, queue)
    }

    static func uniforms(_ scene: Scene, frame: CGRect, at now: Double, windows: Int) -> Uniforms {
        let t = max(0, now - scene.began)
        func ease(_ from: Double, _ to: Double) -> Double { let x = min(max((t - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }
        var all = Uniforms()
        all.frame = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
        all.count = SIMD4(Int32(windows), Int32(scene.kind.rawValue), 0, 0)
        if let fling = scene.fling { (all.count.x, all.count.z) = (Int32(fling.paths.count), Int32(fling.paths.first?.count ?? 0)) }
        all.way = SIMD4(Float(scene.from?.x ?? scene.origin.x), Float(scene.from?.y ?? scene.origin.y), Float(scene.size.width / 2), Float(scene.size.height / 2))
        // The first screen does not wait for the wave.
        let far = hypot(frame.midX - scene.origin.x, frame.midY - scene.origin.y)
        let start = far < 4 ? (scene.kind == .enter ? 0.35 : 0) : scene.arrival(at: max(0, far - 700))
        all.span = SIMD4(Float(scene.ends.lowerBound), Float(scene.ends.upperBound), Float(start), 0)
        func wave(_ radius: Double, _ strength: Double) { all.wave = SIMD4(Float(scene.origin.x), Float(scene.origin.y), Float(radius), Float(strength)) }
        func look(city: Double, black: Double, uncovers: Bool) { all.look = SIMD4(Float(t), Float(city), Float(black), uncovers ? 1 : 0) }
        switch scene.kind {
        case .enter:
            wave(scene.radius(at: t), 1)
            look(city: 0, black: ease(0, 0.45), uncovers: true)
        case .wake:
            wave(scene.radius(at: t), 1)
            look(city: 1, black: 1, uncovers: true)
        case .away:
            // A slow sweep every 14 seconds, after the city is there.
            let turn = (t + 9).truncatingRemainder(dividingBy: 14)
            wave(t < 5 ? -1 : (scene.reach + 900) * turn / 7, turn < 7 ? 0.5 : 0)
            look(city: 1, black: ease(0, 2.5), uncovers: false)
        case .ping:
            wave(t * 900, 0.8 * (1 - ease(0.5, 1.3)))
            look(city: 0, black: 0, uncovers: false)
        case .cut:
            wave(-1, 0)
            look(city: 0, black: scene.style == .ironMan ? ease(0, 0.4) : 1, uncovers: false)
        case .alert, .done, .act:
            wave(0, 1)
            look(city: 0, black: 0, uncovers: false)
        }
        return all
    }

    func draw(_ name: String, _ uniforms: Uniforms, windows: [SIMD4<Float>], textures: [MTLTexture] = [], to pass: MTLRenderPassDescriptor, wait: Bool = false, then: (MTLCommandBuffer) -> Void = { _ in }) {
        var uniforms = uniforms, windows = windows.isEmpty ? [SIMD4<Float>()] : windows
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let state = states[name] { encoder.setRenderPipelineState(state) }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&windows, length: MemoryLayout<SIMD4<Float>>.stride * windows.count, index: 1)
        for (index, one) in textures.enumerated() { encoder.setFragmentTexture(one, index: index) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        then(buffer)
        buffer.commit()
        if wait {
            buffer.waitUntilCompleted()
            cost = buffer.gpuEndTime - buffer.gpuStartTime
        }
    }

    // For shots in several steps.
    func start() -> MTLCommandBuffer? { queue.makeCommandBuffer() }
    /// `also`: pieces with four numbers each, on top.
    func add(_ name: String, _ uniforms: Uniforms, _ more: [SIMD4<Float>], _ textures: [MTLTexture], to pass: MTLRenderPassDescriptor, in buffer: MTLCommandBuffer, also: (name: String, pieces: [SIMD4<Float>])? = nil) {
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass), let state = states[name] else { return }
        var uniforms = uniforms, more = more.isEmpty ? [SIMD4<Float>()] : more
        encoder.setRenderPipelineState(state)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&more, length: MemoryLayout<SIMD4<Float>>.stride * more.count, index: 1)
        for (index, one) in textures.enumerated() { encoder.setFragmentTexture(one, index: index) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if let also, var pieces = Optional(also.pieces), !pieces.isEmpty, let state = states[also.name] {
            encoder.setRenderPipelineState(state)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setVertexBytes(&pieces, length: MemoryLayout<SIMD4<Float>>.stride * pieces.count, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: pieces.count)
        }
        encoder.endEncoding()
    }
    func finish(_ buffer: MTLCommandBuffer, wait: Bool) {
        buffer.commit()
        guard wait else { return }
        buffer.waitUntilCompleted()
        cost = buffer.gpuEndTime - buffer.gpuStartTime
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float4 frame; float4 wave; float4 look; int4 count; float4 way; float4 span; };
    struct Corner { float4 position [[position]]; float2 at; };

    vertex Corner corner(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        Corner c; c.position = float4(p * 2 - 1, 0, 1); c.at = p; return c;
    }

    float rnd(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    float soft(float2 p) {
        float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
        return mix(mix(rnd(i), rnd(i + float2(1, 0)), f.x), mix(rnd(i + float2(0, 1)), rnd(i + 1), f.x), f.y);
    }
    float cloud(float2 p) { return soft(p) * .5 + soft(p * 2.03) * .27 + soft(p * 4.1) * .15 + soft(p * 8.3) * .08; }

    // The bat goes here.

    // One row of houses. Returns its height at x and where the nearest edge is.
    float2 house(float x, float wide, float seed, float low, float high) {
        float n = floor(x / wide), f = fract(x / wide), r = rnd(float2(n, seed));
        float top = low + (high - low) * r * r;
        // Some step back at the top, and some have a mast.
        float k = rnd(float2(n, seed + 7));
        float inset = .12 + .2 * rnd(float2(n, seed + 3));
        if (k > .45 && f > inset && f < 1 - inset) top += (high - low) * .13;
        if (k > .78 && abs(f - .5) < .014) top += (high - low) * .3;
        return float2(top, min(f, 1 - f) * wide);
    }

    float3 city(float2 p, float2 size, float2 local, float time, float ring, float2 home) {
        float h = local.y / size.y, unit = size.y;
        // Fog that is lit from below.
        float fog = cloud(float2(p.x / unit * 1.6 + time * .012, h * 2.4 - time * .006));
        float3 c = mix(float3(.155, .172, .185), float3(.012, .016, .022), smoothstep(.12, 1.05, h + (fog - .5) * .6));
        c += float3(.26, .165, .07) * exp(-h * 4.2) * (.5 + fog);
        // A beam that slowly turns over the roofs.
        float2 b = float2(p.x / unit - 1.35 * floor(p.x / unit / 2.7) * 2. - 1.35, h + .1);
        float a = atan2(b.x, b.y) - .55 * sin(time * .09);
        c += float3(.42, .48, .52) * (exp(-a * a * 420.) + .35 * exp(-a * a * 60.)) * smoothstep(1.15, .3, h) * (.25 + fog);
        c += signal((p - home) / unit, fog, time);
        for (int i = 0; i < 4; i++) {
            float near = float(i) / 3., wide = unit * mix(.055, .17, near), x = p.x + float(i) * 733. + time * mix(.8, 3.4, near);
            float2 r = house(x, wide, float(i) * 11. + 2., mix(.24, .03, near), mix(.72, .42, near));
            float up = r.x - h;
            if (up <= 0) continue;
            float3 wall = mix(float3(.075, .086, .096), float3(.006, .007, .009), sqrt(near));
            // Haze between the rows, thicker further down.
            wall += float3(.17, .125, .075) * (1 - near) * exp(-h * 4.5) * (.4 + fog);
            float cell = unit * mix(.0065, .0125, near);
            float2 g = float2(x, local.y) / float2(cell, cell * 1.5), id = floor(g), q = fract(g);
            float lit = rnd(id + float(i) * 31.), row = rnd(float2(floor(x / wide), id.y) + 5.);
            float on = step(.955 - .1 * step(.86, row), lit) * step(.28, q.x) * step(q.x, .74) * step(.3, q.y) * step(q.y, .72);
            on *= .75 + .25 * sin(time * (.3 + lit) + lit * 90.);
            wall += mix(float3(.95, .60, .24), float3(.62, .74, .82), step(.7, rnd(id + 3.))) * on * mix(.32, .8, near) * step(.02, up);
            // The sweep finds edges and floors.
            float edge = exp(-r.y / 1.6) + exp(-up * unit / 1.8) + .22 * step(.86, q.y);
            wall += float3(.62, .74, .82) * edge * ring * mix(.35, 1., near);
            c = wall;
        }
        // Rain, near and far, a little slanted.
        for (int i = 0; i < 3; i++) {
            float s = mix(1., 2.6, float(i) / 2.);
            float2 q = float2(p.x + local.y * .09, local.y) / (float2(5.5, 190.) * s);
            float col = floor(q.x), fall = q.y + time * (4.6 + 1.6 * rnd(float2(col, i))) + rnd(float2(col, i + 9)) * 40.;
            float drop = rnd(float2(col, floor(fall)));
            float line = smoothstep(.0, .5, fract(q.x)) * smoothstep(1., .5, fract(q.x)) * smoothstep(0., .1, fract(fall)) * smoothstep(.42, .1, fract(fall));
            c += float3(.50, .58, .64) * line * step(.93, drop) * mix(.10, .26, float(i) / 2.);
        }
        float2 v = local / size - .5;
        return c * (1 - dot(v, v) * 1.1);
    }

    fragment float4 paint(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *windows [[buffer(1)]]) {
        float2 size = u.frame.zw, local = in.at * size, p = u.frame.xy + local;
        float time = u.look.x, grain = rnd(floor(local) + fract(time * 7.3) * 91.);
        float2 to = p - u.wave.xy;
        // The front is not quite round, as if it went through rooms.
        float d = length(to) + (soft(p / 60.) - .5) * 12., f = d - u.wave.z;
        bool runs = u.wave.z >= 0 && u.wave.w > 0;
        float ring = 0;
        if (runs) {
            ring = exp(-abs(f) / 7.);
            for (int k = 1; k < 5; k++) ring += exp(-abs(f + float(k * k) * 34.) / 5.) * .42 / float(k);
            ring *= .55 + .45 * grain;
        }
        float behind = runs && f < 0 ? exp(f / 420.) : 0;
        float3 cold = float3(.70, .82, .90), amber = float3(1., .66, .22);
        float3 c = float3(0);
        if (u.look.y > 0) c = city(p, size, local, time, runs ? (ring + behind * .8) * u.wave.w : 0, u.wave.xy) * u.look.y;
        c += (grain - .5) * .022 * u.look.z;
        float cover = u.look.z;
        if (u.look.w > 0 && runs) {
            // Uncovers what is behind the wave, grain by grain.
            float open = smoothstep(20., 520., -f + (rnd(floor(local / 3.)) - .5) * 330.);
            cover *= 1 - open;
        }
        float4 result = float4(c * cover, cover);
        if (runs) {
            float3 light = cold * ring * u.wave.w * (u.look.y > 0 && u.look.w == 0 ? .10 : 1.);
            if (u.look.w > 0 || u.look.y == 0) {
                // The edges of the real windows answer the wave.
                float edges = 0, inside = 0, corners = 0;
                for (int i = 0; i < u.count.x; i++) {
                    float4 w = windows[i];
                    float2 q = abs(p - w.xy) - w.zw;
                    float e = max(q.x, q.y), out = length(max(q, 0.)) + min(e, 0.);
                    edges = max(edges, exp(-abs(out) / 1.4) + .30 * exp(-abs(out) / 12.));
                    if (e < 0) inside = 1;
                    float2 k = abs(q);
                    corners = max(corners, exp(-abs(out) / 2.) * step(max(k.x, k.y), 34.));
                }
                float2 dot2 = fract(p / 9.) - .5;
                float dots = smoothstep(.17, .08, length(dot2)) * inside;
                float hold = behind * u.wave.w;
                light += cold * edges * hold * (.55 + .6 * grain) + cold * dots * hold * hold * .5 + amber * corners * hold * 1.1;
            }
            light = min(light, 1.);
            result.rgb += light;
            result.a = max(result.a, max(light.r, max(light.g, light.b)));
        }
        result.rgb = min(result.rgb, result.a);
        return result;
    }
    """
}

/// To the farthest corner of all screens.
func farthest(from origin: CGPoint, in frames: [CGRect]) -> Double {
    var most = 0.0
    for frame in frames {
        let x = max(abs(frame.minX - origin.x), abs(frame.maxX - origin.x)), y = max(abs(frame.minY - origin.y), abs(frame.maxY - origin.y))
        most = max(most, hypot(x, y))
    }
    return most == 0 ? 3000 : most
}

private func ends(_ frames: [CGRect]) -> ClosedRange<Double> {
    Double(frames.map(\.minX).min() ?? 0)...Double(frames.map(\.maxX).max() ?? 1)
}

/// All screens at once.
@MainActor final class Show: NSObject, MTKViewDelegate {
    private let painter = Painter.shared
    private var sheets: [NSWindow] = []
    private var views: [MTKView] = []
    private var darks: [Overlay] = []
    private var screens: [NSScreen] = []
    private var windows: [SIMD4<Float>] = []
    private(set) var scene: Scene?
    private var turn = 0
    /// Pictures drawn so far.
    private(set) var count = 0
    /// For checks: everything happens, but nobody sees it.
    var isInvisible = false
    /// The mode that is on, if it is a world.
    var world: WorldState?
    private var layers: [WorldPainter.Layers?] = [], canvases: [Canvas?] = []
    /// How finely those are drawn.
    private var detail = 1.0
    /// How much darker the screens are that nobody looks at.
    static let dim = 0.5
    static let cold = NSColor(red: 0.70, green: 0.82, blue: 0.90, alpha: 1), amber = NSColor(red: 1, green: 0.66, blue: 0.22, alpha: 1)

    var isPossible: Bool { painter != nil }

    func use(_ screens: [NSScreen]) {
        clear()
        (sheets + darks).forEach { $0.close() }
        self.screens = screens
        darks = screens.map { screen in
            let dark = Overlay(screen.frame, fontSize: 10)
            dark.paint(.black)
            dark.alphaValue = 0
            // Under the frame and the notes.
            dark.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            return dark
        }
        views = []
        layers = []
        sheets = painter == nil ? [] : screens.map { screen in
            let sheet = Overlay(screen.frame, fontSize: 10)
            sheet.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: painter!.device)
            view.delegate = self
            view.isPaused = true
            view.enableSetNeedsDisplay = false
            view.autoResizeDrawable = false
            // One dot for each point is sharp enough for grain, and a quarter of the work on a Retina screen.
            view.drawableSize = screen.frame.size
            view.layer?.isOpaque = false
            view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            sheet.contentView = view
            views.append(view)
            return sheet
        }
    }

    /// `origin` in AppKit's coordinates. Calls `then` when it is over, unless something else began before.
    func play(_ style: Style, _ kind: Scene.Kind, at origin: CGPoint, from: CGPoint? = nil, size: CGSize = .zero, then: (() -> Void)? = nil) {
        guard painter != nil else { then?(); return }
        turn += 1
        let mine = turn
        let reach = farthest(from: origin, in: screens.map(\.frame))
        scene = Scene(style: style, kind: kind, began: CACurrentMediaTime(), origin: origin, reach: reach, from: from, size: size, ends: ends(screens.map(\.frame)),
                      fling: style == .batman && kind == .enter ? Fling(screens.map(\.frame)) : nil)
        windows = world != nil ? (kind == .away || kind == .cut ? [] : Self.openWindows()) : [.away, .cut, .alert].contains(kind) || (style == .ironMan && kind == .ping) ? [] : Self.openWindows()
        if let world, let painter = WorldPainter.of(world.world) {
            let part = kind == .enter ? world.world.enterDetail : 1
            if layers.isEmpty || part != detail { layers = screens.map { WorldPainter.Layers(painter.device, CGSize(width: $0.frame.width * part, height: $0.frame.height * part)) } }
            detail = part
            canvases = screens.enumerated().map { world.world.write != nil && world.world.writes.contains(.show) ? Canvas(painter.device, place: .show, size: $1.frame.size, scale: 1, screen: $0) : nil }
            canvases.forEach { $0.map(world.write) }
        }
        for (index, view) in views.enumerated() {
            view.preferredFramesPerSecond = kind == .away ? 30 : 60
            view.isPaused = false
            view.draw()
            if isInvisible { sheets[index].alphaValue = 0 }
            sheets[index].orderFrontRegardless()
        }
        // By the clock and not by the pictures: those stop while a screen sleeps.
        guard let length = world.map({ $0.world.length(kind) }) ?? scene?.length else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.end()
            then?()
        }
    }
    func end() {
        turn += 1
        scene = nil
        views.forEach { $0.isPaused = true }
        sheets.forEach { $0.orderOut(nil) }
        (layers, canvases) = ([], [])
    }
    /// Everything off, at once.
    func clear() {
        end()
        darks.forEach { $0.orderOut(nil); $0.alphaValue = 0 }
    }

    /// Nil: all as bright as ever.
    func light(_ screen: Int?, sparing other: NSScreen? = nil, by dim: Double = Show.dim) {
        shade(screens.enumerated().map { screen == nil || screen == $0 || $1 == other ? 0 : dim })
    }
    /// How dark each screen is, from 0 to 1. Empty: none.
    func shade(_ amounts: [Double], over seconds: Double? = nil) {
        for (index, dark) in darks.enumerated() {
            let wanted = amounts.indices.contains(index) ? min(max(amounts[index], 0), 1) : 0
            if wanted > 0, !dark.isVisible { dark.orderFrontRegardless() }
            guard dark.isVisible else { continue }
            NSAnimationContext.runAnimationGroup({ context in
                // Light comes quickly and goes slowly.
                context.duration = seconds ?? (wanted < dark.alphaValue ? 0.18 : 0.7)
                dark.animator().alphaValue = wanted
            }, completionHandler: { MainActor.assumeIsolated { if dark.alphaValue == 0 { dark.orderOut(nil) } } })
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let scene, let painter, let index = views.firstIndex(of: view), let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        if let world, layers.indices.contains(index), let layers = layers[index], let painter = WorldPainter.of(world.world) {
            let now = CACurrentMediaTime(), (all, marks) = world.scene(scene, frames: screens.map(\.frame), screen: index, at: now)
            painter.draw(.show, all, windows: windows, marks: marks, textures: (canvases[index].map { [$0.texture] } ?? []) + world.power.textures(.show, painter.device), layers: layers, to: pass) { $0.present(drawable) }
            count += 1
            return
        }
        let now = CACurrentMediaTime(), uniforms = Painter.uniforms(scene, frame: screens[index].frame, at: now, windows: windows.count)
        let windows = scene.fling?.marks(at: now - scene.began) ?? windows
        painter.draw(scene.drawing, uniforms, windows: windows, to: pass) { $0.present(drawable) }
        count += 1
    }

    /// Where the windows are: the middle and half the size of each, front to back. No names and no pictures.
    static func openWindows() -> [SIMD4<Float>] {
        let height = NSScreen.screens.first?.frame.height ?? 0
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return Array(all.compactMap { one -> SIMD4<Float>? in
            guard one[kCGWindowLayer as String] as? Int == 0, one[kCGWindowAlpha as String] as? Double ?? 1 > 0.1,
                  let bounds = one[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary),
                  frame.width > 120, frame.height > 90 else { return nil }
            return SIMD4(Float(frame.midX), Float(height - frame.midY), Float(frame.width / 2), Float(frame.height / 2))
        }.prefix(Painter.mostWindows))
    }
}

/// One picture, and what it usually takes. On a gray desktop, so that what is see-through can be told from black.
func snapshot(_ painter: Painter, _ name: String, _ uniforms: Uniforms, _ windows: [SIMD4<Float>], _ size: CGSize, textures: [MTLTexture] = []) -> (CGImage, Double) {
    let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
    form.usage = [.renderTarget, .shaderRead]
    form.storageMode = .shared
    let texture = painter.device.makeTexture(descriptor: form)!, pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    var costs: [Double] = []
    for _ in 0..<8 {
        painter.draw(name, uniforms, windows: windows, textures: textures, to: pass, wait: true)
        costs.append(painter.cost)
    }
    var bytes = [UInt8](repeating: 0, count: form.width * form.height * 4)
    texture.getBytes(&bytes, bytesPerRow: form.width * 4, from: MTLRegionMake2D(0, 0, form.width, form.height), mipmapLevel: 0)
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    let context = CGContext(data: &bytes, width: form.width, height: form.height, bitsPerComponent: 8, bytesPerRow: form.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)!
    context.setBlendMode(.destinationOver)
    context.setFillColor(gray: 0.35, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: form.width, height: form.height))
    return (context.makeImage()!, median(costs))
}
func save(_ image: CGImage, _ path: String) {
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

/// Pictures of a scene in a file, and what each took, to look at it without covering any screen.
@MainActor func checkShow(_ folder: String) {
    guard let painter = Painter.shared else { print("cannot draw"); exit(1) }
    let screens = NSScreen.screens, main = screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1728, height: 1117)
    let origin = CGPoint(x: main.midX, y: main.midY)
    let reach = farthest(from: origin, in: screens.map(\.frame))
    let windows = Show.openWindows()
    print("\(screens.count) screens, \(windows.count) windows, reach \(Int(reach))")
    var asked: [(name: String, style: Style, kind: Scene.Kind, time: Double)] = [
        ("bat-enter-1", .batman, .enter, 1.0), ("bat-enter-2", .batman, .enter, 1.5), ("bat-enter-3", .batman, .enter, 1.85), ("bat-enter-4", .batman, .enter, 2.15), ("bat-away", .batman, .away, 10), ("bat-wake", .batman, .wake, 0.8), ("bat-ping", .batman, .ping, 0.45),
        ("iron-enter-1", .ironMan, .enter, 1.3), ("iron-enter-2", .ironMan, .enter, 2.1), ("iron-enter-3", .ironMan, .enter, 3.2),
        ("iron-away-1", .ironMan, .away, 5), ("iron-away-2", .ironMan, .away, 9.0), ("iron-wake", .ironMan, .wake, 0.8),
        ("iron-ping", .ironMan, .ping, 0.5), ("iron-cut", .ironMan, .cut, 0.2), ("iron-alert", .ironMan, .alert, 1.0),
    ]
    if let only = CommandLine.arguments.dropLast().last, asked.contains(where: { $0.name.hasPrefix(only) }) { asked.removeAll { !$0.name.hasPrefix(only) } }
    for (name, style, kind, time) in asked {
        let last = screens.last?.frame ?? main
        let scene = Scene(
            style: style, kind: kind, began: 0, origin: origin, reach: reach, from: kind == .ping ? CGPoint(x: last.midX, y: last.midY) : nil,
            size: CGSize(width: 900, height: 600), ends: ends(screens.map(\.frame)),
            fling: style == .batman && kind == .enter ? Fling(screens.map(\.frame)) : nil)
        let windows = scene.fling?.marks(at: time) ?? windows
        // And all screens as they stand.
        let whole = screens.map(\.frame).reduce(main) { $0.union($1) }
        let wall = CGContext(data: nil, width: Int(whole.width * 0.24), height: Int(whole.height * 0.24), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        defer { save(wall.makeImage()!, "\(folder)/\(name)-all.png") }
        for (index, frame) in ([main] + screens.dropFirst().map(\.frame)).enumerated() {
            let (image, cost) = snapshot(painter, scene.drawing, Painter.uniforms(scene, frame: frame, at: time, windows: windows.count), windows, frame.size)
            print(String(format: "%@ screen %d (%d x %d): %.2f ms", name, index, image.width, image.height, cost * 1000))
            save(image, "\(folder)/\(name)-\(index).png")
            wall.draw(image, in: CGRect(x: (frame.minX - whole.minX) * 0.24, y: (frame.minY - whole.minY) * 0.24, width: frame.width * 0.24, height: frame.height * 0.24))
        }
    }
    exit(0)
}

/// Runs everything on the real screens without showing it, and prints what it costs.
@MainActor func checkLoad() {
    _ = NSApplication.shared
    let show = Show()
    show.isInvisible = true
    show.use(NSScreen.screens)
    func used() -> Double { var usage = rusage(); getrusage(RUSAGE_SELF, &usage); return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 }
    func run(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    let all: [(Scene.Kind, Double)] = [(.away, 4), (.wake, 3.8), (.enter, 6), (.ping, 1.8), (.alert, 3.4)]
    for (style, kind, seconds) in [Style.batman, .ironMan].flatMap({ style in all.map { (style, $0.0, $0.1) } }) where style == .ironMan || kind != .alert {
        var isOver = false
        let count = show.count, before = used()
        show.play(style, kind, at: .zero) { isOver = true }
        run(seconds)
        let length = min(show.scene == nil ? Scene(style: style, kind: kind, began: 0, origin: .zero, reach: 0).length ?? seconds : seconds, seconds)
        print(String(format: "%@ %@: %.0f pictures a second on each screen, %.0f%% of one core", style.rawValue, "\(kind)", Double(show.count - count) / length / Double(NSScreen.screens.count), (used() - before) / length * 100))
        precondition(show.count > count && isOver == (kind != .away) && (show.scene == nil) == isOver, "\(kind) did not end as it should")
    }
    // Cut short: nobody hears that it is over.
    var isTold = false
    show.play(.ironMan, .wake, at: .zero) { isTold = true }
    run(0.5)
    show.play(.ironMan, .ping, at: .zero)
    run(3.4)
    precondition(!isTold, "it was cut short")
    show.clear()

    let backdrop = Backdrop()
    backdrop.isInvisible = true
    backdrop.use(NSScreen.screens)
    var before = used()
    backdrop.lightUp()
    run(Backdrop.length)
    print(String(format: "bunker, lights coming on: %.0f pictures a second on each screen, %.0f%% of one core", Double(backdrop.count) / Backdrop.length / Double(NSScreen.screens.count), (used() - before) / Backdrop.length * 100))
    let levels = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowLayer as String] as? Int }
    precondition(levels.contains(Backdrop.level) && Backdrop.level < Int(CGWindowLevelForKey(.desktopIconWindow)) && Backdrop.level > Int(CGWindowLevelForKey(.desktopWindow)), "it has to be between the wallpaper and the icons")
    run(0.5)
    let drawn = backdrop.count
    before = used()
    run(3)
    precondition(backdrop.count == drawn, "it should rest once the lights are on")
    print(String(format: "bunker, afterwards: no pictures, %.1f%% of one core", (used() - before) / 3 * 100))
    backdrop.off()

    let screen = NSScreen.screens.last!, radar = Radar(size: screen.frame.size, scale: screen.backingScaleFactor), sheet = Overlay(screen.frame, fontSize: 10)
    sheet.contentView = radar.view
    sheet.alphaValue = 0
    sheet.orderFrontRegardless()
    var content = Board.Content()
    content.sessions = (0..<6).map { .init(id: "\($0)", title: "Session \($0)", project: "a", state: .working, date: Date()) }
    radar.update(content)
    radar.run(true)
    before = used()
    run(4)
    print(String(format: "sonar screen: %.0f pictures a second, %.0f%% of one core", Double(radar.count) / 4, (used() - before) / 4 * 100))
    precondition(radar.count > 20)
    radar.run(false)
    sheet.close()

    let mask = Mask(), (image, face) = Mask.dummy()
    mask.isInvisible = true
    precondition(mask.open(on: screen))
    before = used()
    let feed = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in mask.intake(image, face) }
    run(4)
    print(String(format: "mask: %.0f pictures a second, %.0f%% of one core", Double(mask.count) / 4, (used() - before) / 4 * 100))
    precondition(mask.count > 100 && mask.isOn)
    var isOff = false
    mask.close { isOff = true }
    precondition(!mask.isOn)
    run(1.2)
    precondition(isOff && mask.screen == nil)
    feed.invalidate()
    print("idle for \(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)) s")
    print("speech can stay on this Mac: \(Voice.isPossible)")
    exit(0)
}

/// Pictures of the board and of what is seen while nobody is there, with made-up entries.
@MainActor func checkBoard(_ path: String) {
    var content = exampleContent()
    content.sessions[0].progress = 0.35
    content.day = content.events + [.init(title: "Dinner with the family", start: content.now.addingTimeInterval(30000))]
    content.screens = NSScreen.screens.map(\.frame).sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
    content.windows = content.screens.dropFirst().enumerated().map { $1.insetBy(dx: 160 + 90 * CGFloat($0 % 2), dy: 140).offsetBy(dx: 60, dy: 0) }
    content.looked = 1
    content.sky = Sky.State(trouble: nil, now: 41.3, feels: 36, high: 45, low: 33, words: "Partly cloudy", symbol: "cloud.sun", wet: content.now.addingTimeInterval(11000), place: "Springfield", date: content.now)
    let machine = Machine()
    _ = machine.read()
    for number in 0..<14 {
        let one = content.sessions[number % 3]
        content.steps.append(.init(date: content.now.addingTimeInterval(Double(number - 14) * 47), project: one.project,
                                   text: ["Edits LoginView.swift", "Sub-agent: Find sharper pictures", "Runs the tests", "Reads the database rules", "Searches the web for picture sizes"][number % 5], state: .working))
    }
    content.steps.append(.init(date: content.now, project: "billing", text: "Finished: Invoices as PDF files with the new logo", state: .finished))
    let size = CGSize(width: 1920, height: 1080), board = Board(size: size, scale: 1), over = Board(size: size, scale: 1, over: true)
    let behind = (0..<4).map { WorkPanel(Walls.part($0), size: size, scale: 1) }, away = AwayWork.order.map { WorkPanel($0, size: size, scale: 1, left: content.now.addingTimeInterval(-2900), over: true) }
    let parts = behind + away
    Thread.sleep(forTimeInterval: 1)
    let real = machine.read()
    print("cores \(real.cores.count), graphics \(real.graphics ?? -1), disk \(real.disk ?? -1), battery \(real.battery ?? -1), network \(Int(real.down)) \(Int(real.up)), up \(Int(real.uptime)) s")
    let began = CACurrentMediaTime()
    for step in 0..<120 {
        let t = Double(step)
        content.processor = 0.45 + 0.3 * sin(t / 7) * cos(t / 3)
        content.memory = 0.62 + 0.03 * sin(t / 20)
        content.machine = Machine.State(cores: (0..<18).map { 0.5 + 0.5 * sin(Double($0) * 2.1 + t / 5) }, graphics: 0.3 + 0.2 * sin(t / 9), disk: 0.71, free: 0, battery: 0.86, isPlugged: true, down: 3_400_000 * (1 + 0.6 * sin(t / 6) * cos(t / 11)), up: 210_000 * (1 + 0.5 * sin(t / 4)),
                                        busiest: [.init(name: "Xcode", cores: 3.4), .init(name: "Google Chrome", cores: 1.7), .init(name: "Claude", cores: 0.8), .init(name: "Look and Grab", cores: 0.2)], uptime: 188_000, heat: .fair)
        WorkPanel.note(content)
        board.update(content)
        over.update(content)
        parts.forEach { $0.update(content) }
    }
    print(String(format: "all pictures: %.2f ms for each second", (CACurrentMediaTime() - began) / 120 * 1000))
    // As macOS puts it together, with everything that moves.
    guard let painter = Painter.shared, let queue = painter.device.makeCommandQueue() else { exit(1) }
    let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
    form.usage = [.renderTarget, .shaderRead]
    form.storageMode = .shared
    let texture = painter.device.makeTexture(descriptor: form)!, space = CGColorSpace(name: CGColorSpace.sRGB)!
    let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue])
    func save(_ root: CALayer, _ name: String, over back: CGImage?) {
        let whole = CALayer()
        whole.frame = CGRect(origin: .zero, size: size)
        whole.backgroundColor = .black
        whole.contents = back
        whole.addSublayer(root)
        renderer.layer = whole
        renderer.bounds = whole.bounds
        CATransaction.flush()
        let start = CACurrentMediaTime()
        // The second is a while later, to see what has moved.
        for (step, more) in [(0, 0.1), (1, 6.0)] {
            let drawn = CACurrentMediaTime()
            renderer.beginFrame(atTime: start + more, timeStamp: nil)
            renderer.addUpdate(whole.bounds)
            renderer.render()
            renderer.endFrame()
            let wait = queue.makeCommandBuffer()!
            wait.commit()
            wait.waitUntilCompleted()
            let spent = (CACurrentMediaTime() - drawn) * 1000
            if step == 1 { print(String(format: "%@: %.2f ms to draw it once", (name as NSString).lastPathComponent, spent)) }
            // Its first row is the lowest.
            var bytes = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
            for row in 0..<1080 { bytes.withUnsafeMutableBytes { texture.getBytes($0.baseAddress! + (1079 - row) * 1920 * 4, bytesPerRow: 1920 * 4, from: MTLRegionMake2D(0, row, 1920, 1), mipmapLevel: 0) } }
            let context = CGContext(data: &bytes, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 1920 * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            if step == 0 || ProcessInfo.processInfo.environment["LATER"] != nil {
                try? NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: step == 0 ? name : name.replacingOccurrences(of: ".png", with: "-later.png")))
            }
        }
        root.removeFromSuperlayer()
    }
    save(board.root, path, over: nil)
    let start = path.replacingOccurrences(of: ".png", with: "")
    for one in behind { save(one.root, start + "-back-\(one.part).png", over: nil) }
    // The clouds are below the others.
    let frame = CGRect(origin: .zero, size: size)
    let scene = Scene(style: .ironMan, kind: .away, began: 0, origin: CGPoint(x: 960, y: 540), reach: 1200, from: nil, size: .zero, ends: 0...1920, fling: nil)
    let (clouds, _) = snapshot(painter, scene.drawing, Painter.uniforms(scene, frame: frame, at: 30, windows: 0), [], size)
    save(over.root, start + "-away-board.png", over: clouds)
    for one in away { save(one.root, start + "-away-\(one.part).png", over: clouds) }
    exit(0)
}
