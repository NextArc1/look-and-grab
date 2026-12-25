import AppKit
import MetalKit

// A real launch and a real control room. The Earth at the end of the start is the picture behind the windows.
// What it does: a countdown for a piece of work. The rocket is on its way for as long as that takes.

extension World {
    static var missionControl: World {
        var world = World(key: "missionControl", color: NSColor(red: 0.45, green: 0.74, blue: 1, alpha: 1), second: NSColor(red: 1, green: 0.56, blue: 0.18, alpha: 1), board: "Flight Control", shader: MissionPictures.shader)
        world.hello = "We have liftoff."
        world.voice = (0.9, 0.49)
        (world.enter, world.wake, world.done, world.alert, world.ping, world.act, world.opens) = (10, 3.2, 3.5, 3.5, 1.6, 5, 8)
        (world.backRate, world.panelRate) = (20, 30)
        world.glow = ([0.75, 0.42], [0.35, 0.22], [0.42, 0.20])
        world.dust = [.show: 13400, .back: 24]
        world.writes = [.panel, .show]
        world.write = MissionWall.write
        world.marks = MissionWall.marks
        world.sounds = MissionSounds.all
        world.power = { SprintClock($0) }
        return world
    }
}

/// The sprint. Only dates are kept, so it is right after sleep, after a restart, and when the mode was off.
@MainActor final class SprintClock: Power {
    private static let kept = "missionControl.sprint", told = "missionControl.told", rest = 300.0
    private var began: Date?, ends: Date?
    /// What was already said: 1 for the last five minutes, 2 for the end.
    private var said = 0
    private var isAway = false, isRunning = false
    private(set) var past: [SIMD2<Float>] = []
    private var fake: Int?
    static let phases: [(at: Double, name: String)] = [(0, "Liftoff"), (0.04, "Turning downrange"), (0.16, "Greatest air pressure"), (0.24, "Into thin air"), (0.36, "Boosters away"), (0.50, "Main engines off"), (0.54, "Second stage burning"), (0.78, "Long climb"), (0.92, "Final burn to orbit")]
    /// How high it is at each share of the time, in km: as a heavy rocket really climbs.
    private static let heights: [(at: Double, km: Double)] = [(0, 0), (0.04, 1), (0.10, 5), (0.16, 11), (0.24, 14.5), (0.30, 35), (0.36, 62), (0.50, 105), (0.54, 118), (0.66, 190), (0.78, 270), (0.92, 380), (1, 400)]
    static func height(_ share: Double) -> String {
        let i = min(heights.lastIndex { $0.at <= share } ?? 0, heights.count - 2), a = heights[i], b = heights[i + 1]
        let km = a.km + (b.km - a.km) * (share - a.at) / (b.at - a.at)
        return km < 1 ? "\(Int(km * 100) * 10) m high" : "\(Int(km)) km high"
    }

    enum Phase { case idle, flight(share: Double, left: Double, total: Double), pause(left: Double) }

    required init(_ host: Host) {
        super.init(host)
        read()
    }
    private func read() {
        let all = UserDefaults.standard.array(forKey: Self.kept) as? [Double] ?? []
        guard all.count == 2, all[1] > all[0] else { return }
        (began, ends) = (Date(timeIntervalSinceReferenceDate: all[0]), Date(timeIntervalSinceReferenceDate: all[1]))
        said = UserDefaults.standard.integer(forKey: Self.told)
    }
    private func keep() {
        if let began, let ends { UserDefaults.standard.set([began.timeIntervalSinceReferenceDate, ends.timeIntervalSinceReferenceDate], forKey: Self.kept) } else { UserDefaults.standard.removeObject(forKey: Self.kept) }
        UserDefaults.standard.set(said, forKey: Self.told)
    }
    func phase(at now: Date = Date()) -> Phase {
        guard let began, let ends else { return .idle }
        let total = ends.timeIntervalSince(began), left = ends.timeIntervalSince(now)
        if left > 0 { return .flight(share: min(max(1 - left / total, 0), 1), left: min(left, total), total: total) }
        return left > -Self.rest ? .pause(left: Self.rest + left) : .idle
    }

    override func start() { isRunning = true; MissionPictures.warm(); check() }
    override func stop() { isRunning = false }
    override func left() { isAway = true }
    override func back() { isAway = false; check() }
    override func update(_ content: Board.Content) {
        past = (past + [SIMD2(Float(content.processor), Float(content.memory))]).suffix(90)
        check()
    }
    private func check() {
        // Away: nobody would see it, and it would end the picture that runs. It is told on coming back.
        guard isRunning, !isAway, let began, let ends else { return }
        let now = Date(), left = ends.timeIntervalSince(now)
        if left <= 0, said < 2 {
            said = 2
            keep()
            if left > -20 {
                host.effect(.act, at: nil, from: nil, size: .zero)
                host.sound("act", volume: 0.8)
                host.speak("The sprint is done. Take five minutes.")
            } else if left > -10800 { host.tell("The sprint ended at \(Say.time(ends))") }
            host.refresh()
        } else if left > 0, left <= 300, said < 1 {
            said = 1
            keep()
            if left > 270, ends.timeIntervalSince(began) > 400 { host.tell("5 minutes left") }
        }
    }

    private func launch(_ minutes: Double) {
        let now = Date()
        (began, ends, said) = (now, now.addingTimeInterval(minutes * 60), 0)
        keep()
        host.sound("go", volume: 0.6)
        host.tell("The countdown runs: \(Int(minutes)) minutes, until \(Say.time(now.addingTimeInterval(minutes * 60)))")
        host.refresh()
    }
    private func abort() {
        guard case .flight = phase() else {
            // The break can be ended too.
            if case .pause = phase() { (began, ends, said) = (nil, nil, 0); keep(); host.tell("The break is over"); host.refresh() } else { host.tell("No countdown runs") }
            return
        }
        (began, ends, said) = (nil, nil, 0)
        keep()
        host.tell("The countdown was stopped")
        host.refresh()
    }
    private func answer() {
        let words: String
        switch phase() {
        case .idle: words = "No countdown runs."
        case .pause(let left): words = "The break has \(Self.spoken(left)) left."
        case .flight(_, let left, _): words = "\(Self.spoken(left)) left."
        }
        host.tell(words)
        host.speak(words)
    }
    static func spoken(_ seconds: Double) -> String {
        let all = Int(seconds.rounded(.up)), minutes = Int((seconds / 60).rounded())
        return all < 90 ? "\(all) second\(all == 1 ? "" : "s")" : "\(minutes) minutes"
    }
    /// "18:42"
    static func clock(_ seconds: Double) -> String { let all = max(0, Int(seconds.rounded(.up))); return String(format: "%02d:%02d", all / 60, all % 60) }

    override var commands: [Command] {
        var total = 0.0, isPause = false
        switch phase() {
        case .flight(_, _, let one): total = one
        case .pause: isPause = true
        case .idle: break
        }
        func one(_ minutes: Double, _ heard: [String]) -> Command { Command(title: "Start Sprint: \(Int(minutes)) Minutes", heard: heard, isOn: abs(total - minutes * 60) < 1) { [weak self] in self?.launch(minutes) } }
        return [one(15, ["start the short countdown", "start a short countdown"]),
                one(25, ["start the countdown", "start a countdown", "start countdown", "begin the countdown"]),
                one(50, ["start the long countdown", "start a long countdown"]),
                Command(title: isPause ? "End Break" : "Stop Sprint", heard: ["stop the countdown", "stop countdown", "abort the countdown", "cancel the countdown"]) { [weak self] in self?.abort() },
                Command(title: "How Much Time Is Left", heard: ["how much time", "how much time is left", "how much time do I have", "how much time do I have left"]) { [weak self] in self?.answer() }]
    }
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        switch phase() {
        case .idle: (SIMD4(), SIMD4())
        case .flight(let share, let left, let total): (SIMD4(Float(share), Float(left), 1, Float(total)), SIMD4())
        case .pause(let left): (SIMD4(1, Float(left), 2, Float(Self.rest)), SIMD4())
        }
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] { MissionPictures.textures }

    /// For pictures: "early", "running", "late", "break", and "none", "one" or "twelve" AIs.
    override func pretend(_ what: String) {
        func at(_ share: Double) { began = Date().addingTimeInterval(-1500 * share); ends = began!.addingTimeInterval(1500); isRunning = false }
        switch what {
        case "early": at(0.012)
        case "quarter": at(0.22)
        case "running": at(0.30)
        case "late": at(0.86)
        case "break": at(1.05)
        case "none": fake = 0
        case "one": fake = 1
        case "twelve": fake = 14
        case "past": past = (0..<90).map { let x = Float($0); return SIMD2(0.34 + 0.12 * sin(x * 0.21) + 0.13 * sin(x * 0.53 + 1) * sin(x * 0.09) + (x > 60 ? 0.08 : 0), 0.62 + 0.04 * sin(x * 0.06) + (x > 45 ? 0.05 : 0)) }
        default: break
        }
    }
    /// The content, or in a check as many AIs as wanted.
    func seen(_ content: Board.Content) -> Board.Content {
        guard let fake else { return content }
        var content = content
        let some = content.sessions
        if fake == 0 { content.events = [] }
        content.sessions = some.isEmpty ? [] : (0..<fake).map { i in let one = some[i % some.count]; return .init(id: "\(one.id)\(i)", title: one.title, project: one.project, state: one.state, date: one.date, helpers: one.helpers, left: one.left, isWaiting: one.isWaiting, progress: i == 5 ? nil : one.progress, doing: one.doing) }
        return content
    }
}

/// Where things are on the live screen, and its words. All in the sizes of a screen of 1920 x 1080.
@MainActor enum MissionWall {
    struct Desk { var box: CGRect, lamp: CGFloat, title: CGFloat, line: CGFloat }
    static func desks(_ count: Int) -> [Desk] {
        guard count > 0 else { return [] }
        let columns = count == 4 ? 2 : count <= 3 ? count : count <= 9 ? 3 : 4, rows = (count + columns - 1) / columns, gap = 16.0
        let wide = count == 1 ? 900 : (1848 - gap * Double(columns - 1)) / Double(columns), high = rows == 3 ? 128.0 : 196.0
        let top = rows == 1 ? 360.0 : 448.0
        return (0..<count).map { i in
            let row = i / columns, here = min(columns, count - row * columns), whole = Double(here) * wide + Double(here - 1) * gap
            let x = 960 - whole / 2 + Double(i % columns) * (wide + gap), y = top - Double(row + 1) * high - Double(row) * gap
            return Desk(box: CGRect(x: x, y: y, width: wide, height: high), lamp: rows == 3 ? 92 : 124, title: rows == 3 ? 25 : columns == 3 ? 29 : 33, line: rows == 3 ? 18.5 : 22)
        }
    }
    /// The words in two lines, if they do not fit in one.
    private static func halves(_ words: String, _ font: NSFont, _ wide: CGFloat) -> [String] {
        func long(_ some: String) -> CGFloat { (some as NSString).size(withAttributes: [.font: font]).width }
        guard long(words) > wide else { return [words] }
        let all = words.split(separator: " ").map(String.init)
        guard let count = (1..<max(all.count, 1)).last(where: { long(all.prefix($0).joined(separator: " ")) <= wide }) else { return [words] }
        return [all.prefix(count).joined(separator: " "), all.dropFirst(count).joined(separator: " ")]
    }
    static func marks(_ place: Place, _ content: Board.Content, _ power: Power, _ size: CGSize) -> [SIMD4<Float>] {
        guard let power = power as? SprintClock else { return [] }
        let content = power.seen(content)
        guard place == .panel else { return World.marks(content) }
        let desks = desks(min(content.sessions.count, 12)), ais = World.marks(content)
        var past = power.past
        if past.isEmpty { past = [SIMD2(Float(content.processor), Float(content.memory))] }
        past = Array(repeating: past[0], count: max(0, 90 - past.count)) + past
        var all = [SIMD4<Float>(Float(desks.count), 45, 0, 0)]
        for (i, one) in desks.enumerated() {
            all.append(SIMD4(Float(one.box.minX), Float(one.box.minY), Float(one.box.width), Float(one.box.height)))
            all.append(SIMD4(ais[i * 2].x, ais[i * 2].y, ais[i * 2 + 1].x, Float(one.lamp)))
        }
        for i in stride(from: 0, to: 90, by: 2) { all.append(SIMD4(past[i].x, past[i].y, past[i + 1].x, past[i + 1].y)) }
        return all
    }

    private static let white = NSColor(red: 0.93, green: 0.96, blue: 1, alpha: 1), soft = NSColor(red: 0.66, green: 0.75, blue: 0.84, alpha: 1), amber = NSColor(red: 1, green: 0.72, blue: 0.34, alpha: 1)
    private static let blue = NSColor(red: 0.50, green: 0.82, blue: 1, alpha: 1), green = NSColor(red: 0.42, green: 1, blue: 0.64, alpha: 1), red = NSColor(red: 1, green: 0.42, blue: 0.34, alpha: 1)

    static func write(_ canvas: Canvas, _ content: Board.Content, _ power: Power) {
        guard let power = power as? SprintClock else { return }
        canvas.place == .show ? letters(canvas) : wall(canvas, power.seen(content), power)
    }
    /// What the shows need: 3, 2, 1 in the upper part, "GO" and "NO GO" in the lower.
    private static func letters(_ canvas: Canvas) {
        let w = canvas.size.width, h = canvas.size.height, unit = canvas.unit
        for (i, one) in ["3", "2", "1"].enumerated() { canvas.text(one, Canvas.font(700 * unit, .semibold), .white, x: w * (Double(i) + 0.5) / 3, y: h * 0.71 - 250 * unit, .center) }
        for (i, one) in ["GO", "NO GO"].enumerated() { canvas.text(one, Canvas.font(200 * unit, .semibold, wide: true), .white, x: w * (Double(i) + 0.5) / 2, y: h * 0.20 - 72 * unit, .center, wide: w * 0.47, spread: 8 * unit) }
    }
    private static func wall(_ canvas: Canvas, _ content: Board.Content, _ power: SprintClock) {
        let unit = canvas.unit, now = content.now, context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: (canvas.size.width - 1920 * unit) / 2, y: (canvas.size.height - 1080 * unit) / 2)
        context.scaleBy(x: unit, y: unit)
        func text(_ words: String, _ points: CGFloat, _ color: NSColor, _ x: CGFloat, _ y: CGFloat, _ side: Canvas.Side = .left, _ weight: NSFont.Weight = .medium, wide: CGFloat = .infinity, spread: CGFloat = 0, digits: Bool = false) {
            canvas.text(words, digits ? .monospacedDigitSystemFont(ofSize: points, weight: weight) : Canvas.font(points, weight), color, x: x, y: y, side, wide: wide, spread: spread)
        }
        // Left: the time, and what comes.
        text(Say.time(now), 62, white, 60, 930, .left, .semibold, wide: 356, digits: true)
        text(Say.day(now), 24, soft, 62, 890, wide: 356)
        text("FLIGHT PLAN", 19, blue, 62, 828, .left, .bold, spread: 2)
        if content.events.isEmpty {
            text(content.knowsCalendar ? "Nothing planned" : "The calendar is not allowed", 24, white, 62, 786, wide: 356)
        }
        for (i, one) in content.events.prefix(3).enumerated() {
            let y = 780 - CGFloat(i) * 92, wait = Int((one.start.timeIntervalSince(now) / 60).rounded(.up))
            text(Say.time(one.start), 30, amber, 62, y, .left, .semibold, digits: true)
            text(wait <= 0 ? "now" : wait < 60 ? "in \(wait) min" : wait < 1440 ? "in \(wait / 60) h \(wait % 60) min" : "", 19, soft, 416, y, .right)
            text(one.title, 25, white, 62, y - 35, wide: 356)
        }
        // Right: this Mac, and how the AIs stand.
        text("TELEMETRY", 19, blue, 1506, 968, .left, .bold, spread: 2)
        text("Processor", 25, white, 1506, 896)
        text(Say.percent(content.processor), 46, amber, 1858, 890, .right, .semibold, digits: true)
        text("Memory", 25, white, 1506, 708)
        text(Say.percent(content.memory), 46, blue, 1858, 702, .right, .semibold, digits: true)
        let all = content.sessions, more = max(0, all.count - 12)
        let counts = [("GO", all.filter { $0.state == .finished }.count, green), ("WORK", all.filter { $0.state == .working && !$0.isWaiting }.count, amber), ("HOLD", all.filter { $0.isWaiting }.count, blue), ("NO GO", all.filter { $0.state == .stopped }.count, red)].filter { $0.1 > 0 }
        if counts.isEmpty { text("No AIs today", 24, soft, 1506, 528) }
        for (i, one) in counts.enumerated() { text("\(one.1)", 34, one.2, 1506 + CGFloat(i) * 92, 536, .left, .bold, digits: true); text(one.0, 18, soft, 1506 + CGFloat(i) * 92, 512, .left, .semibold) }
        if more > 0 { text("\(more) more", 18, soft, 960, 12, .center) }
        // The middle: the flight.
        switch power.phase(at: now) {
        case .idle:
            text("READY FOR LAUNCH", 21, blue, 500, 966, .left, .bold, spread: 3)
            text("25:00", 150, white, 490, 806, .left, .medium, digits: true)
            text("Say \u{201c}Start the countdown\u{201d}", 32, white, 500, 736, .left, .semibold)
            text("25 minutes of work, then a break", 23, soft, 500, 696)
        case .flight(let share, let left, let total):
            let name = SprintClock.phases.last { $0.at <= share }!.name
            text("T-MINUS", 21, amber, 500, 966, .left, .bold, spread: 3)
            text(SprintClock.clock(left), 172, white, 488, 796, .left, .medium, digits: true)
            text(name, 38, white, 500, 722, .left, .semibold, wide: 520)
            text(SprintClock.height(share), 26, soft, 500, 680, digits: true)
            text("\(Int((total / 60).rounded())) minutes, until \(Say.time(now.addingTimeInterval(left)))", 22, soft, 500, 646)
            text("Liftoff", 19, soft, 500, 556)
            text("Orbit", 19, soft, 1420, 556, .right)
        case .pause(let left):
            text("IN ORBIT. BREAK", 21, blue, 500, 966, .left, .bold, spread: 3)
            text(SprintClock.clock(left), 172, white, 488, 796, .left, .medium, digits: true)
            text("Stand up, and look far away", 32, white, 500, 726, .left, .semibold)
            text("The sprint is done", 23, soft, 500, 686)
        }
        // Below: a console for each AI.
        if all.isEmpty {
            text("All consoles are quiet", 40, white, 960, 250, .center, .semibold)
            text("No Claude Code sessions today", 24, soft, 960, 206, .center)
        }
        for (one, desk) in zip(all, desks(min(all.count, 12))) {
            let box = desk.box, x = box.minX + 32 + desk.lamp, wide = box.width - desk.lamp - 50, isSmall = box.height < 150
            let label = one.isWaiting ? "HOLD" : one.state == .working ? "WORK" : one.state == .finished ? "GO" : "NO GO"
            text(label, desk.lamp * 0.25, NSColor(white: 0.02, alpha: 0.95), box.minX + 14 + desk.lamp / 2, box.midY - desk.lamp * 0.09, .center, .heavy)
            // A long title takes two lines, where there is room.
            let parts = isSmall ? [one.title] : halves(one.title, Canvas.font(desk.title, .semibold), wide), down: CGFloat = parts.count > 1 ? 32 : 0
            for (i, part) in parts.enumerated() { text(part, desk.title, white, x, box.maxY - (isSmall ? 36 : parts.count > 1 ? 42 : 48) - CGFloat(i) * 35, .left, .semibold, wide: wide) }
            var state = Say.state(one, at: now)
            state = state.prefix(1).uppercased() + state.dropFirst()
            let tint = one.isWaiting ? blue : one.state == .working ? amber : one.state == .finished ? green : red
            text(state, desk.line, tint, x, box.maxY - (isSmall ? 64 : 86) - down, wide: wide)
            text(one.project + (one.doing.map { ": " + $0 } ?? ""), desk.line, soft, x, box.maxY - (isSmall ? 91 : 122) - down * 0.9, wide: wide - (down > 0 ? 70 : 0))
            if !isSmall, let progress = one.progress { text(Say.percent(progress), 20, soft, box.maxX - 18, box.minY + 26, .right, .semibold, digits: true) }
        }
    }
}

/// Noise in depth, a map of an Earth of our own, and its lights. Made once on the chip.
enum MissionPictures {
    static let textures: [MTLTexture] = make()
    /// So that the first picture does not have to wait.
    static func warm() { DispatchQueue.global(qos: .userInitiated).async { _ = textures } }

    private static func make() -> [MTLTexture] {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer() else { return [] }
        func form(_ type: MTLTextureType, _ w: Int, _ h: Int, _ d: Int) -> MTLTexture? {
            let one = MTLTextureDescriptor()
            (one.textureType, one.pixelFormat, one.width, one.height, one.depth) = (type, .rgba8Unorm, w, h, d)
            one.mipmapLevelCount = Int(log2(Double(max(w, h, d)))) + 1
            one.usage = [.shaderRead, .shaderWrite]
            one.storageMode = .private
            return device.makeTexture(descriptor: one)
        }
        guard let fog = form(.type3D, 128, 128, 128), let globe = form(.type2D, 4096, 2048, 1), let lights = form(.type2D, 2048, 2048, 1) else { return [] }
        let all = [fog, globe, lights]
        do {
            let library = try device.makeLibrary(source: baking, options: nil)
            for (name, texture) in zip(["fog", "globe", "lights"], all) {
                guard let function = library.makeFunction(name: name), let encoder = buffer.makeComputeCommandEncoder() else { continue }
                encoder.setComputePipelineState(try device.makeComputePipelineState(function: function))
                encoder.setTexture(texture, index: 0)
                encoder.dispatchThreads(MTLSize(width: texture.width, height: texture.height, depth: texture.depth), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: texture.depth > 1 ? 4 : 1))
                encoder.endEncoding()
            }
        } catch { NSLog("missionControl cannot make its pictures: \(error)") }
        if let encoder = buffer.makeBlitCommandEncoder() {
            all.forEach(encoder.generateMipmaps)
            encoder.endEncoding()
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        return all
    }

    private static let baking = """
    #include <metal_stdlib>
    using namespace metal;
    // Everything here repeats without a seam, except the map, which is made on the ball itself.
    static float3 rnd3(int3 p) {
        uint3 q = uint3(p) * uint3(1597334673u, 3812015801u, 2798796415u); uint n = (q.x ^ q.y ^ q.z) * 1597334673u;
        uint3 m = uint3(n, n * 16807u, n * 48271u); m ^= m >> 15; m *= 2654435769u; m ^= m >> 13;
        return float3(m & 0xffffffu) / float(0xffffffu);
    }
    static float2 rnd2(int2 p, int s) { return rnd3(int3(p, s)).xy; }
    static int3 wrap3(int3 p, int f) { return ((p % f) + f) % f; }
    static int2 wrap2(int2 p, int f) { return ((p % f) + f) % f; }
    static float grad(int3 c, float3 d, int f) { float3 g = rnd3(wrap3(c, f)) * 2 - 1; return dot(g, d); }
    static float perlin(float3 p, int f) {
        p *= f; int3 i = int3(floor(p)); float3 x = fract(p), w = x * x * x * (x * (x * 6 - 15) + 10);
        float r = 0;
        for (int k = 0; k < 8; k++) { int3 o = int3(k & 1, (k >> 1) & 1, k >> 2); float3 m = select(1 - w, w, bool3(o)); r += m.x * m.y * m.z * grad(i + o, x - float3(o), f); }
        return r;
    }
    static float worley(float3 p, int f) {
        p *= f; int3 i = int3(floor(p)); float3 x = fract(p); float best = 9;
        for (int a = -1; a < 2; a++) for (int b = -1; b < 2; b++) for (int c = -1; c < 2; c++) {
            int3 o = int3(a, b, c); float3 d = float3(o) + rnd3(wrap3(i + o, f)) - x; best = min(best, dot(d, d));
        }
        return 1 - sqrt(best);
    }
    kernel void fog(texture3d<float, access::write> t [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
        float3 p = (float3(id) + .5) / float(t.get_width());
        float puff = worley(p, 4) * .55 + worley(p, 9) * .29 + worley(p, 19) * .16;
        float fine = worley(p, 11) * .55 + worley(p, 23) * .3 + worley(p, 43) * .15;
        float wave = 0, a = .6; int f = 4;
        for (int i = 0; i < 5; i++) { wave += a * perlin(p, f); a *= .5; f *= 2; }
        float thin = 0; a = .7; f = 12;
        for (int i = 0; i < 3; i++) { thin += a * perlin(p + .37, f); a *= .55; f *= 2; }
        t.write(saturate(float4(puff, fine, wave * .75 + .5, thin * .75 + .5)), id);
    }
    // Not repeated, for the ball.
    static float n3(float3 p) {
        int3 i = int3(floor(p)); float3 x = fract(p), w = x * x * x * (x * (x * 6 - 15) + 10); float r = 0;
        for (int k = 0; k < 8; k++) { int3 o = int3(k & 1, (k >> 1) & 1, k >> 2); float3 m = select(1 - w, w, bool3(o)); r += m.x * m.y * m.z * dot(rnd3(i + o) * 2 - 1, x - float3(o)); }
        return r;
    }
    static float f3(float3 p, int n) { float a = .6, r = 0; for (int i = 0; i < n; i++) { r += a * n3(p); p = p * 2.03 + 11.3; a *= .5; } return r; }
    static float ridge(float3 p, int n) { float a = .5, r = 0, k = 1; for (int i = 0; i < n; i++) { float v = 1 - abs(n3(p)) * 2.2; v = v * v * k; k = saturate(v * 1.6); r += a * v; p = p * 2.07 + 5.1; a *= .5; } return r; }
    kernel void globe(texture2d<float, access::write> t [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
        float2 uv = (float2(id) + .5) / float2(t.get_width(), t.get_height());
        float lon = uv.x * 2 * M_PI_F, lat = (uv.y - .5) * M_PI_F;
        float3 p = float3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
        float3 q = p * 1.55 + 3.7 + .35 * float3(f3(p * 2.2 + 9, 4), f3(p * 2.2 + 31, 4), f3(p * 2.2 + 57, 4));
        float h = f3(q, 9) + .10 * f3(p * 9 + 3, 6);
        float land = h - .035;
        float mountain = ridge(p * 5.5 + 2, 8) * smoothstep(.02, .22, land);
        float up = .5 + land * .75 + mountain * .16 * step(0, land);
        float wet = saturate(.5 + 1.1 * f3(p * 3.1 + 77, 6) - .55 * exp(-pow((abs(lat) - .42) / .16, 2)) + .3 * exp(-pow(lat / .2, 2)));
        float coast = exp(-abs(land) * 14), soft = exp(-pow((abs(lat) - .66) / .34, 2));
        float people = smoothstep(0, .012, land) * (.25 + .75 * coast) * (.35 + .65 * soft) * smoothstep(-.12, .32, f3(p * 6 + 41, 5)) * smoothstep(.75, .3, mountain);
        // Clouds follow the winds: long along the bands, curled in the middle latitudes.
        float bend = .5 * f3(p * 2.4 + 91, 5);
        float3 c = float3(cos(lat) * cos(lon + bend * 1.6), sin(lat) * 2.0 + bend * .9, cos(lat) * sin(lon + bend * 1.6));
        float cover = f3(c * 2.6 + 13, 8) * 1.15 + .45 * f3(c * 9 + 5, 6);
        cover += .20 * exp(-pow((lat - .09) / .13, 2)) + .16 * exp(-pow((abs(lat) - .95) / .22, 2)) - .16 * exp(-pow((abs(lat) - .45) / .16, 2));
        // Some great storms.
        for (int i = 0; i < 9; i++) {
            float3 r = rnd3(int3(i, 5, 9)); float a = r.x * 6.283, b = (r.y > .5 ? 1. : -1.) * (.24 + .42 * r.z);
            float3 e = float3(cos(b) * cos(a), sin(b), cos(b) * sin(a)), east = normalize(cross(float3(0, 1, 0), e)), north = cross(e, east);
            float2 s = float2(dot(p, east), dot(p, north)); if (dot(p, e) < 0) continue;
            float d = length(s) / (.07 + .05 * r.x), ang = atan2(s.y, s.x) + sign(b) * 2.6 * log(d + .08);
            float arm = .5 + .5 * cos(ang * 2 + 2. * f3(p * 14, 4));
            cover = mix(cover, .02 + .55 * arm * smoothstep(2.3, .4, d) + .45 * f3(p * 34, 6) + .16 * smoothstep(1., .3, d) - .9 * smoothstep(.14, .05, d), smoothstep(2.4, 1.1, d));
        }
        t.write(saturate(float4(up, people * 1.25, .45 + cover * .52, wet)), id);
    }
    static float toLine(float2 p, float2 a, float2 b) { float2 e = b - a, w = p - a; return length(w - e * saturate(dot(w, e) / max(dot(e, e), 1e-6))); }
    // Towns and the roads between them, as light. f: towns on one side. r: thin, g: wide.
    static float2 towns(float2 uv, int f, int s, float w) {
        float n = perlin(float3(uv, .3 + s * .07), 64) + .7 * perlin(float3(uv, .6), 160), web = saturate(1 - abs(perlin(float3(uv, .2), 120)) * 7) + .7 * saturate(1 - abs(perlin(float3(uv, .8), 250)) * 5), bead = perlin(float3(uv, .45), 230) + .5 * perlin(float3(uv, .9), 420);
        float2 p = uv * f; int2 i = int2(floor(p)); float2 x = fract(p), r = 0;
        for (int a = -2; a < 3; a++) for (int b = -2; b < 3; b++) {
            int2 o = int2(a, b); float2 q = rnd2(wrap2(i + o, f), s), at = float2(o) + .1 + .8 * q; float big = pow(rnd3(int3(wrap2(i + o, f), s + 40)).x, 5.);
            float d = length(at - x), size = .02 + .17 * big;
            r.x += (.25 + big) * exp(-pow(d / size * (1 + 1.1 * n), 2)) * (.18 + .75 * web + .5 * saturate(n + .25)) * (1 + 1.2 * exp(-d / size * 3));
            r.y += (.05 + big) * exp(-d / (.03 + .20 * big));
            for (int k = 0; k < 3; k++) {
                int2 g = o + (k == 0 ? int2(1, 0) : k == 1 ? int2(0, 1) : int2(1, 1));
                float3 z = rnd3(int3(wrap2(i + o, f), s + 80 + k)); if (z.x > .62) continue;
                float2 to = float2(g) + .1 + .8 * rnd2(wrap2(i + g, f), s);
                float l = toLine(x, at, to), bright = .15 + .5 * z.y;
                r.x += bright * exp(-pow(l / w, 2)) * (.16 + 1.7 * smoothstep(.0, .55, bead + .35 * n));
                r.y += bright * .10 * exp(-l / (w * 7));
            }
        }
        return r;
    }
    kernel void lights(texture2d<float, access::write> t [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
        float2 uv = (float2(id) + .5) / float(t.get_width());
        float3 p = float3(uv, .21);
        float2 bend = float2(perlin(p, 7), perlin(p + .4, 7)) * .035 + float2(perlin(p, 29), perlin(p + .4, 29)) * .010;
        float2 a = towns(uv + bend, 7, 1, .0050), b = towns(uv + bend, 19, 2, .011), c = towns(uv + bend * .5, 46, 3, .030);
        float grain = rnd3(int3(int2(id), 4)).x, dots = step(.982, grain) * perlin(p + .7, 9);
        float thin = a.x * 1.0 + b.x * .55 + c.x * .22 * smoothstep(-.1, .4, perlin(p + .15, 10)) + saturate(dots) * 1.3;
        float wide = a.y + b.y * .5 + c.y * .1;
        float puff = 0, k = .5; int f = 6;
        for (int i = 0; i < 6; i++) { puff += k * (i < 3 ? worley(p + .1 * i, f) : .5 + perlin(p + .1 * i, f)); k *= .55; f = f * 2 + 1; }
        float rock = 0; k = .5; f = 8;
        for (int i = 0; i < 7; i++) { rock += k * (1 - abs(perlin(p + .3, f)) * 2.4); k *= .55; f *= 2; }
        t.write(saturate(float4(thin * .85, wide * .55, .5 + (puff - .52) * 1.7, .5 + (rock - .62) * 1.15)), id);
    }
    """

    static let shader = """
    constexpr sampler missionControlWrap(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
    constexpr sampler missionControlMap(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge, max_anisotropy(8));

    // Where the camera is, and what is there. The ball has the radius 1.
    struct missionControlOrbit { float high, dip, lon, lat, heading, roll, sun; float3 way; float2 mid; float zoom; };
    missionControlOrbit missionControlView(constant World &u, float lon) {
        missionControlOrbit o;
        o.high = .066; o.dip = acos(1 / 1.066); o.lat = .40; o.heading = .62; o.roll = .045; o.lon = lon; o.sun = 1;
        o.zoom = max(.42 * u.all.z, 1.15 * u.all.w);
        o.mid = u.all.xy + u.all.zw * float2(.5, u.all.w > 1600 ? .84 : .64);
        o.way = float3(0, 1, 0);
        return o;
    }
    // The sun: along which way it stands (0: where one looks), and how high over the plain here, in radians.
    float3 missionControlSun(float side, float up) { return float3(sin(side) * cos(up), sin(up), cos(side) * cos(up)); }
    float3 missionControlRay(float2 g, missionControlOrbit o) {
        float2 q = turn(o.roll) * ((g - o.mid) / o.zoom); float c = cos(o.dip), s = sin(o.dip);
        return normalize(float3(q.x, q.y * c - s, q.y * s + c));
    }
    // From a place in space to where it is seen.
    float3 missionControlSeen(float3 p, missionControlOrbit o) {
        float3 v = p - float3(0, 1 + o.high, 0); float c = cos(o.dip), s = sin(o.dip);
        float3 k = float3(v.x, v.y * c + v.z * s, -v.y * s + v.z * c);
        return float3(turn(-o.roll) * (k.xy / max(k.z, .001)) * o.zoom + o.mid, k.z);
    }
    float missionControlAir(float h, float c) {
        // How much air is on the way to the sun, in heights of air. c: how steep.
        const float X = 560; float r = X + h, k = sqrt(r);
        float down = k / (k * abs(c) + 1) * exp(-max(h, 0.));
        if (c >= 0) return down;
        float x0 = sqrt(max(1 - c * c, 1e-4)) * r;
        return 2 * sqrt(x0) * exp(min(X - x0, 40.)) - down;
    }
    constant float3 missionControlBlue = float3(.048, .112, .275);
    float3 missionControlThrough(float air) { return exp(-min(air, 900.) * (missionControlBlue + float3(.010, .024, .004) + .012)); }

    struct missionControlPlace { float3 color; float ground; float3 veil; };
    // steps: for the air. power: how bright day is. night: how bright the lights are. rich: storms and aurora.
    missionControlPlace missionControlEarth(float2 g, missionControlOrbit o, float time, int steps, float power, float night, float rich, texture3d<float> fog, texture2d<float> globe, texture2d<float> lights) {
        float3 eye = float3(0, 1 + o.high, 0), d = missionControlRay(g, o), sun = o.way;
        float b = dot(eye, d), cc = dot(eye, eye) - 1, disc = b * b - cc, near = -b - sqrt(max(disc, 0.));
        bool isGround = disc > 0 && b < 0;
        float3 p = eye + d * (disc > 0 ? near : -b), n = normalize(p);
        float cl = cos(o.lat), sl = sin(o.lat);
        float3 north = float3(-sin(o.heading), 0, cos(o.heading)), east = float3(cos(o.heading), 0, sin(o.heading));
        float3 axis = float3(0, sl, 0) + cl * north, first = float3(0, cl, 0) - sl * north;
        float lat = asin(clamp(dot(n, axis), -1., 1.)), lon = atan2(dot(n, east), dot(n, first)) + o.lon;
        float2 uv = float2(lon / 6.2831853, lat / 3.14159265 + .5);
        float2 dx = dfdx(uv), dy = dfdy(uv); dx.x -= round(dx.x); dy.x -= round(dy.x);
        missionControlPlace r; r.ground = isGround; r.color = 0; r.veil = 0;
        float px = 1 / o.zoom;
        if (isGround) {
            float2 m = float2(47, 33);
            float4 tile = lights.sample(missionControlWrap, uv * m, gradient2d(dx * m, dy * m)), wide = lights.sample(missionControlWrap, uv * float2(9, 6) + .3, gradient2d(dx * float2(9, 6), dy * float2(9, 6)));
            float4 close = lights.sample(missionControlWrap, uv * m * 4 + .17, gradient2d(dx * m * 4, dy * m * 4));
            // The fine noise bends the map, so that coasts and clouds stay sharp from near.
            float2 bent = uv + ((tile.ba - .5) * .0011 + (wide.ba - .5) * .0036);
            float4 map = globe.sample(missionControlMap, bent, gradient2d(dx, dy));
            float c = dot(n, sun), land = smoothstep(.497, .505, map.r + (wide.a - .5) * .020 + (tile.a - .5) * .010), look = saturate(dot(n, -d));
            float2 lean = normalize(float2(dot(sun, east), dot(sun, axis)) + 1e-4), t1 = lean * .0022, t2 = lean * .0030;
            // How thick the clouds are here, and a little towards the sun: from that comes their shape.
            #define missionControlThick(m0, a, b, c0) (m0 + ((a) * .52 + (b) * .42 + (c0) * .22 - .60) * .62)
            float mass = missionControlThick(map.b, tile.b, wide.b, close.b);
            float next = missionControlThick(globe.sample(missionControlMap, bent + lean * .0004, gradient2d(dx, dy)).b, lights.sample(missionControlWrap, uv * m + t1, gradient2d(dx * m, dy * m)).b, lights.sample(missionControlWrap, uv * float2(9, 6) + .3 + t2, gradient2d(dx * float2(9, 6), dy * float2(9, 6))).b, lights.sample(missionControlWrap, uv * m * 4 + .17 + t1, gradient2d(dx * m * 4, dy * m * 4)).b);
            float lump = clamp((mass - next) * 9., -.42, .55), cloud = smoothstep(.385, .60, mass), beside = smoothstep(.385, .60, next);
            float day = saturate(c * 1.0 + .02), air = missionControlAir(0, c);
            float3 light = mix(missionControlThrough(max(air, 0.) * .20), float3(dot(missionControlThrough(max(air, 0.) * .20), float3(.34))), .55 * smoothstep(.05, .35, c)) * day * step(-.05, c);
            float3 sea = float3(.004, .024, .062), dry = mix(float3(.185, .150, .100), float3(.250, .205, .140), smoothstep(.35, .65, wide.b)), green = mix(float3(.030, .062, .028), float3(.070, .092, .040), tile.b), snow = float3(.7);
            float high = saturate((map.r - .5) * 2.4);
            float relief = ((tile.a - lights.sample(missionControlWrap, uv * m + t1, gradient2d(dx * m, dy * m)).a) + (wide.a - lights.sample(missionControlWrap, uv * float2(9, 6) + .3 + t2, gradient2d(dx * float2(9, 6), dy * float2(9, 6))).a)) * 5.5;
            float3 soil = mix(dry, green, smoothstep(-.02, .34, map.a + (wide.a - .5) * .45 + (tile.a - .5) * .25)) * (.80 + .4 * tile.a) * (.65 + .7 * wide.a) * clamp(1 + relief, .45, 1.8);
            soil = mix(soil, snow, smoothstep(.92, 1.06, high * .75 + abs(lat) * .55 + (wide.a - .5) * .5 + (tile.a - .5) * .3));
            float3 s = mix(sea, soil, land) * light * 1.1;
            float3 half_ = normalize(sun - d); float glint = pow(saturate(dot(half_, n)), 420.) * 1.3 + pow(saturate(dot(half_, n)), 60.) * .55 + pow(saturate(dot(half_, n)), 12.) * .10;
            s += light * glint * (1 - land) * (.6 + .8 * wide.b);
            // Their own light, and the shadow beside them.
            s *= 1 - .6 * beside * (1 - cloud);
            s = mix(s, light * max(.40 + .48 * smoothstep(.45, .90, mass) + lump, .12), cloud);
            s = max(mix(float3(dot(s, float3(.3, .5, .2))), s, 1.12), 0.) * power * 2.3;
            // Night: what people light, through thin clouds, and a little moon.
            float dark = smoothstep(.02, -.10, c) * night;
            if (dark > 0) {
                float crowd = smoothstep(.05, .50, map.g);
                float thin = (tile.r * tile.r * 6. + close.r * close.r * tile.g * 5.) * crowd * (.22 + 2.2 * wide.g) + wide.g * wide.g * tile.r * crowd * 1.6, glow = (tile.g * tile.g * .5 + wide.g * wide.g * .5 + .02) * crowd;
                float3 lamp = mix(float3(1., .52, .18), float3(1., .80, .52), saturate(thin * .8));
                float block = mix(1., .10, cloud);
                s += (lamp * thin * 2.1 * block + float3(1., .48, .16) * glow * .55 * mix(1., .55, cloud)) * dark * smoothstep(.02, .25, look);
                s += dark * mix(float3(.0050, .0096, .0205) * (1 + land * (2.6 * tile.a * wide.a + .5)), float3(.050, .068, .108) * (.20 + 1.5 * smoothstep(.55, 1.05, mass) + 1.3 * lump), cloud);
                // The moon on the sea.
                float sheen = pow(saturate(dot(normalize(missionControlSun(-.16, .50) - d), n)), 90.); s += dark * float3(.062, .080, .115) * sheen * (1 - land) * (.35 + 1.0 * tile.b) * (1 - .8 * cloud);
                if (rich > 0) {
                    // Storms: a cell lights up from inside, a few times in a row.
                    float2 cell = uv * float2(150, 90), id = floor(cell); float now = time * .55 + hash2(id) * 60, beat = floor(now);
                    float on = step(.93, hash2(id + beat * 7.)) * smoothstep(.62, .72, map.b);
                    if (on > 0) {
                        float k = fract(now), q = exp(-k * 22.) + .8 * exp(-abs(k - .14) * 40.) + .6 * exp(-abs(k - .23) * 50.);
                        float2 e = fract(cell) - .5 - (hash22(id + beat) - .5) * .4;
                        s += float3(.62, .70, 1.) * q * exp(-dot(e, e) * 22.) * (.25 + 2.6 * tile.b * tile.b) * 1.6 * rich * dark;
                    }
                }
            }
            r.color = s;
        }
        // Air. Close to the ground, or where the ray comes closest, there is most of it.
        float top = 1.0165, da = b * b - (dot(eye, eye) - top * top);
        if (da > 0) {
            float rise = -b, t0 = rise - sqrt(da), t1 = isGround ? near : rise + sqrt(da);
            t0 = max(t0, 0.);
            float mu = dot(d, sun), ray = .06 * (1 + mu * mu), mie = .021 / pow(1.62 - 1.55 * mu, 1.5);
            float3 sum = 0; float depth = 0;
            float a = isGround ? 0. : -1.;
            for (int i = 0; i < steps; i++) {
                float s0 = mix(a, 1., (float(i) + .5) / steps), w = (1 - a) / steps, t, dt;
                if (isGround) { float k = 1 - s0; t = t1 - (t1 - t0) * k * k; dt = (t1 - t0) * 2 * k * w; }
                else { float L = s0 < 0 ? rise - t0 : t1 - rise; t = rise + L * s0 * abs(s0); dt = L * 2 * abs(s0) * w + L * w * w * .5; }
                float3 q = eye + d * t; float l = length(q), h = (l - 1) * 560;
                float thick = exp(-max(h, 0.)), mist = exp(-max(h, 0.) * 5.);
                float part = dt * 560 * (thick);
                depth += part * .5;
                float3 light = missionControlThrough(max(missionControlAir(h, dot(q, sun) / l), 0.));
                sum += light * missionControlThrough(depth) * (missionControlBlue * ray * part + mie * mist * dt * 560 * .30);
                depth += part * .5;
            }
            float3 haze = sum * power * mix(11., 9., isGround ? saturate(dot(n, sun) * 3. + .3) : 0.);
            if (isGround) {
                // Towards a low sun the haze would hide the ground: the camera is set for the ground, and only the last thin edge stays full of light.
                float edge = smoothstep(.13, .0, dot(n, -d)); haze *= mix(.34, .80, edge); haze *= 1 + 1.3 * smoothstep(.10, -.02, dot(n, sun)); haze /= 1 + mix(1.5, .5, edge) * max(haze.r, max(haze.g, haze.b));
                haze = mix(haze, dot(haze, float3(.3, .5, .2)) * float3(.62, .92, 1.35), .55 * smoothstep(.02, .22, dot(n, sun))); depth *= mix(.45, .9, edge);
            }
            // A low sun gives little light: the camera opens up for it.
            float dim = isGround ? 1 + 1.5 * smoothstep(-.03, .04, dot(n, sun)) * smoothstep(.55, .10, dot(n, sun)) : 1.;
            r.color = r.color * missionControlThrough(depth) * dim + haze;
            r.veil = sum;
        }
        if (!isGround) {
            // The green line of the air at 95 km, and a faint red one over it.
            float low = -b, h = length(eye + d * low) - 1;
            float line = exp(-pow((h - .0150) / .0011, 2.)) + .16 * smoothstep(.0150, .0135, h) * smoothstep(0., .010, h);
            r.color += min(night, .9) * (float3(.10, .26, .115) * line * .42 + float3(.16, .035, .03) * exp(-pow((h - .038) / .009, 2.)) * .13) * step(0., low);
        }
        return r;
    }
    // Curtains that stand on the edge of the air. Each is a wall along a line, so it is met once.
    float3 missionControlAurora(float2 g, missionControlOrbit o, float time, float power, texture3d<float> fog) {
        float3 eye = float3(0, 1 + o.high, 0), d = missionControlRay(g, o);
        float cl = cos(o.lat), sl = sin(o.lat); float3 north = float3(-sin(o.heading), 0, cos(o.heading)), east = float3(cos(o.heading), 0, sin(o.heading));
        float3 axis = float3(0, sl, 0) + cl * north, first = float3(0, cl, 0) - sl * north, sum = 0;
        float b = dot(eye, d), disc = b * b - (dot(eye, eye) - 1), block = disc > 0 && b < 0 ? -b - sqrt(disc) : 1e5;
        float ea = dot(eye, axis), dA = dot(d, axis); if (dA < .02) return 0;
        for (int k = 0; k < 5; k++) {
            float base = .885 + float(k) * .036, L = base, t = 0, lon = 0; float3 p = eye;
            for (int i = 0; i < 4; i++) {
                t = (sin(L) * 1.022 - ea) / dA; p = eye + d * t; lon = atan2(dot(p, east), dot(p, first)) + o.lon;
                L = base + .030 * sin(lon * 5. + float(k) * 2.1 + time * .021) + .014 * sin(lon * 17. - time * .06 + float(k)) + .0045 * sin(lon * 61. + time * .17 + float(k) * 4.);
            }
            if (t < 0 || t > block) continue;
            float h = length(p) - 1, u0 = lon * 9. + float(k) * .37;
            float fold = fog.sample(missionControlWrap, float3(u0 * .23, time * .006, float(k) * .21), level(0)).b;
            float rays = fog.sample(missionControlWrap, float3(u0 * 1.9 + h * 1.5, time * .012, .5 + float(k) * .17), level(0)).a, thin = fog.sample(missionControlWrap, float3(u0 * 7., time * .03, .2 + float(k) * .13), level(0)).a;
            float on = smoothstep(.42, .72, fold) * (.35 + 1.5 * smoothstep(.35, .75, rays)) * (.6 + .8 * thin);
            float foot = .0152 + .0012 * (rays - .5), tall = .006 + .013 * smoothstep(.4, .8, rays), up = h - foot;
            float bright = smoothstep(-.0009, .0006, up) * exp(-max(up, 0.) / tall);
            float3 tint = mix(float3(.12, 1., .42), float3(.62, .16, .62), smoothstep(.004, .026, up)); tint += float3(.7, .15, .45) * exp(-abs(up) / .0010) * .35;
            sum += tint * bright * on * .42;
        }
        return sum * power;
    }
    // Stars that stand still in space, while the camera slowly turns.
    float3 missionControlStars(float2 g, missionControlOrbit o, float time) {
        float2 q = (turn(.11 + o.lon * .22) * (g - o.mid - float2(200, 5200))); float3 c = 0;
        for (int k = 0; k < 3; k++) {
            float size = k == 0 ? 13. : k == 1 ? 31. : 118.; float2 id = floor(q / size), e = (fract(q / size) - .5) * size, h = hash22(id + float(k) * 57.);
            float show = step(k == 0 ? .80 : k == 1 ? .72 : .55, hash2(id + 9. + float(k) * 31.)), b = pow(hash2(id + 3.), 3.);
            float d = length(e - (h - .5) * size * .7), w = k == 0 ? .75 : k == 1 ? .95 : 1.25;
            c += mix(float3(1., .82, .62), float3(.72, .84, 1.), h.y) * show * exp(-d * d / (w * w)) * (k == 0 ? .10 + .16 * b : k == 1 ? .18 + .5 * b : .4 + 1.3 * b);
        }
        // The faint band of the galaxy.
        float2 m = turn(.5) * q / 1080.; float band = exp(-pow((m.y - 1.2 + .5 * sin(m.x * .7)) / .42, 2.));
        c *= 1 + band * .8;
        return c;
    }
    // A launch as it is seen from up here. s: how far it is, 0 to 1.
    float3 missionControlClimb(float s, float side, float far) {
        float a = far + .012 * s + .050 * s * s, h = .0004 + .040 * pow(s, 1.15), k = side + .20 * s * s;
        return float3(sin(a) * sin(k), cos(a), sin(a) * cos(k)) * (1 + h);
    }
    // big: how large it is drawn. fade: how much of the trail is left.
    float3 missionControlLaunch(float2 g, missionControlOrbit o, float s, float side, float far, float big, float fade, float time, texture3d<float> fog) {
        float3 head = missionControlSeen(missionControlClimb(s, side, far), o), foot = missionControlSeen(missionControlClimb(0, side, far), o);
        float2 low = min(head.xy, foot.xy) - 640 * big, high = max(head.xy, foot.xy) + 640 * big;
        if (s <= 0 || any(g < low) || any(g > high)) return 0;
        float3 c = 0; float best = 1e5, at = 0; float2 was = foot.xy, way = float2(0, 1);
        for (int i = 1; i <= 10; i++) {
            float k = s * float(i) / 10.; float2 now = missionControlSeen(missionControlClimb(k, side, far), o).xy, e = now - was;
            float f = clamp(dot(g - was, e) / max(dot(e, e), 1e-3), 0., 1.), d = length(g - was - e * f);
            if (d < best) { best = d; at = s * (float(i) - 1 + f) / 10.; }
            if (i == 10) way = normalize(e + 1e-4);
            was = now;
        }
        // The trail widens as it gets older and higher, and the wind bends it.
        float age = s - at, n = fog.sample(missionControlWrap, float3(g / 260. / big, time * .008), level(0)).b - .5;
        float wide = big * (1.1 + 16. * age * (.35 + at * 1.6)), e = (best + n * wide * 1.5) / wide;
        float lit = smoothstep(.10, .45, at);
        float3 tone = mix(float3(1., .50, .20), float3(.50, .68, 1.), lit);
        c += tone * exp(-e * e) * (.06 + .5 * exp(-age * 7.)) / (1 + wide * .06) * 1.5 * fade * smoothstep(0., .03, at + .01);
        // High up the plume opens like a fan behind the light.
        float2 v = g - head.xy; float back = -dot(v, way), off = dot(v, float2(-way.y, way.x));
        float open = smoothstep(.30, .85, s), run = big * (30 + 190 * open), w = big * 3. + open * sqrt(max(back, 0.) * big) * 4.2;
        float x = off / w, shell = back > 0 ? exp(-back / run) * (exp(-x * x * 1.6) * .35 + .5 * exp(-pow((abs(x) - .92) / .16, 2.)) * open) : 0;
        c += float3(.42, .62, 1.) * shell * (.30 + .8 * open) * (.7 + 1.2 * n + .3) * .8;
        float r = length(v) / big;
        c += float3(1., .80, .55) * (3.4 * exp(-r * r / 2.6) + .55 * exp(-r / 5.) + .10 * exp(-r / 26.));
        return c;
    }
    // The AIs as satellites, each on its own way around, with the color of its state.
    float3 missionControlTint(float state) { return state < .5 ? float3(1., .64, .18) : state < 1.5 ? float3(.24, 1., .52) : state < 2.5 ? float3(1., .17, .10) : float3(.45, .72, 1.); }

    // A station of our own. Lengths in its own half width.
    float missionControlBox(float3 p, float3 b) { float3 q = abs(p) - b; return length(max(q, 0.)) + min(max(q.x, max(q.y, q.z)), 0.); }
    float missionControlCan(float3 p, float r, float l) { float2 q = abs(float2(length(p.yz), p.x)) - float2(r, l); return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - .006; }
    float2 missionControlHull(float3 p) {
        // x: how far. y: what it is: 0 cans, 1 wings of cells, 2 frame, 3 coolers.
        float3 q = p; float2 r = float2(missionControlCan(p - float3(0, 0, .02), .062, .30), 0);
        r.x = min(r.x, missionControlCan((p - float3(.10, 0, .02)).yxz, .055, .19));
        r.x = min(r.x, missionControlCan((p - float3(-.13, 0, .10)).zyx, .058, .20));
        r.x = min(r.x, missionControlCan(p - float3(.37, 0, .02), .038, .07));
        r.x = min(r.x, length(p - float3(-.13, 0, .33)) - .072);
        r.x = min(r.x, length(p - float3(.10, .20, .02)) - .058);
        // The long frame, with holes in it.
        float3 t = p - float3(0, .10, -.06); float frame = missionControlBox(t, float3(.98, .022, .022));
        float3 h = t; h.x = abs(fract(h.x * 16.) - .5) / 16.; frame = max(frame, -missionControlBox(h, float3(.022, .016, .1))); frame = max(frame, -missionControlBox(h, float3(.022, .1, .016)));
        if (frame < r.x) r = float2(frame, 2);
        // Four pairs of wings, turned to the sun.
        q = t; float sx = sign(q.x); q.x = abs(q.x); q.x = abs(q.x - .76) - .125; q.y = abs(q.y);
        q.yz = turn(.0) * q.yz; q.xz = turn(.42 * sx) * q.xz;
        float wing = missionControlBox(q - float3(0, .345, 0), float3(.082, .300, .0025)); wing = max(wing, -(abs(q.x) - .0035));
        if (wing < r.x) r = float2(wing, 1);
        float rod = max(length(q.xz) - .006, abs(q.y - .33) - .32); if (rod < r.x) r = float2(rod, 2);
        q = t; q.x = abs(q.x) - .27; q.z += .19; q.yz = turn(.5) * q.yz; float cool = missionControlBox(q, float3(.07, .003, .17)); if (cool < r.x) r = float2(cool, 3);
        return r;
    }
    float4 missionControlStation(float2 g, float2 at, float size, float spin, float3 sun, float day, float time) {
        float2 p = (g - at) / size; if (dot(p, p) > 1.5) return 0;
        float3 d = normalize(float3(p * .10, 1)), o = float3(p, -2.2);
        float a = spin; float2x2 A = turn(a), B = turn(.62), C = turn(-.30);
        o.xy = C * o.xy; d.xy = C * d.xy; float3 s = sun; s.xy = C * s.xy;
        o.yz = B * o.yz; d.yz = B * d.yz; s.yz = B * s.yz; o.xz = A * o.xz; d.xz = A * d.xz; s.xz = A * s.xz;
        float3 under = float3(0, -1, .35); under.xy = C * under.xy; under.yz = B * under.yz; under.xz = A * under.xz; under = normalize(under);
        float t = .8; float2 h = 1; int i = 0;
        float px = 1. / size, least = 1e3, tl = 0;
        for (; i < 72; i++) { h = missionControlHull(o + d * t); if (h.x < least) { least = h.x; tl = t; } if (h.x < px * .35) break; t += h.x * .92; if (t > 3.8) break; }
        float cover = h.x < px * .5 ? 1. : smoothstep(px * 1.6, 0., least); if (cover <= 0) return 0;
        if (h.x >= px * .5) t = tl;
        float3 q = o + d * t; float2 e = float2(.0016, 0); h = missionControlHull(q);
        float3 n = normalize(float3(missionControlHull(q + e.xyy).x - missionControlHull(q - e.xyy).x, missionControlHull(q + e.yxy).x - missionControlHull(q - e.yxy).x, missionControlHull(q + e.yyx).x - missionControlHull(q - e.yyx).x) + 1e-6);
        float3 c, base; float shine;
        if (h.y == 1) {
            float2 k = float2(q.x * 90., q.y * 90.); float2 f = abs(fract(k) - .5); float line = smoothstep(.40, .49, max(f.x, f.y)) * smoothstep(.9, .3, px * 90.);
            base = mix(float3(.10, .17, .46), float3(.95, .62, .24), .10 + .75 * line); shine = 2.2;
        } else if (h.y == 0) {
            float ring = smoothstep(.06, .0, abs(fract(q.x * 13.) - .5)) + smoothstep(.06, 0., abs(fract(q.z * 11.) - .5)); float patch = hash2(floor(q.xz * 26.) + floor(q.y * 20.));
            base = float3(.62, .63, .64) * (.72 + .35 * patch) * (1 - .5 * saturate(ring)); shine = .35;
        } else if (h.y == 2) { base = float3(.40, .39, .37); shine = .5; } else { base = float3(.74, .76, .78) * (.85 + .15 * step(.5, fract(q.z * 30.))); shine = .25; }
        float light = max(dot(n, s), 0.); if (h.y == 1) light = max(light, .55 * abs(dot(n, s)) + .22);
        // Does something stand in the light?
        if (light > 0 && h.y != 1) { float k = .03, near = 1; for (int j = 0; j < 14; j++) { float m = missionControlHull(q + n * .010 + s * k).x; near = min(near, m * 16. / k); if (m < .0010) { near = 0; break; } k += max(m, .012); if (k > .9) break; } light *= saturate(near + step(.9, k)); }
        float rim = pow(1 - abs(dot(n, d)), 3.), spec = pow(max(dot(reflect(d, n), s), 0.), h.y == 1 ? 26. : 60.) * shine;
        float3 warm = missionControlThrough(max(missionControlAir(9., sun.y + .3), 0.));
        c = base * (light * 1.5 + 0.) * day * float3(1., .95, .86) + day * spec * float3(1., .82, .55) * 1.6;
        c += base * float3(.10, .20, .38) * (.10 + .55 * day) * (.35 + .65 * max(dot(n, under), 0.)) + rim * float3(.20, .34, .55) * (.10 + .25 * day);
        // Windows with people behind them, and lamps that blink.
        if (h.y == 0) { float2 k = float2(q.x * 34., atan2(q.y, q.z) * 3.); float on = step(.90, hash2(floor(k))) * smoothstep(.30, .16, length(fract(k) - .5)); c += float3(1., .74, .40) * on * 1.4; }
        float blink = exp(-fract(time * .5) * 9.); c += (h.y == 2 ? 1. : 0.) * step(.955, abs(q.x)) * mix(float3(1., .1, .05), float3(.1, 1., .3), step(0., q.x)) * blink * 3.;
        return float4(c * cover, cover);
    }

    fragment float4 missionControlBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture3d<float> fog [[texture(0)]], texture2d<float> globe [[texture(1)]], texture2d<float> lights [[texture(2)]]) {
        float2 g = globalPoint(in, u); float turn1 = u.time.z / 7200 * 6.2831853;
        missionControlOrbit o = missionControlView(u, 3.15 + .35 * sin(turn1));
        // The sun stays under the edge and wanders along it, once in two hours.
        o.way = missionControlSun(.30 + .45 * sin(turn1), -.452 + .030 * cos(turn1 * 2.));
        missionControlPlace e = missionControlEarth(g, o, u.time.z, 7, 7.0, 1.9, 0, fog, globe, lights);
        float3 c = e.color;
        c = c / (1 + 2.0 * max(c.r, max(c.g, c.b)));
        if (e.ground < .5) c += missionControlStars(g, o, u.time.z) * .55;
        if (u.values.z == 1) c += missionControlLaunch(g, o, max(u.values.x, .012), -.10, .262, .75, .8, u.time.z, fog) * .42;
        // The middle of each screen is a little darker, where the windows are read.
        float2 v = in.at - .5; c *= .92 - .25 * dot(v, v);
        return float4(c, 1);
    }
    // 0: the plain below is dark. 1: full day.
    float4 missionControlAway(float2 g, constant World &u, float t, float shift, float3 stay, texture3d<float> fog, texture2d<float> globe, texture2d<float> lights) {
        missionControlOrbit o = missionControlView(u, t * .00165 + 2.95);
        o.mid.y += shift; o.roll += .035 * sin(t * .013); o.heading += .10 * sin(t * .0071); o.lat += .05 * sin(t * .0043);
        // The sun goes round in 480 s: long nights, quick days.
        float turn1 = t / 480. + .20, k = floor(turn1), f = turn1 - k; f = f - .115 * sin(f * 6.2831853 * 2.) * .55 - .07 * sin(f * 6.2831853);
        float a = f * 6.2831853, side = mix(-.62, .72, hash1(k + 3.)) , up = -.10 - .85 * cos(a);
        side += step(.5, f) * mix(1.6, -.9, hash1(k + 8.)) * 0. + .25 * sin(a);
        o.way = missionControlSun(side, up);
        float day = smoothstep(-.40, .05, up), power = mix(2.3, .95, smoothstep(-.36, .10, up)), night = mix(1.9, .10, smoothstep(-.36, -.10, up));
        missionControlPlace e = missionControlEarth(g, o, t, 14, power, night, 1., fog, globe, lights);
        float3 c = e.color, d = missionControlRay(g, o); c /= 1 + .42 * max(c.r, max(c.g, c.b));
        float sky = 1 - e.ground;
        if (sky > 0) {
            c += missionControlStars(g, o, t) * mix(1.7, .15, day);
            // The sun, through the air, with the marks that a lens makes.
            float m = acos(clamp(dot(d, o.way), -1., 1.)) * o.zoom, seen = 0; float3 eye = float3(0, 1 + o.high, 0);
            float b = dot(eye, o.way), close = sqrt(max(dot(eye, eye) - b * b, 0.)) - 1; seen = b > 0 ? 1. : smoothstep(-.0012, .0012, close);
            float3 tint = b > 0 ? float3(1) : exp(-(missionControlBlue + .02) * 34. * exp(-max(close, 0.) * 560.));
            c += tint * seen * (12. * smoothstep(17., 14., m) + 1.6 * exp(-m / 26.));
        }
        {
            float b = dot(float3(0, 1 + o.high, 0), o.way), close = sqrt(max((1 + o.high) * (1 + o.high) - b * b, 0.)) - 1, seen = b > 0 ? 1. : smoothstep(-.0012, .0012, close);
            if (seen > 0) {
                float2 v = g - missionControlSeen(o.way * 90., o).xy; float m = length(v), ang = atan2(v.y, v.x), low = smoothstep(.012, .0, close) * step(b, 0.);
                float3 tint = mix(float3(1., .93, .84), float3(1., .52, .20), low);
                float star = exp(-abs(sin(ang * 3. + .3)) * (10. + m * .05)) * exp(-m / 420.) + .5 * exp(-abs(sin(ang * 3. + .83)) * (16. + m * .08)) * exp(-m / 230.);
                c += tint * seen * (.55 * star + .30 * exp(-m / 190.) + .10 * exp(-m / 900.));
            }
        }
        // Aurora comes and goes.
        float polar = smoothstep(.35, .75, noise2(float2(t * .0065 + 4.4, 2.))) * night;
        if (polar > .01) c += missionControlAurora(g, o, t, polar, fog);
        // Now and then somebody starts from below.
        float go = fmod(t + 178., 210.), n = floor((t + 178.) / 210.);
        if (go < 95.) c += missionControlLaunch(g, o, min(go / 62., 1.25), mix(-.42, .34, hash1(n + 1.)), .235 + .05 * hash1(n + 5.), 1.7, smoothstep(95., 62., go), t, fog) * 1.1 * smoothstep(95., 74., go);
        // The station crosses all screens in front of it.
        float pass = fmod(t + 262., 300.), way = floor((t + 262.) / 300.);
        if (pass < 100.) {
            float dir = hash1(way + 2.) > .5 ? 1. : -1., x = (pass / 100. - .5) * dir, size = min(u.all.z * .115, 620.);
            size = max(size, 520.); float2 at = float2(u.all.x + u.all.z * .5 + x * (u.all.z + size * 2.6), o.mid.y - shift + u.all.w * (u.all.w > 1600 ? -.02 : .02) + 120 * sin(pass * .031));
            float lit = max(smoothstep(-.40, -.30, up), .10);
            float4 s = missionControlStation(g, at, size, .35 + pass * .006 * dir, normalize(float3(o.way.x, o.way.y + .55, -o.way.z * .55 - .25)), lit, t);
            c = c * (1 - s.a) + s.rgb;
        }
        float2 v = (g - u.frame.xy) / u.frame.zw - .5; c *= 1 - .22 * dot(v, v);
        return float4(c, e.ground);
    }
    // Lengths here are in screens of 1080 points. The rocket is `missionControlTall` high, and stands at x = 0.
    constant float missionControlTall = .80;
    struct missionControlBeat { float fire, lift, rise, sink, tilt, shake; };

    // The skin of a round thing. nx: how far to the side, y: how high on the rocket, 0 to 1. kind: 0 the middle, 1 a booster.
    float3 missionControlSkin(float nx, float y, float slope, int kind, float turn1, float fire, float flood, float3 back, float px, float3 q3, texture3d<float> fog) {
        float nz = sqrt(max(1 - nx * nx, 0.)), around = asin(clamp(nx, -1., 1.)) + turn1;
        float3 n = normalize(float3(nx, slope, nz));
        float grime = fog.sample(missionControlWrap, float3(around * .35, y * 1.3, .2 + float(kind) * .3), level(0)).b, streak = fog.sample(missionControlWrap, float3(around * 1.7, y * .55, .7), level(0)).a;
        float3 base = float3(.80, .80, .78) * (.84 + .28 * grime); float gloss = .35;
        #define missionControlLine(at, w) smoothstep(w + px, w * .5, abs(y - (at)))
        if (kind == 0) {
            bool ribs = (y > .565 && y < .635) || (y > .020 && y < .055);
            if (ribs) { base = float3(.055, .058, .064) * (.7 + .6 * smoothstep(-.4, .6, sin(around * 46.))); gloss = .7; }
            // The cold tank wears frost.
            float frost = smoothstep(.33, .345, y) * smoothstep(.560, .545, y); base = mix(base, float3(.90, .93, .96) * (.70 + .5 * streak), frost * .8); gloss *= 1 - .7 * frost;
            float up = smoothstep(.66, .668, y) * smoothstep(.785, .78, y); base = mix(base, float3(.88, .91, .94) * (.74 + .42 * streak), up * .7);
            if (y > .800 && y < .818) base = float3(.85, .30, .07);
            if (y > .818 && y < .823) base = float3(.05);
            // Squares for the cameras that measure how it turns.
            if (y > .10 && y < .145) { float s = step(0., sin(around * 4.)) * step(.1225, y) + step(sin(around * 4.), 0.) * step(y, .1225); base = mix(base, float3(.035), saturate(s)); }
            float seam = 0; for (int i = 1; i < 14; i++) seam += missionControlLine(float(i) * .0595 + .03, .0009); base *= 1 - .45 * saturate(seam);
            // The nose opens along this line.
            if (y > .823) { base *= 1 - .6 * smoothstep(.035, .010, abs(sin(around - .5))); base *= 1 - .3 * missionControlLine(.90, .001); }
            // A tunnel for wires.
            float tube = smoothstep(.10, .07, abs(around - .95)) * step(y, .80); base = mix(base, float3(.40, .42, .45), tube * .75);
            float hatch = step(abs(y - .60), .013) * step(abs(around + .45), .16); base = mix(base, float3(.30, .31, .33), hatch);
        } else {
            if (y < .035) { base = float3(.06); gloss = .6; }
            float black = step(.355, y) * step(y, .372); base = mix(base, float3(.03), black);
            base = mix(base, float3(.85, .30, .07), step(.340, y) * step(y, .352));
            float seam = 0; for (int i = 1; i < 7; i++) seam += missionControlLine(float(i) * .056, .0009); base *= 1 - .45 * saturate(seam);
        }
        // Xenon from the front left and from the right, and what burns below.
        float3 a = normalize(float3(-.62, -.12, .62)), b = normalize(float3(.88, -.10, .12));
        float3 cold = float3(.80, .90, 1.) * flood;
        float3 light = cold * (pow(max(dot(n, a), 0.), 1.) * .72 + pow(max(dot(n, b), 0.), 1.2) * .60 + .035);
        float deep = exp(-y * 1.6); light += float3(1.5, .72, .27) * fire * (.10 + .55 * deep) * (.30 + .9 * abs(nx) + max(-slope, 0.));
        light += back;
        float3 c = base * light;
        float s = pow(max(dot(n, normalize(a + float3(0, 0, 1))), 0.), 60.) * .55 + pow(max(dot(n, normalize(b + float3(0, 0, 1))), 0.), 40.) * .5;
        c += gloss * s * cold * .8 + pow(1 - nz, 4.) * (cold * .10 + back * .8 + fire * float3(1., .45, .14) * .22 * deep);
        return c;
    }
    float missionControlCore(float y) {
        if (y < .012) return .040; if (y < .79) return .0385;
        if (y < .823) return mix(.0385, .049, smoothstep(.79, .823, y)); if (y < .885) return .049;
        float k = saturate((y - .885) / .115); return .049 * sqrt(max(1 - pow(k, 1.85), 0.));
    }
    float missionControlSide(float y, float x) { if (y < .385) return .0235; float k = saturate((y - .385) / .085); return .0235 * sqrt(max(1 - pow(k, 1.7), 0.)); }
    // q: from the end of the engines, in heights of the rocket. apart: the boosters leave. two: only the upper part.
    float4 missionControlRocket(float2 q, float px, float fire, float flood, float3 back, float apart, bool two, texture3d<float> fog) {
        float4 r = 0; if (abs(q.x) > .16 + apart || q.y < -.05 - apart || q.y > 1.02) return r;
        for (int k = 0; k < 5; k++) {
            bool main = k == 2; if (!main && (two || apart > .9)) continue;
            float a = main ? 0. : (k == 0 ? 5.15 : k == 1 ? 3.58 : k == 3 ? .44 : 2.01), cx = main ? 0. : cos(a) * (.064 + apart * .5), y = q.y;
            float2 p = float2(q.x - cx, y); if (!main) { p.y += apart * apart * .9; p = turn(apart * 1.1 * sign(cx)) * p; y = p.y; }
            float low = main ? (two ? .60 : 0.) : .004, tip = main ? 1. : .47;
            float wide = main ? missionControlCore(y) : missionControlSide(y, 0), e = wide - abs(p.x);
            // Engines.
            float bell = two ? y - .60 : y; 
            if (bell < .0 && bell > -.030) {
                float s = -bell / .030; int many = main ? 3 : 1; 
                for (int j = 0; j < many; j++) { float ex = main ? (float(j) - 1) * .023 : 0., w = mix(.0045, main ? .0105 : .0125, sqrt(s)), z = (p.x - ex) / w; float m = smoothstep(px, -px, abs(p.x - ex) - w);
                    float3 c = float3(.13, .115, .10) * (.25 + 1.1 * pow(max(1 - abs(z + .35), 0.), 1.5)) * (flood + .1) + float3(1.6, .62, .18) * fire * s * .55; r = float4(c * m, m) + r * (1 - m); }
            }
            if (y < low || y > tip + px) continue;
            float m = smoothstep(-px, px, e) * smoothstep(low - px, low + px, y); if (m <= 0) continue;
            float slope = main ? (missionControlCore(y - .004) - missionControlCore(y + .004)) / .008 : (missionControlSide(y - .003, 0) - missionControlSide(y + .003, 0)) / .006;
            float3 c = missionControlSkin(clamp(p.x / max(wide, 1e-4), -1., 1.), y, min(slope, 3.), main ? 0 : 1, a, fire, flood, back, px, 0, fog);
            // The boosters keep the light from the middle.
            if (main && !two && y < .47) { float shade = 1; for (int j = 0; j < 2; j++) { float bx = (j == 0 ? .058 : -.027), d = abs(q.x - bx * (1 + 8 * apart)); shade *= 1 - .55 * smoothstep(.034, .020, d) * smoothstep(.47, .44, y); } c *= shade; }
            if (!main) { float hold = smoothstep(.006, .003, abs(y - .33)) + smoothstep(.006, .003, abs(y - .06)); c *= 1 - .4 * hold; }
            r = float4(c * m, m) + r * (1 - m);
        }
        return r;
    }
    // Fire. q: as above. high: 0 at sea, 1 where there is no air. Light only.
    float3 missionControlFire(float2 q, float time, float high, float wide, float px, texture3d<float> fog) {
        float s = -q.y - .012; if (s < 0) return 0;
        float3 c = 0; float sea = 1 - smoothstep(.0, .45, high);
        if (sea > 0) {
            float n1 = fog.sample(missionControlWrap, float3(q.x * 2.6, q.y * .9 + time * 2.9, time * .35), level(0)).b - .5, n2 = fog.sample(missionControlWrap, float3(q.x * 7.5, q.y * 2.6 + time * 6.5, time * .8), level(1)).r - .5;
            float grow = smoothstep(.02, 1.1, s), w = wide * (1 + 2.0 * grow) * (1 + high * 2.) , x = (q.x + (n1 * .10 + n2 * .05) * grow) / w;
            float tail = smoothstep(1.75, .55, s + n1 * .9), core = exp(-x * x * 3.2), edge = exp(-x * x * 1.05);
            // The gas is squeezed again and again: bright disks, weaker each time.
            float lane = .105, k = s / lane, disk = exp(-pow((fract(k) - .62) / .15, 2.)) * exp(-k * .30) * exp(-pow(q.x / (wide * .45), 2.));
            float cone = exp(-pow((abs(q.x) / wide - .75 * abs(fract(k + .38) - .5) * 2.) / .16, 2.)) * exp(-k * .38);
            c += (float3(2.6, 2.05, 1.30) * core * (1 - .32 * exp(-s * 14.)) + float3(1.8, .66, .13) * edge * (.55 + 1.3 * (n2 + .5) * grow)) * tail * sea;
            c += (float3(2.4, 2.1, 1.7) * disk * 1.3 + float3(1.2, .9, .6) * cone * .5) * sea;
        }
        if (high > .05) {
            // No air holds it together: it opens like a bell, bright at its skin.
            float w = wide * .8 + (high * high) * (.62 * sqrt(s) + .20 * s), x = q.x / w, ax = abs(x);
            float lines = fog.sample(missionControlWrap, float3(x * .9 + .1, s * .10 - time * .30, .3 + time * .01), level(0)).a, puff = fog.sample(missionControlWrap, float3(q.x * .22, s * .20 + time * .45, time * .03), level(0)).b;
            float body = exp(-pow(ax, 4.) * 1.5), skin = exp(-pow((ax - .93) / mix(.10, .20, saturate(s * .25)), 2.)), in1 = exp(-pow((ax - .45) / .10, 2.)) * exp(-s * 1.1);
            float fall = 1 / (1 + s * 1.5) * exp(-s * .16);
            float3 tone = mix(float3(1.25, .62, .30), float3(.42, .62, 1.05), smoothstep(.0, .9, s + ax * .4)); tone = mix(tone, float3(.36, .34, .85), smoothstep(1.2, 5., s));
            c += tone * (body * .55 + skin * .75 + in1 * .45) * fall * (.45 + 1.1 * lines) * (.55 + .9 * puff) * high * 1.15;
            c += float3(2.2, 1.7, 1.2) * exp(-pow(q.x / (wide * .55 + s * .10), 2.)) * exp(-s * 5.) * high;
        }
        return c;
    }
    // A mast or tower made of crossed bars.
    float missionControlLattice(float2 p, float w, float h, float cell, float px) {
        if (abs(p.x) > w + px * 2 || p.y < 0 || p.y > h) return 0;
        float bar = max(cell * .055, px * .8), d = abs(abs(p.x) - w + bar);
        float y = fract(p.y / cell) * cell, x = (p.x + w) / (2 * w) * cell;
        float cross1 = min(abs(x - y), abs(cell - x - y)) * .7071 * min(1., 2 * w / cell); d = min(d, min(cross1 * 1.3, min(y, cell - y)));
        return smoothstep(bar + px, bar - px * .3, d);
    }
    // Steam that rolls outwards. How thick it is at a point.
    float missionControlSteam(float3 p, float age, float far, thread float &body, texture3d<float> fog, float lod) {
        float r = length(p.xz * float2(1, 1.7)), front = 6.4 * (1 - exp(-age * .60)) * smoothstep(0., .22, age);
        float s = sign(p.x), reach = saturate((front - r) / (.35 + .25 * age));
        float near = mix(1., .34 - .26 * exp(-p.x * p.x * 14.), smoothstep(.20, -.25, p.z) * smoothstep(1.9, .5, abs(p.x)));
        float high = ((.14 + 1.05 * age) * (.17 + .83 * smoothstep(.12, 1.25, r)) * (1 - .30 * smoothstep(1.8, 5., r)) + .13) * reach * near;
        // Too high for steam: nothing to look up.
        body = (high * 1.34 - p.y) / (.09 + .20 * high) + .4; if (body < -.3) return 0;
        float3 q = p * .62 / (.72 + .42 * age) + float3(.13, -age * .10, .4 + age * .03);
        float n = fog.sample(missionControlWrap, q, level(lod)).r * .72 + .28 * fog.sample(missionControlWrap, q * 1.83 + float3(.3, -age * .05, .1), level(lod)).r; n = saturate(.5 + (n - .52) * 2.1);
        body = (high * (.42 + .92 * n) - p.y) / (.09 + .20 * high) - 4. * smoothstep(-.80, -1.15, p.z);
        float fine = fog.sample(missionControlWrap, q * 3.1 + float3(0, -age * .10, .2), level(lod)).g; body += (fine - .6) * .9; if (body < -.3) return 0;
        return saturate(body * 1.7 + (fine - .62) * 1.9);
    }

    // Very bright light keeps its color and its shape, instead of all turning white.
    float3 missionControlSoft(float3 c) { float m = max(c.r, max(c.g, c.b)); return m <= .6 ? c : c * (.6 + .62 * (1 - exp(-(m - .6) / 1.5))) / m; }
    // The place where it starts. p: from the foot of the rocket. t: seconds since the show began. sink: how far the camera has gone up with it.
    float4 missionControlPad(float2 p, float2 pixel, constant World &u, float t, missionControlBeat a, float clear, texture3d<float> fog, texture2d<float> globe) {
        float px = 1 / 1080.; float2 w = p + float2(0, a.sink); // on the ground
        float age = t - 2.86, hot = a.fire; float3 c = 0; float alpha = 1;
        float2 nozzle = float2(0, a.lift + .035);
        float haze = fog.sample(missionControlWrap, float3(w * .16 + float2(t * .006, 0), .3), level(0)).b;
        if (clear > 0) {
            // Night air over a coast, lit from below by the lamps.
            c = mix(float3(.020, .034, .060), float3(.0035, .0055, .013), smoothstep(-.1, 2.2, w.y)) * (.75 + .6 * haze);
            c += float3(.050, .072, .10) * exp(-max(w.y, 0.) * 1.5) * exp(-abs(w.x) * .42) * (.6 + .9 * haze);
            float2 sq = w * 1080. / 17.; float2 id = floor(sq); float st = step(.965, hash2(id)); c += st * float3(.7, .8, 1.) * exp(-pow(length(fract(sq) - .5 - (hash22(id) - .5) * .7) * 17., 2.)) * .55 * hash2(id + 4.) * smoothstep(.2, 1.2, w.y);
            // Beams of the big lamps.
            for (int i = 0; i < 6; i++) {
                float bx = (i < 3 ? -1. : 1.) * (.62 + .85 * float(i % 3)) + .13 * hash1(float(i) + 2.), lean = -bx * .20 + .10 * sin(float(i) * 2.); float2 b = w - float2(bx, .03); if (b.y < 0) continue;
                float along = length(b), off = b.x * cos(lean) - b.y * sin(lean); float wide = .010 + along * .055;
                c += float3(.55, .72, 1.) * exp(-off * off / (wide * wide)) * .16 / (1 + along * 1.7) * (.35 + 1.1 * haze) * exp(-along * .55);
            }
            // Water with all of it once more, and the far shore.
            float sea = -.055;
            if (w.y < sea) {
                float depth = (sea - w.y), wave = fog.sample(missionControlWrap, float3(w.x * 1.1, 1.6 / (depth + .06) + t * .10, t * .05), level(0)).a, wave2 = fog.sample(missionControlWrap, float3(w.x * 4., 5. / (depth + .05) + t * .3, t * .1), level(0)).a;
                float shine = smoothstep(.40, .78, wave * .6 + wave2 * .5);
                c = float3(.004, .007, .012) + float3(.030, .045, .066) * shine * exp(-abs(w.x) * .35) + float3(1.5, .62, .20) * hot * shine * exp(-pow(w.x / (.22 + depth * .9), 2.)) * .8;
                for (int i = 0; i < 6; i++) { float bx = (i < 3 ? -1. : 1.) * (.62 + .85 * float(i % 3)) + .13 * hash1(float(i) + 2.); c += float3(.65, .80, 1.) * exp(-pow((w.x - bx) / (.012 + depth * .10), 2.)) * shine * .6 * exp(-depth * 4.); }
            } else {
                float shore = .006 + .010 * fog.sample(missionControlWrap, float3(w.x * .8, .1, .1), level(0)).b * 1.2 + sea; if (w.y < shore) c = float3(.004, .005, .007) + float3(.5, .22, .08) * hot * .05;
                float2 l = float2(w.x * 60., 0); float who = hash1(floor(l.x)); c += step(.72, who) * exp(-pow(length(float2(fract(l.x) - .5, (w.y - shore + .002) * 60.)) * 6., 2.)) * mix(float3(1., .62, .28), float3(.7, .85, 1.), step(.93, who)) * .9;
            }
            // Three masts that catch lightning, and the tower with its arms.
            float3 lit = float3(.50, .60, .72) * .42 * exp(-max(w.y, 0.) * .30) + float3(1.3, .6, .2) * hot * .45 * exp(-length(w - nozzle) * 1.2);
            for (int i = 0; i < 4; i++) { float mx = i == 0 ? -.74 : i == 1 ? .66 : i == 2 ? -1.75 : 1.62; float2 m = w - float2(mx, -.05); float taper = .020 * (1 - m.y * .52); float l = missionControlLattice(float2(m.x, m.y), max(taper, .006), i < 2 ? 1.42 : 1.22, .048, px); c = mix(c, lit * (.55 + .5 * step(0., m.x)), l * .85);
                c += float3(1., .08, .03) * exp(-length(m - float2(0, i < 2 ? 1.43 : 1.23)) * 95.) * (.35 + .65 * smoothstep(-.2, .8, sin(t * 3.))) * 1.6; }
            float2 q = w - float2(-.215, -.045); 
            float back1 = missionControlLattice(q - float2(.014, .0), .046, 1.02, .062, px); c = mix(c, lit * .45, back1 * .8);
            float away = smoothstep(2.35, 3.25, t);
            for (int i = 0; i < 4; i++) { float ay = .30 + .185 * float(i), end = mix(.112, -.02, away); float2 b = w - float2(-.17, ay + .035 * away); float l = b.x > 0 && b.x < end ? smoothstep(px * 1.2, 0., abs(abs(b.y) - .0085) - .0014) + smoothstep(px, 0., abs(fract((b.x + b.y * 1.2) * 48.) - .5) / 48. - .0006) * step(abs(b.y), .0085) : 0.; c = mix(c, lit * 1.25, saturate(l)); }
            float front1 = missionControlLattice(q, .046, 1.02, .062, px); c = mix(c, lit * (1.0 + .7 * smoothstep(-.046, .046, q.x)), front1);
            float2 k = float2(q.x / .046, q.y / .062); if (abs(k.x) < 1.3 && q.y > .04 && q.y < 1.03) { float lamp = exp(-pow(length(float2(abs(q.x) - .038, (fract(k.y * .5) - .5) * .124)) * 420., 2.)); c += float3(1., .93, .80) * lamp * 1.5; }
            for (int i = 0; i < 6; i++) { float bx = (i < 3 ? -1. : 1.) * (.62 + .85 * float(i % 3)) + .13 * hash1(float(i) + 2.); float l = length(w - float2(bx, .03)); c += float3(.75, .88, 1.) * (2.6 * exp(-l * l * 26000.) + .30 * exp(-l * 34.) + .05 * exp(-l * 7.)); }
            // The table it stands on.
            float table = step(abs(w.x + .03), .30) * step(w.y, .030) * step(-.05, w.y); c = mix(c, float3(.050, .055, .062) * (.4 + 1.2 * smoothstep(-.05, .03, w.y)) * (.6 + .6 * step(.12, fract(w.x * 22.))) + float3(1.2, .5, .15) * hot * .2, table);
        }
        // The rocket. Then the fire goes over it.
        float2 q = (p - float2(0, a.rise + .035)) / missionControlTall; q = turn(a.tilt) * q;
        float4 r = missionControlRocket(q, px / missionControlTall, hot, mix(1., .25, saturate(a.lift * .8)), 0, 0, false, fog);
        // Light in the air around the fire.
        float2 f = p - float2(0, a.rise - .10); float d = length(f * float2(1., .72));
        float3 glow = hot * (float3(1.3, .62, .24) * .22 / (.05 + d * d * 3.) + float3(.9, .36, .12) * .05 / (.12 + d));
        c += glow * (.5 + .7 * haze) * .45 * smoothstep(-.6, .3, clear + .0);
        c = c * (1 - r.a) + r.rgb;
        float3 burn = hot > 0 ? missionControlFire(q, t, 0, .052, px, fog) * min(hot, 1.) : float3(0);
        // Before the start, cold gas flows down along the tank.
        float vent = clear * smoothstep(3.6, 2.6, t);
        if (vent > 0 && abs(q.x) < .5 && q.y > -.1 && q.y < 1.) { float2 k = q - float2(.045, .55); float n = fog.sample(missionControlWrap, float3(k.x * 1.6 - t * .16, k.y * 1.1 + t * .11, t * .05), level(0)).r, down = -k.y + .02, wd = .02 + .20 * smoothstep(0., .5, down);
            float m = smoothstep(0., .05, down) * smoothstep(.56, .1, down) * exp(-pow((k.x - .10 * down - .02) / wd, 2.)) * smoothstep(.42, .85, n + .12); c = mix(c, float3(.55, .62, .70) * .75, m * vent * .8); }
        // Steam, really in depth, with the rocket in its middle.
        if (age > 0) {
            const int N = 52; float open = 0; int fresh = 0; float seen = 1, z0 = -1.15, z1 = 1.0, dz = (z1 - z0) / N, j = .125 + dot(fmod(floor(pixel), 2.), float2(.5, .25)); float3 sum = 0; bool put = false;
            float3 fire1 = float3(0, max(nozzle.y - .16, .02), 0); float strong = hot * (1.0 + .10 * sin(t * 61.) + .07 * sin(t * 37.)), top = (.35 + 1.4 * age) * 1.8 + .5;
            if (w.y < top) for (int i = 0; i < N; i++) {
                float z = z0 + dz * (float(i) + j); if (!put && z > 0) { sum += seen * burn; put = true; }
                float3 s = float3(w.x, w.y + .03 + z * .20, z); float body, m = missionControlSteam(s, age, 0, body, fog, 0); if (m <= .004) { fresh = 0; continue; }
                float3 to = fire1 - s; to.z *= .55; to.y = min(max(s.y, .0), fire1.y) - s.y; float dd = dot(to, to), l = sqrt(dd);
                // The light is looked up at every second step: it changes slowly.
                if (fresh++ % 2 == 0) { float dummy, m2 = missionControlSteam(s + to / max(l, .01) * .075, age, 0, dummy, fog, 0); open = exp(-m2 * 1.1) * saturate(.62 + (body - dummy) * .85); }
                // Blue is lost first on the way through.
                float3 L = strong * 2.5 / (dd * .80 + .16) * exp(-l * float3(.26, .58, .98)) * float3(1.20, .84, .56) * (.07 + .93 * open);
                float3 sky = float3(.050, .066, .092) * (.25 + .75 * exp(-1.8 * saturate(body * 1.7 - 1.3))) * (1. + .5 * exp(-abs(s.x)));
                L /= 1 + .36 * max(L.r, L.g); float take = 1 - exp(-m * dz * 15.); if (put) take *= 1 - r.a;
                sum += seen * take * (L + sky); seen *= 1 - take; if (seen < .02) { seen = 0; break; }
            }
            if (!put) sum += seen * burn;
            // The steps start at a different depth in each pixel. The mean of four pixels takes the grain away.
            float2 odd = .5 - fmod(floor(pixel), 2.); float4 all = float4(sum, seen); all += dfdx(all) * odd.x; all += dfdy(all) * odd.y; sum = max(all.rgb, 0.); seen = saturate(all.a);
            c = c * seen + sum; alpha = clear > 0 ? 1. : max(r.a * seen, 1 - seen);
        } else { c += burn; alpha = clear > 0 ? 1. : r.a; }
        return float4(missionControlSoft(c), alpha);
    }
    float missionControlLift(float t) { float x = max(t - 3.5, 0.); return .17 * x * x + .21 * x * x * x; }
    missionControlBeat missionControlTime(float t, float room) {
        missionControlBeat a; float x = t - 2.9;
        a.fire = x < 0 ? .25 * exp(-pow((x + .06) * 26., 2.)) : smoothstep(0., .16, x) * (1 + 1.6 * exp(-x * 5.));
        a.lift = missionControlLift(t); a.rise = room * tanh(a.lift / room); a.sink = a.lift - a.rise; a.tilt = 0;
        a.shake = x < 0 ? 0. : 15. * exp(-x * .9) + 5. * smoothstep(5.9, 4., t);
        return a;
    }
    // How far the rocket may go up on the screens before the camera follows it, and where its foot is.
    float missionControlRoom(constant World &u) { return max((u.all.y + u.all.w - (u.origin.y - 400)) / 1080. - 1.02, .14); }
    float2 missionControlFoot(constant World &u) { return float2(u.origin.x, u.origin.y - 400); }
    float2 missionControlShake(float t, float much) { return much * float2(noise2(float2(t * 23., 1.)) + .5 * noise2(float2(t * 51., 5.)) - .75, noise2(float2(t * 21., 9.)) + .5 * noise2(float2(t * 47., 3.)) - .75) * 1.5; }
    // Turning lamps in two corners of each screen, in air that is not clean. l: from the middle, in screen heights.
    float3 missionControlSiren(float2 l, float wide, float t, float haze) {
        float3 c = 0;
        for (int i = 0; i < 2; i++) {
            float s = i == 0 ? -1. : 1.; float2 v = l - float2(s * (wide * .5 - .045), .455); float r = length(v), a = t * 5.2 * s + float(i) * 1.1, across = cos(a), facing = sin(a);
            float2 way = normalize(float2(across, -.42 - .12 * facing)); float along = dot(v, way), off = dot(v, float2(-way.y, way.x)), w = .022 + max(along, 0.) * .19;
            c += exp(-off * off / (w * w)) * smoothstep(0., .05, along) * exp(-along * .95) * (.25 + .75 * abs(across)) * (.35 + 1.1 * haze) * .62;
            c += pow(max(facing, 0.), 10.) * (.60 * exp(-r * 3.2) + .16) + .055 / (r * r * 60. + .06) * (.4 + .6 * abs(facing));
        }
        return c * float3(1., .085, .035);
    }
    // The words on the sheet: 3, 2, 1 above, "GO" and "NO GO" below. at: 0 to 1 in a cell.
    float missionControlWord(texture2d<float> words, float2 at, int k) {
        if (any(at < 0) || any(at > 1)) return 0;
        float2 p = k < 3 ? float2((at.x + k) / 3., .42 + .58 * at.y) : float2((at.x + (k - 3)) / 2., .40 * at.y);
        return sheet(words, p).a;
    }
    float3 missionControlDigit(float2 l, float t, bool home, float wide, texture2d<float> words) {
        int k = t < .5 ? -1 : t < 1.3 ? 0 : t < 2.1 ? 1 : t < 2.95 ? 2 : -1; if (k < 0) return 0;
        float x = t - (k == 0 ? .5 : k == 1 ? 1.3 : 2.1), size = (home ? .46 : .78) * (1 + .55 * exp(-x * 13.)) * (1 + x * .035), show = smoothstep(0., .035, x) * smoothstep(.82, .60, x);
        float2 cell = float2(1.0159, 1.) * size, m = home ? float2(min(wide * .30, .50), .02) : float2(0), q = (l - m) / cell + .5;
        float face = missionControlWord(words, q, k), rays = 0;
        // Light that streams out of it through the haze.
        for (int i = 1; i < 60; i++) rays += missionControlWord(words, (q - .5) / (1 + float(i) * .016) + .5, k) * exp(-float(i) * .048) * .27;
        float2 e = float2(.006, 0); float edge = saturate(face * 4 - missionControlWord(words, q + e.xy, k) - missionControlWord(words, q - e.xy, k) - missionControlWord(words, q + e.yx, k) - missionControlWord(words, q - e.yx, k));
        float lines = .82 + .18 * sin(l.y * 1080. * 1.05);
        float3 c = float3(1.5, .36, .10) * face * (.50 + .55 * q.y) * lines + float3(1.6, 1.1, .7) * edge * .8 + float3(1., .16, .05) * rays * .115 * (1 + 2.2 * exp(-x * 9.));
        return c * show + float3(1., .20, .07) * exp(-x * 13.) * step(0., x) * .20;
    }
    // The same picture as behind the windows, but the planet can stand lower, and brighter.
    float3 missionControlQuiet(float2 g, constant World &u, float drop, float bright, texture3d<float> fog, texture2d<float> globe, texture2d<float> lights) {
        float turn1 = u.time.z / 7200 * 6.2831853; missionControlOrbit o = missionControlView(u, 3.15 + .35 * sin(turn1)); o.mid.y -= drop; o.way = missionControlSun(.30 + .45 * sin(turn1), -.452 + .030 * cos(turn1 * 2.) + .05 * bright);
        missionControlPlace e = missionControlEarth(g, o, u.time.z, 9, 7. - 2. * bright, 1.9, 0, fog, globe, lights);
        float3 c = e.color; c = c / (1 + mix(2., .5, bright) * max(c.r, max(c.g, c.b)));
        if (e.ground < .5) c += missionControlStars(g, o, u.time.z) * mix(.55, 1.4, bright);
        return c;
    }
    float4 missionControlEnter(float2 g, float2 l, float2 pixel, constant World &u, float t, texture2d<float> words, texture3d<float> fog, texture2d<float> globe, texture2d<float> lights) {
        float room = missionControlRoom(u), wide = u.frame.z / u.frame.w; missionControlBeat a = missionControlTime(t, room); float2 jolt = missionControlShake(t, a.shake);
        bool home = all(abs(u.origin.xy - u.frame.xy - u.frame.zw * .5) < u.frame.zw * .5);
        float3 c = 0; float2 p = (g + jolt - missionControlFoot(u)) / 1080.;
        float swap = smoothstep(5.72, 5.95, t);
        if (t < 5.95) {
            c = missionControlPad(p, pixel, u, t, a, 1, fog, globe).rgb;
            // First only the lamps, then somebody turns on the light.
            float on = t < .35 ? 0. : t < .47 ? .5 : t < .55 ? .15 : 1.; c *= mix(.10, 1., on) * (1 - .35 * smoothstep(2.95, 2.4, t));
            float alarm = smoothstep(0., .25, t) * smoothstep(3.3, 2.85, t);
            if (alarm > 0) { float haze = fog.sample(missionControlWrap, float3(l * .55 + float2(t * .05, 0), .6), level(0)).b; c += missionControlSiren(l + jolt / 1080., wide, t, haze) * alarm; c += missionControlDigit(l + jolt / 1080., t, home, wide, words); }
            // The camera is not ready for so much light.
            float x = t - 2.93; if (x > 0) { float r = length(p - float2(0, .1)); c *= 1 + 1.4 * exp(-x * 4.5); c += float3(1.5, .92, .42) * exp(-x * 7.) * (.10 + 1.0 / (1 + r * r * 5.)); c = missionControlSoft(c); }
        }
        if (t > 5.72) {
            float x = t - 5.8, pull = smoothstep(0., 2.0, x), calm = smoothstep(7.8, 9.0, t);
            float3 h = missionControlQuiet(g, u, 1500 * pow(1 - smoothstep(5.7, 8.7, t), 1.6), 1 - smoothstep(7.9, 9.2, t), fog, globe, lights);
            // The rocket, small and far, on its way to the side.
            float size = .55 * exp(-x * .62) * exp(-pow(max(x - 2., 0.), 2.) * 1.1), tilt = .10 + .62 * smoothstep(0., 2.6, x);
            float2 at = float2(.02 + .16 * x + .30 * pow(max(x - 1.9, 0.), 2.), room + .30 + .17 * smoothstep(0., 2.2, x) + .05 * max(x - 1.9, 0.));
            float2 q = turn(tilt) * ((g + jolt * .6 - missionControlFoot(u)) / 1080. - at) / size + float2(0, .5);
            float cut = 1 - smoothstep(7.66, 7.72, t), rest = exp(-max(t - 7.68, 0.) * 2.6), apart = max(t - 7.08, 0.), gap = max(t - 7.98, 0.) * .8;
            gap = gap * gap * 2. + gap * .15;
            float flick = 1 + .06 * sin(t * 71.) + .05 * sin(t * 43.);
            float3 burn = missionControlFire(q * float2(1, 1), t, 1, .050, 1 / (1080. * size), fog) * (cut * flick + (1 - cut) * rest * .35);
            // Boosters go: a short white breath of gas.
            if (apart > 0) { float2 k = q - float2(0, .25 - apart * .3); burn += float3(.7, .82, 1.) * exp(-dot(k, k) / (.004 + apart * apart * 1.3)) * exp(-apart * 4.5) * 1.2; }
            if (gap > 0) { float2 k = q - float2(0, .60 + gap * .5); burn += float3(.7, .82, 1.) * exp(-dot(k * float2(.6, 1.6), k) / (.002 + gap * .3)) * exp(-(t - 7.98) * 4.) * 1.1; }
            float4 r = 0; float3 sunny = float3(.9, .72, .55) * .55;
            bool upper = gap > 0 && q.y > .585;
            float2 k = upper ? q - float2(0, gap) : q; float px = 1 / (1080. * size);
            if (gap > 0) r = q.y < .60 ? missionControlRocket(q, px, 0, .30, sunny, apart * .8, false, fog) : k.y > .565 ? missionControlRocket(k, px, 0, .30, sunny, 2, true, fog) : float4(0);
            else r = missionControlRocket(q, px, cut * .6, .30, sunny, apart * .8, false, fog);
            if (gap > 0) burn += missionControlFire((k - float2(0, .6)), t, 1, .02, px, fog) * smoothstep(8.25, 8.45, t) * .5;
            float gone = 1 - smoothstep(8.6, 9.1, t); r *= gone; burn *= gone;
            float hold = 1 - .5 * saturate(max(burn.r, burn.b)); h = h * hold * (1 - r.a) + burn * (1 - .6 * r.a) + r.rgb;
            c = mix(c, h, swap);
        }
        // Through the clouds.
        float veil = smoothstep(5.12, 5.62, t) * smoothstep(6.42, 5.86, t);
        if (veil > 0) {
            float x = t - 5.1; float2 q = p - float2(0, a.rise + .1); float run = x * x * 1.5 + x * .9; float cover = 0; float3 mist = 0;
            for (int i = 0; i < 4; i++) {
                float k = 1 + float(i) * .55; float2 s = q * .36 * k + float2(float(i) * .37, run * k * .8); float n = fog.sample(missionControlWrap, float3(s, .13 + float(i) * .22), level(0)).r, f = fog.sample(missionControlWrap, float3(s * 2.9, .4), level(0)).a;
                float m = smoothstep(1.02 - veil * 1.15, 1.30 - veil * .98, n + (f - .5) * .12), lift1 = fog.sample(missionControlWrap, float3(s + float2(.012, -.034) * k, .13 + float(i) * .22), level(1)).r;
                float3 L = float3(1.7, .92, .46) * (.55 / (.30 + dot(q, q) * 1.1)) * .78 * exp(-length(q) * float3(.12, .30, .52)) * saturate(.72 + (n - lift1) * 2.0) + float3(.075, .095, .14) * (.6 + n);
                mist = mist * (1 - m) + L * m * (.80 + .35 * f); cover = cover * (1 - m) + m;
            }
            c = c * (1 - cover) + mist;
        }
        c *= smoothstep(0., .12, t);
        float far = length(g - missionControlFoot(u)) / u.origin.z, open = smoothstep(8.75 + .45 * far, 9.25 + .45 * far, t), cover = smoothstep(0., .16, t) * (1 - open);
        return float4(c * cover, cover);
    }
    float4 missionControlPuff(float2 p, float2 way, float age, float size, float seed, texture3d<float> fog) {
        // A short burst of cold gas along `way`.
        float along = dot(p, way), off = dot(p, float2(-way.y, way.x)), run = size * (1 - exp(-age * 7.)); if (along < -.05 * size || along > run * 1.4 + 4) return 0;
        float w = 5 + along * .42, n = fog.sample(missionControlWrap, float3(p / size * .55 - way * age * 1.1, seed + age * .3), level(0)).r;
        float m = exp(-off * off / (w * w)) * smoothstep(run * 1.35, run * .3, along) * smoothstep(-4., 6., along) * exp(-age * 3.6) * smoothstep(.30, .78, n + .12 + .25 * exp(-age * 8.));
        return float4(float3(.74, .85, .98) * m, m * .85);
    }
    fragment float4 missionControlShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture3d<float> fog [[texture(1)]], texture2d<float> globe [[texture(2)]], texture2d<float> lights [[texture(3)]]) {
        float2 g = globalPoint(in, u), l = centered(in, u); float t = u.time.x, wide = u.frame.z / u.frame.w; int kind = u.kind.x;
        bool home = all(abs(u.origin.xy - u.frame.xy - u.frame.zw * .5) < u.frame.zw * .5);
        if (kind == enter) return t > 9.72 ? float4(0) : missionControlEnter(g, l, in.position.xy, u, t, words, fog, globe, lights);
        if (kind == away || kind == wake) {
            // The planet rises over the desktop. On coming back it sinks again, with the sun behind it.
            bool isBack = kind == wake; float x = isBack ? t : 0; if (isBack && t > 3.) return 0;
            float s = saturate(t / 2.35), shift = isBack ? -u.all.w * 1.35 * pow(saturate((t - .25) / 2.4), 2.2) : -u.all.w * 1.25 * pow(1 - s, 3.);
            float4 c = missionControlAway(g, u, isBack ? 480. * 1.655 + t * 6. : t, shift, 0, fog, globe, lights);
            float cover = isBack ? 1 - smoothstep(.35, 1.7, t) : smoothstep(.15, 2.2, t); cover = max(cover, c.a * (isBack ? 1 - smoothstep(1.9, 2.8, t) : 1.));
            float3 k = c.rgb * max(cover, .0); if (isBack) { k = max(c.rgb, 0.) * max(cover, .55 * (1 - smoothstep(.8, 2.7, t))); k += float3(.80, .90, 1.) * exp(-t * 9.) * .7; cover = max(cover, exp(-t * 6.)); }
            return float4(k, cover);
        }
        if (kind == act) {
            if (t > 4.95) return 0;
            float when = 2.86 + t * 1.12; missionControlBeat a = missionControlTime(when, 1e4); a.sink = 0; float out1 = 1 - smoothstep(2.6, 4.9, t); float2 jolt = missionControlShake(t, a.shake * .8);
            float2 p = (g + jolt - missionControlFoot(u)) / 1080. + float2(0, .10); float4 c = missionControlPad(p, in.position.xy, u, when, a, 0, fog, globe);
            return float4(c.rgb * out1, c.a * out1 * .94);
        }
        float3 c = 0; float cover = 0;
        if (kind == ping) {
            float2 from = u.from.xy, to = u.origin.xy, half_ = max(u.from.zw, float2(60)), way = to - from; float far = max(length(way), 1.), fly = .30, x = t - fly;
            if (t < 1.5 && far > 40) {
                float s = 1 - pow(1 - saturate(t / fly), 2.), f = clamp(dot(g - from, way) / (far * far), 0., s), hill = sin(f * 3.14159) * min(far * .10, 130.); float2 on = from + way * f + float2(0, hill);
                float d = length(g - on), age = t - fly * (1 - sqrt(1 - min(f, .999))), n = fog.sample(missionControlWrap, float3(g / 420., t * .2), level(0)).b - .5, w = 3 + 26 * max(age, 0.);
                float m = exp(-pow((d + n * w * 2.) / w, 2.)) * exp(-max(age, 0.) * 3.2) * step(.001, f); c += float3(.50, .68, 1.) * m * .5; cover = max(cover, m * .22);
                float2 tip = from + way * s + float2(0, sin(s * 3.14159) * min(far * .10, 130.)); float r = length(g - tip); c += float3(1., .74, .42) * (1.8 * exp(-r * r / 40.) + .5 * exp(-r / 26.)) * smoothstep(fly + .12, fly - .02, t);
            }
            if (x > 0) {
                // Small jets at its corners stop it.
                float4 all1 = 0;
                for (int i = 0; i < 4; i++) { float2 s = float2(i % 2 == 0 ? -1. : 1., i < 2 ? -1. : 1.), k = g - to - s * (half_ - float2(16, 0)); 
                    all1 = over(missionControlPuff(k, float2(0, s.y), x - .02 * float(i), 150, float(i) * .21, fog), all1); all1 = over(missionControlPuff(g - to - s * (half_ - float2(0, 22)), float2(s.x, 0), x - .05, 120, .5 + float(i) * .11, fog), all1); }
                c = c * (1 - all1.a) + all1.rgb; cover = max(cover, all1.a);
                float e = toBox(g - to, half_, 12), run = length(max(abs(g - to) - half_ + 90, 0.)) ; c += float3(.62, .82, 1.) * (exp(-abs(e) / 1.6) * exp(-x * 4.) + .16 * exp(-abs(e) / 16.) * exp(-x * 6.)) * (.35 + .65 * step(20., run));
            }
            float out1 = smoothstep(1.58, 1.2, t); return float4(c * out1, cover * out1);
        }
        if (kind == done) {
            // A small start of its own, that ends with a green light.
            float2 a = u.origin.xy + float2(-430, -560), b = u.origin.xy + float2(-190, 60), e = u.origin.xy + float2(160, 215); float s = pow(saturate(t / .95), 1.35), best = 1e5, at = 0; float2 was = a;
            for (int i = 1; i <= 14; i++) { float k = s * float(i) / 14.; float2 now = mix(mix(a, b, k), mix(b, e, k), k), v = now - was; float f = clamp(dot(g - was, v) / max(dot(v, v), 1e-3), 0., 1.), d = length(g - was - v * f); if (d < best) { best = d; at = s * (float(i) - 1 + f) / 14.; } was = now; }
            float age = max(t - .95 * pow(max(at, 1e-3), .74), 0.), n = fog.sample(missionControlWrap, float3(g / 340. + float2(0, t * .05), .4), level(0)).b - .5, w = 2.2 + 15 * age * (.6 + at);
            float m = exp(-pow((best + n * w * 1.8) / w, 2.)) * exp(-age * 1.7) * smoothstep(0., .04, s); c += mix(float3(1., .56, .25), float3(.42, .85, .80), smoothstep(.3, 1., at)) * m * .75; cover = m * .30;
            float2 v = g - was; float r = length(v), x = t - .95; c += float3(1., .86, .62) * (3. * exp(-r * r / 30.) + .4 * exp(-r / 34.)) * smoothstep(1.02, .9, t);
            if (x > 0) {
                float ring = 40 + 330 * (1 - exp(-x * 2.6)), z = r / ring, lines = fog.sample(missionControlWrap, float3(atan2(v.y, v.x) * .9, .2 + x * .12, r / 900.), level(0)).a;
                float shell = (exp(-pow((z - .93) / .09, 2.)) + .30 * exp(-z * z * 1.3)) * (.25 + 1.4 * lines * lines) * exp(-x * 2.1); c += float3(.18, 1., .52) * shell * .75 + float3(.7, 1., .8) * exp(-r / (30 + 60 * x)) * exp(-x * 6.) * 1.6; cover = max(cover, shell * .12);
                float2 q = (g - u.origin.xy - float2(160, 60)) / float2(620, 279) + .5; float word = missionControlWord(words, q, 3), show = smoothstep(.05, .2, x) * smoothstep(2.45, 1.7, x), halo = 0; for (int i = 1; i < 9; i++) halo += missionControlWord(words, (q - .5) / (1 + float(i) * .05) + .5, 3) * exp(-float(i) * .3);
                c = mix(c, float3(.02, .06, .04), 0) + (float3(.42, 1.15, .66) * word + float3(.10, .8, .36) * halo * .06) * show; cover = max(cover, max(word, saturate(halo * .16)) * .75 * show);
            }
            float out1 = smoothstep(3.45, 2.9, t); return float4(c * out1, cover * out1);
        }
        if (kind == alert) {
            float show = smoothstep(0., .10, t) * smoothstep(3.4, 2.5, t), haze = fog.sample(missionControlWrap, float3(l * .55 + float2(t * .05, 0), .6), level(0)).b;
            c = missionControlSiren(l, wide, t * 1.15 + 1.2, haze) * .72 * show; float2 e = .5 - abs(in.at - .5); float edge = exp(-min(e.x * wide, e.y) * 15.); c += float3(1., .07, .03) * edge * (.18 + .35 * pow(max(sin(t * 5.98), 0.), 3.)) * show; cover = max(edge * .25, .13) * show;
            if (home) {
                float2 q = (l - float2(0, .0)) / float2(.92, .207 * 1.0) + .5; q = (l) / float2(.82, .369) + .5; float x = t < .12 ? 0. : 1., word = missionControlWord(words, q, 4), halo = 0; for (int i = 1; i < 11; i++) halo += missionControlWord(words, (q - .5) / (1 + float(i) * .05) + .5, 4) * exp(-float(i) * .25);
                float jump = .78 + .22 * step(.2, fract(t * 1.9)); c += (float3(1.5, .20, .10) * word * jump + float3(1., .06, .03) * halo * .07) * show * x; cover = max(cover, max(word * .8, saturate(halo * .15) * .7) * show * x);
            }
            return float4(c, cover);
        }
        if (kind == cut) {
            // Black comes from above and below, and the last thing is the edge of the air.
            float x = saturate(t / .30), y = abs(l.y + .16 * l.x * l.x * .4 - .02), gap = .62 * pow(1 - x, 1.7); cover = max(smoothstep(gap - .10 * (1 - x) - .001, gap + .002, y), smoothstep(.7, 1., x));
            c = float3(.35, .62, 1.) * exp(-abs(y - gap * .9) * mix(60., 240., x)) * smoothstep(0., .25, x) * smoothstep(1., .72, x) * 1.3; return float4(c, cover);
        }
        return 0;
    }

    vertex Dust missionControlDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float n = float(iid % 4096), m = float(iid / 4096); float4 r = float4(hash2(float2(n, m + 1)), hash2(float2(n, m + 11)), hash2(float2(n, m + 23)), hash2(float2(n, m + 37))); float r5 = hash2(float2(n, m + 51));
        float t = u.time.x; int kind = u.kind.x; float2 at = float2(-999), way = float2(1, 0), size = 1; float4 color = 0;
        bool isBack = u.kind.y == 1;
        if (isBack || kind == away) {
            // The AIs as satellites over the edge of the Earth.
            int k = int(iid / 2); if (k < min(u.count.y / 2, 12) && (isBack || t > 2.6)) {
                float4 a = marks[k * 2], b = marks[k * 2 + 1]; float loops = 5. + floor(b.x * 6.), side = (fract(b.x * 7.31 + float(k) * .381 + u.time.z / 7200. * loops) - .5) * 1.75;
                missionControlOrbit o = missionControlView(u, 0); if (!isBack) o.roll += .035 * sin(t * .013);
                float3 p = float3(sin(.354) * sin(side), cos(.354), sin(.354) * cos(side)) * (1.021 + .040 * fract(b.x * 3.7)); at = missionControlSeen(p, o).xy - u.frame.xy;
                float beat = a.x < .5 ? .72 + .28 * sin(u.time.z * .8 + b.x * 40.) : a.x == 2 ? .45 + .55 * smoothstep(-.3, .3, sin(u.time.z * 1.6)) : .9;
                bool halo = iid % 2 == 1; size = halo ? float2(11) : float2(2.6); color = float4(missionControlTint(a.x) * beat * (halo ? .16 : 1.3) * (isBack ? .62 : 1.2), 1);
            }
        } else if (kind == enter || kind == act) {
            float when = kind == act ? 2.86 + t * 1.12 : t; missionControlBeat a = missionControlTime(when, kind == act ? 1e4 : missionControlRoom(u)); if (kind == act) a.sink = 0; float2 foot = missionControlFoot(u) - u.frame.xy - missionControlShake(t, a.shake) - (kind == act ? float2(0, 108) : float2(0));
            if (iid < 5000) {
                // Ice that the shaking tears off the tanks.
                float born = 2.92 + 2.3 * r.x * r.x, x = when - born; if (x > 0 && x < 1.6 && when < 5.7) {
                    float side = r.y * 2 - 1, y = (r.z < .6 ? .33 + .23 * r.z / .6 : .66 + .13 * (r.z - .6) / .4) * missionControlTall + .035, up = missionControlLift(born), v = (missionControlLift(born + .02) - up) * 50.;
                    float2 p = float2(side * .034 + side * (.03 + .16 * r.w) * x, y + up + v * x - 1.25 * x * x); float2 mv = float2(side * (.03 + .16 * r.w), v - 2.5 * x); p.y -= a.sink; at = foot + p * 1080; way = mv; size = float2(1. + 2.6 * r5 * r5 + length(mv) * 1.6, .8 + 1.5 * r5 * r5);
                    float below = (a.rise - p.y); float3 lamp = float3(.75, .88, 1.) * .55 + a.fire * float3(1.5, .75, .3) * exp(-abs(below) * 2.); color = float4(lamp * (.35 + .9 * r.w) * (.5 + .5 * sin(x * (20. + 40. * r5) + r.z * 9.)) * smoothstep(1.6, 1., x), step(0., p.y + a.sink));
                }
            } else if (iid < 11000) {
                // Sparks from below.
                float born = 2.88 + 2.0 * r.x * r.x, x = when - born, life = .5 + 1.3 * r5; if (x > 0 && x < life && when < 5.7) {
                    float ang = (r.y * 2 - 1) * 1.45, fast = (.5 + 3.4 * r.z * r.z); float2 v = float2(sin(ang), cos(ang) * .62) * fast, p = float2((r.w - .5) * .12, min(missionControlLift(born), 1.2) * r.w) + v * (1 - exp(-x * 1.5)) / 1.5 - float2(0, .42 * x * x); float2 mv = v * exp(-x * 1.5) - float2(0, .84 * x);
                    p.y -= a.sink; at = foot + p * 1080; way = mv; size = float2(1.6 + length(mv) * 9., .9 + .8 * r5); float k = x / life; color = float4(mix(float3(2.6, 1.9, 1.1), float3(1.4, .30, .05), k) * (1 - k) * 1.1, 1);
                }
            } else if (kind == enter && t > 5.95 && t < 7.95) {
                // Ice crystals that the wind of the engines blows past.
                float x = t - 5.95, life = .55 + .8 * r.w, k = fract(x / life + r.x), slow = smoothstep(7.95, 7.6, t); float2 from = float2(r.y * 1.3 - .3, r.z) * u.frame.zw + float2(-300, 0); float2 v = float2(-.42, -1.) * (500 + 1500 * r5);
                at = from + v * (k - .5) * life; way = v; size = float2(3 + 16 * r5, .7 + .7 * r5); color = float4(float3(.45, .62, 1.) * (.10 + .55 * r5 * r5) * sin(k * 3.14159) * slow * smoothstep(5.95, 6.3, t), step(iid, 13400.));
            }
        } else if (kind == done && iid < 900 && t > .95) {
            float x = t - .95, a = r.x * 6.28318, fast = 60 + 520 * r.y; float2 v = float2(cos(a), sin(a)) * fast * (1 - exp(-x * 2.4)) / 2.4; at = u.origin.xy + float2(160, 215) + v - float2(0, 46 * x * x) - u.frame.xy; way = float2(cos(a), sin(a) - .2 * x); size = float2(1.6 + 5 * exp(-x * 4.), 1.1); color = float4(mix(float3(.8, 1.5, 1.), float3(.1, .8, .4), saturate(x)) * exp(-x * (1.1 + r.z)) * (.6 + .4 * sin(x * 30. + r.w * 40.)), 1);
        } else if (kind == ping && iid < 500 && t > .30 && t < 1.4) {
            float x = t - .30; float2 half_ = max(u.from.zw, float2(60)); float s = r.x * 2 - 1; at = u.origin.xy + float2(s * half_.x, -half_.y) + float2(s * 150. + (r.y - .5) * 120., 26. * r.z) * (1 - exp(-x * 3.5)) - float2(0, 40 * x * x) - u.frame.xy; way = float2(s, .1); size = float2(1.5 + 3 * exp(-x * 5.), 1.); color = float4(float3(.6, .8, 1.) * .8 * exp(-x * (2.5 + 2. * r.w)), 1);
        }
        if (any(at < -80) || any(at > u.frame.zw + 80)) color.a = 0;
        return piece(vid, at, size, way, color, u);
    }
    // The sizes here are those of a screen of 1920 x 1080, as in `write`.
    float missionControlCurve(constant float4 *marks, int from, int many, float x, bool memory) {
        // x: 0 to 1, from the oldest to now.
        float k = clamp(x, 0., 1.) * (many * 2 - 1); int i = int(k); float f = k - i; f = f * f * (3 - 2 * f); int j = min(i + 1, many * 2 - 1);
        float4 a = marks[from + i / 2], b = marks[from + j / 2]; float2 p = i % 2 == 0 ? a.xy : a.zw, q = j % 2 == 0 ? b.xy : b.zw; return memory ? mix(p.y, q.y, f) : mix(p.x, q.x, f);
    }
    float3 missionControlGraph(float2 p, float4 box, constant float4 *marks, int from, int many, bool memory, float3 tint, float time) {
        float2 q = (p - box.xy) / box.zw; if (any(q < float2(-.02, -.06)) || any(q > float2(1.05, 1.1))) return 0;
        float3 c = 0; float x = saturate(q.x), v = missionControlCurve(marks, from, many, x, memory), e = 1.5 / box.z, dv = (missionControlCurve(marks, from, many, x + e, memory) - missionControlCurve(marks, from, many, x - e, memory)) * box.w / 3.;
        float inside = step(0., q.x) * step(q.x, 1.); 
        float2 grid = abs(fract(q * float2(9, 4) + .5) - .5) * box.zw / float2(9, 4); c += float3(.10, .16, .20) * (smoothstep(1., .2, grid.y) * .9 + smoothstep(1., .2, grid.x) * .5) * inside;
        float d = abs(q.y - v) * box.w / sqrt(1 + dv * dv), fade = .30 + .70 * q.x;
        c += tint * (smoothstep(2.2, 1., d) * 1.15 + .30 * exp(-d / 5.)) * fade * inside; if (q.y < v && q.y > 0) c += tint * .20 * pow(q.y / max(v, .05), 1.6) * fade * inside;
        float2 tip = (q - float2(1, missionControlCurve(marks, from, many, 1, memory))) * box.zw; float r = length(tip); c += tint * (1.6 * smoothstep(5., 3., r) + .5 * exp(-r / 8.) * (.8 + .2 * sin(time * 3.)));
        return c;
    }
    // How it looks out there, on the large display. q: from its middle, in its heights.
    float3 missionControlFlight(float2 q, float2 pixel, constant World &u, texture3d<float> fog, texture2d<float> globe, texture2d<float> lights) {
        float time = u.time.z, p = u.values.x; bool flies = u.values.z == 1; missionControlOrbit o = missionControlView(u, 3.15 + .35 * sin(time / 7200 * 6.2831853));
        if (flies) { o.high = mix(.0035, .066, p); o.dip = acos(1 / (1 + o.high)); }
        o.zoom = flies ? mix(1.0, 1.25, p) : 1.35; o.mid = flies ? float2(0, mix(-.30, .02, smoothstep(0., .8, p))) : float2(0, .10); o.roll = flies ? .05 : -.09;
        o.way = missionControlSun(flies ? .42 : .30, flies ? mix(-.05, -.30, p) : -.375 + .01 * sin(time * .0052359878));
        missionControlPlace e = missionControlEarth(q, o, time, 9, flies ? mix(1.9, 2.2, p) : 2.5, flies ? p * .8 : .9, 0, fog, globe, lights);
        float3 c = e.color; if (e.ground < .5) c += missionControlStars(q * 900., o, time) * (flies ? smoothstep(.15, .7, p) : 1.);
        if (flies && p < .40) {
            // Low down the air is all around: a sky after sunset, with thin clouds that sink away.
            float y = q.y + .05 * q.x + .34 + p * .9, up = max(y, 0.); float2 k = float2(q.x * .55 + .02 * sin(time * .0052359878), (y + p * 1.6) * 3.2);
            float4 n = fog.sample(missionControlWrap, float3(k * .45, .31), level(0)), m = fog.sample(missionControlWrap, float3(k * float2(1.1, 1.5), .77), level(0));
            float side = .55 + .45 * exp(-pow((q.x - .55) / .7, 2.));
            float3 sky = float3(.012, .026, .070) * (.5 + exp(-up * 1.6)) + (float3(.95, .34, .09) * exp(-up * 11.) * .62 + float3(.42, .16, .16) * exp(-up * 4.2) * .55) * side;
            float bank = smoothstep(.50, .80, n.b * .62 + m.b * .38 + .10 * exp(-pow((y - .16) / .16, 2.))) * smoothstep(-.02, .10, y);
            sky = mix(sky, sky * .45 + float3(.50, .19, .12) * side * exp(-up * 3.) * .30, bank * .85);
            float3 land = float3(.006, .008, .012) + float3(.25, .10, .05) * .12 * exp(min(y, 0.) * 16.); sky = mix(land, sky, smoothstep(-.004, .004, y));
            sky += missionControlStars(q * 900., o, time) * smoothstep(.35, .8, y) * .5; sky = clamp(sky, 0., 4.);
            c = p < .20 ? sky : mix(sky, clamp(c, 0., 8.), smoothstep(.20, .40, p));
        }
        if (flies) {
            float size = mix(.92, .46, smoothstep(0., .5, p)), tilt = .04 + .85 * smoothstep(.02, .9, p); float2 at = float2(.50, .12) + .004 * float2(sin(time * .9), sin(time * 1.3)); float2 k = turn(tilt) * (q - at) / size + float2(0, .5); float px = 1. / (536. * size);
            bool upper = p > .52; float burns = p < .5 ? 1. : smoothstep(.54, .546, p); float drop = smoothstep(.36, .372, p) * 2.; float3 warm = float3(.95, .74, .55) * .5;
            if (upper) { float3 f = missionControlFire(k - float2(0, .6), time, 1, .030, px, fog); c += f * .8 * burns; }
            else c = c * 1. + missionControlFire(k, time, smoothstep(.02, .42, p), .052, px, fog) * .9 * burns;
            float4 r = missionControlRocket(k, px, .5, .55, warm, drop, upper, fog); c = c * (1 - r.a) + r.rgb;
        } else {
            float pass = time * .0043633; float4 s = missionControlStation(q * 536., float2(.47 + .03 * sin(pass), .12 + .015 * sin(pass * 2.)) * 536., .42 * 536., .35 + .22 * sin(pass), normalize(float3(.55, .52, -.62)), .9, time); c = c * (1 - s.a) + s.rgb;
        }
        return c;
    }
    fragment float4 missionControlPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture3d<float> fog [[texture(1)]], texture2d<float> globe [[texture(2)]], texture2d<float> lights [[texture(3)]]) {
        float2 size = u.frame.zw; float unit = min(size.x / 1920, size.y / 1080), px = 1 / (unit * u.time.w), time = u.time.z; float2 full = size / unit, edge = (full - float2(1920, 1080)) * .5, p = in.at * full - edge;
        int many = int(marks[0].x), points = int(marks[0].y), hist = 1 + many * 2;
        float4 M = float4(960, 752, 500, 272), L = float4(238, 752, 202, 260), R = float4(1682, 752, 202, 260);
        float3 screenTone = u.values.z == 1 ? float3(.55, .62, .85) : float3(.30, .46, .80);
        // The room: a dark wall of plates, with the light of the displays on it.
        float dm = toBox(p - M.xy, M.zw, 10), dl = toBox(p - L.xy, L.zw, 10), dr = toBox(p - R.xy, R.zw, 10);
        float rough = fog.sample(missionControlWrap, float3(p / 700., .2), level(0)).b, brushed = fog.sample(missionControlWrap, float3(p.x / 90., p.y / 1400., .6), level(0)).a;
        float2 plate = abs(fract(p / float2(240, 135) + float2(0, .43)) - .5) * float2(240, 135); float seam = smoothstep(2.2, .4, min(120 - plate.x, 67.5 - plate.y));
        float3 wall = float3(.026, .031, .038) * (.6 + .8 * rough) * (.85 + .3 * brushed) * (1 - .6 * seam);
        float spill = exp(-max(dm, 0.) / 70.) * .9 + (exp(-max(dl, 0.) / 60.) + exp(-max(dr, 0.) / 60.)) * .35; float3 c = wall * (.35 + spill * screenTone * 4.2);
        // Lamps in the ceiling.
        if (p.y > 1024) { float k = (p.y - 1024) / 56., x = p.x / 160.; c += float3(.70, .84, 1.) * smoothstep(.36, .26, abs(fract(x) - .5)) * exp(-pow((k - .74) / .05, 2.)) * .5 + float3(.3, .4, .5) * exp(-abs(k - .74) * 5.) * .09; }
        float2 at = in.at; float ink = 1;
        if (dm < 14) {
            float2 q = (p - M.xy) / (M.w * 2);
            if (dm < 0) {
                c = missionControlFlight(q, in.position.xy, u, fog, globe, lights);
                // Darker where the words stand.
                float shade = smoothstep(.30, -.34, q.x); c *= 1 - .74 * shade * smoothstep(-.52, -.2, q.y + .1 + .8 * step(-1., q.y)); c *= mix(1., .35, smoothstep(-.30, -.42, q.y));
                float2 v = q; c *= 1 - .30 * dot(v, v); c *= .97 + .03 * sin(p.y * 1.57); c += float3(.30, .40, .55) * .035 * smoothstep(.25, .0, abs(q.x * .5 + q.y - .55)) ;
                // How far the flight is: a path with a light on it.
                if (u.values.z >= 1) {
                    float2 a = float2(500, 536), b = float2(1420, 536); float k = (p.x - a.x) / (b.x - a.x), s = u.values.z == 1 ? u.values.x : 1 - saturate(u.values.y / 300.); float3 tone = u.values.z == 1 ? float3(1., .62, .20) : float3(.35, .85, 1.);
                    float d = abs(p.y - a.y), in1 = step(0., k) * step(k, 1.); c += in1 * smoothstep(3., 2., d) * (k < s ? tone * .95 : float3(.16, .20, .25));
                    float2 m = p - float2(mix(a.x, b.x, s), a.y); float r = length(m); c += tone * (2.2 * smoothstep(8., 5., r) + .6 * exp(-r / 14.));
                    if (u.values.z == 1) for (int i = 0; i < 8; i++) { float w = i == 0 ? .04 : i == 1 ? .16 : i == 7 ? .24 : i == 2 ? .36 : i == 3 ? .50 : i == 4 ? .54 : i == 5 ? .78 : .92; c += (w < s ? tone * .8 : float3(.40, .46, .52)) * smoothstep(px + .8, .6, abs(p.x - mix(a.x, b.x, w))) * step(d, 9.); }
                }
            } else c = float3(.012, .014, .017) + float3(.12, .15, .19) * smoothstep(4., 0., abs(dm - 12.)) * (.3 + .7 * smoothstep(-.4, .5, q.y)) + screenTone * .10 * smoothstep(5., 0., dm);
        }
        for (int i = 0; i < 2; i++) {
            // The two at the sides are turned to the middle.
            float4 B = i == 0 ? L : R; float s = i == 0 ? -1. : 1., x = (p.x - B.x) / B.z * s, lean = 1 + .040 * x; float2 k = float2(p.x, B.y + (p.y - B.y) / lean); float d = toBox(k - B.xy, B.zw, 10); if (d > 14) continue;
            if (d < 0) {
                float2 v = (k - B.xy) / B.zw; c = mix(float3(.010, .019, .029), float3(.018, .036, .052), .5 + .5 * v.y) * (1.1 - .3 * dot(v, v)); c *= .96 + .04 * sin(k.y * 1.57); c += float3(.3, .4, .5) * .03 * smoothstep(.3, .0, abs(v.x * .4 * s + v.y - .8));
                at = (k + edge) / full;
                if (i == 1) { c += missionControlGraph(k, float4(1510, 776, 326, 92), marks, hist, points, false, float3(1., .64, .22), time); c += missionControlGraph(k, float4(1510, 588, 326, 92), marks, hist, points, true, float3(.28, .80, 1.), time); }
            } else c = float3(.012, .014, .017) + float3(.10, .13, .17) * smoothstep(4., 0., abs(d - 12.)) * (.3 + .7 * smoothstep(-.4, .5, (p.y - B.y) / 520.)) + float3(.10, .16, .22) * .22 * smoothstep(5., 0., d);
        }
        // The desks: metal that shows the wall again, unsharp.
        if (p.y < 470) {
            float y = 470 - p.y; float gloss = fog.sample(missionControlWrap, float3(p.x / 260., p.y / 900., .8), level(0)).a; float3 desk = float3(.020, .024, .030) * (.7 + .5 * brushed);
            float line = smoothstep(3., 0., abs(y - 2)); desk += screenTone * (.10 * exp(-y / 60.) * exp(-pow((p.x - 960) / 620., 2.)) * (.5 + .8 * gloss) + line * .10); c = desk;
        }
        float under = 1e4;
        for (int i = 0; i < many; i++) {
            float4 box = marks[1 + i * 2], how = marks[2 + i * 2]; float2 h = box.zw * .5, m = box.xy + h, q = p - m; if (abs(q.x) > h.x + 44 || abs(q.y) > h.y + 44) continue;
            float d = toBox(q, h, 9); float3 tint = missionControlTint(how.x); under = min(under, d);
            if (d > 0) { c += tint * .045 * exp(-d / 13.) ; c *= 1 - .5 * exp(-max(d, 0.) / 6.) * step(q.y, 0.); continue; }
            float in1 = toBox(q, h - 5, 6);
            if (in1 > 0) { c = float3(.016, .018, .022) + float3(.13, .16, .20) * smoothstep(1.6, .2, abs(d + 1)) * smoothstep(-1., 1., q.y / h.y); continue; }
            float2 v = q / h; c = mix(float3(.011, .018, .027), float3(.020, .034, .048), .5 + .5 * v.y) + tint * .035 * smoothstep(.2, -1., v.x); c *= .96 + .04 * sin(p.y * 1.57);
            // The lamp: colored glass over a bulb.
            float2 lampAt = float2(box.x + 14 + how.w * .5, m.y), lampHalf = float2(how.w * .5, h.y - 15), z = p - lampAt; float dg = toBox(z, lampHalf, 5);
            float pulse = how.x < .5 ? .84 + .16 * sin(time * 1.6 + how.z * 40.) : how.x == 2 ? .72 + .28 * smoothstep(-.4, .4, sin(time * 3.14159)) : .95;
            if (dg < 0) { float2 w = z / lampHalf; float bulb = .42 + .62 * exp(-dot(w * float2(.8, .8), w)); float ribs = .93 + .07 * sin(p.x * 1.2); c = tint * bulb * ribs * pulse * .92 + .10 * smoothstep(-3., -1., dg) * step(0., z.y); }
            else c += tint * exp(-dg / 16.) * .13 * pulse + float3(0) ;
            // How far it is.
            float2 a = float2(box.x + 32 + how.w, box.y + 15), b = float2(box.x + box.z - 18, box.y + 15); float k = (p.x - a.x) / (b.x - a.x);
            if (k > 0 && k < 1 && abs(p.y - a.y) < 4) { float cells = floor((b.x - a.x) / 9.), on = step(.16, fract(k * cells)) * step(fract(k * cells), .84) * step(abs(p.y - a.y), 2.5), n = (floor(k * cells) + .5) / cells; float share = how.y; float lit = share >= 0 ? step(n, share) : how.x < .5 ? .75 * exp(-pow((fract(time * .10 + how.z) * 1.4 - .2 - n) * 7., 2.)) : how.x == 1 ? 1. : 0.; c += on * mix(float3(.030, .040, .050), tint * .85, lit); }
        }
        // Words, as light in the glass. On lamps they are dark.
        float4 ink4 = sheet(words, at); float a = ink4.a; c = c * (1 - a) + ink4.rgb * 1.02;
        return float4(c, 1);
    }
    """
}

/// Waves for each sound, with their beats at the same time as in the pictures.
enum MissionSounds {
    static let all: [String: @Sendable () -> [Float]] = ["enter": enter, "act": act, "wake": wake, "away": away, "done": done, "alert": alert, "ping": ping, "on": on, "lock": lock, "go": go]

    /// An engine: a deep roar, and the crackle of shock waves in it.
    private struct Engine {
        var noise = Tone.Noise(7), low = Tone.Filter(), mid = Tone.Filter(), deep = Tone.Filter(), crack = 0.0, side = 1.0, wander = Tone.Filter()
        mutating func next(_ open: Double, _ crackle: Double) -> Double {
            let n = noise.next(), sway = 1 + wander.next(noise.next(), 5) * 9
            let body = deep.next(n, 62, ring: 0.5) * 3.4 + low.next(n, 60 + 210 * open) * 1.7 + mid.next(n, 260 + 1500 * open) * 0.34 * open
            // Each crack goes up at once and falls slowly.
            if abs(noise.next()) > 1 - 0.0022 * crackle { crack = 0.35 + 0.65 * abs(noise.next()); side = noise.next() > 0 ? 1 : 0.55 }
            crack *= 0.9925
            return body * sway + (crack * side - 0.12 * crackle) * 0.42 * crackle * (0.6 + 0.4 * n)
        }
    }
    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let k = min(max((x - a) / (b - a), 0), 1); return k * k * (3 - 2 * k) }
    private static func hit(_ t: Double, _ pitch: Double, _ down: Double) -> Double { t < 0 ? 0 : Tone.sine(pitch * t + pitch * 0.09 * (1 - exp(-t * 18)), 1) * Tone.pluck(t, up: 0.003, down: down) }

    @Sendable static func enter() -> [Float] {
        var engine = Engine(), first = Tone.Voice(), second = Tone.Voice(), third = Tone.Voice(), horn = Tone.Filter(), air = Tone.Noise(3), wind = Tone.Filter(), hiss = Tone.Filter()
        let dry = Tone.make(10.4, fade: 0.9) { t in
            var x = 0.0
            if t < 3.3 {
                // The siren: two low voices that lean up and down.
                let sway = 0.5 - 0.5 * cos(2 * .pi * t / 0.8), pitch = 196 + 98 * sway, on = smooth(0, 0.12, t) * smooth(3.25, 2.8, t)
                let raw = first.saw(pitch) * 0.5 + second.saw(pitch * 1.4983) * 0.35 + third.saw(pitch * 0.5) * 0.4
                x += horn.next(raw, 700 + 700 * sway) * 0.17 * on
                x += hiss.next(air.next(), 2600) * 0.045 * smooth(0.3, 1.5, t) * smooth(3.0, 2.6, t)
            }
            for (at, pitch) in [(0.5, 65.0), (1.3, 65), (2.1, 73.4)] where t >= at {
                let s = t - at
                x += hit(s, pitch, 0.24) * 0.62 + (Tone.sine(pitch * 8, s) + 0.5 * Tone.sine(pitch * 12.02, s)) * Tone.pluck(s, down: 0.16) * 0.10
            }
            if t > 2.9 {
                let s = t - 2.9, cut = 1 - smooth(7.67, 7.71, t)
                x += hit(s, 38, 0.75) * 0.75
                // Less while the voice speaks.
                let much = smooth(0, 0.22, s) * (0.62 + 0.45 * exp(-s * 1.6)) * (1 - 0.40 * smooth(3.55, 3.8, t) * smooth(5.3, 5.0, t)) * (1 - 0.55 * smooth(5.9, 6.4, t))
                if cut > 0 { x += engine.next(smooth(0, 0.4, s) * (1 - 0.55 * smooth(5.8, 6.6, t)), smooth(0.2, 0.8, s) * smooth(6.3, 5.3, t)) * much * cut }
                x += wind.next(air.next(), 300 + 2600 * smooth(5.0, 5.8, t)) * 0.42 * smooth(5.0, 5.75, t) * smooth(6.4, 5.85, t)
            }
            for (at, gain) in [(7.08, 0.40), (7.70, 0.55), (7.98, 0.28)] where t >= at { let s = t - at; x += hit(s, 46, 0.13) * gain + Tone.sine(311, s) * Tone.pluck(s, up: 0.002, down: 0.05) * gain * 0.16 }
            if t > 7.9 {
                let s = t - 7.9, on = smooth(0, 1.3, s) * 0.075
                for (k, one) in [73.42, 110, 164.81, 220, 277.18, 329.63].enumerated() { x += (Tone.sine(one, s) + 0.6 * Tone.sine(one * 1.0028, s)) * on * (k > 3 ? 0.42 : 0.8) }
            }
            return x * 0.92
        }
        return Tone.room(dry, size: 1.5, wet: 0.16).map { $0 * 0.93 }
    }
    @Sendable static func act() -> [Float] {
        var engine = Engine()
        return Tone.room(Tone.make(5, fade: 1.6) { t in
            let on = smooth(0, 0.14, t) * (0.55 + 0.5 * exp(-t * 1.5)) * smooth(5, 2.6, t)
            return hit(t, 40, 0.7) * 0.7 + engine.next(smooth(0, 0.4, t) * smooth(5, 2, t), smooth(0.15, 0.7, t) * smooth(3.4, 2, t)) * on
        }, size: 1.8, wet: 0.22).map { $0 * 0.9 }
    }
    private static func chord(_ notes: [Double], _ length: Double, up: Double, step: Double, gain: Double, size: Double) -> [Float] {
        Tone.room(Tone.make(length, fade: length * 0.5) { t in
            var x = 0.0
            for (i, one) in notes.enumerated() {
                let s = t - Double(i) * step
                guard s > 0 else { continue }
                x += (Tone.sine(one, s) + 0.5 * Tone.sine(one * 1.003, s) + 0.18 * Tone.sine(one * 2, s)) * min(s / up, 1) * exp(-s / (length * 0.45))
            }
            return x * gain
        }, size: size, wet: 0.45).map { $0 * 0.9 }
    }
    @Sendable static func wake() -> [Float] { chord([73.42, 146.83, 220, 293.66, 369.99, 440], 2.6, up: 0.10, step: 0.09, gain: 0.15, size: 2.4) }
    @Sendable static func away() -> [Float] {
        let low = chord([55, 82.41, 123.47, 164.81], 3.4, up: 0.8, step: 0.25, gain: 0.17, size: 2.6)
        return low
    }
    @Sendable static func done() -> [Float] {
        var noise = Tone.Noise(5), rush = Tone.Filter()
        return Tone.room(Tone.make(2.4, fade: 0.8) { t in
            var x = rush.next(noise.next(), 180 + 900 * smooth(0, 0.95, t)) * 0.45 * smooth(0, 0.25, t) * smooth(1.05, 0.85, t) + hit(t, 60, 0.12) * 0.25 + hit(t - 0.95, 58, 0.25) * 0.5
            for (i, one) in [293.66, 440, 587.33].enumerated() { let s = t - 0.95 - Double(i) * 0.09; x += (Tone.sine(one, s) + 0.3 * Tone.sine(one * 2.005, s)) * Tone.pluck(s, up: 0.006, down: 0.5) * 0.17 }
            return x
        }, size: 1.8, wet: 0.35).map { $0 * 0.9 }
    }
    @Sendable static func alert() -> [Float] {
        var a = Tone.Voice(), b = Tone.Voice(), soft = Tone.Filter()
        return Tone.room(Tone.make(2.5, fade: 0.5) { t in
            let beat = t.truncatingRemainder(dividingBy: 0.62), on = t < 1.86 ? smooth(0, 0.012, beat) * smooth(0.46, 0.34, beat) : 0, pitch = beat < 0.19 ? 233.08 : 174.61
            return soft.next(a.saw(pitch) * 0.6 + b.saw(pitch * 0.5) * 0.6, 900) * on * 0.36 + (t < 1.86 ? hit(beat, 52, 0.12) * 0.4 : 0)
        }, size: 1.3, wet: 0.28).map { $0 * 0.9 }
    }
    @Sendable static func ping() -> [Float] {
        var noise = Tone.Noise(9), jet = Tone.Filter(), rush = Tone.Filter()
        return Tone.room(Tone.make(0.95, fade: 0.3) { t in
            let s = t - 0.30
            var x = rush.next(noise.next(), 500 + 2200 * t) * 0.30 * smooth(0, 0.02, t) * smooth(0.34, 0.24, t)
            if s > 0 { x += hit(s, 62, 0.10) * 0.65 + jet.next(noise.next(), 3200) * 0.22 * Tone.pluck(s, up: 0.01, down: 0.11) + Tone.sine(523, s) * Tone.pluck(s, up: 0.002, down: 0.04) * 0.10 }
            return x
        }, size: 0.8, wet: 0.24).map { $0 * 0.9 }
    }
    @Sendable static func on() -> [Float] {
        Tone.room(Tone.make(0.5, fade: 0.2) { t in hit(t, 90, 0.05) * 0.4 + Tone.sine(440, t) * Tone.pluck(t, down: 0.08) * 0.2 + Tone.sine(659.26, t - 0.09) * Tone.pluck(t - 0.09, down: 0.12) * 0.2 }, size: 0.8, wet: 0.3)
    }
    @Sendable static func lock() -> [Float] {
        Tone.room(Tone.make(0.9, fade: 0.4) { t in hit(t, 44, 0.22) * 0.8 + Tone.sine(220 - 90 * min(t * 3, 1), t) * Tone.pluck(t, down: 0.12) * 0.16 }, size: 1.3, wet: 0.35).map { $0 * 0.9 }
    }
    @Sendable static func go() -> [Float] {
        Tone.room(Tone.make(1.3, fade: 0.5) { t in
            var x = hit(t - 0.42, 55, 0.3) * 0.5
            for (at, one) in [(0.0, 293.66), (0.21, 293.66), (0.42, 440.0)] { let s = t - at; x += (Tone.sine(one, s) + 0.25 * Tone.sine(one * 2, s)) * Tone.pluck(s, up: 0.004, down: at > 0.4 ? 0.35 : 0.07) * 0.22 }
            return x
        }, size: 1.2, wet: 0.32).map { $0 * 0.9 }
    }
}
