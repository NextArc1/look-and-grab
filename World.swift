import AppKit
import MetalKit
import MetalPerformanceShaders
import VideoToolbox

// What all the newer modes share. Each mode is one `World` in a file of its own, in Worlds/.
// A world is made of pictures for four places, sounds, words and one `Power`, which is what it does.

/// Where a world draws.
enum Place: Int, CaseIterable {
    /// Over all screens and windows, for a moment: the start, a thrown window, news. Or while nobody is there.
    case show
    /// Behind all windows, on every screen, while somebody works.
    case back
    /// On one screen, with the AIs and the time.
    case panel
}

/// Written here once, the same for the shader.
struct WorldUniforms {
    /// This screen: its left and lower end among all screens, and its size, in points. y goes up.
    var frame = SIMD4<Float>()
    /// Seconds since this began, how long it takes (0: until it is stopped), a clock that never jumps, and pixels in a point.
    var time = SIMD4<Float>()
    /// Where it happens, how far the farthest corner of all screens is from there, and the hour of the day (0 to 24, with minutes).
    var origin = SIMD4<Float>()
    /// For a window that was thrown: the middle of where it was, and half its new size. Its new middle is `origin`.
    var from = SIMD4<Float>()
    /// The left and lower end of all screens together, and their size.
    var all = SIMD4<Float>()
    /// 1 if this screen is looked at, how busy the processor is, how full the memory is, and how many AIs work.
    var look = SIMD4<Float>()
    /// Whatever the power says.
    var values = SIMD4<Float>(), more = SIMD4<Float>()
    var color = SIMD4<Float>(), second = SIMD4<Float>()
    /// How many windows and marks there are, which screen this is, and how many there are.
    var count = SIMD4<Int32>()
    /// `Scene.Kind` as a number, and `Place`.
    var kind = SIMD4<Int32>()
}

/// Everything about one mode.
@MainActor struct World {
    /// The start of the names of its functions in the shader.
    let key: String
    /// Frames around windows, and what is lit.
    var color: NSColor
    var second: NSColor
    /// Said after "Good morning." when it starts.
    var hello = ""
    /// Pitch and rate of the voice.
    var voice: (pitch: Float, rate: Float) = (1, 0.5)
    /// What the menu calls its live screen.
    var board: String
    /// Metal functions `<key>Show`, `<key>Back` and `<key>Panel`, and what they need.
    var shader: String
    /// How long each kind of show takes.
    var enter = 7.0, wake = 3.5, done = 3.5, alert = 3.5, ping = 1.6, act = 3.0
    /// When the background is uncovered, in seconds after the start.
    var opens = 0.0
    /// How finely the start is drawn: 1 is a dot for each point. Less is for a long and rich one on many screens.
    var enterDetail = 1.0
    /// Pictures a second behind the windows, and on the live screen.
    var backRate = 20, panelRate = 30
    /// How strong the glow and the wide haze are: for the show, behind windows, and on the live screen.
    var glow: (show: SIMD2<Float>, back: SIMD2<Float>, panel: SIMD2<Float>) = ([0.9, 0.5], [0.5, 0.3], [0.7, 0.35])
    /// How much darker the screens get that nobody looks at. 0: not at all.
    var dim = 0.0
    /// Pieces of light that the chip moves by itself, from the vertex function `<key>Dust`.
    var dust: [Place: Int] = [:]
    /// It needs the camera's picture, so its live screen is best on the MacBook.
    var usesCamera = false
    /// Sounds by name: "enter", "wake", "away", "done", "alert", "ping", "on", "lock", and any others. Each gives samples, 44100 a second.
    var sounds: [String: @Sendable () -> [Float]] = [:]
    /// Later parts of the start, by name.
    var cues: [(at: Double, sound: String)] = []
    /// Four numbers each, for the shader. Nil: two for each AI, as `World.marks` gives them.
    var marks: ((Place, Board.Content, Power, CGSize) -> [SIMD4<Float>])?
    /// Writes and draws what the shader gets as its first texture. The panel's is made again each second, the others' when they begin, and the back's every ten seconds.
    var write: ((Canvas, Board.Content, Power) -> Void)?
    /// Which places `write` is for.
    var writes: Set<Place> = [.panel]
    var power: (Host) -> Power = { Power($0) }

    /// Two for each AI. The first: 0 works, 1 finished, 2 stopped with an error, 3 waits for a command; how far it is, from 0 to 1, or -1;
    /// minutes since its last word; sub-agents that work. The second: a number from 0 to 1 that stays the same for it; its place in the list;
    /// seconds it still needs, or -1; 0.
    static func marks(_ content: Board.Content, most: Int = 12) -> [SIMD4<Float>] {
        content.sessions.prefix(most).enumerated().flatMap { index, one -> [SIMD4<Float>] in
            let state: Float = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2
            return [SIMD4(state, Float(one.progress ?? -1), Float(max(0, content.now.timeIntervalSince(one.date) / 60)), Float(one.helpers)),
                    SIMD4(seed(one.id), Float(index), Float(one.left ?? -1), 0)]
        }
    }
    /// The same number for the same words, also after a restart.
    static func seed(_ text: String) -> Float {
        Float(text.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 } % 10007) / 10007
    }
    func length(_ kind: Scene.Kind) -> Double? {
        switch kind {
        case .enter: enter
        case .wake: wake
        case .done: done
        case .alert: alert
        case .ping: ping
        case .act: act
        case .away, .cut: nil
        }
    }

    private static var made: [Style: World] = [:]
    /// Nil for regular, Batman and Iron Man, which are older.
    static func of(_ style: Style) -> World? {
        if let one = made[style] { return one }
        let new: World? = switch style {
        case .regular, .batman, .ironMan: nil
        case .matrix: matrix
        case .starship: starship
        case .grid: grid
        case .sorcerer: sorcerer
        case .thunder: thunder
        case .spider: spider
        case .deepSea: deepSea
        case .missionControl: missionControl
        case .focus: focus
        case .cinema: cinema
        case .nightVision: nightVision
        case .heatVision: heatVision
        case .neonCity: neonCity
        case .samurai: samurai
        case .arcade: arcade
        }
        made[style] = new
        return new
    }
}

/// What a power can use of the app.
@MainActor protocol Host: AnyObject {
    var screens: [NSScreen] { get }
    /// The one that is looked at.
    var looked: Int? { get }
    /// The one with the live screen on it.
    var boardScreen: NSScreen? { get }
    /// A line on the screen, for a few seconds.
    func tell(_ message: String)
    /// Waits until nobody talks.
    func speak(_ words: String)
    /// One of the world's own sounds.
    func sound(_ name: String, volume: Float)
    /// A show over all screens. `origin` and `from` in AppKit's coordinates. Nil: the middle of the screen that is looked at.
    func effect(_ kind: Scene.Kind, at origin: CGPoint?, from: CGPoint?, size: CGSize)
    /// How dark each screen is, from 0 to 1. Empty: all as bright as ever.
    func shade(_ amounts: [Double], over seconds: Double)
    /// Minimizes all windows on a screen, and tells how many. One undo brings them back.
    func clearScreen(_ index: Int, then: ((Int) -> Void)?)
    /// Camera pictures, on the camera's queue. Nil stops them.
    func camera(_ taker: ((CVPixelBuffer, FacePlace?) -> Void)?)
    /// The commands have changed.
    func refresh()
}

/// What a mode does. Everything is empty here, so that each one only says what it needs.
@MainActor class Power {
    struct Command {
        /// In the menu.
        var title: String
        /// What can be said for it. Counts only if nothing else is said, so it has to be something nobody says by chance.
        var heard: [String] = []
        var isOn = false
        var action: () -> Void
    }
    unowned let host: Host
    required init(_ host: Host) { self.host = host }
    /// For the shader, in every picture.
    func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) { (SIMD4(), SIMD4()) }
    /// More textures for a place, after the one with the words.
    func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] { [] }
    func start() {}
    func stop() {}
    /// Each second.
    func update(_ content: Board.Content) {}
    /// Another screen is looked at.
    func look(at screen: Int?) {}
    /// AIs that finished after a long time, or stopped with an error. True: it said and showed all there is to say.
    func news(_ sessions: [Agents.Session]) -> Bool { false }
    /// A hand moved down, which otherwise minimizes the window. True: it did something else.
    func down(on screen: Int) -> Bool { false }
    /// Nobody is there, or the Mac was locked. Shades are gone then.
    func left() {}
    /// Somebody is there again, or the screens have changed. Shades have to be set again.
    func back() {}
    /// Then nobody has to be seen, such as while a film runs.
    var staysAwake: Bool { false }
    var commands: [Command] { [] }
    /// For pictures in a check, where nothing runs: as if it had been on for a while.
    func pretend(_ what: String) {}
}

/// A sheet to write and draw on. In points, from the lower left, as large as its place.
@MainActor final class Canvas {
    enum Side { case left, center, right }
    let place: Place, size: CGSize, scale: CGFloat, screen: Int
    /// 1 on a screen of 1920 x 1080, so that everything fits on others too.
    var unit: CGFloat { min(size.width / 1920, size.height / 1080) }
    let context: CGContext
    let texture: MTLTexture

    init?(_ device: MTLDevice, place: Place, size: CGSize, scale: CGFloat, screen: Int) {
        (self.place, self.size, self.scale, self.screen) = (place, size, scale, screen)
        let w = max(1, Int(size.width * scale)), h = max(1, Int(size.height * scale)), info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info),
              let texture = device.makeTexture(descriptor: form) else { return nil }
        context.scaleBy(x: scale, y: scale)
        (self.context, self.texture) = (context, texture)
    }
    func begin() { context.clear(CGRect(origin: .zero, size: size)) }
    func end() {
        texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: context.bytesPerRow)
    }
    static func font(_ points: CGFloat, _ weight: NSFont.Weight = .regular, design: NSFontDescriptor.SystemDesign = .default, wide: Bool = false) -> NSFont {
        let font = NSFont.systemFont(ofSize: points, weight: weight, width: wide ? .expanded : .standard)
        return font.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: points) } ?? font
    }
    /// `y` is where the letters stand. Cuts off what is wider than `wide`. Returns how wide it became.
    @discardableResult
    func text(_ words: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, _ side: Side = .left, wide: CGFloat = .infinity, spread: CGFloat = 0) -> CGFloat {
        let looks: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: spread]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: looks))
        if CTLineGetTypographicBounds(line, nil, nil, nil) > wide {
            line = CTLineCreateTruncatedLine(line, wide, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: looks))) ?? line
        }
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: side == .left ? x : side == .right ? x - width : x - width / 2, y: y)
        CTLineDraw(line, context)
        return width
    }
}

/// Words that most live screens need.
@MainActor enum Say {
    private static let dayForm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f }()
    private static let timeForm: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jmm"); return f }()
    static func day(_ date: Date) -> String { dayForm.string(from: date) }
    /// "9:41 AM"
    static func time(_ date: Date) -> String { timeForm.string(from: date).replacingOccurrences(of: "\u{202f}", with: " ") }
    /// "9:41"
    static func clock(_ date: Date) -> String { time(date).split(separator: " ").first.map(String.init) ?? "" }
    /// "3 sub-agents working, ETA about 5 min"
    static func state(_ one: Agents.Session, at now: Date) -> String { Board.ago(one, at: now) }
    /// "2 working, 1 finished"
    static func summary(_ content: Board.Content) -> String {
        func many(_ state: Agents.State) -> Int { content.sessions.filter { $0.state == state }.count }
        let parts = [(many(.working), "working"), (many(.finished), "finished"), (many(.stopped), "stopped with an error")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "No Claude Code sessions today" : parts.joined(separator: ", ")
    }
    /// "Processor 44%"
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
}

/// Draws one world. Made when it is first needed.
@MainActor final class WorldPainter {
    let world: World, device: MTLDevice
    private let queue: MTLCommandQueue
    private var states: [String: MTLRenderPipelineState] = [:]
    private(set) var cost = 0.0
    private static var made: [String: WorldPainter] = [:]
    static let most = 200

    static func of(_ world: World) -> WorldPainter? {
        if let one = made[world.key] { return one }
        let new = WorldPainter(world)
        // Only one is needed at a time.
        made = new.map { [world.key: $0] } ?? [:]
        return new
    }
    private init?(_ world: World) {
        guard let device = Painter.shared?.device, let queue = device.makeCommandQueue() else { return nil }
        (self.world, self.device, self.queue) = (world, device, queue)
        do {
            let library = try device.makeLibrary(source: Self.tools + world.shader + Self.last, options: nil)
            let form = MTLRenderPipelineDescriptor(), target = form.colorAttachments[0]!
            for name in ["Show", "Back", "Panel"].map({ world.key + $0 }) + ["worldShrink", "worldFinish"] {
                form.vertexFunction = library.makeFunction(name: "worldCorner")
                form.fragmentFunction = library.makeFunction(name: name)
                target.pixelFormat = name == "worldFinish" ? .bgra8Unorm : .rgba16Float
                states[name] = try device.makeRenderPipelineState(descriptor: form)
            }
            if !world.dust.isEmpty {
                form.vertexFunction = library.makeFunction(name: world.key + "Dust")
                form.fragmentFunction = library.makeFunction(name: library.functionNames.contains(world.key + "DustLight") ? world.key + "DustLight" : "worldDustLight")
                target.pixelFormat = .rgba16Float
                target.isBlendingEnabled = true
                (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor, target.sourceAlphaBlendFactor, target.destinationAlphaBlendFactor) = (.one, .one, .one, .one)
                states["dust"] = try device.makeRenderPipelineState(descriptor: form)
            }
        } catch {
            NSLog("\(world.key) cannot be drawn: \(error)")
            print("\(world.key) cannot be drawn: \(error)")
            return nil
        }
    }

    /// The picture before the glow, and the glow. One set for each view.
    final class Layers {
        let size: CGSize
        fileprivate let full, small, glow, haze: MTLTexture
        init?(_ device: MTLDevice, _ size: CGSize) {
            func make(_ part: Double) -> MTLTexture? {
                let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(8, Int(size.width * part)), height: max(8, Int(size.height * part)), mipmapped: false)
                form.usage = [.renderTarget, .shaderRead, .shaderWrite]
                form.storageMode = .private
                return device.makeTexture(descriptor: form)
            }
            guard let full = make(1), let small = make(0.25), let glow = make(0.25), let haze = make(0.25) else { return nil }
            (self.size, self.full, self.small, self.glow, self.haze) = (size, full, small, glow, haze)
        }
    }

    func draw(_ place: Place, _ uniforms: WorldUniforms, windows: [SIMD4<Float>], marks: [SIMD4<Float>], textures: [MTLTexture], layers: Layers, to pass: MTLRenderPassDescriptor, wait: Bool = false, then: (MTLCommandBuffer) -> Void = { _ in }) {
        guard let buffer = queue.makeCommandBuffer() else { return }
        var all = uniforms, windows = Array(windows.prefix(Painter.mostWindows)), marks = Array(marks.prefix(Self.most))
        all.count.x = Int32(windows.count)
        all.count.y = Int32(marks.count)
        all.kind.y = Int32(place.rawValue)
        if windows.isEmpty { windows = [SIMD4()] }
        if marks.isEmpty { marks = [SIMD4()] }
        let strength = place == .show ? world.glow.show : place == .back ? world.glow.back : world.glow.panel
        func onto(_ texture: MTLTexture) -> MTLRenderPassDescriptor {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            return pass
        }
        func step(_ name: String, _ textures: [MTLTexture], to pass: MTLRenderPassDescriptor, dust: Int = 0) {
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass), let state = states[name] else { return }
            encoder.setRenderPipelineState(state)
            encoder.setFragmentBytes(&all, length: MemoryLayout<WorldUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&windows, length: MemoryLayout<SIMD4<Float>>.stride * windows.count, index: 1)
            encoder.setFragmentBytes(&marks, length: MemoryLayout<SIMD4<Float>>.stride * marks.count, index: 2)
            for (index, one) in textures.enumerated() { encoder.setFragmentTexture(one, index: index) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if dust > 0, let state = states["dust"] {
                encoder.setRenderPipelineState(state)
                encoder.setVertexBytes(&all, length: MemoryLayout<WorldUniforms>.stride, index: 0)
                encoder.setVertexBytes(&windows, length: MemoryLayout<SIMD4<Float>>.stride * windows.count, index: 1)
                encoder.setVertexBytes(&marks, length: MemoryLayout<SIMD4<Float>>.stride * marks.count, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: dust)
            }
            encoder.endEncoding()
        }
        let name = world.key + (place == .show ? "Show" : place == .back ? "Back" : "Panel")
        // A picture must have all textures that its function names, so there is always one.
        step(name, textures.isEmpty ? [layers.small] : textures, to: onto(layers.full), dust: world.dust[place] ?? 0)
        if strength != .zero {
            step("worldShrink", [layers.full], to: onto(layers.small))
            let high = Float(layers.small.height)
            for (part, target) in [(Float(0.006), layers.glow), (0.045, layers.haze)] {
                let blur = MPSImageGaussianBlur(device: device, sigma: high * part)
                // Otherwise the edges get darker, which shows as a line between two screens.
                blur.edgeMode = .clamp
                blur.encode(commandBuffer: buffer, sourceTexture: layers.small, destinationTexture: target)
            }
        }
        all.values = SIMD4(strength.x, strength.y, pass.colorAttachments[0].texture.map { $0.width == layers.full.width } == false ? 1 : 0, 0)
        step("worldFinish", [layers.full, layers.glow, layers.haze], to: pass)
        then(buffer)
        buffer.commit()
        if wait {
            buffer.waitUntilCompleted()
            cost = buffer.gpuEndTime - buffer.gpuStartTime
        }
    }

    /// For every world. The names here must not be used again.
    static let tools = """
    #include <metal_stdlib>
    using namespace metal;
    struct World { float4 frame, time, origin, from, all, look, values, more, color, second; int4 count, kind; };
    struct Corner { float4 position [[position]]; float2 at; };
    struct Dust { float4 position [[position]]; float2 at; float4 color [[flat]]; };
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    constexpr sampler sharp(filter::nearest, address::clamp_to_edge);
    enum Kind { enter = 0, away = 1, wake = 2, ping = 3, cut = 4, alert = 5, done = 6, act = 7 };

    vertex Corner worldCorner(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        Corner c; c.position = float4(p * 2 - 1, 0, 1); c.at = p; return c;
    }
    // Where this point is among all screens, in points, y up.
    float2 globalPoint(Corner in, constant World &u) { return u.frame.xy + in.at * u.frame.zw; }
    // From the middle of this screen, in screen heights.
    float2 centered(Corner in, constant World &u) { return (in.at - .5) * float2(u.frame.z / u.frame.w, 1); }

    float hash1(float n) { return fract(sin(n * 127.1) * 43758.5453); }
    float hash2(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    float2 hash22(float2 p) { float3 q = fract(float3(p.xyx) * float3(.1031, .1030, .0973)); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
    float hash3(float3 p) { p = fract(p * .1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
    float noise2(float2 p) {
        float2 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6 - 15) + 10);
        return mix(mix(hash2(i), hash2(i + float2(1, 0)), f.x), mix(hash2(i + float2(0, 1)), hash2(i + 1), f.x), f.y);
    }
    float noise3(float3 p) {
        float3 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
        return mix(mix(mix(hash3(i), hash3(i + float3(1,0,0)), f.x), mix(hash3(i + float3(0,1,0)), hash3(i + float3(1,1,0)), f.x), f.y),
                   mix(mix(hash3(i + float3(0,0,1)), hash3(i + float3(1,0,1)), f.x), mix(hash3(i + float3(0,1,1)), hash3(i + float3(1,1,1)), f.x), f.y), f.z);
    }
    float2x2 turn(float a) { float c = cos(a), s = sin(a); return float2x2(float2(c, s), float2(-s, c)); }
    float fbm2(float2 p) { float a = .5, r = 0; for (int i = 0; i < 5; i++) { r += a * noise2(p); p = turn(.6) * p * 2.03 + 17.; a *= .5; } return r; }
    float fbm3(float3 p) { float a = .5, r = 0; for (int i = 0; i < 4; i++) { r += a * noise3(p); p = p * 2.03 + 17.; a *= .5; } return r; }
    float ease(float a, float b, float x) { return smoothstep(a, b, x); }
    // Distances to shapes.
    float toLine(float2 p, float2 a, float2 b) { float2 e = b - a, w = p - a; return length(w - e * clamp(dot(w, e) / max(dot(e, e), 1e-6), 0., 1.)); }
    float toBox(float2 p, float2 half_, float r) { float2 q = abs(p) - half_ + r; return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - r; }
    // A line `w` wide with soft edges, `px` is the size of a pixel.
    float stroke(float d, float w, float px) { return smoothstep(w * .5 + px, w * .5 - px, abs(d)); }
    // The sheet with the words, or a camera's, right way up.
    float4 sheet(texture2d<float> t, float2 at) { return t.sample(smooth, float2(at.x, 1 - at.y)); }
    float3 warmth(float t) { return mix(mix(float3(.9, .08, .01), float3(1., .45, .08), saturate(t * 2.)), float3(1., .93, .8), saturate(t * 2. - 1.)); }
    // For see-through shows: black that covers, and light on top.
    float4 over(float4 front, float4 back) { return front + back * (1 - front.a); }

    // A piece of dust: the six corners of a square around `at` (points, y up, on this screen), `half_` its half size, long side along `way`.
    Dust piece(uint corner, float2 at, float2 half_, float2 way, float4 color, constant World &u) {
        float2 c = float2((corner == 1 || corner == 2 || corner == 4) ? 1. : -1., (corner == 2 || corner == 4 || corner == 5) ? 1. : -1.);
        float2 d = length(way) > 1e-5 ? normalize(way) : float2(1, 0);
        float2 p = at + d * c.x * half_.x + float2(-d.y, d.x) * c.y * half_.y;
        Dust o; o.position = float4(p / u.frame.zw * 2 - 1, 0, 1); o.at = c; o.color = color;
        if (color.a <= 0) o.position = float4(9, 9, 0, 1);
        return o;
    }
    // Add light with alpha 0: `color.rgb` is how bright, `color.a` only has to be above 0.
    fragment float4 worldDustLight(Dust in [[stage_in]]) {
        float r = length(in.at);
        return float4(in.color.rgb * (exp(-r * r * 5.) * smoothstep(1., .8, r)), 0);
    }

    """
    private static let last = """

    fragment float4 worldShrink(Corner in [[stage_in]], texture2d<float> t [[texture(0)]]) {
        float2 at = float2(in.at.x, 1 - in.at.y), px = 1. / float2(t.get_width(), t.get_height());
        float4 c = t.sample(smooth, at + px * float2(-1, -1)) + t.sample(smooth, at + px * float2(1, -1)) + t.sample(smooth, at + px * float2(-1, 1)) + t.sample(smooth, at + px * float2(1, 1));
        c = clamp(c * .25, 0., 24.);
        float l = max(c.r, max(c.g, c.b));
        // Mostly what is bright shines.
        return float4(c.rgb * (.10 + .90 * smoothstep(.45, 1.2, l)), 0);
    }
    fragment float4 worldFinish(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> t [[texture(0)]], texture2d<float> g [[texture(1)]], texture2d<float> h [[texture(2)]]) {
        float2 at = float2(in.at.x, 1 - in.at.y);
        float4 c = u.values.z > 0 ? t.sample(smooth, at) : t.sample(sharp, at);
        float3 light = c.rgb;
        if (u.values.x + u.values.y > 0) light += g.sample(smooth, at).rgb * u.values.x + h.sample(smooth, at).rgb * u.values.y;
        // Up to 0.7 as it is, and then ever slower to white, as film does.
        float3 high = max(light - .7, 0.);
        light = min(light, .7) + .3 * (1 - exp(-high / .3));
        float most = max(light.r, max(light.g, light.b));
        light += (hash2(in.position.xy + fract(u.time.z) * 61.) - .5) / 255. * step(.002, most);
        // Light is seen over windows too.
        return float4(max(light, 0.), saturate(max(c.a, most)));
    }
    """
}

/// Everything a world knows in one moment. The show, the back and the panel share it.
@MainActor final class WorldState {
    let world: World
    let power: Power
    var content = Board.Content()
    var looked: Int?
    init(_ world: World, _ host: Host) { (self.world, power) = (world, world.power(host)) }

    func uniforms(frame: CGRect, scale: CGFloat, screen: Int, frames: [CGRect], time: Double, length: Double = 0, clock: Double) -> WorldUniforms {
        var all = WorldUniforms()
        func color(_ one: NSColor) -> SIMD4<Float> { let c = one.usingColorSpace(.sRGB) ?? .white; return SIMD4(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1) }
        let whole = frames.reduce(frame) { $0.union($1) }, day = Calendar.current.dateComponents([.hour, .minute], from: content.now)
        all.frame = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
        all.time = SIMD4(Float(time), Float(length), Float(clock.truncatingRemainder(dividingBy: 7200)), Float(scale))
        all.origin = SIMD4(Float(frame.midX), Float(frame.midY), Float(farthest(from: CGPoint(x: frame.midX, y: frame.midY), in: frames)), Float(day.hour ?? 0) + Float(day.minute ?? 0) / 60)
        all.all = SIMD4(Float(whole.minX), Float(whole.minY), Float(whole.width), Float(whole.height))
        all.look = SIMD4(looked == screen ? 1 : 0, Float(content.processor), Float(content.memory), Float(content.sessions.filter { $0.state == .working }.count))
        (all.values, all.more) = power.values(at: clock)
        (all.color, all.second) = (color(world.color), color(world.second))
        all.count = SIMD4(0, 0, Int32(screen), Int32(max(frames.count, 1)))
        return all
    }
    func scene(_ scene: Scene, frames: [CGRect], screen: Int, at now: Double) -> (WorldUniforms, [SIMD4<Float>]) {
        var all = uniforms(frame: frames[screen], scale: 1, screen: screen, frames: frames, time: max(0, now - scene.began), length: world.length(scene.kind) ?? 0, clock: now)
        all.origin = SIMD4(Float(scene.origin.x), Float(scene.origin.y), Float(scene.reach), all.origin.w)
        all.from = SIMD4(Float(scene.from?.x ?? scene.origin.x), Float(scene.from?.y ?? scene.origin.y), Float(scene.size.width / 2), Float(scene.size.height / 2))
        all.kind.x = Int32(scene.kind.rawValue)
        return (all, marks(.show, frames[screen].size))
    }
    func marks(_ place: Place, _ size: CGSize) -> [SIMD4<Float>] { world.marks?(place, content, power, size) ?? World.marks(content) }
    func write(_ canvas: Canvas) {
        canvas.begin()
        world.write?(canvas, content, power)
        canvas.end()
    }
}

/// Behind the windows of every screen. Stops where windows cover all of it, and costs nothing there.
@MainActor final class WorldBack: NSObject, MTKViewDelegate {
    private var sheets: [Overlay] = [], views: [MTKView] = [], layers: [WorldPainter.Layers?] = [], canvases: [Canvas?] = []
    private var screens: [NSScreen] = []
    private var state: WorldState?, painter: WorldPainter?
    private var began = 0.0, written = 0.0, turn = 0
    private var timer: Timer?
    private(set) var count = 0
    var isInvisible = false
    /// Off: a still picture, made again each minute.
    var isMoving = true { didSet { if isMoving != oldValue { pace() } } }
    /// Something else covers all of it.
    var isResting = false { didSet { if isResting != oldValue { pace() } } }

    func use(_ screens: [NSScreen]) {
        let old = state
        off()
        self.screens = screens
        if let old { start(old) }
    }
    func start(_ state: WorldState, after wait: Double = 0) {
        off()
        guard let painter = WorldPainter.of(state.world) else { return }
        (self.state, self.painter) = (state, painter)
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.open(painter, state)
        }
    }
    private func open(_ painter: WorldPainter, _ state: WorldState) {
        began = CACurrentMediaTime()
        for (index, screen) in screens.enumerated() {
            let sheet = Overlay(screen.frame, fontSize: 10)
            sheet.level = NSWindow.Level(rawValue: Backdrop.level)
            sheet.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            sheet.isOpaque = true
            sheet.backgroundColor = .black
            let view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: painter.device)
            view.delegate = self
            view.isPaused = true
            view.enableSetNeedsDisplay = false
            view.autoResizeDrawable = false
            view.drawableSize = screen.frame.size
            sheet.contentView = view
            views.append(view)
            sheets.append(sheet)
            layers.append(WorldPainter.Layers(painter.device, screen.frame.size))
            canvases.append(state.world.write != nil && state.world.writes.contains(.back) ? Canvas(painter.device, place: .back, size: screen.frame.size, scale: 1, screen: index) : nil)
            canvases[index].map(state.write)
            view.draw()
            if isInvisible { sheet.alphaValue = 0 }
            sheet.orderFrontRegardless()
        }
        written = began
        NotificationCenter.default.addObserver(self, selector: #selector(pace), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pace), name: .NSProcessInfoPowerStateDidChange, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.renew() } }
        timer?.tolerance = 2
        pace()
    }
    private func renew() {
        guard let state else { return }
        for (index, view) in views.enumerated() where isSeen(index) {
            canvases[index].map(state.write)
            if view.isPaused { view.draw() }
        }
    }
    private func isSeen(_ index: Int) -> Bool { !isResting && (isInvisible || sheets[index].occlusionState.contains(.visible)) }
    @objc nonisolated private func pace() {
        DispatchQueue.main.async { MainActor.assumeIsolated {
            guard let world = self.state?.world else { return }
            for (index, view) in self.views.enumerated() {
                view.preferredFramesPerSecond = world.backRate
                view.isPaused = !(self.isMoving && world.backRate > 0 && self.isSeen(index) && !ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
        } }
    }
    func off() {
        turn += 1
        timer?.invalidate()
        timer = nil
        NotificationCenter.default.removeObserver(self)
        views.forEach { $0.isPaused = true }
        sheets.forEach { $0.close() }
        (views, sheets, layers, canvases, state, painter) = ([], [], [], [], nil, nil)
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let state, let painter, let index = views.firstIndex(of: view), let layers = layers[index], let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        let now = CACurrentMediaTime(), size = view.bounds.size
        let all = state.uniforms(frame: screens[index].frame, scale: 1, screen: index, frames: screens.map(\.frame), time: now - began, clock: now)
        painter.draw(.back, all, windows: [], marks: state.marks(.back, size), textures: (canvases[index].map { [$0.texture] } ?? []) + state.power.textures(.back, painter.device), layers: layers, to: pass) { $0.present(drawable) }
        count += 1
    }
}

/// The live screen.
@MainActor final class WorldPanel: NSObject, Panel, MTKViewDelegate {
    var view: NSView { picture }
    private let picture: MTKView, painter: WorldPainter, state: WorldState, layers: WorldPainter.Layers, canvas: Canvas?
    private let size: CGSize, scale: CGFloat, frame: CGRect
    private var began = CACurrentMediaTime()
    private(set) var count = 0

    init?(_ state: WorldState, frame: CGRect, scale: CGFloat) {
        let pixels = CGSize(width: frame.width * scale, height: frame.height * scale)
        guard let painter = WorldPainter.of(state.world), let layers = WorldPainter.Layers(painter.device, pixels) else { return nil }
        (self.painter, self.state, self.layers, size, self.scale, self.frame) = (painter, state, layers, frame.size, scale, frame)
        canvas = state.world.write != nil && state.world.writes.contains(.panel) ? Canvas(painter.device, place: .panel, size: frame.size, scale: scale, screen: 0) : nil
        picture = MTKView(frame: CGRect(origin: .zero, size: frame.size), device: painter.device)
        super.init()
        picture.delegate = self
        picture.isPaused = true
        picture.enableSetNeedsDisplay = false
        picture.autoResizeDrawable = false
        picture.preferredFramesPerSecond = state.world.panelRate
        picture.drawableSize = pixels
        picture.wantsLayer = true
        picture.layer?.isOpaque = true
    }
    func update(_ content: Board.Content) { canvas.map(state.write) }
    func run(_ isRunning: Bool) {
        if isRunning { began = CACurrentMediaTime() }
        picture.isPaused = !isRunning
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        let now = CACurrentMediaTime(), all = state.uniforms(frame: frame, scale: scale, screen: 0, frames: [frame], time: now - began, clock: now)
        painter.draw(.panel, all, windows: [], marks: state.marks(.panel, size), textures: (canvas.map { [$0.texture] } ?? []) + state.power.textures(.panel, painter.device), layers: layers, to: pass) { $0.present(drawable) }
        count += 1
    }
}

/// The camera's pictures as two textures: how bright, and which color (as cameras give it). For the shader, `cameraColor` puts them together.
@MainActor final class CameraFeed {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var latest: (image: CVPixelBuffer, face: FacePlace?, count: Int)?
        func put(_ image: CVPixelBuffer, _ face: FacePlace?) { lock.withLock { latest = (image, face, (latest?.count ?? 0) + 1) } }
        func take() -> (image: CVPixelBuffer, face: FacePlace?, count: Int)? { lock.withLock { latest } }
    }
    private let box = Box()
    private var cache: CVMetalTextureCache?, changer: VTPixelTransferSession?
    private var kept: [[CVMetalTexture]] = [], used = 0
    private(set) var textures: [MTLTexture] = []
    /// Where the eyes are, x and y in heights of the picture, y up. Nil while no face is seen.
    private(set) var face: FacePlace?
    /// Width by height.
    private(set) var aspect = 16.0 / 9
    /// To be given to `Host.camera`.
    nonisolated var intake: @Sendable (CVPixelBuffer, FacePlace?) -> Void { { [box] in box.put($0, $1) } }

    /// Takes the latest picture. To be called for each drawn picture, such as in `Power.textures`.
    func load(_ device: MTLDevice) {
        guard let latest = box.take(), latest.count != used else { return }
        used = latest.count
        face = latest.face
        if cache == nil { CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) }
        guard let cache, let image = readable(latest.image) else { return }
        let new = [(0, MTLPixelFormat.r8Unorm), (1, .rg8Unorm)].compactMap { plane, format -> CVMetalTexture? in
            var one: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, image, nil, format, CVPixelBufferGetWidthOfPlane(image, plane), CVPixelBufferGetHeightOfPlane(image, plane), plane, &one)
            return one
        }
        guard new.count == 2 else { return }
        // The chip may still read the ones before.
        kept = kept.suffix(3) + [new]
        textures = new.compactMap(CVMetalTextureGetTexture)
        aspect = Double(CVPixelBufferGetWidth(image)) / Double(CVPixelBufferGetHeight(image))
    }
    private func readable(_ image: CVPixelBuffer) -> CVPixelBuffer? {
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if CVPixelBufferGetPixelFormatType(image) == format { return image }
        if changer == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &changer) }
        guard let changer, let new = Mask.buffer(CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image), format),
              VTPixelTransferSessionTransferImage(changer, from: image, to: new) == noErr else { return nil }
        return new
    }
    /// Add to a shader. `at` from 0 to 1, y up, not mirrored.
    static let shader = """
    float3 cameraColor(texture2d<float> bright, texture2d<float> tint, float2 at) {
        float2 p = float2(at.x, 1 - at.y);
        float y = (bright.sample(smooth, p).r * 255. - 16.) / 219.;
        float2 c = (tint.sample(smooth, p).rg * 255. - 128.) / 224.;
        return saturate(float3(y + 1.5748 * c.y, y - .1873 * c.x - .4681 * c.y, y + 1.8556 * c.x));
    }

    """
}

/// Sounds are made from waves in code. Some tools for it.
enum Tone {
    static let rate = 44100.0
    /// `wave` gets the seconds since the start. Loud parts become round instead of cut off, and the end fades.
    static func make(_ length: Double, fade: Double = 0.08, _ wave: (Double) -> Double) -> [Float] {
        (0..<Int(length * rate)).map { i in
            let t = Double(i) / rate
            return Float(tanh(wave(t)) * min(1, (length - t) / fade))
        }
    }
    /// Rises in `up` seconds and then falls to a third every `down` seconds.
    static func pluck(_ t: Double, up: Double = 0.005, down: Double) -> Double { t < 0 ? 0 : min(t / up, 1) * exp(-t / down) }
    static func sine(_ frequency: Double, _ t: Double) -> Double { sin(2 * .pi * frequency * t) }
    /// A tone whose pitch moves: keep one for each voice, and ask it once for each sample.
    struct Voice { private var phase = 0.0; init() {}
        mutating func next(_ frequency: Double) -> Double { phase += frequency / Tone.rate; phase -= phase.rounded(.down); return sin(2 * .pi * phase) }
        /// Bright and buzzing, from -1 to 1.
        mutating func saw(_ frequency: Double) -> Double { phase += frequency / Tone.rate; phase -= phase.rounded(.down); return 2 * phase - 1 }
    }
    /// Noise, always the same one.
    struct Noise { private var seed: UInt64; init(_ seed: UInt64 = 1) { self.seed = seed &* 2685821657736338717 | 1 }
        mutating func next() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(Int64(bitPattern: seed)) / Double(Int64.max) }
    }
    /// Lets low sounds through. With `ring` near 1 it whistles at its frequency.
    struct Filter { private var low = 0.0, band = 0.0; init() {}
        mutating func next(_ x: Double, _ frequency: Double, ring: Double = 0) -> Double {
            let f = 2 * sin(.pi * min(frequency, 7000) / Tone.rate)
            low += f * band
            band += f * (x - low - (1.4 - 1.35 * min(ring, 0.99)) * band)
            return low
        }
        /// What was at the frequency itself, after `next`.
        var middle: Double { band }
    }
    /// A room around finished samples. `size` in seconds until it is quiet.
    static func room(_ dry: [Float], size: Double = 1.5, wet: Float = 0.3) -> [Float] {
        var out = dry + [Float](repeating: 0, count: Int(size * rate)), sum = [Float](repeating: 0, count: out.count)
        for (delay, k) in [(1557, 0), (1617, 1), (1491, 2), (1422, 3), (1277, 4), (1356, 5)] {
            let back = Float(pow(0.001, Double(delay) / rate / size))
            var line = [Float](repeating: 0, count: delay), soft: Float = 0
            for i in out.indices {
                let old = line[i % delay]
                soft += (old - soft) * 0.45
                line[i % delay] = (i < dry.count ? dry[i] : 0) + soft * back
                sum[i] += old * (k % 2 == 0 ? 0.25 : -0.25)
            }
        }
        for (delay, gain) in [(225, Float(0.5)), (556, 0.5)] {
            var line = [Float](repeating: 0, count: delay)
            for i in sum.indices { let old = line[i % delay], new = sum[i] + old * gain; line[i % delay] = new; sum[i] = old - new * gain }
        }
        for i in out.indices { out[i] = tanh((i < dry.count ? dry[i] : 0) * (1 - wet * 0.4) + sum[i] * wet) * min(1, Float(out.count - i) / 4000) }
        return out
    }
}
