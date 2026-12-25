import AppKit
import MetalKit
import MetalPerformanceShaders
import Vision

// Everything here is a temperature first, from 0 (cold) to 1 (hot), and gets its color in the last step. So each palette works everywhere.
extension World {
    static var heatVision: World {
        var one = World(key: "heatVision", color: NSColor(red: 1, green: 0.52, blue: 0.14, alpha: 1), second: NSColor(red: 0.45, green: 0.75, blue: 1, alpha: 1), board: "Thermal Goggles (Simulated)",
                        shader: CameraFeed.shader + HeatVisionShader.tools + HeatVisionShader.away + HeatVisionShader.show + HeatVisionShader.back + HeatVisionShader.panel)
        one.hello = "Heat vision is warm."
        one.voice = (0.86, 0.47)
        (one.enter, one.wake, one.done, one.alert, one.ping, one.act) = (8.4, 3.4, 3.2, 3.4, 1.5, 2.4)
        one.opens = 3
        (one.backRate, one.panelRate) = (20, 30)
        one.glow = ([0.75, 0.42], [0.25, 0.25], [0.45, 0.22])
        one.dust = [.show: 15000]
        one.usesCamera = true
        one.power = { HeatVision($0) }
        one.write = { canvas, content, power in (power as? HeatVision)?.write(canvas, content) }
        one.marks = { place, content, power, size in place == .panel ? (power as? HeatVision)?.marks(content, size) ?? [] : [] }
        one.sounds = [
            "enter": { HeatVisionSound.level(HeatVisionSound.enter(), 0.9) }, "wake": { HeatVisionSound.level(HeatVisionSound.wake(), 0.72) }, "away": { HeatVisionSound.level(HeatVisionSound.away(), 0.5) }, "done": { HeatVisionSound.level(HeatVisionSound.done(), 0.6) },
            "alert": { HeatVisionSound.level(HeatVisionSound.alert(), 0.75) }, "ping": { HeatVisionSound.level(HeatVisionSound.ping(), 0.65) }, "on": { HeatVisionSound.level(HeatVisionSound.on(), 0.55) }, "lock": { HeatVisionSound.level(HeatVisionSound.lock(), 0.75) }, "act": { HeatVisionSound.level(HeatVisionSound.act(), 0.55) },
        ]
        return one
    }
}

/// Thermal goggles. A camera cannot measure heat, so this guesses it: from who is in front, skin, brightness, and where the parts of the face are.
@MainActor final class HeatVision: Power {
    private let feed = CameraFeed()
    private let finder = HeatVisionFinder()
    private var sensor: HeatVisionSensor?
    private var from: Float = 0, to: Float = 0, changed = -100.0
    private var load: (old: Float, new: Float, at: Double) = (0.2, 0.2, 0)
    private var past: [Float] = []
    /// When an AI was first seen at work, and how hot it was when it ended.
    private static var began: [String: Date] = [:]
    private var middle: Double?, empty: [MTLTexture] = []
    private var isPretending = false
    private var city: HeatVisionCity?, clock = 0.0, isAtWork = false
    private var frost: MTLTexture?, none: MTLTexture?, bare: [MTLTexture] = [], ice: HeatVisionLater<[[UInt16]]>?, plan: HeatVisionLater<[MTLComputePipelineState]>?

    private static let isAmerican = Locale.current.measurementSystem == .us
    private static let palettes = ["Iron glow", "White hot", "Black hot", "Full spectrum"]

    override func start() {
        isAtWork = true
        if plan == nil, let device = Painter.shared?.device { plan = HeatVisionLater { HeatVisionShader.plan(device) } }
        let feed = feed.intake, finder = finder
        host.camera { image, face in feed(image, face); finder.look(at: image) }
    }
    override func stop() { host.camera(nil) }
    override func left() { finder.rest(true) }
    override func back() { finder.rest(false) }
    override func update(_ content: Board.Content) {
        let now = CACurrentMediaTime()
        load = (warmth(at: now), load.new + (Float(content.processor) - load.new) * 0.3, now)
        past = past.suffix(HeatVision.history - 1) + [Float(content.processor)]
        for one in content.sessions where one.state == .working && Self.began[one.id] == nil { Self.began[one.id] = content.now }
        let known = Set(content.sessions.filter { $0.state == .working }.map(\.id))
        Self.began = Self.began.filter { known.contains($0.key) }
    }
    private func warmth(at time: Double) -> Float { load.old + (load.new - load.old) * Float(min(max(time - load.at, 0), 1)) }
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        clock = time
        let part = isPretending ? 1 : min(max((CACurrentMediaTime() - changed) / 1.2, 0), 1)
        return (SIMD4(from, to, Float(part), warmth(at: CACurrentMediaTime())), HeatVisionCity.seen(time))
    }
    override var commands: [Command] {
        Self.palettes.enumerated().map { index, name in
            Command(title: name, heard: index == 0 ? ["iron glow", "switch to iron glow"] : [name.lowercased(), "switch to \(name.lowercased())"], isOn: Int(to) == index) { [weak self] in self?.use(index) }
        }
    }
    private func use(_ index: Int) {
        guard Int(to) != index else { return }
        (from, to, changed) = (to, Float(index), CACurrentMediaTime())
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.sound("act", volume: 0.5)
        host.tell(Self.palettes[index])
        host.refresh()
    }
    override func pretend(_ what: String) {
        isPretending = true
        let now = Date()
        for (index, one) in ["a1", "b2"].enumerated() { Self.began[one] = now.addingTimeInterval(index == 0 ? -2700 : -480) }
        past = (0..<HeatVision.history).map { i in let x = Float(i); return 0.40 + 0.16 * sin(x * 0.5) * sin(x * 0.21) + 0.08 * sin(x * 1.7) }
        switch what {
        case "white": (from, to) = (1, 1)
        case "black": (from, to) = (2, 2)
        case "spectrum": (from, to) = (3, 3)
        case "busy": load = (0.95, 0.95, 0)
        case "idle": load = (0.04, 0.04, 0)
        case "none": shown = 0
        case "many": shown = 12
        default: break
        }
    }
    /// For pictures in a check: how many AIs. Nil: as many as there are.
    private var shown: Int?
    private func sessions(_ content: Board.Content) -> [Agents.Session] {
        guard let shown else { return Array(content.sessions.prefix(Self.most)) }
        guard shown > 0, !content.sessions.isEmpty else { return [] }
        return (0..<shown).map { content.sessions[$0 % content.sessions.count] }
    }

    // The heat of an AI

    /// In degrees of the country, and from 0 to 1 for the picture.
    private func heat(_ one: Agents.Session, _ now: Date) -> (degrees: Int, part: Float) {
        let minutes = max(0, now.timeIntervalSince(one.date) / 60), us = Self.isAmerican
        func both(_ celsius: Double, _ part: Double) -> (Int, Float) { (Int((us ? celsius * 1.8 + 32 : celsius).rounded()), Float(part)) }
        switch one.state {
        case .stopped: return both(us ? -17.8 : -18, -1)
        case .finished: let left = exp(-minutes / 20); return both(20 + 17 * left, 0.20 + 0.32 * left)
        case .working:
            if one.isWaiting { return both(37, 0.5) }
            let long = now.timeIntervalSince(Self.began[one.id] ?? now) / 60
            // Whole steps in both: 1 degree Celsius or 2 Fahrenheit a minute.
            return us ? (min(100 + Int(long) * 2, 212), Float(0.66 + 0.40 * min(long / 56, 1))) : (min(40 + Int(long), 100), Float(0.66 + 0.40 * min(long / 60, 1)))
        }
    }
    private static let meaning = isAmerican ? "AIs start at 100° and get 2° hotter each minute they work, up to 212°." : "AIs start at 40° and get 1° hotter each minute they work, up to 100°."

    // The live screen

    nonisolated static let history = 48
    private static let most = 12, base = CGSize(width: 1728, height: 1117)
    private struct Plan { var unit, left, right, top, row, wide: CGFloat }
    private func plan(_ size: CGSize, _ count: Int) -> Plan {
        let unit = min(size.width / Self.base.width, size.height / Self.base.height), top = size.height - 112 * unit
        return Plan(unit: unit, left: 60 * unit, right: size.width - 660 * unit, top: top, row: min((top - 118 * unit) / CGFloat(max(count, 1)), 158 * unit), wide: 600 * unit)
    }
    func marks(_ content: Board.Content, _ size: CGSize) -> [SIMD4<Float>] {
        ready()
        let all = sessions(content), plan = plan(size, all.count)
        var marks = [SIMD4(Float(plan.unit), Float(plan.right), Float(plan.top), Float(plan.row)), SIMD4(Float(all.count), Float(middle ?? feed.aspect / 2), Float(feed.aspect), feed.textures.count == 2 ? 1 : 0)]
        let spots = sensor?.spots
        marks.append(spots.map { SIMD4(Float($0.eye.x), Float($0.eye.y), Float($0.nose.x), Float($0.nose.y)) } ?? SIMD4(-9, -9, -9, -9))
        marks.append(SIMD4(spots == nil ? 0 : 1, 0, 0, 0))
        let padded = [Float](repeating: past.first ?? 0, count: max(0, Self.history - past.count)) + past
        for i in stride(from: 0, to: Self.history, by: 4) { marks.append(SIMD4(padded[i], padded[i + 1], padded[i + 2], padded[i + 3])) }
        for one in all {
            marks.append(SIMD4(heat(one, content.now).part, Float(one.progress ?? -1), Float(one.state == .working ? one.helpers : 0), one.state == .working && !one.isWaiting ? 1 : 0))
            marks.append(SIMD4(World.seed(one.id), 0, 0, 0))
        }
        return marks
    }
    /// The first picture is there before anything is written about it.
    private func ready() { if feed.textures.isEmpty, let device = Painter.shared?.device { _ = textures(.panel, device) } }
    func write(_ canvas: Canvas, _ content: Board.Content) {
        ready()
        let all = sessions(content), plan = plan(canvas.size, all.count), u = plan.unit, high = canvas.size.height, now = content.now
        let white = NSColor(white: 1, alpha: 1), soft = NSColor(white: 1, alpha: 0.78), faint = NSColor(white: 1, alpha: 0.62)
        func font(_ size: CGFloat, _ weight: NSFont.Weight = .medium, wide: Bool = false) -> NSFont { Canvas.font(size * u, weight, wide: wide) }

        let us = Self.isAmerican
        canvas.text(Say.clock(now), font(118, .light), white, x: plan.left - 5 * u, y: high - 158 * u, spread: -2 * u)
        canvas.text(Say.day(now), font(26, .medium), white, x: plan.left, y: high - 200 * u)
        var y = high - 252 * u
        for event in content.events.prefix(3) {
            let time = canvas.text(Say.time(event.start), font(20, .semibold), white, x: plan.left, y: y)
            canvas.text(event.title, font(20, .regular), soft, x: plan.left + max(time, 84 * u) + 14 * u, y: y, wide: 250 * u)
            y -= 32 * u
        }
        // The scale.
        for (part, name) in us ? [(0.0, "59°"), (0.25, "69°"), (0.5, "80°"), (0.75, "90°"), (1.0, "100°")] : [(0.0, "15°"), (0.25, "21°"), (0.5, "27°"), (0.75, "32°"), (1.0, "38°")] {
            canvas.text(name, font(18, .medium), soft, x: plan.left + 38 * u, y: (330 + 380 * part - 6) * u)
        }
        let base = 86 * u
        canvas.text("Core temperature", font(18, .medium), soft, x: plan.left, y: base + 124 * u)
        var x = plan.left
        x += canvas.text("Processor", font(20, .regular), soft, x: x, y: base - 28 * u) + 8 * u
        x += canvas.text(Say.percent(content.processor), font(20, .semibold), white, x: x, y: base - 28 * u) + 30 * u
        x += canvas.text("Memory", font(20, .regular), soft, x: x, y: base - 28 * u) + 8 * u
        canvas.text(Say.percent(content.memory), font(20, .semibold), white, x: x, y: base - 28 * u)
        canvas.text(feed.textures.count == 2 ? "Simulated. A normal camera cannot measure heat." : "Simulated heat. There is no picture from the camera yet.", font(18), faint, x: plan.left, y: 26 * u)

        canvas.text(all.isEmpty ? Say.summary(.init()) : Say.summary(content), font(24, .semibold), white, x: plan.right, y: high - 74 * u, wide: plan.wide)
        let text = plan.right + 104 * u, isLow = plan.row < 104 * u
        for (index, one) in all.enumerated() {
            let top = plan.top - CGFloat(index) * plan.row, heat = heat(one, now)
            let number = canvas.text("\(heat.degrees)°", font(isLow ? 28 : 42, .light), white, x: plan.right + plan.wide, y: top - (isLow ? 34 : 46) * u, .right)
            let wide = plan.wide - 104 * u - number - 20 * u
            canvas.text(one.title, font(isLow ? 24 : 27, .semibold), white, x: text, y: top - (isLow ? 27 : 36) * u, wide: wide)
            let state = one.project + ", " + Say.state(one, at: now)
            canvas.text(state, font(isLow ? 18 : 20, .medium), soft, x: text, y: top - (isLow ? 49 : 64) * u, wide: isLow ? wide : plan.wide - 104 * u)
            if !isLow, let doing = one.doing { canvas.text(doing, font(18, .regular), faint, x: text, y: top - 90 * u, wide: plan.wide - 104 * u) }
        }
        canvas.text(Self.meaning, font(18), soft, x: plan.right, y: 56 * u, wide: plan.wide)
        canvas.text("Finished ones cool down, and stopped ones are ice cold.", font(18), soft, x: plan.right, y: 30 * u, wide: plan.wide)
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        if place == .show {
            if bare.isEmpty { bare = HeatVisionSensor.blank(device) }
            // At the start there is ice but no town yet, and nobody waits for either.
            let ice = ice ?? HeatVisionLater { HeatVisionFrost.both() }
            self.ice = ice
            if frost == nil, let two = ice.value(wait: isAtWork) { frost = HeatVisionFrost.texture(device, two) }
            if isAtWork, city == nil, let one = plan?.value(wait: true) { city = HeatVisionCity(device, one, host.screens.map(\.frame)) }
            if none == nil { none = HeatVisionFrost.texture(device, []) }
            guard let last = frost ?? none else { return [] }
            return (city?.draw(clock) ?? [bare[2], bare[2]]) + [last]
        }
        guard place == .panel else { return [] }
        feed.load(device)
        if sensor == nil { sensor = HeatVisionSensor(device) }
        if empty.isEmpty { empty = HeatVisionSensor.blank(device) }
        guard feed.textures.count == 2, let field = sensor?.measure(feed, finder.latest) else { return empty }
        // The picture follows the face slowly.
        let goal = feed.face?.middle.x ?? feed.aspect / 2
        middle = middle.map { $0 + (goal - $0) * 0.03 } ?? goal
        return feed.textures + [field]
    }
}

/// Finds who is in the picture, a few times a second, on a queue of its own.
private final class HeatVisionFinder: @unchecked Sendable {
    private let lock = NSLock(), queue = DispatchQueue(label: "heat.people", qos: .utility)
    private var isBusy = false, isResting = false, last = -1.0, found: CVPixelBuffer?
    private let request: VNGeneratePersonSegmentationRequest = {
        let one = VNGeneratePersonSegmentationRequest()
        one.qualityLevel = .balanced
        one.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return one
    }()
    var latest: CVPixelBuffer? { lock.withLock { found } }

    func rest(_ yes: Bool) { lock.withLock { isResting = yes } }
    func look(at image: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        guard let isFirst = lock.withLock({ () -> Bool? in if isBusy || isResting || now - last < 0.14 { return nil }; isBusy = true; return last < 0 }) else { return }
        nonisolated(unsafe) let image = image
        func work() {
            try? VNImageRequestHandler(cvPixelBuffer: image).perform([request])
            let new = request.results?.first?.pixelBuffer
            lock.withLock { found = new ?? found; isBusy = false; last = now }
        }
        // The first one is waited for, so that nobody shows up cold.
        if isFirst { work() } else { queue.async { work() } }
    }
}

/// Makes the field of temperatures, as coarse as a real sensor's.
@MainActor private final class HeatVisionSensor {
    struct Spots { var eye, nose: CGPoint }
    private struct Face { var place = SIMD4<Float>(), nose = SIMD4<Float>(), corners = SIMD4<Float>(), info = SIMD4<Float>(), more = SIMD4<Float>() }
    private let queue: MTLCommandQueue, state: MTLComputePipelineState, fields: [MTLTexture]
    private var cache: CVMetalTextureCache?, kept: [CVMetalTexture] = [], people: MTLTexture?, last: CVPixelBuffer?
    private let none: MTLTexture
    private var turn = 0, face = Face(), sure: Float = 0
    private(set) var spots: Spots?
    private static let width = 384, high = 216
    /// The shutter closes for a moment every so many seconds.
    private static let shutter = (every: 75.0, takes: 0.4)

    init?(_ device: MTLDevice) {
        guard let library = try? device.makeLibrary(source: HeatVisionShader.sensor, options: nil), let sense = library.makeFunction(name: "heatVisionSense"),
              let state = try? device.makeComputePipelineState(function: sense), let queue = device.makeCommandQueue() else { return nil }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: Self.width, height: Self.high, mipmapped: false)
        form.usage = [.shaderRead, .shaderWrite]
        form.storageMode = .private
        fields = (0..<3).compactMap { _ in device.makeTexture(descriptor: form) }
        none = Self.blank(device)[0]
        (self.queue, self.state) = (queue, state)
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard fields.count == 3 else { return nil }
    }
    /// Three small black pictures, for when there is no camera.
    static func blank(_ device: MTLDevice) -> [MTLTexture] {
        [(MTLPixelFormat.r8Unorm, 1), (.rg8Unorm, 2), (.rgba16Float, 8)].compactMap { format, bytes in
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 8, height: 8, mipmapped: false)
            let one = device.makeTexture(descriptor: form)
            one?.replace(region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 64 * bytes), bytesPerRow: 8 * bytes)
            return one
        }
    }
    private func place(_ found: FacePlace?, _ aspect: Double) {
        sure += ((found == nil ? 0 : 1) - sure) * 0.12
        guard let found else { if sure < 0.05 { spots = nil }; return }
        let m = found.middle, w = max(found.width, 0.02), r = found.roll, along = CGPoint(x: cos(r), y: sin(r)), up = CGPoint(x: -sin(r), y: cos(r))
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: m.x + (along.x * x + up.x * y) * w, y: m.y + (along.y * x + up.y * y) * w) }
        var tip = at(found.yaw * 0.5, -0.62), mouth = at(found.yaw * 0.3, -1.12)
        if found.lines.count == 8 {
            tip = found.lines[5].min { $0.y < $1.y } ?? tip
            let lips = found.lines[7]
            mouth = CGPoint(x: lips.map(\.x).reduce(0, +) / Double(lips.count), y: lips.map(\.y).reduce(0, +) / Double(lips.count))
        }
        let part = 0.24, a = found.eyes.0, b = found.eyes.1
        let left = CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part - 0.02 * w), right = CGPoint(x: b.x - (b.x - a.x) * part, y: b.y - (b.y - a.y) * part - 0.02 * w)
        let new = Face(place: SIMD4(Float(m.x), Float(m.y), Float(w), Float(r)), nose: SIMD4(Float(tip.x), Float(tip.y), Float(mouth.x), Float(mouth.y)), corners: SIMD4(Float(left.x), Float(left.y), Float(right.x), Float(right.y)))
        let step: Float = spots == nil ? 1 : 0.45
        face.place += (new.place - face.place) * step
        face.nose += (new.nose - face.nose) * step
        face.corners += (new.corners - face.corners) * step
        spots = Spots(eye: CGPoint(x: Double(face.corners.x), y: Double(face.corners.y)), nose: CGPoint(x: Double(face.nose.x), y: Double(face.nose.y)))
        if turn == 0 { sure = 1 }
    }
    func measure(_ feed: CameraFeed, _ mask: CVPixelBuffer?) -> MTLTexture? {
        let time = CACurrentMediaTime().truncatingRemainder(dividingBy: 7200)
        if turn > 30, time.truncatingRemainder(dividingBy: Self.shutter.every) < Self.shutter.takes { return fields[(turn + 2) % 3] }
        place(feed.face, feed.aspect)
        if let mask, mask !== last, let cache {
            last = mask
            var one: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, mask, nil, .r8Unorm, CVPixelBufferGetWidth(mask), CVPixelBufferGetHeight(mask), 0, &one)
            if let one { kept = kept.suffix(3) + [one]; people = CVMetalTextureGetTexture(one) }
        }
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return nil }
        face.info = SIMD4(Float(feed.aspect), Float(time), sure, turn == 0 ? 0 : 1)
        face.more = SIMD4(people == nil ? 0 : 1, 0, 0, 0)
        encoder.setComputePipelineState(state)
        encoder.setBytes(&face, length: MemoryLayout<Face>.stride, index: 0)
        for (index, one) in (feed.textures + [people ?? none, fields[(turn + 2) % 3], fields[turn % 3]]).enumerated() { encoder.setTexture(one, index: index) }
        encoder.dispatchThreads(MTLSize(width: Self.width, height: Self.high, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        buffer.commit()
        // Later ones are shown one picture late, when they are surely done.
        let isFirst = turn == 0
        if isFirst { buffer.waitUntilCompleted() }
        turn += 1
        return fields[(turn + (isFirst ? 2 : 1)) % 3]
    }
}

/// The town at night, once for all screens: each shows its part of one wide picture, seen by one camera.
@MainActor private final class HeatVisionCity {
    private struct Say { var all = SIMD4<Float>(), cam = SIMD4<Float>(), info = SIMD4<Float>(), base = SIMD4<Int32>(), frames = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>()) }
    /// Where the camera is at one time. The place is counted in blocks, so that it stays exact for days.
    struct Pose { var block = 0, x = 0.0, y = 0.0, high = 0.0, yaw = 0.0, since = -1.0, fire = (x: 0.0, y: 0.0) }
    private static let block = 96.0, pace = 15.0, round = 4608.0
    static let part = 0.4, rate = 1.0 / 30

    private let queue: MTLCommandQueue, states: [MTLComputePipelineState], plots: MTLBuffer, pictures: [MTLTexture], hazes: [MTLTexture], small: MTLTexture, all: CGRect, frames: [CGRect]
    private var last = -100.0, ready = 0, pending: (index: Int, buffer: MTLCommandBuffer)?

    init?(_ device: MTLDevice, _ states: [MTLComputePipelineState], _ frames: [CGRect]) {
        guard let first = frames.first, states.count == 2, let queue = device.makeCommandQueue(), let plots = device.makeBuffer(length: 192 * 192 * 80, options: .storageModePrivate) else { return nil }
        let all = frames.reduce(first) { $0.union($1) }
        func make(_ part: Double) -> [MTLTexture] {
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: max(16, Int(all.width * part)), height: max(16, Int(all.height * part)), mipmapped: false)
            form.usage = [.shaderRead, .shaderWrite]
            form.storageMode = .private
            return (0..<(part == Self.part ? 2 : 3)).compactMap { _ in device.makeTexture(descriptor: form) }
        }
        let full = make(Self.part), soft = make(Self.part / 2)
        guard full.count == 2, soft.count == 3 else { return nil }
        (self.queue, self.states, self.plots, self.frames, self.all, pictures, hazes, small) = (queue, states, plots, Array(frames.prefix(7)), all, full, soft, soft[2])
    }
    private static func river(_ y: Double) -> Double { let w = 2 * Double.pi / round; return 105 * sin(2 * w * y) + 26 * sin(5 * w * y + 1) }
    /// The same for the sparks: where the fireworks are from the camera, how high it is, and where it looks.
    static func seen(_ clock: Double) -> SIMD4<Float> { let one = pose(clock); return SIMD4(Float(one.fire.x - one.x), Float(one.fire.y - one.y), Float(one.high), Float(one.yaw)) }
    static func pose(_ clock: Double) -> Pose {
        let way = clock * pace, block = (way / Self.block).rounded(.down), turn = (river(way + 60) - river(way - 60)) / 120, c = clock.truncatingRemainder(dividingBy: 240)
        var pose = Pose(block: Int(block), x: river(way) + 9 * sin(clock * 0.05), y: way - block * Self.block, high: 128 + 22 * sin(clock * 0.031), yaw: atan(turn) * 0.9 + 0.05 * sin(clock * 0.023))
        if c > 180, c < 236 {
            let there = (clock - c + 180) * pace + 1000
            pose.since = c - 180
            pose.fire = (river(there), there - block * Self.block)
        }
        return pose
    }
    /// The newest picture that is done, and the same again, small and soft.
    func draw(_ clock: Double) -> [MTLTexture] {
        if let one = pending, one.buffer.status == .completed { (ready, pending) = (one.index, nil) }
        let jump = abs(clock - last)
        if jump < Self.rate * 0.9 || (pending != nil && jump < 0.5) { return [pictures[ready], hazes[ready]] }
        last = clock
        let mine = (ready + 1) % 2, pose = Self.pose(clock)
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return [pictures[ready], hazes[ready]] }
        func four(_ r: CGRect) -> SIMD4<Float> { SIMD4(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height)) }
        var say = Say()
        say.all = four(all)
        say.cam = SIMD4(Float(pose.x), Float(pose.y), Float(pose.high), Float(pose.yaw))
        say.info = SIMD4(Float(clock.truncatingRemainder(dividingBy: 7200)), Float(Double(pose.block % 48) * Self.block), Float(pose.since), 0)
        say.base = SIMD4(Int32(pose.block & 4095), Int32(frames.count), 0, 0)
        withUnsafeMutableBytes(of: &say.frames) { raw in
            let to = raw.bindMemory(to: SIMD4<Float>.self)
            for (index, frame) in frames.enumerated() { to[index] = four(frame) }
            to[7] = SIMD4(Float(pose.fire.x), Float(pose.fire.y), 0, 0)
        }
        encoder.setBytes(&say, length: MemoryLayout<Say>.stride, index: 0)
        encoder.setBuffer(plots, offset: 0, index: 1)
        encoder.setComputePipelineState(states[0])
        encoder.dispatchThreads(MTLSize(width: 192, height: 192, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.setComputePipelineState(states[1])
        encoder.setTexture(pictures[mine], index: 0)
        encoder.dispatchThreads(MTLSize(width: pictures[mine].width, height: pictures[mine].height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        MPSImageBilinearScale(device: queue.device).encode(commandBuffer: buffer, sourceTexture: pictures[mine], destinationTexture: small)
        let blur = MPSImageGaussianBlur(device: queue.device, sigma: 4)
        blur.edgeMode = .clamp
        blur.encode(commandBuffer: buffer, sourceTexture: small, destinationTexture: hazes[mine])
        buffer.commit()
        // After a jump there is no old picture that would do.
        if jump > 0.5 {
            buffer.waitUntilCompleted()
            (ready, pending) = (mine, nil)
        } else { pending = (mine, buffer) }
        return [pictures[ready], hazes[ready]]
    }
}

/// Something that takes a while, made on another core.
private final class HeatVisionLater<T>: @unchecked Sendable {
    private let group = DispatchGroup()
    private var made: T?
    init(_ make: @escaping @Sendable () -> T) { DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in made = make() } }
    func value(wait: Bool) -> T? { group.wait(timeout: wait ? .distantFuture : .now()) == .success ? made : nil }
}

/// Ice on a window. It is grown once, needle by needle: stems from the edges and from grains of dust, twigs on them, and needles on those, until they meet.
/// The picture says how bright each point is, when the ice gets there (0 to 1), and how thick it is.
private enum HeatVisionFrost {
    static let width = 1600, high = 900
    private struct Tip { var x, y, angle, bend, speed: Float; var left, order: Int32; var own: Int32; var gap, next: Float; var side: Float; var age: Int32 }
    /// Fast, and the same each time.
    private struct Dice { var state: UInt32; mutating func next() -> Float { state ^= state << 13; state ^= state >> 17; state ^= state << 5; return Float(state >> 8) / 16777216 } }

    static func grow(_ seed: UInt32) -> [UInt16] {
        let w = width, h = high, count = w * h
        var light = [Float](repeating: 0, count: count), when = [Float](repeating: 9, count: count), owner = [Int32](repeating: 0, count: count)
        var dice = Dice(state: seed &* 7919 &+ 13), tips: [Tip] = [], waiting: [(at: Int, tip: Tip)] = [], families: Int32 = 1
        func stem(_ x: Float, _ y: Float, _ angle: Float, _ length: Float, _ dice: inout Dice) -> Tip {
            families += 1
            return Tip(x: x, y: y, angle: angle, bend: (dice.next() - 0.5) * 0.011, speed: 0.8 + 0.5 * dice.next(), left: Int32(length), order: 0, own: families, gap: 5 + 4 * dice.next(), next: 6 + 6 * dice.next(), side: 0.86 + 0.24 * dice.next(), age: 0)
        }
        // From the edges, soon.
        let around = Float(2 * (w + h))
        for _ in 0..<210 {
            var s = dice.next() * around, x: Float = 0, y: Float = 0, angle: Float = 0
            if s < Float(w) { (x, y, angle) = (s, 1, .pi / 2) } else { s -= Float(w); if s < Float(w) { (x, y, angle) = (s, Float(h) - 2, -.pi / 2) } else { s -= Float(w); if s < Float(h) { (x, y, angle) = (1, s, 0) } else { (x, y, angle) = (Float(w) - 2, s - Float(h), .pi) } } }
            waiting.append((Int(260 * dice.next() * dice.next()), stem(x, y, angle + (dice.next() - 0.5) * 1.9, 170 + 520 * dice.next() * dice.next(), &dice)))
        }
        // From dust on the glass, later, in stars or in single feathers.
        for k in 0..<1500 {
            let x = dice.next() * Float(w), y = dice.next() * Float(h), edge = min(min(x, Float(w) - x), min(y, Float(h) - y)), first = dice.next() * 6.283, isStar = k % 11 == 0
            let at = Int(70 + edge * 0.75 + 420 * dice.next()), many = isStar ? 5 : 1
            for arm in 0..<many { waiting.append((at, stem(x, y, first + Float(arm) * 6.283 / Float(many) + (dice.next() - 0.5) * 0.4, isStar ? 60 + 120 * dice.next() : 60 + 260 * dice.next() * dice.next(), &dice))) }
        }
        waiting.sort { $0.at > $1.at }
        let longest = 900
        light.withUnsafeMutableBufferPointer { light in when.withUnsafeMutableBufferPointer { when in owner.withUnsafeMutableBufferPointer { owner in
            for turn in 0..<longest {
                while let one = waiting.last, one.at <= turn {
                    waiting.removeLast()
                    let i = Int(one.tip.y) * w + Int(one.tip.x)
                    if i >= 0, i < count, owner[i] == 0 { tips.append(one.tip) }
                }
                let now = Float(turn) / Float(longest)
                var born: [Tip] = [], k = 0
                while k < tips.count {
                    var one = tips[k]
                    one.angle += one.bend * one.speed + (dice.next() - 0.5) * (one.order == 0 ? 0.05 : 0.07)
                    let dx = cos(one.angle), dy = sin(one.angle)
                    one.x += dx * one.speed; one.y += dy * one.speed
                    one.left -= 1; one.age += 1
                    let ax = Int(one.x + dx * 2.6), ay = Int(one.y + dy * 2.6), px = Int(one.x), py = Int(one.y)
                    var isOver = one.left <= 0 || ax < 1 || ay < 1 || ax >= w - 2 || ay >= h - 2 || px < 1 || py < 1 || px >= w - 2 || py >= h - 2
                    // Ice stops where other ice is. The first steps are still on its own stem.
                    if !isOver, one.age > (one.order == 0 ? 3 : 5) { let met = owner[ay * w + ax]; isOver = met != 0 && (met != one.own || one.order > 0) }
                    if isOver { tips.swapAt(k, tips.count - 1); tips.removeLast(); continue }
                    let far = Float(one.left), strong: Float = one.order == 0 ? (0.62 + 0.38 * min(far / 90, 1)) * (0.35 + 0.65 * min(Float(one.age) / 40, 1)) : one.order == 1 ? 0.34 + 0.34 * min(far / 40, 1) : 0.22 + 0.16 * min(far / 10, 1)
                    let wide: Float = one.order == 0 ? 0.85 + 0.75 * min(far / 160, 1) : one.order == 1 ? 0.75 : 0.62, reach = one.order == 0 ? 2 : 1
                    for y in (py - reach)...(py + reach + 1) where y >= 0 && y < h { for x in (px - reach)...(px + reach + 1) where x >= 0 && x < w {
                        let ex = Float(x) - one.x, ey = Float(y) - one.y, d = (ex * ex + ey * ey) / (wide * wide), v = strong * exp(-d * 1.1), i = y * w + x
                        if v > light[i] { light[i] = v }
                        if v > 0.05, when[i] > now { when[i] = now }
                    } }
                    owner[py * w + px] = one.own
                    one.next -= one.speed
                    if one.next <= 0, one.order < 2 {
                        one.next = one.gap * (one.order == 0 ? 1 : 0.62) * (0.7 + 0.6 * dice.next())
                        // Longest in the middle of a stem, so that it looks like a feather.
                        let grownUp = min(Float(one.age) / 46, 1), length = one.order == 0 ? min(far * 0.46, 96) * (0.45 + 0.65 * dice.next()) * (0.25 + 0.75 * grownUp) : min(far * 0.55, 20) * (0.3 + 0.8 * dice.next())
                        if length > 2.5 {
                            for s in [Float(-1), 1] where dice.next() < (one.order == 0 ? 0.94 : 0.80) {
                                born.append(Tip(x: one.x, y: one.y, angle: one.angle + s * one.side * (one.order == 0 ? 1 : 0.95) + (dice.next() - 0.5) * 0.10, bend: -s * 0.0035 * (1 + dice.next()), speed: one.speed * (one.order == 0 ? 0.92 : 0.8), left: Int32(length), order: one.order + 1, own: one.own, gap: one.gap * 0.95, next: 4 + 3 * dice.next(), side: one.side, age: 0))
                            }
                        }
                    }
                    tips[k] = one
                    k += 1
                }
                tips += born
            }
            // Between the needles it freezes a little later.
            let slow: Float = 0.0042
            for y in 1..<h { for x in 1..<(w - 1) { let i = y * w + x; when[i] = min(when[i], min(when[i - 1], when[i - w]) + slow, min(when[i - w - 1], when[i - w + 1]) + slow * 1.41) } }
            for y in stride(from: h - 2, through: 0, by: -1) { for x in stride(from: w - 2, through: 1, by: -1) { let i = y * w + x; when[i] = min(when[i], min(when[i + 1], when[i + w]) + slow, min(when[i + w + 1], when[i + w - 1]) + slow * 1.41) } }
        } } }
        // Thickness: the light, made soft twice.
        var thick = light, other = light
        for _ in 0..<2 {
            let r = 4, part = 1 / Float(2 * r + 1)
            thick.withUnsafeMutableBufferPointer { a in other.withUnsafeMutableBufferPointer { b in
                for y in 0..<h { var sum: Float = 0; for x in -r..<w { if x + r < w { sum += a[y * w + x + r] }; if x - r - 1 >= 0 { sum -= a[y * w + x - r - 1] }; if x >= 0 { b[y * w + x] = sum * part } } }
                for x in 0..<w { var sum: Float = 0; for y in -r..<h { if y + r < h { sum += b[(y + r) * w + x] }; if y - r - 1 >= 0 { sum -= b[(y - r - 1) * w + x] }; if y >= 0 { a[y * w + x] = sum * part } } }
            } }
        }
        var out = [UInt16](repeating: 0, count: count * 4)
        out.withUnsafeMutableBufferPointer { out in
            for i in 0..<count {
                out[i * 4] = UInt16(min(light[i], 1) * 65535); out[i * 4 + 1] = UInt16(min(when[i], 1) * 65535); out[i * 4 + 2] = UInt16(min(max(thick[i] * 1.6, 0), 1) * 65535); out[i * 4 + 3] = 65535
            }
        }
        return out
    }
    /// Two windows, so that no two screens look the same.
    static func both() -> [[UInt16]] {
        var all = [[UInt16]](repeating: [], count: 2)
        all.withUnsafeMutableBufferPointer { nonisolated(unsafe) let to = $0; DispatchQueue.concurrentPerform(iterations: 2) { to[$0] = grow([3, 8][$0]) } }
        return all
    }
    static func texture(_ device: MTLDevice, _ pictures: [[UInt16]]) -> MTLTexture? {
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm, width: width, height: high, mipmapped: false)
        form.textureType = .type2DArray
        form.arrayLength = 2
        let all = device.makeTexture(descriptor: form)
        for (index, one) in pictures.enumerated() { all?.replace(region: MTLRegionMake2D(0, 0, width, high), mipmapLevel: 0, slice: index, withBytes: one, bytesPerRow: width * 8, bytesPerImage: 0) }
        return all
    }
}

private enum HeatVisionShader {
    static let sensor = """
    #include <metal_stdlib>
    using namespace metal;
    constexpr sampler soft(filter::linear, address::clamp_to_edge);
    struct Face { float4 place, nose, corners, info, more; };
    float rnd(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    float cloud(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f); return mix(mix(rnd(i), rnd(i + float2(1, 0)), f.x), mix(rnd(i + float2(0, 1)), rnd(i + 1), f.x), f.y); }
    float spot(float2 p, float r) { return exp(-dot(p, p) / (r * r)); }

    // Red: how warm. Green: the same picture as the camera's, but soft. Blue: warmth that stays behind. Alpha: a person.
    kernel void heatVisionSense(uint2 id [[thread_position_in_grid]], constant Face &f [[buffer(0)]], texture2d<float> bright [[texture(0)]], texture2d<float> tint [[texture(1)]],
                                texture2d<float> people [[texture(2)]], texture2d<float> old [[texture(3)]], texture2d<float, access::write> to [[texture(4)]]) {
        float2 size = float2(to.get_width(), to.get_height()), at = (float2(id) + .5) / size, px = 1. / size;
        float time = f.info.y, y = 0, who = 0, wide = 0; float2 c = 0;
        for (int i = 0; i < 12; i++) {
            float a = float(i) * 2.4, r = sqrt(float(i) + .5) * .62;
            float2 q = at + float2(cos(a), sin(a)) * r * px;
            y += bright.sample(soft, q).r; c += tint.sample(soft, q).rg;
            wide += bright.sample(soft, at + float2(cos(a), sin(a)) * r * px * 6.).r;
            who += people.sample(soft, at + float2(cos(a), sin(a)) * r * px * 1.3).r;
        }
        y = saturate((y / 12. * 255. - 16.) / 219.); wide = saturate((wide / 12. * 255. - 16.) / 219.); who /= 12.;
        c = (c / 12. * 255. - 128.) / 224.;
        // In heights of the picture, y up, and from the middle of the eyes, in distances between them.
        float2 p = float2(at.x * f.info.x, 1 - at.y);
        float s = sin(f.place.w), k = cos(f.place.w), w = max(f.place.z, .02);
        float2 e = p - f.place.xy; e = float2(e.x * k + e.y * s, e.y * k - e.x * s) / w;
        float sure = f.info.z, oval = smoothstep(1.25, .85, length((e - float2(0, -.42)) / float2(1.18, 1.62))) * sure;
        if (f.more.x < .5) who = max(oval, smoothstep(1.1, .8, length((e - float2(0, -4.1)) / float2(2.6, 2.6))) * sure);
        // Skin of any color is a little redder than gray, and never blue.
        float skin = smoothstep(.018, .055, c.y) * smoothstep(.035, -.02, c.x) * smoothstep(.05, .16, y);
        skin = saturate(max(skin * (.55 + .45 * oval), oval * smoothstep(.0, .035, c.y) * .9 + oval * .15));
        float neck = spot((e - float2(0, -2.15)) / float2(1.5, 1.), .75) * sure;
        // The room: cold, a little warmer at the top and where light falls.
        float room = .10 + .15 * wide + .05 * at.y * -1. + .05 + .10 * smoothstep(.80, 1., wide);
        // Clothes and hair keep some of it in, and folds show.
        float body = .41 + .22 * (y - wide) + .07 * wide + .05 * (cloud(p * 7.) - .5);
        body += .16 * neck * (1 - skin);
        float face = .765 + .22 * (y - wide) + .05 * (cloud(e * 1.7 + 5.) - .5);
        face += .07 * spot((e - float2(0, .62)) / float2(1.5, .7), .7) + .05 * neck;
        face -= .075 * (spot(e - float2(-.78, -.72), .42) + spot(e - float2(.78, -.72), .42));
        float2 n = (p - f.nose.xy) / w, ridge = (p - mix(f.nose.xy, f.place.xy, .38)) / w;
        face -= (.15 * spot(n * float2(1., .9), .30) + .06 * spot(ridge, .27)) * sure;
        float2 l = (p - f.corners.xy) / w, r = (p - f.corners.zw) / w;
        float corners = spot(l * float2(1., 1.2), .15) + spot(r * float2(1., 1.2), .15);
        face += .17 * corners * sure;
        // The heart, hardly to be seen.
        float beat = pow(.5 + .5 * sin(time * 6.9), 6.);
        face += .012 * beat;
        float warm = mix(body, face, skin);
        float t = mix(room, warm, smoothstep(.25, .75, who));
        // Warm air leaves through the nose and falls.
        float breath = max(sin(time * 1.5), 0.), away = max(-n.y, 0.);
        float2 b = float2(n.x / (.18 + .42 * away), (n.y + .25 + .75 * fract(time * .2387)) / .55);
        t += .11 * breath * exp(-dot(b, b)) * cloud(n * 3. + float2(0, time * 1.4)) * 1.6 * sure;
        float4 was = old.read(id);
        float stays = 0;
        if (f.info.w > .5) {
            // Warms up fast and cools down slowly.
            t = mix(was.r, t, t > was.r ? .45 : .22);
            y = mix(was.g, y, .8); who = mix(was.a, who, .5);
            stays = max(was.b * .985, smoothstep(.25, .75, who) * mix(.10, .24, skin));
        }
        to.write(float4(t, y, stays, who), id);
    }
    """

    static let tools = """
    // Chance from whole numbers, as the town has it.
    uint heatVisionMixed(uint3 v) { v = v * 1664525u + 1013904223u; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; v ^= v >> 16; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; return v.x ^ v.z; }
    float4 heatVisionFour(int2 c, int s) { uint m = heatVisionMixed(uint3(uint(c.x + 5000), uint(c.y & 4095), uint(s))), n = m * 747796405u + 2891336453u; return float4(m & 0xffffu, m >> 16, n & 0xffffu, n >> 16) / 65535.; }
    float3 heatVisionStep(constant float3 *all, float t) { float x = saturate(t) * 7.; int i = min(int(x), 6); float f = x - float(i); return mix(all[i], all[i + 1], f); }
    constant float3 heatVisionIron[8] = { float3(.004, .004, .022), float3(.055, .012, .24), float3(.27, .015, .47), float3(.60, .035, .50), float3(.88, .17, .24), float3(.99, .44, .045), float3(1., .76, .14), float3(1., .98, .84) };
    constant float3 heatVisionFull[8] = { float3(.012, .01, .07), float3(.05, .08, .44), float3(.0, .36, .72), float3(.02, .62, .50), float3(.36, .80, .10), float3(.98, .80, .05), float3(.98, .24, .05), float3(1., .90, .92) };
    // 0 iron, 1 white hot, 2 black hot, 3 full spectrum. Above 1 it glows.
    float3 heatVisionPick(float t, float which) {
        float over = max(t - 1., 0.);
        if (which < .5) return heatVisionStep(heatVisionIron, t) * (1 + over * .9);
        if (which < 1.5) { float g = saturate(t); g = g * (.34 + .66 * g); return float3(.95, .975, 1.) * (.008 + g) * (1 + over * .8); }
        if (which < 2.5) { float g = 1 - saturate(t); g = g * (.55 + .45 * g); return float3(.90, .94, .97) * g * .80 + .004; }
        return heatVisionStep(heatVisionFull, t) * (1 + over * .9);
    }
    float3 heatVisionColor(float t, constant World &u) {
        float3 c = heatVisionPick(t, u.values.y);
        return u.values.z < 1 ? mix(heatVisionPick(t, u.values.x), c, u.values.z) : c;
    }
    // A frond, or a crystal: a stem along y up to `len`, twigs on it, and twigs on these. How far the nearest line is, how far it is from the root on the way along the lines, and how thick lines are there.
    float3 heatVisionFrond(float2 q, float len, float gap, float slant, float seed) {
        float3 best = float3(length(float2(q.x, q.y - clamp(q.y, 0., len))), max(q.y, 0.), 1);
        float2 w = float2(sin(slant), cos(slant));
        float a = abs(q.x), side = q.x < 0 ? 17. : 71.;
        float n = round((q.y - a / w.x * w.y) / gap);
        for (int i = 0; i < 2; i++) {
            float k = n + (i == 0 ? 0. : (q.y - a / w.x * w.y) / gap > n ? 1. : -1.);
            float root = (k + (hash1(k + side + seed) - .5) * .5) * gap;
            if (root <= 0 || root >= len) continue;
            float some = hash1(k * 3.1 + side + seed), reach = (len - root) * .62 * (.35 + .65 * some) * smoothstep(-.1, .25, root / len);
            float2 e = float2(a, q.y - root);
            float t = dot(e, w), off = e.x * w.y - e.y * w.x + (some - .3) * 1.1 * t * t / len, s = clamp(t, 0., reach);
            float d = length(float2(off, t - s));
            if (d < best.x) best = float3(d, root + s, .35 + .45 * some);
            float small = gap * .42, m = round((t - abs(off) / w.x * w.y) / small), r2 = m * small;
            if (r2 > 0 && r2 < reach) {
                float far = (reach - r2) * (.25 + .4 * hash1(m * 5.3 + k + side + (off > 0 ? 3. : 0.)));
                float2 g = float2(abs(off), t - r2);
                float t2 = dot(g, w), s2 = clamp(t2, 0., far), d2 = length(float2(g.x * w.y - g.y * w.x, t2 - s2));
                if (d2 < best.x) best = float3(d2, root + r2 + s2, .15 + .35 * some);
            }
        }
        return best;
    }
    // A big cat that walks or runs to the right, 1 high at the shoulder, feet at y = 0. How far its edge is, and how warm it is there.
    float2 heatVisionLimb(float2 p, float2 a, float2 b, float ra, float rb) { float2 e = b - a, w = p - a; float h = saturate(dot(w, e) / dot(e, e)); return float2(length(w - e * h) - mix(ra, rb, h), h); }
    float heatVisionJoin(float a, float b, float k) { float h = saturate(.5 + .5 * (b - a) / k); return mix(b, a, h) - k * h * (1 - h); }
    float2 heatVisionCat(float2 p, float phase, float run) {
        if (abs(p.x) > 2.2 || p.y > 1.6 || p.y < -.25) return float2(1, 0);
        float s = sin(phase), c = cos(phase), bob = run * .10 * sin(phase + .6) + .015 * sin(phase * 2.);
        float2 hip = float2(-.56 + run * .10 * s, .80 + bob - run * .06 * c), chest = float2(.44 - run * .06 * s, .74 + bob + run * .09 * c);
        float2 mid = (hip + chest) * .5 + float2(0, -.035 + run * .13 * s);
        float d = heatVisionLimb(p, hip, mid, .20, .172).x;
        d = heatVisionJoin(d, heatVisionLimb(p, mid, chest, .172, .235).x, .12);
        // The shoulders stand out when it walks.
        d = heatVisionJoin(d, length(p - chest - float2(-.04, .15 + .02 * s)) - .10, .08);
        float2 head = chest + float2(.54, .15 - .03 * run + .025 * sin(phase * .5));
        d = heatVisionJoin(d, heatVisionLimb(p, chest + float2(.10, .06), head - float2(.03, .0), .185, .125).x, .10);
        float skull = min(length((p - head) / float2(1.10, .98)) - .145, heatVisionLimb(p, head + float2(.04, -.02), head + float2(.17, -.065), .105, .078).x);
        d = heatVisionJoin(d, skull, .05);
        d = heatVisionJoin(d, length((p - head - float2(-.065, .145)) / float2(.9, 1.)) - .042, .03);
        // Four legs of two bones and a paw. Which one, when it steps, and how far it is behind.
        for (int i = 0; i < 4; i++) {
            bool isFront = i > 1, isFar = i % 2 == 1;
            float f = phase + (run > .5 ? (isFront ? 2.5 : 0.) + (isFar ? .5 : 0.) : float(i == 0 ? 0 : i == 1 ? 2 : i == 2 ? 3 : 1) * 1.5708);
            float swing = sin(f), lift = max(cos(f), 0.);
            float2 top = isFront ? chest + float2(.02, -.08) : hip + float2(-.03, -.05);
            float a1 = (isFront ? -.12 : .32) + swing * mix(.36, .85, run), a2 = a1 + (isFront ? -.10 : -.72) - lift * mix(.75, 1.2, run) * (isFront ? 1. : .55) + (isFront ? 0. : swing * .12);
            float2 knee = top + float2(sin(a1), -cos(a1)) * .33, foot = knee + float2(sin(a2), -cos(a2)) * .35;
            foot.y = max(foot.y, .035);
            float2 g = heatVisionLimb(p, top, knee, isFront ? .130 : .168, .076), h = heatVisionLimb(p, knee, foot, .070, .050);
            float leg = heatVisionJoin(min(g.x, 1.), min(h.x, length((p - foot - float2(.045, .0)) / float2(1.5, 1.)) - .048), .03);
            leg += isFar ? .012 : 0.;
            d = heatVisionJoin(d, leg, .06);
        }
        float2 tail = hip + float2(-.15, .06), t1 = tail + float2(-.26, -.20 + run * .26 + .03 * s), t2 = t1 + float2(-.28, -.10 + run * .10 + .04 * sin(phase * .5 + 1.)), t3 = t2 + float2(-.22, .10 + .09 * sin(phase * .5)), t4 = t3 + float2(-.07, .15);
        d = heatVisionJoin(d, heatVisionLimb(p, tail, t1, .060, .042).x, .06);
        d = min(d, heatVisionJoin(heatVisionLimb(p, t1, t2, .042, .038).x, heatVisionJoin(heatVisionLimb(p, t2, t3, .038, .035).x, heatVisionLimb(p, t3, t4, .035, .030).x, .03), .03));
        // Round bodies look cooler at their rims. Hot: the face, the chest and the belly. Cool: ears, paws and the tail.
        float2 face = (p - head - float2(.09, -.01)) / float2(.16, .11), belly = (p - mid - float2(.04, -.09)) / float2(.42, .12), heart = (p - chest - float2(.02, -.05)) / float2(.20, .17), ear = (p - head - float2(-.065, .165)) / float2(.07, .06), nose = (p - head - float2(.24, -.05)) / float2(.05, .05);
        float t = .60 + .12 * sqrt(saturate(-d / .15)) + .08 * (noise2(p * 13.) - .5) + .32 * exp(-dot(face, face)) + .26 * exp(-dot(belly, belly)) + .14 * exp(-dot(heart, heart));
        t -= .26 * exp(-dot(ear, ear)) + .30 * exp(-dot(nose, nose)) + .17 * smoothstep(.52, .06, p.y) + .20 * smoothstep(-.08, -.62, p.x - hip.x);
        return float2(d, t);
    }

    """

    static let away = """
    // Which colors the walk-away has now: mostly the chosen ones. A slow front brings white for a while.
    float3 heatVisionScene(float t, float2 g, constant World &u) {
        if (u.values.y > .5) return heatVisionColor(t, u);
        float n = floor(u.time.z / 240.), c = u.time.z - n * 240., x = (g.x - u.all.x) / u.all.z * 6. - c + .6;
        float list[5] = { 1, 0, 0, 1, 0 };
        int i = int(n) % 5; float now = list[i], old = list[(i + 4) % 5];
        if (now == 1) t = pow(max(t, 0.), .72) * 1.12;
        if (now == old) return heatVisionPick(t, now);
        float f = x + .25 * (noise2(g / 90.) - .5);
        return mix(heatVisionPick(t, now), heatVisionPick(t, old), smoothstep(-.05, .15, f)) + float3(.35, .3, .28) * exp(-abs(f) * 9.);
    }
    // Rounder than the pixels of the sensor.
    float heatVisionRound(texture2d<float> t, float2 at) {
        float2 size = float2(t.get_width(), t.get_height()), p = at * size - .5, i = floor(p), f = p - i, a = (1 - f) * (1 - f) * (1 - f) / 6., d = f * f * f / 6., b = (4 - 6 * f * f + 3 * f * f * f) / 6., c = 1 - a - b - d, s0 = a + b, s1 = c + d, o0 = (i - .5 + b / s0) / size, o1 = (i + 1.5 + d / s1) / size;
        return (t.sample(smooth, o0).r * s0.x + t.sample(smooth, float2(o1.x, o0.y)).r * s1.x) * s0.y + (t.sample(smooth, float2(o0.x, o1.y)).r * s0.x + t.sample(smooth, o1).r * s1.x) * s1.y;
    }
    float3 heatVisionAway(Corner in, float2 bend, constant World &u, texture2d<float> town, texture2d<float> haze) {
        float time = u.time.z; float2 g = u.frame.xy + (in.at + bend) * u.frame.zw, at = (g - u.all.xy) / u.all.zw; at.y = 1 - at.y;
        float soft_ = heatVisionRound(town, at), sharp_ = town.sample(smooth, at).r, wide = haze.sample(smooth, at).r;
        // Edges are drawn a little sharper than they are, as such cameras do, and hot things spread.
        float t = soft_ + .85 * (sharp_ - soft_) + .20 * clamp(soft_ - wide, -.25, .25) + .16 * max(wide - .30, 0.);
        t += (hash2(floor(g / 2.) + floor(fract(time * 1.7) * 12.) * 17.) - .5) * .020 + (hash2(float2(floor(g.x / 2.), 3.)) - .5) * .007;
        float2 v = in.at - .5;
        t = (t - .035) * 1.20 * (1 - .22 * dot(v, v));
        // The clock jumps every two hours. The shutter closes over it.
        return heatVisionScene(t, g, u) * smoothstep(.2, 1.6, min(time, 7200. - time));
    }

    """

    static let city = """
    #include <metal_stdlib>
    using namespace metal;
    // all: the screens together. cam: x, y in its own block, height, where it looks. info: clock, y of that block along the river, seconds since the fireworks began, their place ahead.
    struct City { float4 all, cam, info; int4 base; float4 frames[8]; };
    constant float side = 96., wide = 44., far = 6200.;

    uint mixed(uint3 v) { v = v * 1664525u + 1013904223u; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; v ^= v >> 16; v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y; return v.x ^ v.z; }
    float one(int2 c, int s) { return float(mixed(uint3(uint(c.x + 5000), uint(c.y & 4095), uint(s))) & 0xffffffu) / 16777216.; }
    float4 four(int2 c, int s) { uint m = mixed(uint3(uint(c.x + 5000), uint(c.y & 4095), uint(s))), n = m * 747796405u + 2891336453u; return float4(m & 0xffffu, m >> 16, n & 0xffffu, n >> 16) / 65535.; }
    float grain2(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    float cloud(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f); return mix(mix(grain2(i), grain2(i + float2(1, 0)), f.x), mix(grain2(i + float2(0, 1)), grain2(i + 1), f.x), f.y); }
    float clouds(float2 p) { return cloud(p) * .55 + cloud(p * 2.1 + 7.) * .28 + cloud(p * 4.3 + 3.) * .17; }
    float cloud3(float3 p) { float i = floor(p.z), f = p.z - i; f = f * f * (3 - 2 * f); return mix(cloud(p.xy + i * 17.3), cloud(p.xy + (i + 1) * 17.3), f); }

    // The middle of the river. It comes back every 48 blocks.
    float river(float y) { const float w = 6.2831853 / 4608.; return 105. * sin(2. * w * y) + 26. * sin(5. * w * y + 1.); }

    // What stands on one block.
    struct Block { int kind; float high, tall; float4 r; int2 id; float2 mid; float bank; float4 v; };
    Block plot(int2 cell, constant City &c) {
        Block b; b.id = int2(cell.x, cell.y + c.base.x); b.mid = (float2(cell) + .5) * side; b.r = four(b.id, 1); b.v = four(b.id, 250);
        b.bank = abs(b.mid.x - river(b.mid.y + c.info.y));
        float2 k = float2(b.id.x, b.id.y & 4095);
        // Quarters: here towers, there houses. Highest near the water.
        float rich = clouds(k * .19 + 40.) + .30 * exp(-max(b.bank - 110., 0.) / 260.) - .10;
        if (b.bank < 122.) { b.kind = 0; b.high = 15.; b.tall = 0; return b; }
        if (b.r.x < .06) { b.kind = 1; b.high = 17.; b.tall = 0; }
        else if (b.r.x < .10 && rich < .55) { b.kind = 2; b.high = 24.; b.tall = 14. + 8. * b.r.y; }
        else if (rich > .56 && b.r.x < .80) { b.kind = 3; b.tall = 60. + 250. * b.r.y * b.r.y * smoothstep(.50, .85, rich) + 60. * b.r.z; b.high = b.tall + 60.; }
        else if (b.r.x < .52) { b.kind = 4; b.tall = mix(16., 62., rich * rich * 1.5); b.high = b.tall * 1.5 + 6.; }
        else if (b.r.x < .80) { b.kind = 5; b.tall = mix(9., 24., rich); b.high = b.tall * 1.35 + 5.; }
        else { b.kind = 6; b.tall = mix(15., 38., rich); b.high = b.tall + 6.; }
        return b;
    }
    int boxes(int kind) { return kind == 3 ? 7 : kind == 4 ? 8 : kind == 5 ? 12 : kind == 6 ? 6 : 0; }
    // Box number n: its middle, half its size, from where to where. part: 0 a house, 1 a machine on a roof, 2 a mast.
    void box(thread const Block &b, int n, thread float2 &m, thread float2 &h, thread float2 &z, thread int &part) {
        part = 0;
        if (b.kind == 3) {
            float4 r = four(b.id, 7); float2 a = 17. + 9. * r.xy, o = (r.zw - .5) * 2. * (32. - a);
            float low = 9. + 16. * b.r.w, mid_ = mix(.55, 1., step(.45, r.x) * .3 + .35 * r.y) * b.tall;
            if (n == 0) { m = 0; h = float2(33. - 5. * r.w, 33. - 5. * r.z); z = float2(0, low); }
            else if (n == 1) { m = o; h = a; z = float2(low - 1., mid_); }
            else if (n == 2) { m = o; h = a * float2(.62 + .3 * r.z, .62 + .3 * r.w); z = float2(mid_ - 1., b.tall); }
            else if (n == 3) { m = o + (r.yz - .5) * 5.; h = a * .34; z = float2(b.tall - 1., b.tall + 6.); part = 1; }
            else if (n == 4) { m = o; h = float2(.55); z = float2(b.tall, b.tall + (b.tall > 170. ? 48. : 9.)); part = 2; }
            else { float2 s = float2(n == 5 ? -1. : 1., n == 5 ? 1. : -1.) * (22. + 3. * r.xy); m = s; h = float2(3.4, 2.2) + 1.5 * r.zw; z = float2(low - .5, low + 3.); part = 1; }
        } else if (b.kind == 4) {
            int k = n & 3; float4 r = four(b.id, 20 + k); float2 s = float2(k & 1 ? 1. : -1., k & 2 ? 1. : -1.) * 17.8, a = 12.5 + 4.6 * r.xy; float t = b.tall * (.55 + .95 * r.z);
            if (n < 4) { m = s; h = a; z = float2(0, t); } else { m = s + (r.wx - .5) * a; h = float2(1.8, 2.8) + 2. * r.yx; z = float2(t - .5, t + 2.2 + 2.4 * r.w); part = 1; }
        } else if (b.kind == 5) {
            int k = n % 6; float4 r = four(b.id, 30 + k); float2 s = float2(float(k % 3) - 1., k > 2 ? .84 : -.84) * float2(23.6, 21.), a = float2(11.4, 12. + 4. * r.y); float t = b.tall * (.75 + .6 * r.z);
            if (n < 6) { m = s; h = a; z = float2(0, t); } else { m = s + (r.wx - .5) * a; h = float2(.9, .9) + 1.2 * r.yz; z = float2(t - .5, t + 1.2 + 2. * r.w); part = 1; }
        } else {
            float4 r = four(b.id, 41);
            if (n < 4) { bool up = n < 2; float s = n & 1 ? 1. : -1.; m = up ? float2(0, s * 26.) : float2(s * 26., 0); h = up ? float2(34.5, 8.) : float2(8., 18.5); z = float2(0, b.tall * (n == 2 ? .8 : 1.)); }
            else { m = float2(n == 4 ? -12. : 17., n == 4 ? 26. : -26.) + 9. * (r.xy - .5); h = float2(3.2, 1.8); z = float2(b.tall - .5, b.tall + 2.6); part = 1; }
        }
        m += b.mid;
    }

    // Soft steps that know how large a pixel is there.
    float band(float x, float a, float b, float px) { return smoothstep(a - px, a + px, x) * smoothstep(b + px, b - px, x); }

    float wall(float3 p, float3 n, thread const Block &b, int number, float2 z, float2 half_, float2 m, float px, float t) {
        float4 r = four(b.id, 60 + number); float2 q = p.xy - m;
        float u = abs(n.x) > .5 ? q.y : q.x, length_ = abs(n.x) > .5 ? half_.y : half_.x, up = p.z; int face = n.x > .5 ? 0 : n.x < -.5 ? 1 : n.y > .5 ? 2 : 3;
        // The west side still has the sun in it.
        float heat = .235 + .07 * (r.x - .5) + (face == 1 ? .085 : face == 0 ? -.035 : face == 3 ? .02 : -.01) + .11 * exp(-up / 13.);
        bool office = b.kind == 3 && number > 0; float floor_ = office ? 3.9 : 3.2, column = office ? 1.5 + 1.1 * r.z : 2.3 + .9 * r.z;
        // Some have bands of glass, some have fins from top to bottom.
        float4 make = four(b.id, 47); int look_ = office ? (make.x < .38 ? 1 : make.x < .66 ? 2 : 0) : make.x < .2 ? 1 : 0;
        float2 g = float2(u / column + .5, up / floor_), id = floor(g), f = fract(g); float2 e = float2(px / column, px / floor_);
        // A pixel that holds many windows sees their mean.
        float seen = saturate(1.6 - 1.5 * max(e.x, e.y)), rows = saturate(1.6 - 1.5 * e.y);
        float2 k = float2(id.x + 31. * float(face) + 400., id.y + 7. * float(number)) + float2(b.id.x & 63, b.id.y & 63) * 3.;
        float storey = grain2(float2(id.y * 1.7 + r.y * 90., r.x * 70.)), a = grain2(k), c = grain2(k + 91.);
        float life = office ? smoothstep(.62, .75, storey) * .32 + .20 * step(.80, a) : .34 * step(.58, a) * (.4 + .9 * c) + .07 * a;
        life += .30 * step(.965, c);
        float mean = office ? smoothstep(.62, .75, storey) * .32 + .04 : .115;
        // Rooms next to each other are often as warm as each other, and curtains hang in some.
        float rooms = grain2(floor(float2(k.x / 3.7, k.y)) + 17.); life = life * (.45 + .8 * rooms) * (1 - .55 * step(.6, c) * smoothstep(.3, .7, f.y));
        float open = (look_ == 1 ? 1 - .5 * band(abs(f.x - .5), .46, .6, e.x) : band(f.x, look_ == 2 ? .24 : .17, look_ == 2 ? .76 : .83, e.x)) * (look_ == 2 ? 1 - .75 * band(f.y, -.1, .2, e.y) : band(f.y, look_ == 1 ? .40 : .30, .86, e.y)), glass = -.060 + life * (.55 + .55 * exp(-dot(f - float2(.5, .35), f - float2(.5, .35)) * 5.));
        heat += mix(mean * .40, open * glass, seen) + rows * .045 * smoothstep(.16 + e.y, .0, f.y) + (look_ == 2 ? .05 * seen * band(abs(f.x - .5), .40, .6, e.x) : 0.);
        // Where ceilings and stairs lie, warmth leaks.
        float stair = (r.w - .5) * length_ * 1.4; heat += .13 * step(.35, r.w) * smoothstep(1.5 + px, .6, abs(u - stair)) * (.6 + .4 * cloud(float2(up * .3, r.x * 30.)));
        if (up < 5.2 && number < 6) heat += .26 * step(.35, grain2(float2(floor(u / 7.), r.y * 50.))) * band(up, .8, 4.2, px);
        heat += .035 * smoothstep(1.1 + px, 0., length_ - abs(u)) + .055 * (cloud(float2(u * .35 + r.x * 40., up * .13)) - .5);
        return heat;
    }
    float roof(float3 p, thread const Block &b, int number, float2 half_, float2 m, float px) {
        float4 r = four(b.id, 60 + number); float2 q = p.xy - m, e = half_ - abs(q); float edge = min(e.x, e.y);
        // Nothing is as cold as a roof under a clear sky.
        float heat = .085 + .07 * r.y + .09 * (clouds(q * .22 + r.x * 50.) - .5) + .03 * smoothstep(.3, .0, abs(fract(q.x / 3.1) - .5) - px * .1) * saturate(1.5 - px);
        heat += .13 * smoothstep(1.1 + px, .3, edge) - .035 * exp(-max(edge - 1., 0.) * .8);
        for (int i = 0; i < 3; i++) {
            float4 v = four(b.id, 90 + number * 4 + i); float2 d = q - (v.xy - .5) * 1.7 * half_;
            // Vents, and the warm trace that wind draws behind them.
            float s = .5 + 1.1 * v.z; heat += (.30 + .5 * v.w) * exp(-dot(d, d) / (s * s + px * px)) * s * s / (s * s + px * px);
            heat += .12 * v.w * exp(-abs(d.y) / 1.3) * exp(-max(d.x, 0.) / 7.) * step(0., d.x);
        }
        return heat;
    }

    // Boxes on wheels. x along the street, y across it.
    float2 slab(float3 o, float3 inv, float3 a, float3 b) { float3 u = (a - o) * inv, v = (b - o) * inv, l = min(u, v), h = max(u, v); return float2(max(max(l.x, l.y), l.z), min(min(h.x, h.y), h.z)); }
    // A street, its cars and who walks there. s along it, q across, d the ray in the same directions. Gives the heat, and changes t where something stands on it.
    float street(float3 o, float3 d, float s, float q, int2 id, float time, float px, float turn_, thread float &t) {
        float heat = .335 + .085 * smoothstep(7., 5., abs(q)) + .05 * (cloud(float2(s * .16, q * .5) + float(id.x & 31) * 9.) - .5);
        // Tires leave two warm lines in each lane.
        heat += .045 * (exp(-pow((abs(abs(q) - 2.2) - .8) / (.35 + px), 2.))) / (1 + px);
        heat -= .045 * band(abs(q), 6.4, 9., px) + .05 * exp(-pow((abs(q) - 6.4) / (.25 + px * .5), 2.)) / (1 + px * 2.);
        // Paint is cooler than the asphalt.
        heat -= .06 * band(abs(q), 0., .12, px * .5) * step(.45, fract(s / 9.)) / (1 + 3. * px);
        float hatch = min(fract(s / side), 1 - fract(s / side)) * side; heat -= .05 * band(hatch, 9.6, 12.4, px) * step(.5, fract(q / 1.3)) * step(abs(q), 6.) / (1 + px);
        float3 inv = 1. / d; float hot = 0;
        for (int lane = 0; lane < 4; lane++) {
            bool parked = lane > 1; float dir = lane & 1 ? 1. : -1., mid_ = dir * (parked ? 5.2 : 2.2), long_ = parked ? 8. : 24.;
            // Where the ray is as high as a hood.
            float back = d.z < -.001 ? .7 / d.z : 0., along = s + d.x * back;
            float drive = parked ? 0. : dir * time * (9. + 4. * one(id, 300 + lane)), w = (along - drive) / long_, slot = floor(w);
            float h = grain2(float2(fmod(slot + 7680., parked ? 576. : 192.) + 3., float(id.x & 63) * 7. + float(lane) * 3. + float(id.y & 63) * (turn_ > 0 ? 0. : 5.))), h2 = fract(h * 57.31);
            if (h > (parked ? .55 : .50)) continue;
            float mid2 = (slot + .5) * long_ + drive + (h2 - .5) * (parked ? 1. : 13.), x = (s - mid2) * dir, y = q - mid_;
            bool bus = !parked && h2 > .93; float len = bus ? 5.6 : 2.25, tall_ = bus ? 3. : 1.42, wide_ = bus ? 1.25 : .92;
            float warm = parked ? step(.82, h2) * .75 : 1.;
            // Under it, and what it blows out.
            hot += warm * (.34 * smoothstep(1.5 + px, .4, abs(y)) * smoothstep(len + .8 + px, len - .6, abs(x)) + (parked ? 0. : .13 * exp(min(x + len, 0.) / 9.) * step(x, -len) * exp(-y * y / (1.2 + px * px))));
            float2 g = slab(o, inv, float3(mid2 - s - len, mid_ - q - wide_, 0.), float3(mid2 - s + len, mid_ - q + wide_, tall_ * (.62)));
            float2 g2 = slab(o, inv, float3(mid2 - s - (bus ? len : 1.35 + .2 * dir), mid_ - q - wide_ * .86, .5), float3(mid2 - s + (bus ? len : 1.35 - .2 * dir), mid_ - q + wide_ * .86, tall_));
            bool on = g.x < g.y, on2 = g2.x < g2.y; if (!on && !on2) continue;
            float hit = on && on2 ? min(g.x, g2.x) : on ? g.x : g2.x; if (hit > t || hit < -90.) continue;
            float3 at = o + d * hit; float hx = (at.x + s - mid2) * dir, hy = at.y + q - mid_;
            float body = .27 + .06 * h2; bool cabin = on2 && at.z > tall_ * .6;
            body = cabin ? (at.z > tall_ - .1 ? .22 : .32) : body;
            if (!cabin) body += warm * (.75 * smoothstep(.7, 1.6, hx) * exp(-hy * hy * 1.1) + .30 * smoothstep(.55, .3, at.z) * smoothstep(.9, .3, abs(abs(hx) - 1.4)));
            if (bus) body = .30 + .28 * band(at.z, 1.3, 2.4, .1) + .6 * smoothstep(-4., -5.2, hx);
            t = hit; hot = 0; heat = body;
        }
        heat += hot;
        // Somebody walks.
        for (int k = 0; k < 2; k++) {
            float dir = k ? 1. : -1., lane = dir * 7.8, w = (s + d.x * (d.z < -.001 ? .9 / d.z : 0.) - dir * time * 1.25) / 5., slot = floor(w), h = grain2(float2(fmod(slot + 9216., 921.) + 11., float(id.x & 63) * 3. + float(k) + float(id.y & 63) * (turn_ > 0 ? 0. : 5.)));
            if (h > .30) continue;
            float2 a = float2((slot + .3 + .8 * h) * 5. + dir * time * 1.25 - s, lane + (fract(h * 77.) - .5) * 1.6 - q);
            // The nearest that the ray comes to an upright line.
            float z = clamp((dot(a, d.xy)) / max(dot(d.xy, d.xy), 1e-4) * d.z, .25, 1.6); float3 e = float3(a, z), v = e - d * dot(e, d); float r = length(v), w2 = .24 + .10 * smoothstep(1.5, 1.1, z) + px * .55;
            heat += .08 * exp(-dot(a, a) / 1.4); heat = mix(heat, mix(.55, .95, smoothstep(.5, 1.4, z)), smoothstep(w2 * 1.25, w2 * .55, r) * min(1., .75 / (px + .3)));
        }
        return heat;
    }

    float plume(float3 o, float3 d, float2 at, float low, float high, float size, float time, float t) {
        float2 e = at - o.xy; float dd = max(dot(d.xy, d.xy), 1e-5), c = dot(e, d.xy) / dd;
        // The wind takes it along.
        float z = o.z + d.z * c - low; if (c < 0 || c > t || z < -4. || z > high) return 0;
        e += float2(.42, .16) * max(z, 0.) * (.7 + .3 * sin(time * .2 + at.x)); c = dot(e, d.xy) / dd; if (c > t) return 0;
        float3 p = o + d * c; float r = size * (.8 + max(z, 0.) * .085 / size * 2.2), x = length(e - d.xy * c) / r;
        if (x > 2.2) return 0;
        float across = dot(e - d.xy * c, normalize(float2(-d.y, d.x))), n = cloud3(float3(float2(across + at.x, z * .8 - time * 2.6) / (r * .85 + 1.), time * .22 + at.y * .1));
        float n2 = cloud(float2(across, (z - time * 4.2) * .7) / (r * .32 + .4) + 9. + at.y);
        return exp(-x * x * 1.3) * smoothstep(.22, .75, n * .7 + n2 * .42) * exp(-z / (high * .33)) * smoothstep(-2., 1.5, z);
    }

    // Shells over the river: where number k bursts, seen from the camera's block, and when.
    // All blocks in sight, worked out once for each picture.
    constant int around = 192;
    kernel void heatVisionPlots(uint2 id [[thread_position_in_grid]], constant City &c [[buffer(0)]], device Block *to [[buffer(1)]]) { to[id.y * around + id.x] = plot(int2(id) - around / 2, c); }
    int place(int2 cell) { int2 i = clamp(cell + around / 2, 0, around - 1); return i.y * around + i.x; }

    float4 shell(int k, constant City &c) { float4 r = four(int2(k, 77), 5); return float4(c.frames[7].x + (r.x - .5) * 190., c.frames[7].y + (r.y - .5) * 170., 70. + 105. * r.z, 2.6 + float(k) * 1.45 + r.w * .9 - (k > 17 ? float(k - 17) * 1.1 : 0.)); }

    float sky(float3 d, constant City &c) {
        float up = max(d.z, 0.), t = .035 + .15 * exp(-up * 13.);
        float2 p = d.xy / (up + .055); t += .15 * exp(-up * 2.) * smoothstep(.40, .80, clouds(p * .42 + float2(c.info.x * .006, 3.))) * smoothstep(.0, .06, up);
        // The moon is hot by day and still warm on its rim.
        float2 m = float2(atan2(d.x, d.y) - .62, d.z / length(d.xy) - .062); float r = length(m) / .0125;
        t += (.52 + .16 * clouds(m * 190.)) * smoothstep(1.06, .94, r) + .05 * exp(-max(r - 1., 0.) * .9);
        return t;
    }

    // The heat that comes along one ray, and how far away it is.
    float2 look(float3 o, float3 d, float spread, int steps, bool first, constant City &c, const device Block *all) {
        float time = c.info.x, floor_ = d.z < -1e-4 ? -o.z / d.z : 1e9, best = min(floor_, far), heat = -1, add = 0; float3 inv = 1. / (d + float3(d == 0.) * 1e-6);
        int2 cell = int2(floor(o.xy / side)), step_ = int2(d.x > 0 ? 1 : -1, d.y > 0 ? 1 : -1);
        float2 next = (float2(cell) + float2(d.x > 0 ? 1. : 0., d.y > 0 ? 1. : 0.)) * side, side_ = (next - o.xy) * inv.xy, delta = abs(side * inv.xy); float in = 0;
        for (int i = 0; i < steps; i++) {
            float out = min(side_.x, side_.y); if (in > best) break;
            float za = o.z + d.z * in, zb = o.z + d.z * min(out, best), low = min(za, zb);
            if (low < 370.) {
                Block b = all[place(cell)];
                if (low < b.high) {
                    int many = boxes(b.kind);
                    for (int n = 0; n < many; n++) {
                        float2 m, h, z; int part; box(b, n, m, h, z, part);
                        float2 g = slab(o, inv, float3(m - h, z.x), float3(m + h, z.y));
                        if (g.x > g.y || g.x < 0 || g.x >= best) continue;
                        best = g.x; float3 p = o + d * best; float px = best * spread;
                        float3 e = abs((p - float3(m, (z.x + z.y) * .5)) / float3(h, (z.y - z.x) * .5)); float4 r = four(b.id, 160 + n);
                        if (part == 2) heat = .30 + .5 * smoothstep(z.y - 4., z.y, p.z);
                        else if (part == 1) {
                            float2 q = (p.xy - m) / h; bool top = e.z > e.x && e.z > e.y; float2 qm = (p.xy - m) / 3.6; float fan = length(fract(qm) - .5) + 9. * step(1., max(abs(q.x), abs(q.y)) + .12);
                            heat = top ? .30 + (.25 + .55 * r.x) * smoothstep(.40, .30, fan) * (.6 + .4 * smoothstep(.05, .12, fan)) : .26 + .28 * r.x * (.5 + .5 * step(.5, fract(p.z * 2.2))) * step(.3, r.y);
                        }
                        else if (e.z > e.x && e.z > e.y) heat = roof(p, b, n, h, m, px * 1.2);
                        else heat = wall(p, e.x > e.y ? float3(sign(p.x - m.x), 0, 0) : float3(0, sign(p.y - m.y), 0), b, n, z, h, m, px, best);
                    }
                    if (b.kind == 2) for (int n = 0; n < 4; n++) {
                        // Tanks show how full they are.
                        float4 r = four(b.id, 200 + n); float2 m = b.mid + float2(n & 1 ? 18. : -18., n & 2 ? 18. : -18.), w = o.xy - m; float R = 12. + 4. * r.x, A = dot(d.xy, d.xy), B = dot(w, d.xy), D = B * B - A * (dot(w, w) - R * R); if (D < 0) continue;
                        float s = sqrt(D), t0 = (-B - s) / A, z = o.z + d.z * t0, top = b.tall * (.7 + .5 * r.y);
                        if (z > top) { t0 = (top - o.z) * inv.z; z = top; if (length(w + d.xy * t0) > R) continue; }
                        if (z < 0 || t0 < 0 || t0 >= best) continue;
                        best = t0; float3 p = o + d * t0; bool lid = z > top - .01; float2 q = p.xy - m;
                        heat = lid ? .16 + .05 * smoothstep(.2, .0, abs(fract(length(q) / 4.) - .5)) + .12 * smoothstep(R - 1.2, R, length(q)) : .24 + (.16 + .16 * r.w) * smoothstep(top * r.z + .8, top * r.z - .8, z) + .04 * smoothstep(.15, 0., fract(z / 2.8));
                    }
                    if (b.kind < 2) {
                        // Trees: rows at the water, many in a park.
                        float ta = max(in, d.z < 0 ? (15.5 - o.z) * inv.z : in), tb = min(out, best); const float room = 12.;
                        float s = ta + .001; int2 mine = int2(floor((o.xy + d.xy * s) / room));
                        for (int k = 0; k < 12 && s < tb; k++) {
                            float2 v = ((float2(mine) + float2(d.x > 0 ? 1. : 0., d.y > 0 ? 1. : 0.)) * room - o.xy) * inv.xy; float leave = min(v.x, v.y);
                            float4 r = four(int2(mine.x, mine.y + c.base.x * 8), 230); float3 m = float3((float2(mine) + .32 + .36 * r.xy) * room, 6.4 + 1.8 * r.z); float R = 3.3 + 1.9 * r.w, from = abs(m.x - river(m.y + c.info.y)); float2 in_ = side * .5 - abs(fract(m.xy / side) * side - side * .5);
                            if (from > wide + 9. + R && min(in_.x, in_.y) > 9.5 + R * .5 && r.w > (b.kind == 1 ? .18 : .30)) {
                                float3 w = o - m; float B = dot(w, d), near = length(w + d * -B);
                                if (near < R * 1.3) {
                                    float3 at = w - d * B; float lump = cloud(float2(atan2(at.y, at.x) * 3.2 + r.x * 50., at.z * .9)) * .55 + cloud(float2(atan2(at.y, at.x) * 8. + r.y * 50., at.z * 2.3)) * .3; float R2 = R * (.72 + .5 * lump), D = R2 * R2 - near * near;
                                    if (D > 0) {
                                        float hit = -B - sqrt(D); if (hit > 0 && hit < best) {
                                            float3 n = (w + d * hit) / R2, p = o + d * hit; float leaf = cloud(p.xy * 1.3 + p.z * .7) * .6 + cloud(p.xz * 2.9 + p.y) * .4;
                                            best = hit; heat = .245 + .085 * (leaf - .5) * saturate(2.2 - best * spread * 1.5) - .075 * n.z + .035 * -n.x + .03 * r.z;
                                        }
                                    }
                                }
                            }
                            s = leave + .001; if (v.x < v.y) mine.x += step_.x; else mine.y += step_.y;
                        }
                    }
                }
                // A railway on pillars, straight through the town and over the water. Every eighth street.
                int lane = b.id.y & 7; bool lower = lane == 3, upper = lane == 2;
                if ((lower || upper) && low < 20.) {
                    float y = float(cell.y + (upper ? 1 : 0)) * side; float2 g = slab(o, inv, float3(o.x + d.x * in - 200., y - 4.6, 9.4), float3(o.x + d.x * in + 200., y + 4.6, 11.));
                    if (g.x < g.y && g.x > 0 && g.x < best) {
                        best = g.x; float3 p = o + d * best; float q = p.y - y; bool top = p.z > 10.95;
                        heat = top ? .24 + .05 * (cloud(p.xy * .7) - .5) + .20 * exp(-pow((abs(abs(q) - 2.2) - .75) / (.12 + best * spread * .5), 2.)) / (1 + best * spread * 1.5) : .30 + .03 * step(.5, fract(p.x / 12.));
                    }
                    float gx = o.x + d.x * (best < far ? best : in), post = (floor(gx / 24.) + .5) * 24.; g = slab(o, inv, float3(post - 1., y - 1., 0.), float3(post + 1., y + 1., 9.5)); if (g.x < g.y && g.x > 0 && g.x < best) { best = g.x; heat = .27; }
                    for (int k = 0; k < 2; k++) {
                        float dir = k ? 1. : -1., len = 62., lap = 2300., x = (fract(dir * time * 21. / lap + one(int2(b.id.y - (lower ? 0 : -1), k), 8)) - .5) * lap;
                        g = slab(o, inv, float3(x - len, y + dir * 2.2 - 1.45, 11.3), float3(x + len, y + dir * 2.2 + 1.45, 14.8));
                        if (g.x < g.y && g.x > 0 && g.x < best) {
                            best = g.x; float3 p = o + d * best; float s = p.x - x, car = fract((s + len) / 20.67), z = p.z - 11.3; float px = best * spread;
                            heat = z > 3.45 ? .26 + .5 * smoothstep(.10, .05, abs(car - .5)) * step(abs(p.y - y - dir * 2.2), .7) : .34 + .42 * band(z, 1.3, 2.7, px * .5) * mix(.6, step(.25, fract(s / 2.6)), saturate(1.5 - px * .8)) + .55 * smoothstep(.8, .2, z) * smoothstep(.30, .22, abs(abs(car - .5) - .33) * 3.);
                            heat -= .14 * smoothstep(.02, .0, min(car, 1 - car));
                        }
                    }
                }
                // Bridges for cars, between two towers.
                bool atLow = lane == 0 || lane == 5, atHigh = lane == 7 || lane == 4;
                if ((atLow || atHigh) && low < 66. && b.bank < 190.) {
                    float y = float(cell.y + (atHigh ? 1 : 0)) * side, mid_ = river(y + c.info.y); int2 id = int2(777, b.id.y + (atHigh ? 1 : 0));
                    float2 g = slab(o, inv, float3(mid_ - 74., y - 9., 7.6), float3(mid_ + 74., y + 9., 9.2));
                    if (g.x < g.y && g.x > 0 && g.x < best) {
                        best = g.x; float3 p = o + d * best;
                        if (p.z > 9.15) { float t = 0.; heat = street(float3(0), d, p.x, p.y - y, id, time, best * spread, 0., t); best += t; } else heat = .33 + .05 * step(.7, fract(p.x / 6.));
                    }
                    for (int k = 0; k < 2; k++) {
                        // Down to the street on both sides.
                        float s = k ? 1. : -1., m = 9.2 / 46., t = (m * (120. - s * (o.x - mid_)) - o.z) / (d.z + m * s * d.x); float3 p = o + d * t; float x = s * (p.x - mid_);
                        if (t > 0 && t < best && x > 73.9 && x < 120. && abs(p.y - y) < 9.) { float t2 = 0.; best = t; heat = street(float3(0), d, p.x, p.y - y, id, time, best * spread, 0., t2); best += t2; }
                        t = (y - 9. * sign(d.y) - o.y) * inv.y; p = o + d * t; x = s * (p.x - mid_); if (t > 0 && t < best && x > 73.9 && x < 120. && p.z > 0 && p.z < m * (120. - x)) { best = t; heat = .29 + .03 * cloud(p.xz * .6); }
                    }
                    for (int k = 0; k < 4; k++) {
                        float x = mid_ + (k & 1 ? 1. : -1.) * 40., yy = y + (k & 2 ? 1. : -1.) * 9.8;
                        g = slab(o, inv, float3(x - 1.8, yy - 1.3, 0.), float3(x + 1.8, yy + 1.3, 47.)); if (g.x < g.y && g.x > 0 && g.x < best) { best = g.x; heat = .27 + .10 * smoothstep(44., 47., o.z + d.z * best) + .04 * smoothstep(.1, 0., fract((o.z + d.z * best) / 6.)); }
                    }
                    // Blocks that hold the ends of the ropes, where the ramps begin.
                    for (int k = 0; k < 4; k++) {
                        float x = mid_ + (k & 1 ? 1. : -1.) * 74.4, yy = y + (k & 2 ? 1. : -1.) * 9.8;
                        g = slab(o, inv, float3(x - 1.5, yy - .8, 7.), float3(x + 1.5, yy + .8, 10.8)); if (g.x < g.y && g.x > 0 && g.x < best) { best = g.x; heat = .29; }
                    }
                    if (abs(d.y) > .01) for (int k = 0; k < 2; k++) {
                        float yy = y + (k ? 1. : -1.) * 9.8, t = (yy - o.y) * inv.y; if (t < 0 || t > best) continue;
                        float3 p = o + d * t; float x = p.x - mid_, ax = abs(x), hang = ax < 40. ? 14. + 32. * (x / 40.) * (x / 40.) : 46. - (ax - 40.) * 1.05, px = t * spread * .7;
                        float rope = smoothstep(.34 + px, .10, abs(p.z - hang)) + .5 * smoothstep(.12 + px * .7, .0, abs(fract(x / 5.) - .5) * 5.) * step(9., p.z) * step(p.z, hang) / (1 + px * 2.); if (ax < 74.6 && rope > 0) add = max(add, .13 * saturate(rope) * step(t, best));
                    }
                }
                // Steam out of the street, and from the tops of towers.
                float4 v = b.v;
                if (first && b.bank > 80. && in < 3600. && low < b.tall + 80.) {
                    if (v.x < .20) add += .50 * plume(o, d, (float2(cell)) * side + float2(3., 11. + 60. * v.y), 0., 46., 1.7, time, best);
                    if (b.kind == 3 && v.z < .62) add += .42 * plume(o, d, b.mid + (v.xy - .5) * 14., b.tall + 5., 70., 3.4, time, best);
                    else if (b.kind > 3 && v.z < .30) add += .36 * plume(o, d, b.mid + (v.xy - .5) * 44., b.tall * .9, 34., 1.5, time, best);
                }
            }
            if (d.z > 0 && zb > 370.) break;
            in = out; if (side_.x < side_.y) { cell.x += step_.x; side_.x += delta.x; } else { cell.y += step_.y; side_.y += delta.y; }
        }
        if (heat < 0) {
            if (floor_ > far) { heat = sky(d, c); best = far * 3.; }
            else {
                best = floor_; float3 p = o + d * best; float px = best * spread * (1. + .6 / max(-d.z * 3., .25)) * .8, w = p.x - river(p.y + c.info.y), a = abs(w); float y = p.y + c.info.y;
                float2 q = fract(p.xy / side + .5) * side - side * .5; int2 at = int2(floor(p.xy / side + .5)); at.y += c.base.x;
                if (a < wide) heat = -2.;
                else if (a < wide + 13.) {
                    // The quay, with lamps and people.
                    heat = .33 + .05 * (cloud(float2(a, y) * .5) - .5) + .16 * smoothstep(1.2 + px, .2, a - wide) - .04 * smoothstep(.12, 0., fract(y / 6.) - .02) / (1 + px);
                    float s2 = y, w2 = (a - wide - 6.) + 7.8; float2 d2 = float2(d.y, d.x * sign(w)); 
                    for (int k = 0; k < 2; k++) {
                        float dir = k ? 1. : -1., u = (s2 - dir * time * 1.2) / 6., slot = floor(u), h = grain2(float2(fmod(slot + 7680., 768.) + 5., w > 0 ? 3. + float(k) : 8. + float(k))); if (h > .26) continue;
                        float2 e = float2((slot + .2 + h) * 6. + dir * time * 1.2 - s2, 7.8 + (float(k) - .5) * 4. + fract(h * 31.) * 2. - w2); float3 dd = float3(d2, d.z); float z = clamp(dot(e, d2) / max(dot(d2, d2), 1e-4) * d.z, .25, 1.6); float3 v = float3(e, z); v -= dd * dot(v, dd); float r = .26 + px * .5; heat += .10 * exp(-dot(e, e) / 1.6); heat = mix(heat, mix(.56, .92, smoothstep(.5, 1.4, z)), smoothstep(r * 1.25, r * .5, length(v)) * min(1., .75 / (px + .3)));
                    }
                }
                else if (min(abs(q.x), abs(q.y)) < 9.) {
                    bool along = abs(q.x) < abs(q.y); float t = 0; int2 id = along ? int2(at.x, 9) : int2(at.y, at.y >> 3);
                    if (max(abs(q.x), abs(q.y)) < 9.) { float2 z = abs(q); heat = .40 + .05 * (cloud(p.xy * .3) - .5) + .02 * exp(-pow((abs(min(z.x, z.y) - 2.2) - .8) / .4, 2.)) - .055 * smoothstep(12.2 - px, 12.2 + px, z.x + z.y); }
                    else heat = along ? street(float3(0), float3(d.y, d.x, d.z), y, q.x, id, time, px, 1., t) : street(float3(0), d, p.x, q.y, int2(at.y & 63, 5), time, px, 1., t);
                    best += t;
                    // Lids of drains.
                    float2 g = q - float2(3., 11. + 60. * four(int2(at), 250).y); heat += .5 * exp(-dot(g, g) / (.6 + px * px)) / (1 + px * px) * step(four(int2(at), 250).x, .2);
                }
                else {
                    Block b = all[place(int2(floor(p.xy / side)))]; float n = clouds(p.xy * .11 + float2(b.id.x & 31, b.id.y & 31) * 5.) - .5, fine = cloud(p.xy * 1.7) - .5;
                    heat = b.kind < 2 ? .225 + .10 * n + .04 * fine * saturate(1.5 - px) + .10 * smoothstep(1.4 + px, .6, abs(fract((p.x + p.y * .7 + 9. * sin(p.y * .06)) / 46.) - .5) * 46.) : .30 + .07 * n + .02 * fine;
                    if (b.kind == 6) heat += .05;
                }
                // Lamps along the streets, small and hot.
                if (first && a > wide + 5. && best > 30.) {
                    float s = (7.5 - o.z) * inv.z; float3 g = o + d * s; float2 r = fract(g.xy / side + .5) * side - side * .5; bool along = abs(r.x) < abs(r.y); float u = along ? r.y : r.x, v = along ? r.x : r.y;
                    float2 e = float2(u - (floor(u / 24.) + .5) * 24., abs(v) - 7.); float3 k = along ? float3(e.y * sign(v), e.x, 0) : float3(e.x, e.y * sign(v), 0); k -= d * dot(k, d); float R = .35 + s * spread * .8;
                    add += .55 * exp(-dot(k, k) / (R * R)) * step(abs(v), 11.) * step(12., abs(u)) * min(1., 1.4 / (s * spread + .6));
                }
            }
        }
        // Fireworks light nothing here, but their smoke is hot.
        float3 show = float3(c.frames[7].xy, 135.) - o; float ahead = dot(show, d); if (c.info.z > 0. && ahead > 0. && length(show - d * ahead) < 290.) for (int k = 0; k < 24; k++) {
            float4 s = shell(k, c); float age = c.info.z - s.w; if (age < 0 || age > 13.) continue;
            float3 e = s.xyz + float3(3.2, 1., -1.2) * age - o; float z = dot(e, d); if (z < 0 || z > best) continue;
            float r = 30. + 46. * (1 - exp(-age * 1.3)) + 2. * age, x = length(e - d * z); if (x > r * 1.5) continue;
            float2 smoke = float2(dot(e - d * z, normalize(float3(d.y, -d.x, 0))), (e - d * z).z) + 400.;
            float n = clouds(smoke / 21. + float(k) * 5. + age * .06) * .6 + clouds(smoke.yx / 10. + float(k) * 3.) * .4;
            add += (.34 * exp(-age * .30) * smoothstep(.26, .80, n + .12 * (1 - x / r)) * pow(smoothstep(1.4, .1, x / r), 1.5)) * smoothstep(.1, .9, age) + .9 * exp(-age * 9.) * exp(-x * x / 900.);
        }
        return float2(heat < -1. ? -2. : heat + add, best);
    }

    kernel void heatVisionCity(uint2 id [[thread_position_in_grid]], constant City &c [[buffer(0)]], const device Block *all [[buffer(1)]], texture2d<float, access::write> to [[texture(0)]]) {
        float2 size = float2(to.get_width(), to.get_height()), here = c.all.xy + float2(float(id.x) + .5, size.y - float(id.y) - .5) / size * c.all.zw; bool seen = false;
        for (int i = 0; i < c.base.y; i++) { float2 e = here - c.frames[i].xy; seen = seen || (e.x > -8. && e.y > -8. && e.x < c.frames[i].z + 8. && e.y < c.frames[i].w + 8.); }
        if (!seen) { to.write(float4(0), id); return; }
        const float zoom = .46 / 1080.; float sum = 0, first_ = 0, time = c.info.x; float3 o = c.cam.xyz; float step_ = c.all.z / size.x;
        // Two looks, and two more where they do not agree.
        const float2 off[4] = { float2(-.125, -.375), float2(.125, .375), float2(.375, -.125), float2(-.375, .125) };
        int rays = 2;
        for (int k = 0; k < rays; k++) {
            float2 g = here + off[k] * step_; float yaw = (g.x - c.all.x - c.all.z * .5) * zoom, up = (g.y - c.all.y - c.all.w + 250.) * zoom; float a = yaw + c.cam.w;
            float3 d = normalize(float3(sin(a), cos(a), up)); float spread = step_ * zoom * .62;
            float2 s = look(o, d, spread, 66, true, c, all); float t = s.y, heat = s.x;
            if (heat < -1.) {
                // Water is as warm as the day was, and shows the town once more where it is seen at a low angle.
                float3 p = o + d * t; float2 q = p.xy + float2(0, c.info.y), w = q * float2(.16, .10); float fade = 1. / (1. + t * .0035);
                float2 slope = (float2(cloud(w * 2.2 + time * .22), cloud(w * 2.2 + 40. - time * .19)) - .5) * .070 * fade + (float2(cloud(w * 7. - time * .5), cloud(w * 7. + 70. + time * .45)) - .5) * .050 * fade * fade;
                float3 n = normalize(float3(slope * float2(.6, 1.), 1.)), r = reflect(d, n); r.z = abs(r.z) + .002; float shine = pow(1 - saturate(-dot(d, n)), 3.4) * .92;
                float2 m = shine > .03 ? look(p + float3(0, 0, .3), normalize(r), spread, 16, false, c, all) : float2(0); m.x = max(m.x, 0.);
                float bank = wide - abs(p.x - river(q.y));
                // Warm water comes out of the town on both sides, and the stream pulls it into threads.
                float2 s2 = float2(p.x - river(q.y), q.y * .22 + time * .16); float swirl = cloud(s2 * .07 + 3.), curl = clouds(float2(s2.x * .085 + 3.2 * swirl, s2.y * .16 + 2.4 * swirl + time * .01));
                float mouth = floor(q.y / 210. + .5), left = one(int2(int(mouth) & 1023, 5), 3) < .5 ? -1. : 1., down = q.y - mouth * 210. + 60., from = (s2.x * left + wide); float warm = exp(-pow((from - 2. - max(-down, 0.) * .10 - 9. * (swirl - .5)) / (3. + max(-down, 0.) * .085), 2.)) * smoothstep(0., -14., down) * exp(down / 75.) * (.55 + .9 * curl);
                heat = mix(.235 + .19 * (curl - .5) + .33 * warm + .10 * exp(-bank / 5.), m.x * 1.10, shine * .92) + .42 * dot(slope, float2(.4, 1.)) * fade;
                // A boat, and the warm water behind its screw.
                float along = q.y - fmod(time * 5., 4608.), lap = along - 1536. * floor(along / 1536. + .5), x = p.x - river(q.y) - 14.;
                heat += .16 * exp(-pow(x / (1.5 + max(-lap, 0.) * .035), 2.)) * exp(min(lap, 0.) / 170.) * step(lap, 0.) + .07 * exp(-pow((abs(x) + lap * .27) / 1.6, 2.)) * step(lap, 6.) * exp(lap / 110.);
                float hull = length(float2(x / 3.1, lap / 13.)); heat = mix(heat, .36 + .55 * exp(-pow((lap + 6.) / 2.4, 2.)) + .2 * band(abs(x), 0., 1.6, .3) * band(lap, -2., 7., .5), smoothstep(1.08, .94, hull));
            }
            // Mist lies low, in banks, and the air itself has a warmth.
            float3 e = o + d * min(t, far); float bank = clouds((e.xy + float2(0, c.info.y)) * .0021 + float2(time * .004, 0)), thick = t / 5200. + min(t, 2600.) / 3600. * smoothstep(.30, .75, bank) * exp(-max(e.z, 0.) / 42.);
            heat = mix(.175 + .05 * exp(-max(d.z, 0.) * 9.), heat, t > far ? 1. : exp(-thick * 1.15));
            heat = min(heat, 1.5); sum += heat; if (k == 0) first_ = heat; else if (k == 1 && abs(heat - first_) > .035) rays = 4;
        }
        to.write(float4(sum / float(rays)), id);
    }
    """
    static func plan(_ device: MTLDevice) -> [MTLComputePipelineState] {
        do {
            let library = try device.makeLibrary(source: city, options: nil)
            return try ["heatVisionPlots", "heatVisionCity"].compactMap { library.makeFunction(name: $0) }.map { try device.makeComputePipelineState(function: $0) }
        } catch { print("heatVision: \(error)"); return [] }
    }

    static let show = """
    // Ice on this screen's glass: how bright it is, when it came, how thick it is. Each screen has a side of its own.
    float2 heatVisionGlass(float2 at, int n) { if (n & 2) at.x = 1 - at.x; if (n == 1 || n == 4) at.y = 1 - at.y; return at; }
    float3 heatVisionIce(texture2d_array<float> ice, float2 at, int n) { return ice.sample(smooth, heatVisionGlass(at, n), n & 1).xyz; }
    // Which way its surface leans.
    float2 heatVisionLean(texture2d_array<float> ice, float2 at, int n, float mid_) { const float e = .0014; return float2(heatVisionIce(ice, at + float2(e, 0), n).z - mid_, heatVisionIce(ice, at + float2(0, e * 1.78), n).z - mid_); }

    // A hand on the glass, about 1 high. x: how far its edge is. y: how hard it presses there.
    float2 heatVisionHand(float2 p) {
        float d = length((p - float2(-.015, -.15)) / float2(1.06, 1.)) - .165;
        d = heatVisionJoin(d, length((p - float2(-.07, -.25)) / float2(.9, 1.1)) - .10, .06); d = heatVisionJoin(d, length((p - float2(.085, -.20)) / float2(1., 1.25)) - .10, .06);
        float press = .40 + .24 * exp(-dot(p - float2(-.09, -.25), p - float2(-.09, -.25)) * 90.) + .26 * exp(-dot(p - float2(.10, -.20), p - float2(.10, -.20)) * 75.) - .16 * exp(-dot(p - float2(.0, -.12), p - float2(.0, -.12)) * 120.);
        const float2 a[5] = { float2(-.125, -.04), float2(-.045, .0), float2(.045, -.01), float2(.118, -.06), float2(.10, -.19) }, b[5] = { float2(-.215, .275), float2(-.075, .385), float2(.070, .355), float2(.215, .235), float2(.315, .015) };
        for (int i = 0; i < 5; i++) {
            // Each finger bends a little.
            float2 m = mix(a[i], b[i], .52) + float2(i < 2 ? -.006 : .008, .004); float r = i == 4 ? .050 : i == 0 ? .034 : .040;
            float2 g = heatVisionLimb(p, a[i], m, r * 1.08, r * .97), h = heatVisionLimb(p, m, b[i], r * .97, r * .84); float f = heatVisionJoin(g.x, h.x, .012);
            d = heatVisionJoin(d, f, .030);
            float2 k = p - mix(m, b[i], .86); press += .30 * exp(-dot(k, k) * 700.) + .14 * exp(-dot(p - m, p - m) * 900.);
        }
        return float2(d, press);
    }
    // When the cat passes x, in seconds. It runs over all screens.
    float heatVisionPasses(float x, constant World &u) { return 2.7 + 1.9 * (x - u.all.x + 500.) / (u.all.z + 1000.); }
    float heatVisionReach(float t, constant World &u, float from, float takes) { float s = saturate((t - from) / takes); return (u.origin.z / 1080. + 1.5) * s * (.35 + .65 * s); }

    float4 heatVisionEnter(Corner in, constant World &u, constant float4 *windows, texture2d_array<float> glass) {
        float t = u.time.x; int screen = u.count.z;
        if (t > 8.05) return float4(0);
        float2 g = globalPoint(in, u), p = (g - u.origin.xy) / 1080., way = normalize(p + 1e-5), size = float2(u.frame.z / u.frame.w, 1), at = in.at, l = at * size; float d = length(p);
        // The wave at the end, with tongues, and the air that trembles before it.
        float f = 9, ridge = 0;
        if (t > 5.9) {
            float R = heatVisionReach(t, u, 6.1, 1.55) - .05;
            float2 q = p + .10 * (float2(noise2(p * 3.1 - way * t * 1.7), noise2(p * 3.1 + 40. - way * t * 1.7)) - .5);
            f = d - R + .34 * (noise2(p * 1.4 / max(d, .6) + float2(t * .5, 7.)) - .5) + .24 * (fbm2(q * 3.4 - way * t * 2.6) - .47) + .035 * (noise2(q * 23. - way * t * 9.) - .5);
            if (f < -1.5) return float4(0);
            float2 k = q * 6.5 - way * t * 3.4; k += 1.3 * noise2(k * .6 + 3.); ridge = 1 - abs(2 * noise2(k) - 1); ridge = .65 * ridge + .35 * (1 - abs(2 * noise2(k * 2.3 + 5.) - 1));
            float near = exp(-abs(f) * (f > 0 ? 2.6 : 5.));
            float2 shake = (float2(noise2(p * float2(26., 15.) - way * t * 11.), noise2(p * float2(15., 26.) + 31. - way * t * 11.)) - .5) * .040 * near + way * (.050 * near + .010 * sin(f * 70. + 5. * noise2(p * 5.)) * near);
            p -= shake; l -= shake; at = l / size; g -= shake * 1080.;
        }
        // The heart, and how the glass shakes with it.
        float beat = 0, wall = 0; const float beats[4] = { 4.5, 4.78, 5.3, 5.58 };
        for (int i = 0; i < 4; i++) {
            float a = t - beats[i] - (d + .30 * (fbm2(p * 2.6) - .47)) / 7.5;
            beat += (i % 2 ? .75 : 1.) * exp(-max(a, 0.) * 4.6) * smoothstep(-.10, .10, a); wall = max(wall, (i % 2 ? .7 : 1.) * exp(-a * a * 60.));
        }
        at -= way * beat * .008 / size; p *= 1 - beat * .012;

        // Ice grows in from the edges and from grains of dust.
        float grown = .37 * max(t - .10, 0.); float3 ice = heatVisionIce(glass, at, screen); float2 lean = heatVisionLean(glass, at, screen, ice.z);
        float old = grown - ice.y, on = smoothstep(.0, .012, old), film = smoothstep(.01, .16, old), fresh = on * exp(-max(old, 0.) * 30.) * ice.x, hoar = smoothstep(.04, .36, old);
        float line = on * pow(ice.x, 1.25);
        float grains = noise2(l * 420.) * .6 + noise2(l * 170. + 9.) * .4, cloudy = fbm2(l * 3.7 + float(screen) * 9.);
        // Thick ice is glass too: what is behind it is moved.
        float2 bent = -lean * film * .045 * (1 - smoothstep(4.3, 5.2, t)); float2 b = p + bent;

        // What is behind it. Windows are only soft patches of cold there.
        float heat = .055 + .05 * noise2(b * 1.6 + 3.) + .03 * cloudy, slab = 0;
        if (t < 4.4) for (int i = 0; i < min(u.count.x, 40); i++) {
            float2 e = g + bent * 1080. + (float2(noise2(b * 2.7), noise2(b * 2.7 + 50.)) - .5) * 150.;
            slab = max(slab, smoothstep(90., -150., toBox(e - windows[i].xy, windows[i].zw, 120.)));
        }
        slab *= smoothstep(4.4, 2.2, t); heat += .05 * slab;

        // The hand. Its warmth goes into the glass, the ice around it melts and runs down.
        float touch = t - 1.9, ink = 0, hand = 0, wet = 0, rim = 0;
        if (touch > 0) {
            float2 h = heatVisionHand(turn(.13) * b / .80 + (float2(noise2(p * 21.), noise2(p * 21. + 8.)) - .5) * .006);
            float palm = h.x, skin = .5 + .5 * noise2(p * float2(160., 200.) + 9. * noise2(p * 14.)), fresh2 = exp(-touch * .95);
            hand = smoothstep(.012, -.022, palm) * (.36 + .36 * h.y + .20 * (fbm2(p * 8. + 3.) - .47) + .05 * (skin - .75)) * smoothstep(0., .06, touch);
            hand = hand * (.30 + .70 * fresh2) + .34 * exp(-max(palm, 0.) * (24. - 15. * smoothstep(0., 1.2, touch))) * smoothstep(0., .25, touch) * (.4 + .6 * fresh2);
            float rad = .004 + .050 * smoothstep(0., .5, touch) + .15 * smoothstep(.2, 2., touch) + .55 * smoothstep(1.2, 3.6, touch), edge = palm - rad + .16 * rad * 4. * (fbm2(p * 6.) - .47) + .035 * ice.x + .03 * ice.z;
            // Drops start where the ice was, wait, and run again.
            for (int i = 0; i < 11; i++) {
                float2 r = hash22(float2(float(i), 4.)); float a = touch - .45 - 1.5 * r.x, x0 = -.265 + .050 * float(i) + .03 * (r.y - .5), y0 = -.24 - .06 * r.y + (i > 8 ? .16 : 0.) - .10 * exp(-x0 * x0 * 40.) + .02; if (a < 0) continue;
                float len = (.10 + .62 * r.y) * (1 - exp(-a * (.5 + .8 * r.x))) + .035 * smoothstep(.2, .8, fract(a * 1.3 + r.x)) , y = p.y - y0, xx = p.x - x0 - .016 * (noise2(float2(p.y * 11., float(i) * 3.)) - .5) - .005 * sin(p.y * 34. + float(i)); float w = .0045 + .0045 * r.x;
                float run = max(abs(xx) - w * (.75 + .5 * noise2(float2(p.y * 40., float(i)))), max(y, -y - len)), drop = length(float2(xx, (y + len) * (y + len > 0 ? .55 : 1.))) - w * 1.9; float one = min(run, drop);
                edge = min(edge, one + .002); wet = max(wet, smoothstep(.002, -.002, one) * (.4 + .6 * smoothstep(.004, -.012, drop)));
                rim = max(rim, smoothstep(.05, .13, len) * (exp(-pow((one + .003) / .0022, 2.)) * smoothstep(w * .2, -w, xx) * .8 + exp(-pow(length(float2(xx + w * .7, y + len - w * .6)) / (w * .55), 2.))));
            }
            wet = max(wet, smoothstep(.010, -.012, edge)); rim = max(rim, .8 * exp(-pow((edge + .004) / .0045, 2.)));
            // Ink in water.
            float R2 = 1.45 * (1 - exp(-touch * .50)) * smoothstep(.0, .9, touch) + .02, amp = .55 * R2;
            float2 q = b + (float2(fbm2(b * 2.4 + float2(0, touch * .12)), fbm2(b * 2.4 + float2(31., -touch * .10))) - .47) * amp * 1.7; q += (float2(noise2(q * 9. + 7.), noise2(q * 9. + 77.)) - .5) * amp * .22;
            float e = length(q) / R2; ink = .82 * pow(smoothstep(1.10, .0, e), 1.35) * smoothstep(.25, 1.1, touch) * (.92 - .20 * smoothstep(.8, 2.4, touch)) * (.72 + .56 * fbm2(q * 3. + 5.)) * (1 - .35 * smoothstep(4.4, 5.2, t));
        }
        // The cat, behind the ice, and the warm air it leaves.
        float cat = 0, trail = 0, dt = t - heatVisionPasses(g.x, u);
        if (t > 2.4 && !(u.all.w > u.frame.w * 1.5 && u.frame.y < u.all.y + u.all.w * .25)) {
            float x = u.all.x - 500. + (t - 2.7) / 1.9 * (u.all.z + 1000.), tall = .46 * u.frame.w;
            float2 q = (float2(g.x - x, g.y - u.frame.y - .17 * u.frame.w) + bent * 1600.) / tall; q.y -= .10 * abs(sin(t * 8.)); q += (float2(noise2(l * 7. + 3.), noise2(l * 7. + 63.)) - .5) * .05;
            float2 c = heatVisionCat(q, t * 16., 1.);
            float body = smoothstep(.040, -.030, c.x); cat = body * (c.y + .10 * (cloudy - .5)) + (1 - body) * .26 * exp(-max(c.x, 0.) * 4.) * step(c.x, .999) * smoothstep(2.1, 1.3, abs(q.x));
            if (dt > 0) {
                float2 w = float2(b.x * 1.5 + dt * .8, b.y * 2.6 - dt * .5); w += 1.3 * (float2(noise2(w * 1.2), noise2(w * 1.2 + 20.)) - .5); w += .5 * (float2(noise2(w * 3.1 - dt), noise2(w * 3.1 + 30.)) - .5);
                float y = l.y - .47 - dt * .08; trail = exp(-dt / 1.3) * smoothstep(0., .14, dt) * smoothstep(.22, .72, fbm2(w * 1.6) + .10) * exp(-y * y * (9. - 4. * saturate(dt))) * .92;
            }
        }
        // From the first beat on all of it thaws, thin ice first, and the heat behind it turns over.
        float thaw = smoothstep(-.10, .16, (t - 4.35 - .10 * d) / 1.75 - .46 * ice.z - .30 * (1 - cloudy) - .16 * ice.x), melt = saturate(max(max(wet, thaw), max(cat * .75, trail * .7)));
        float stir = smoothstep(4.4, 6.0, t - .05 * d);
        float most = max(max(ink, hand), max(cat, trail)); heat = max(heat * (1 - .7 * max(ink, cat)), .08 * stir) + most;
        if (stir > 0) {
            float2 w = b * 1.35 - p * t * .06 + float2(0, -t * .30); w += 1.1 * (float2(noise2(w * 1.3 + t * .2), noise2(w * 1.3 + 33. - t * .2)) - .5); w += .55 * (float2(noise2(w * 2.9), noise2(w * 2.9 + 21.)) - .5);
            float n = fbm2(w * 1.9), thread_ = 1 - abs(2 * noise2(w * 4.6 + 3.) - 1);
            heat = mix(min(heat, .92), .10 + .60 * smoothstep(.24, .80, n) + .16 * pow(thread_, 5.) + .16 * exp(-d * 1.6), .88 * stir) * (1 + .12 * beat) + .22 * wall * (.4 + n);
        } else heat += .22 * wall;
        // Ice that is left carries the heat of the beat.
        heat += (1 - thaw) * smoothstep(4.4, 4.8, t - d / 7.5) * ice.x * (.18 + .50 * beat);
        if (f < 9.) {
            float core = exp(-f * f * 34.), after = f < 0 ? exp(f * 3.) : 0.;
            heat = min(heat, .80) + .26 * exp(-max(f, 0.) * 4.5) * smoothstep(-.05, .1, f) + core * (.05 + .50 * ridge * ridge);
            heat = f < 0 ? mix(heat, 1.0 * after * (.22 + .85 * ridge * ridge), smoothstep(0., .10, -f)) + core * .14 : heat;
        }
        float3 c = heatVisionPick(heat, 0.);

        // Ice in front of it, lit from above, and by what is warm behind it.
        float left = 1 - melt, cold = (1 - melt) * (1 - smoothstep(4.3, 5.4, t - .05 * d));
        float3 deep = mix(float3(.006, .028, .070), float3(.022, .090, .185), .55 * cloudy + .35 * slab + .25 * noise2(b * 1.3 + 5.));
        c = mix(c, deep + c * .20, cold);
        float light = saturate(.52 + dot(lean, float2(-.9, 1.5)) * 7.), glint = pow(saturate(.35 + dot(lean, float2(cos(t * .9 + l.x * 3.), sin(t * .9 + l.y * 3.))) * 9.), 6.);
        float3 warm = heatVisionPick(.60, 0.) * (1.1 * exp(-d * 2.4) * smoothstep(0., .5, touch) + 1.0 * exp(-dt * dt * 9.) * step(2.4, t));
        float3 body = (float3(.10, .24, .38) + warm * .30) * (ice.z * film * .85 * (.45 + .75 * light) + hoar * (.10 + .42 * cloudy) * (.55 + .65 * grains));
        c += left * (body + (float3(.62, .84, 1.) + warm) * line * (.22 + .80 * light) * (.70 + .5 * grains) + float3(.9, .97, 1.) * (glint * ice.z * film * .45 + fresh * .9));
        // Wet glass: clear, with light on its rims.
        c += (float3(.55, .78, .95) + warm * .8) * rim * (1 - thaw) * .60 * step(.0, touch);
        // The shutter falls twice.
        float clack = exp(-t * 16.) + .8 * exp(-abs(t - .16) * 26.); c += float3(.35, .62, .85) * clack * .7;
        c *= 1 - .55 * dot(in.at - .5, in.at - .5);
        // First it only freezes what is there. Then the cold covers it.
        float cover = smoothstep(.8, 1.75, t - .4 * smoothstep(.9, .0, max(abs(in.at.x - .5), abs(in.at.y - .5)) * 2.)), alpha = max(cover, saturate(.42 * smoothstep(0., .5, t) + left * (.34 * hoar + .55 * ice.z * film + .75 * line)));
        if (t < 2.4) c = mix(c - deep * (1 - alpha), c, alpha);
        if (f < 9.) {
            // Behind the wave threads of heat rise and thin out, and then there is the desktop.
            float behind = saturate(-f / 1.5), keep = f > 0 ? 1. : smoothstep(.0, .22, .20 + .42 * ridge - behind * 1.9) * smoothstep(.62, .25, behind);
            c *= keep; alpha *= keep;
            c += heatVisionPick(.82 - behind * .75, 0.) * pow(ridge, 7.) * smoothstep(0., .1, -f) * (1 - keep) * exp(-behind * 3.) * 1.1;
            c += float3(1., .84, .58) * exp(-abs(f + .01) * 38.) * (.25 + .85 * ridge);
            float end = smoothstep(8.0, 7.5, t); c *= end; alpha *= end;
        }
        return float4(max(c, 0.) * (t < 2.4 ? 1. : alpha), alpha);
    }

    fragment float4 heatVisionShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], texture2d<float> town [[texture(0)]], texture2d<float> haze [[texture(1)]], texture2d_array<float> glass [[texture(2)]]) {
        int kind = u.kind.x; float t = u.time.x;
        float2 g = globalPoint(in, u), p = (g - u.origin.xy) / 1080., way = normalize(p + 1e-5), size = float2(u.frame.z / u.frame.w, 1), l = in.at * size;
        float d = length(p), px = 1. / 1080.;
        if (kind == enter) return heatVisionEnter(in, u, windows, glass);
        if (kind == away) {
            // Cold runs down the glass, and behind it is the night.
            float in_ = t < 2.5 ? smoothstep(-.12, .12, t / 2.2 * 1.25 - (1 - in.at.y) - .16 * noise2(float2(l.x * 9., l.y * 1.5)) + .02) : 1.;
            float3 c = heatVisionAway(in, float2(0), u, town, haze);
            if (t < 2.5) { c += float3(.5, .78, 1.) * exp(-abs(in_ - .5) * 9.) * .5; c = mix(c * .4, c, smoothstep(.6, 2.5, t)); }
            return float4(c * in_, in_);
        }
        if (kind == wake) {
            // Somebody warm is back: the picture melts away from there.
            float R = heatVisionReach(t, u, .15, 1.9), f = d - R + .20 * (fbm2(p * 3.4 + 3.) - .47) + .10;
            if (f < -.75) return float4(0);
            float push = exp(-abs(f) * 7.) * .05;
            float3 c = float3(0);
            if (f > -.30) c = heatVisionAway(in, -way * push / size, u, town, haze) * (1 + .35 * exp(-max(f, 0.) * 5.));
            float n = fbm2(p * 6. - way * t * 1.6), keep = smoothstep(-.24, .0, f);
            c = mix(c, heatVisionColor(1.0 - 3.0 * max(-f, 0.) + .6 * (n - .5), u), smoothstep(.06, .0, f)) * keep;
            c += heatVisionColor(.75, u) * smoothstep(.07, .0, abs(n - .47)) * exp(f * 6.) * (1 - keep) * step(f, 0.) * .7;
            c += float3(1., .85, .6) * exp(-abs(f) * 30.) * .9;
            float end = smoothstep(3.3, 2.7, t);
            return float4(c, keep) * end;
        }
        if (kind == ping) {
            // The window was in a warm hand. Its way through the air glows, and its rim cools where it lands.
            float2 a = u.from.xy, b = u.origin.xy, e = b - a, half_ = max(u.from.zw, float2(60)); float len = max(length(e), 1.), s = 1 - pow(1 - saturate(t / .30), 3.);
            float2 dir = e / len; float along = dot(g - a, dir), off = dot(g - a, float2(-dir.y, dir.x)), part = saturate(along / len);
            float n = fbm2(float2(along / 210. - t * 1.2, off / 90.)), wide = mix(26., .42 * min(half_.x, half_.y), part);
            off += (n - .47) * 190. * part;
            float old = max(t - .30 * part, 0.), path = exp(-off * off / (wide * wide)) * step(along, s * len) * smoothstep(-40., 60., along) * smoothstep(1., .82, part) * exp(-old * 3.6) * smoothstep(.22, .60, n + .15) * 1.1;
            float land = t - .24, r = 0;
            if (land > 0) {
                float x = toBox(g - b, half_, 12.), m = noise2(g / 46. + float2(0, -land * 1.5)), cool = exp(-land * 3.4);
                r = cool * (1.10 * exp(-abs(x) / (4. + 14. * cool)) + .62 * exp(-max(x, 0.) / (22. + 90. * land)) * (.35 + .9 * m) * step(0., x) + .26 * exp(x / 60.) * step(x, 0.) * m);
                r += .5 * exp(-land * 7.) * exp(-abs(x - land * 420.) / 26.) * step(0., x);
            }
            float h = max(path, r); if (h < .02) return float4(0);
            float3 c = heatVisionColor(h * .95, u) * smoothstep(.02, .45, h);
            return float4(c, .35 * smoothstep(.1, .8, h) * step(0., toBox(g - b, half_, 12.))) * smoothstep(1.5, 1.2, t);
        }
        if (kind == cut) {
            // All heat goes at once, from the edges in.
            float2 v = abs(in.at - .5) * 2.; float edge = max(v.x, v.y), s = t / .3, a = smoothstep(1.02 - 1.35 * s, 1.30 - 1.35 * s, edge * .8 + .2 * noise2(l * 14.)), all = smoothstep(.55, 1., s);
            a = max(a, all);
            float3 c = heatVisionPick(.5 * (1 - s), 0.) * (1 - all) * (1 - smoothstep(.6, 1., a)) * a;
            return float4(c, a);
        }
        if (kind == alert) {
            // Flash freeze: cracks run out, ice shoots in from the edges.
            float hold = smoothstep(3.3, 2.1, t);
            float grown = .40 * (1 - exp(-t * 4.2));
            float3 got = heatVisionIce(glass, in.at, u.count.z), ice = float3(got.x, got.z * .8, 0) * smoothstep(0., .012, grown - got.y); ice.z = exp(-max(grown - got.y, 0.) * 40.) * got.x * step(got.y, grown);
            float2 e = min(l, size - l); float near = smoothstep(grown + .05, .0, min(e.x, e.y));
            // Straight pieces between random points make cracks.
            float R = 1.9 * (1 - exp(-t * 5.)), crack = 0, fine = 0;
            if (d < R + .1) {
                float2 q = p * 2.6 + (float2(noise2(p * 5.), noise2(p * 5. + 9.)) - .5) * .35, id = floor(q); float a = 9, b = 9; float2 na = 0, nb = 0;
                for (int i = 0; i < 9; i++) { float2 k = id + float2(i % 3 - 1, i / 3 - 1), m = k + .5 + (hash22(k + 3.) - .5) * .9 - q; float v = dot(m, m); if (v < a) { b = a; nb = na; a = v; na = m; } else if (v < b) { b = v; nb = m; } }
                float gap = dot(.5 * (na + nb), normalize(nb - na)), wide = .012 * exp(-d * 1.6) + .0015, on = smoothstep(R, R - .15, d) * step(.30, hash2(floor((na + q) * 7.) + floor((nb + q) * 7.)));
                crack = smoothstep(wide * 1.6, 0., gap) * on * exp(-d * .8); fine = exp(-gap * 16.) * on * exp(-d * 1.9);
            }
            float throb = .65 + .35 * sin(t * 9.) * exp(-t * .8), flash = exp(-t * 9.);
            float3 c = float3(.55, .82, 1.) * (ice.x * .95 + ice.z) * (.35 + near) + float3(.10, .30, .50) * (ice.y * .55 + near * .16);
            // What is hot escapes through the cracks: this one is bad.
            c += (float3(1., .10, .06) * 1.6 + float3(.5, .35, .3) * exp(-t * 3.)) * crack * throb + float3(.55, .02, .05) * fine * .5 * throb;
            c += float3(.45, .75, 1.) * flash * (.25 + .5 * near);
            float a = saturate(near * .42 * (.4 + ice.y) + crack * .8 + fine * .22);
            return float4(c, a) * hold;
        }
        if (kind == done) {
            // A drop of heat from work well done: it blooms, spreads and cools to violet.
            float s = 1 - exp(-t * 2.4), R = .06 + .62 * s, cool = exp(-t * .80);
            float2 q = p + (float2(fbm2(p * 3.2 + float2(4., -t * .3)), fbm2(p * 3.2 + float2(9., t * .25))) - .47) * R * 1.1;
            float e = length(q) / R, h = smoothstep(1., .0, e); h = h * (.35 + .65 * h) * 1.5 * cool * smoothstep(0., .12, t);
            // Lines of the same warmth, as on a map.
            float k = h * 9., iso = smoothstep(.10, .0, abs(fract(k) - .5) / max(fwidth(k), .02) * .10) * smoothstep(.06, .2, h);
            // And a warm breath from below on every screen.
            float n = fbm2(float2(g.x / 450., l.y * 3. - t * .9)), up = exp(-l.y * 5.5) * smoothstep(.0, .5, t) * exp(-max(t - .5, 0.) * 1.1) * smoothstep(.20, .7, n + .1) * 1.15;
            float all = max(h, up); if (all < .012) return float4(0);
            float3 c = heatVisionColor(all, u) * smoothstep(.0, .35, all) * .92 + heatVisionColor(min(all + .3, 1.), u) * iso * .35;
            return float4(c, .55 * smoothstep(.1, .7, all)) * (h > up ? .56 : .75) * smoothstep(3.1, 2.4, t);
        }
        // act: other colors run over everything.
        float R = heatVisionReach(t, u, 0., 1.8), f = d - R + .10 * (noise2(p * 4.) - .5), band = -f / .85;
        if (band < 0 || band > 1.15) return float4(0);
        float n = fbm2(p * 4.5 - way * t), h = smoothstep(1., 0., band) * (.72 + .5 * n), see = smoothstep(0., .03, band) * smoothstep(1.1, .2, band);
        return float4(heatVisionPick(h, u.values.y) + float3(.8) * exp(-band * band * 900.), .35) * see * .8;
    }

    // Splinters of ice and embers at the start. Fireworks over the town.
    vertex Dust heatVisionDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float i = float(iid), t = u.time.x; float4 none = float4(0);
        float2 h = hash22(float2(i, 1.7)), k = hash22(float2(i, 8.3)), m = hash22(float2(i, 21.9));
        if (u.kind.x == enter) {
            if (iid < 2600) {
                // The paws break splinters out of the ice.
                float x = u.all.x + h.x * u.all.z, a = t - heatVisionPasses(x, u) - .02 - .05 * k.x;
                if (a < 0 || a > 1.5 || x < u.frame.x - 400 || x > u.frame.x + u.frame.z + 400) return piece(vid, 0, 1, 0, none, u);
                float2 speed = float2(260 + 1300 * k.x * k.x, 180 + 900 * k.y), at = float2(x - u.frame.x, u.frame.w * (.18 + .10 * m.x)) + speed * (1 - exp(-a * 1.6)) / 1.6 - float2(0, 620 * a * a);
                float hot = step(.45, m.y); float3 c = mix(float3(.55, .85, 1.) * (.5 + .9 * step(.4, fract(a * (5. + 9. * m.x) + m.x))), heatVisionPick(1.05 - a * .8, 0.), hot);
                return piece(vid, at, float2(3.5 + 7. * k.x * exp(-a), 1.3 + 1.6 * m.x), speed - float2(0, 1240 * a), float4(c * smoothstep(1.5, .5, a) * 1.2, 1), u);
            }
            if (iid < 3600) {
                // Dust of ice in the air.
                float a = smoothstep(.5, 1.8, t) * smoothstep(4.9, 4.2, t); if (a <= 0) return piece(vid, 0, 1, 0, none, u);
                float2 at = float2(h.x * u.frame.z + 30 * sin(t * .7 + i), h.y * u.frame.w - 26 * t + 20 * sin(t + i * 1.7)); float shine = pow(.5 + .5 * sin(t * (2 + 3 * k.x) + i), 8.);
                return piece(vid, at, float2(1.2 + 1.6 * k.y), float2(1, 0), float4(float3(.6, .85, 1.) * (.08 + shine) * a, 1), u);
            }
            // The wave throws embers.
            float2 at = h * u.frame.zw, g = u.frame.xy + at, p = (g - u.origin.xy) / 1080.; float d = length(p), full = (u.origin.z / 1080. + 1.5), s = d / full;
            float when = 6.1 + 1.45 * (-.35 + sqrt(.1225 + 2.6 * s)) / 1.3, a = t - when - .03 * k.x, life = .35 + .75 * m.x;
            if (t < 6. || a < 0 || a > life) return piece(vid, 0, 1, 0, none, u);
            float2 way = normalize(p + 1e-4), speed = way * (900 * k.x + 200) + float2(sin(i) * 120, 160 * k.y);
            at += speed * (1 - exp(-a * 3.)) / 3. + float2(26 * sin(a * 9 + i), 70 * a);
            float left = 1 - a / life;
            return piece(vid, at, float2(2 + 11 * exp(-a * 5.) * k.y, 1.2 + 1.5 * m.y), speed, float4(heatVisionPick(.35 + .8 * left, 0.) * left * 1.7 * smoothstep(8.0, 7.6, t), 1), u);
        }
        if (u.kind.x == away) {
            // Fireworks. The same shells as in the picture of the town.
            float age = fmod(u.time.z, 240.) - 180.; uint n = iid % 620, number = iid / 620;
            if (age < 0 || age > 50 || number > 23) return piece(vid, 0, 1, 0, none, u);
            float4 r = heatVisionFour(int2(number, 77), 5); float a = age - (2.6 + float(number) * 1.45 + r.w * .9 - (number > 17 ? float(number - 17) * 1.1 : 0.)); bool willow = r.y > .62;
            float life = (willow ? 4.4 : 2.3) * (.6 + .4 * k.x); if (a > life || a < -1.7) return piece(vid, 0, 1, 0, none, u);
            float3 at = float3(u.more.x + (r.x - .5) * 190., u.more.y + (r.y - .5) * 170., 70. + 105. * r.z), v = 0; float heat, big;
            if (a < 0) {
                // On its way up.
                if (n > 40) return piece(vid, 0, 1, 0, none, u);
                float b = -a + float(n) * .012; at.z *= 1 - b * b * .30; at.x += sin(b * 9. + r.x * 6.) * 1.2; heat = 1.1 - float(n) * .02; big = 1.1 - float(n) * .018; v = float3(0, 0, 1);
            } else {
                float up = h.x * 2. - 1., w = h.y * 6.283; float3 way = float3(sqrt(1 - up * up) * float2(cos(w), sin(w)), up); float speed = (willow ? 62. : 92. + 40. * r.w) * (n % 5 == 0 ? .5 : .88 + .12 * m.x), drag = willow ? .95 : 1.5, e = exp(-drag * a);
                at += way * speed * (1 - e) / drag - float3(-3.2 * a, 0, (willow ? 7.5 : 4.5) * a * a * (1 - .35 * e)); v = way * speed * e - float3(-3.2, 0, 13. * a);
                float left = 1 - a / life; heat = .42 + .85 * left; big = (.5 + .6 * left) * smoothstep(0., .3, left) * (a > life * .6 ? .35 + .9 * step(.4, fract(a * 11. + m.y * 7.)) : 1.);
            }
            at.z -= u.more.z; float far_ = length(at.xy); const float zoom = .46 / 1080.;
            float2 g = float2(u.all.x + u.all.z * .5 + (atan2(at.x, at.y) - u.more.w) / zoom, u.all.y + u.all.w - 250. + at.z / far_ / zoom), way = float2(v.x, v.z);
            float near = 1. / far_ / zoom, long_ = clamp(length(v) * .030 * near, 0., 26.);
            return piece(vid, g - u.frame.xy, float2(.55 * near * .6 + 1.3 + long_, .40 * near * .6 + 1.1) * max(big, .3), way, float4(heatVisionScene(heat, g, u) * big * 1.7, 1), u);
        }
        return piece(vid, 0, 1, 0, none, u);
    }

    """

    static let back = """
    // Cold air with warm threads in it, as if a lamp showed how air bends light. More comes from below when the processor has more to do.
    fragment float4 heatVisionBack(Corner in [[stage_in]], constant World &u [[buffer(0)]]) {
        float2 g = globalPoint(in, u) / 1080.; float y = in.at.y, time = u.time.z, load = u.values.w;
        // The clock jumps every two hours.
        float whole = smoothstep(0., 6., min(time, 7200. - time));
        float2 p = g * float2(1.05, .72);
        float rise = time * .010;
        float2 a = float2(noise2(p * 1.25 + float2(3., -rise)), noise2(p * 1.25 + float2(17., -rise * .8 + 5.)));
        float2 q = p + (a - .5) * 1.15;
        float2 b = float2(noise2(q * 2.7 + float2(time * .006, -rise * 2.)), noise2(q * 2.7 + float2(41., -rise * 2.2)));
        float2 r = q + (b - .5) * .52;
        float n = noise2(r * 3.6 + float2(9., -rise * 2.6)), fine = noise2(r * float2(15., 8.) + float2(0., -rise * 6.)), hair = noise2(r * float2(46., 15.) + float2(0., -rise * 9.));
        float field = a.x * .42 + n * .42 + b.y * .16;
        float below = exp(-y * mix(5.2, 1.9, load)) * mix(.35, 1., load);
        // Threads: where the field turns.
        float string = pow(saturate(1 - abs(field - .5) * 7.), 2.) * (.45 + .55 * fine) + .5 * pow(saturate(1 - abs(n - .52) * 9.), 3.) * hair;
        float t = .045 + .105 * smoothstep(.28, .72, field) + .040 * (fine - .5) * field + .018 * (hair - .5);
        t += string * (.035 + .11 * below) + below * (.05 + .17 * smoothstep(.32, .70, field));
        // Lines of the same warmth, as on a map, hardly to be seen. They come and go.
        float level = (field + .10 * fine) * 13., wire = smoothstep(1.4, .2, abs(fract(level) - .5) / max(fwidth(level), 1e-4)) * smoothstep(.42, .75, b.x) * smoothstep(.6, .1, fwidth(level));
        t += wire * (.030 + .075 * below) + .030 * (noise2(r * float2(120., 34.) + float2(0., -rise * 14.)) - .5) * smoothstep(.35, .65, field);
        t = mix(.06, t, whole);
        float which = u.values.y;
        float3 c = heatVisionColor(t, u);
        if (which > 1.5 && which < 2.5) c = float3(.90, .95, 1.) * (.13 - t * .30);
        else c *= which > .5 && which < 1.5 ? 1.1 : which > 2.5 ? .62 : 1.15;
        // A cold blue in the dark, so that it is air and not black.
        c += float3(.004, .010, .020) * (1 + 1.3 * a.y) + float3(.010, .022, .036) * smoothstep(.50, .15, field) * (.4 + y);
        float2 v = in.at - .5;
        return float4(max(c, 0.) * (1 - .55 * dot(v, v)), 1);
    }

    """

    static let panel = """
    // Smoother than the pixels of the field, so that they are not seen.
    float4 heatVisionSoft(texture2d<float> t, float2 at) {
        float2 size = float2(t.get_width(), t.get_height()), p = float2(at.x, 1 - at.y) * size - .5, i = floor(p), f = p - i;
        float2 a = (1 - f) * (1 - f) * (1 - f) / 6., d = f * f * f / 6., b = (4 - 6 * f * f + 3 * f * f * f) / 6., c = 1 - a - b - d, s0 = a + b, s1 = c + d, o0 = i - .5 + b / s0, o1 = i + 1.5 + d / s1;
        o0 = (o0 + 0.) / size; o1 = (o1 + 0.) / size;
        return (t.sample(smooth, float2(o0.x, o0.y)) * s0.x + t.sample(smooth, float2(o1.x, o0.y)) * s1.x) * s0.y + (t.sample(smooth, float2(o0.x, o1.y)) * s0.x + t.sample(smooth, float2(o1.x, o1.y)) * s1.x) * s1.y;
    }
    // Shown a little larger than the screen, as a mirror, with the face at a third of the width.
    constant float heatVisionZoom = 1.10, heatVisionThird = .365;

    fragment float4 heatVisionPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]],
                                    texture2d<float> words [[texture(0)]], texture2d<float> bright [[texture(1)]], texture2d<float> tint [[texture(2)]], texture2d<float> field [[texture(3)]]) {
        float2 size = u.frame.zw, g = in.at * size; float unit = marks[0].x, right = marks[0].y, top = marks[0].z, row = marks[0].w, time = u.time.z, px = 1. / u.time.w;
        float aspect = marks[1].z, isOn = marks[1].w; int count = int(marks[1].x);
        // Air of the room, everywhere.
        float2 a = g / size.y; float drift = noise2(a * 2.3 + float2(time * .02, -time * .03)), wisp = noise2(a * float2(7., 4.) + 2.5 * drift + float2(0, -time * .08));
        float t = .055 + .075 * drift + .045 * wisp * (1 - .5 * in.at.y);
        float2 eye = -9, nose = -9;
        if (isOn > .5) {
            float2 m = float2((size.x * heatVisionThird - g.x) / size.y / heatVisionZoom + marks[1].y, (g.y / size.y - .5) / heatVisionZoom + .5), at = m / float2(aspect, 1);
            float in_ = smoothstep(.0, .10, at.x) * smoothstep(1., .90, at.x) * smoothstep(size.x * .70, size.x * .47, g.x);
            if (in_ > 0) {
                float4 f = heatVisionSoft(field, at);
                float y = saturate((bright.sample(smooth, float2(at.x, 1 - at.y)).r * 255. - 16.) / 219.), edge = clamp(y - f.g, -.35, .35), who = smoothstep(.25, .75, f.a);
                float heat = f.r + edge * mix(.22, .50, who);
                // Warmth that stays where somebody was.
                heat = max(heat, heat + (f.b - .02) * (1 - who) * .9);
                // The sensor's own pattern.
                float2 cell = floor(float2(at.x * 384., at.y * 216.) * 1.6);
                heat += (hash2(cell + floor(fract(time * .37) * 90.) * 3.) - .5) * .016 + (hash2(float2(cell.x, 3.)) - .5) * .008;
                t = mix(t, heat, in_);
            }
            // Where the notes point.
            float2 e = marks[2].xy, n = marks[2].zw; float2 k = float2(size.y * heatVisionZoom);
            eye = float2(size.x * heatVisionThird - (e.x - marks[1].y) * k.x, ((e.y - .5) * heatVisionZoom + .5) * size.y);
            nose = float2(size.x * heatVisionThird - (n.x - marks[1].y) * k.x, ((n.y - .5) * heatVisionZoom + .5) * size.y);
        }
        // Darker under words.
        float shade = 1 - .55 * smoothstep(460. * unit, 40. * unit, g.x) * smoothstep(size.y - 420. * unit, size.y - 250. * unit, g.y);
        shade *= 1 - .72 * smoothstep(250. * unit, 110. * unit, g.y) * smoothstep(860. * unit, 520. * unit, g.x);
        float list = smoothstep(right - 190. * unit, right + 20. * unit, g.x);
        t = mix(t, t * .62, list);
        // Each AI is a piece of matter with its own heat. Left the core, and under its words a rod that is warm as far as it got.
        float ice = 0, crystal = 0;
        int i = int(floor((top - g.y) / row));
        for (int k = i; k < i + 3; k++) {
            if (k < 0 || k >= count || g.x < right - 90. * unit) continue;
            float4 one = marks[16 + 2 * k]; float seed = marks[17 + 2 * k].x, heat = one.x, y = top - float(k) * row;
            float2 c = float2(right + 42. * unit, y - min(row * .46, 52. * unit)), q = (g - c) / unit; float r = min(row / unit * .30, 31.), d = length(q);
            if (heat < 0) {
                // Ice cold: a ball of ice, with frost around it.
                float3 f = heatVisionFrond(turn(floor(atan2(q.x, q.y) / 1.0472 + .5) * 1.0472) * q / 74., .62 * r / 31. + .12, .075, 1.047, 3.);
                if (k == i) { crystal = max(crystal, smoothstep(.022, .004, f.x) * smoothstep(1.02, .3, d / 60.)); ice = max(ice, exp(-d * d / (r * r * 1.5)) * (.55 + .5 * noise2(q * .16 + seed * 9.)));
                    float2 rod = float2((g.x - right) / unit - 104., (g.y - y) / unit + min(row / unit - 11., 114.)); float e = toBox(rod - float2(248., 0), float2(248., 2.), 2.);
                    ice = max(ice, .75 * smoothstep(px / unit, -px / unit, e)); crystal = max(crystal, .5 * smoothstep(px / unit, -px / unit, e) * step(.55, noise2(rod * .6))); }
                continue;
            }
            float works = one.w, up = q.y;
            // Warm air over it.
            if (up > -r) {
                float2 w = float2(q.x + (noise2(float2(up * .035 - time * .9, seed * 50.)) - .5) * 26. * smoothstep(0., 60., up), up); float wide = r * .75 + up * .16;
                float n = noise2(float2(w.x * .075 + seed * 30., up * .035 - time * (.6 + .5 * works))) * .6 + noise2(float2(w.x * .16, up * .08 - time * 1.4) + seed * 60.) * .4;
                t += heat * mix(.24, .60, works) * exp(-w.x * w.x / (wide * wide)) * exp(-max(up, 0.) / (r * mix(1.1, 1.9, works))) * smoothstep(.30, .72, n) * smoothstep(-r, r * .4, up);
            }
            if (k != i) continue;
            t += heat * .26 * exp(-max(d - r, 0.) / (r * .55));
            if (d < r + 1) {
                float2 s = q / r; float z = sqrt(max(1 - dot(s, s), 0.)); float3 ball = float3(s, z), spin = float3(ball.x * cos(time * .15) + z * sin(time * .15), ball.y, z * cos(time * .15) - ball.x * sin(time * .15)) * 2.6 + seed * 40.;
                float n = noise3(spin + float3(0, -time * .12 * works, 0)) * .6 + noise3(spin * 2.6) * .4, crust = smoothstep(.40, .62, n);
                float body = heat * (.60 + .42 * z) + (crust - .5) * .26 * mix(.35, 1., works) + .14 * works * pow(1 - crust, 3.);
                t = mix(t, body, smoothstep(1., -1., (d - r) * unit / px));
            }
            // Sub-agents circle around it.
            for (int s = 0; s < min(int(one.z), 6); s++) {
                float w = time * .7 + float(s) * 6.283 / max(one.z, 1.) + seed * 9.; float2 o = float2(cos(w) * (r + 11.), sin(w) * (r + 11.) * .42); o = turn(.45) * o;
                if (sin(w) < 0 || d > r) t = max(t, 1.15 * exp(-dot(q - o, q - o) / 9.) + .30 * exp(-length(q - o) / 5.));
            }
            float2 rod = float2((g.x - right) / unit - 104., (g.y - y) / unit + min(row / unit - 11., 114.)); float len = 496., e = toBox(rod - float2(len * .5, 0), float2(len * .5, 2.6), 2.6);
            float along = rod.x / len, got = one.y >= 0 ? one.y : 0., h = one.y >= 0 ? heat * (along < got ? 1. - .22 * (1 - along / max(got, .01)) : exp(-(along - got) * 26.)) : heat * (.42 + .20 * sin(along * 14. - time * .9)) * mix(.6, 1., works);
            // It flows to where the work is.
            h += .12 * works * step(along, got) * smoothstep(.55, .8, noise2(float2(rod.x * .05 - time * 1.1, seed * 20.)));
            float in_ = smoothstep(px / unit, -px / unit, e);
            t += .20 * h * exp(-max(e, 0.) / 7.) * (1 - in_) * step(-6., rod.x);
            t = mix(t, max(h, .17) * (.80 + .28 * smoothstep(-2.6, 1.6, rod.y)), in_);
        }
        // The scale.
        float2 s = float2(g.x / unit - 60., g.y / unit - 330.);
        float bar = toBox(s - float2(9., 190.), float2(9., 190.), 4.), inBar = smoothstep(px / unit, -px / unit, bar);
        // The processor's curve, filled with its heat.
        float2 c = float2((g.x / unit - 60.) / 430., (g.y / unit - 86.) / 110.); float line = 0;
        if (c.x > -.02 && c.x < 1.02 && c.y > -.1 && c.y < 1.3) {
            float x = saturate(c.x) * 47., f = fract(x); int n = min(int(x), 46);
            float v0 = marks[4 + n / 4][n % 4], v1 = marks[4 + (n + 1) / 4][(n + 1) % 4], m = f * f * (3 - 2 * f), v = mix(v0, v1, m), rise = (v1 - v0) * 47. * 6. * f * (1 - f) * 110. / 430.;
            float off = (c.y - v) * 110. / sqrt(1 + rise * rise), on = step(0., c.x) * step(c.x, 1.);
            line = smoothstep(1.3 + px / unit, 1.1 - px / unit, abs(off)) * on;
            float hot = .22 + v * .95;
            if (c.y < v && c.y > 0) t = mix(t, hot * (.30 + .62 * pow(c.y / max(v, .02), 1.6)) + .05 * (noise2(float2(c.x * 30., c.y * 5. - time * .5)) - .5), on * .92);
            else t += hot * .22 * exp(-max(off, 0.) / 9.) * on;
            shade = mix(shade, 1., .55 * on * step(0., c.y) * step(c.y, v));
            t = mix(t, hot + .15, line); shade = mix(shade, 1., line);
        }
        t = mix(t, s.y / 380., inBar);
        shade = mix(shade * mix(1., .80, smoothstep(170. * unit, 40. * unit, g.x) * smoothstep(300. * unit, 340. * unit, g.y) * smoothstep(740. * unit, 700. * unit, g.y)), 1., inBar);
        float2 v = in.at - .5;
        float3 col = heatVisionColor(t, u) * shade * (1 - .45 * dot(v, v) * (1 - inBar));
        bool isBlack = u.values.y > 1.5 && u.values.y < 2.5;
        // Black hot is bright where it is cold. White words need it darker.
        if (isBlack) col *= mix(.98, .36, max(list, smoothstep(.75, .4, shade)) * (1 - inBar));
        col = mix(col, float3(.03, .12, .22) + float3(.10, .24, .36) * ice, saturate(ice)); col += float3(.50, .80, 1.) * (crystal * .85 + ice * .14);
        // Words, with a dark edge so that they stand on anything.
        if (g.y < size.y - 40. * unit) {
            float4 w = sheet(words, in.at); float2 o = 2.2 * unit / size;
            float dark = (sheet(words, in.at + o).a + sheet(words, in.at - o).a + sheet(words, in.at + float2(o.x, -o.y)).a + sheet(words, in.at + float2(-o.x, o.y)).a) * .25;
            col *= 1 - .62 * max(dark, w.a);
            col = over(float4(w.rgb * float3(1., .975, .94), w.a), float4(col, 1)).rgb;
        }
        return float4(max(col, 0.), 1);
    }
    """
}

private enum HeatVisionSound {
    private static func bell(_ t: Double, _ f: Double, _ down: Double) -> Double { t < 0 ? 0 : Tone.sine(f, t) * Tone.pluck(t, up: 0.0015, down: down) }
    /// Many small ones at set times, added to what is there.
    private static func add(_ out: inout [Float], at: Double, _ length: Double, _ wave: (Double) -> Double) {
        let start = Int(at * Tone.rate)
        for i in 0..<Int(length * Tone.rate) where start + i < out.count { out[start + i] += Float(wave(Double(i) / Tone.rate)) }
    }
    private static func round_(_ all: [Float]) -> [Float] { all.map { tanh($0) } }
    private static func thud(_ t: Double, _ from: Double, _ to: Double, _ down: Double) -> Double { Tone.sine(to, t + (from - to) / to * 0.03 * (1 - exp(-t / 0.03))) * Tone.pluck(t, up: 0.004, down: down) }

    /// As loud as it may be.
    static func level(_ all: [Float], _ most: Float) -> [Float] { let peak = all.reduce(0) { max($0, abs($1)) }; return peak > 0 ? all.map { $0 * most / peak } : all }

    static func enter() -> [Float] {
        var out = [Float](repeating: 0, count: Int(8.4 * Tone.rate)), random = Tone.Noise(7)
        func chance() -> Double { abs(random.next()) }
        // The shutter.
        for (at, gain) in [(0.0, 0.8), (0.16, 0.6)] {
            var n = Tone.Noise(3), f = Tone.Filter()
            add(&out, at: at, 0.16) { t in (f.next(n.next(), 2300, ring: 0.4) * exp(-t / 0.012) * 1.6 + thud(t, 170, 85, 0.05)) * gain * 0.6 }
        }
        // Cold air and ticks of ice.
        var wind = Tone.Noise(11), a = Tone.Filter(), b = Tone.Filter()
        add(&out, at: 0.1, 4.6) { t in
            let on = min(t / 1.5, 1) * min(1, (4.6 - t) / 1.2), n = wind.next()
            _ = a.next(n, 520 + 160 * sin(t * 1.7), ring: 0.9)
            return (a.middle * 0.07 + b.next(n, 240) * 0.25) * on * 0.55
        }
        for k in 0..<150 {
            let at = 0.3 + 3.6 * pow(chance(), 0.8), f = 1500 + 3600 * chance(), g = 0.008 + 0.035 * pow(chance(), 3), down = 0.012 + 0.05 * chance()
            add(&out, at: at, 0.2) { t in (bell(t, f, down) + 0.5 * bell(t, f * 1.52 + Double(k % 7) * 9, down * 0.6)) * g }
        }
        // The hand, and the warmth that comes from it.
        var skin = Tone.Noise(5), palm = Tone.Filter()
        add(&out, at: 1.9, 0.6) { t in thud(t, 120, 58, 0.16) * 0.75 + palm.next(skin.next(), 700) * exp(-t / 0.03) * 0.9 }
        add(&out, at: 1.95, 4.4) { t in
            let on = min(t / 2.4, 1), swell = on * on * min(1, (4.4 - t) / 0.3)
            return (Tone.sine(55, t) + 0.6 * Tone.sine(82.5 + 0.2, t) + 0.35 * Tone.sine(110.3, t) + 0.16 * Tone.sine(165.4, t) * on + 0.10 * Tone.sine(220.7, t) * on) * swell * 0.13
        }
        // The run: three beats and a breath, loudest in the middle.
        var step = 0
        while 2.62 + Double(step) * 0.105 < 4.55 {
            if step % 4 != 3 {
                let at = 2.62 + Double(step) * 0.105, near = exp(-pow((at - 3.6) / 0.55, 2)), g = 0.10 + 0.42 * near
                var n = Tone.Noise(UInt64(step + 20)), f = Tone.Filter()
                add(&out, at: at, 0.22) { t in (thud(t, 105, 52, 0.055) + f.next(n.next(), 480) * exp(-t / 0.025) * 0.8) * g }
            }
            step += 1
        }
        var fur = Tone.Noise(31), pass = Tone.Filter()
        add(&out, at: 2.6, 2.1) { t in let near = exp(-pow((t - 1.0) / 0.42, 2)); return pass.next(fur.next(), 260 + 900 * near, ring: 0.35) * near * 0.5 }
        // The heart.
        for (at, gain) in [(4.5, 1.0), (4.78, 0.72), (5.3, 1.12), (5.58, 0.82)] { add(&out, at: at, 0.6) { t in (thud(t, 84, 41, 0.13) + 0.35 * thud(t, 150, 82, 0.05)) * gain * 0.95 } }
        // Air is drawn in, and then the wave.
        var pull = Tone.Noise(41), inhale = Tone.Filter()
        add(&out, at: 5.55, 0.56) { t in inhale.next(pull.next(), 300 + 3600 * pow(t / 0.56, 2), ring: 0.3) * pow(t / 0.56, 3) * 0.5 }
        var hot = Tone.Noise(43), roar = Tone.Filter(), low = Tone.Filter(), sub = Tone.Voice()
        add(&out, at: 6.1, 2.25) { t in
            let n = hot.next(), end = min(1, (2.25 - t) / 0.8)
            let deep = sub.next(30 + 48 * exp(-t / 0.35)) * exp(-t / 0.75) * 1.05
            return (deep + roar.next(n, 180 + 5200 * exp(-t / 0.42)) * exp(-t / 0.62) * 0.75 + low.next(n, 130) * exp(-t / 0.9) * 0.9) * min(t / 0.006, 1) * end
        }
        return Array(Tone.room(round_(out), size: 1.6, wet: 0.26).prefix(Int(8.4 * Tone.rate))).enumerated().map { $1 * 0.93 * min(1, Float(Int(8.4 * Tone.rate) - $0) / 12000) }
    }
    static func wake() -> [Float] {
        var n = Tone.Noise(3), f = Tone.Filter(), v = Tone.Voice()
        return Tone.room(Tone.make(2.4, fade: 0.8) { t in
            let up = min(t / 0.35, 1)
            return f.next(n.next(), 200 + 2400 * exp(-pow((t - 0.5) / 0.4, 2))) * up * exp(-t / 0.7) * 0.6 + v.next(46 + 20 * exp(-t / 0.3)) * min(t / 0.02, 1) * exp(-t / 0.6) * 0.55
                + (Tone.sine(220, t) + 0.6 * Tone.sine(330.6, t) + 0.3 * Tone.sine(440.8, t)) * up * exp(-t / 0.9) * 0.09
        }, size: 1.4, wet: 0.3).map { $0 * 0.9 }
    }
    static func away() -> [Float] {
        var n = Tone.Noise(9), f = Tone.Filter(), g = Tone.Filter(), out = [Float](repeating: 0, count: Int(4 * Tone.rate)), random = Tone.Noise(77)
        add(&out, at: 0, 4) { t in
            let x = n.next(), on = min(t / 0.6, 1) * min(1, (4 - t) / 1.8)
            _ = f.next(x, 900 - 180 * t, ring: 0.8)
            return (f.middle * 0.05 + g.next(x, 170) * 0.4 + (Tone.sine(73.4, t) + 0.5 * Tone.sine(110.2, t)) * 0.11) * on
        }
        // A train far away on its rails, two wheels at a time.
        for k in 0..<5 { for pair in [0.0, 0.13] { add(&out, at: 0.7 + Double(k) * 0.52 + pair, 0.3) { t in thud(t, 150, 85, 0.05) * 0.10 * sin(.pi * (Double(k) + 0.6) / 5.2) } } }
        return Tone.room(round_(out), size: 2, wet: 0.4).map { $0 * 0.9 }
    }
    static func done() -> [Float] {
        // Metal that cools and rings softly.
        var out = [Float](repeating: 0, count: Int(1.9 * Tone.rate))
        for (at, pitch, g) in [(0.0, 392.0, 0.20), (0.13, 587.6, 0.17), (0.27, 784.2, 0.13)] { add(&out, at: at, 1.6) { t in (Tone.sine(pitch, t) + 0.35 * Tone.sine(pitch * 2.004, t) * exp(-t / 0.15) + 0.14 * Tone.sine(pitch * 2.76, t) * exp(-t / 0.06)) * Tone.pluck(t, up: 0.006, down: 0.42) * g } }
        add(&out, at: 0, 0.9) { t in thud(t, 110, 65, 0.22) * 0.32 }
        return Tone.room(round_(out), size: 1.4, wet: 0.34).map { $0 * 0.9 }
    }
    static func alert() -> [Float] {
        var out = [Float](repeating: 0, count: Int(2.2 * Tone.rate)), random = Tone.Noise(13)
        for (at, g) in [(0.0, 0.9), (0.11, 0.55), (0.30, 0.35)] {
            var n = Tone.Noise(UInt64(at * 100) + 2), f = Tone.Filter()
            add(&out, at: at, 0.3) { t in (f.next(n.next(), 3800, ring: 0.2) * exp(-t / 0.018) * 0.9 + thud(t, 210, 62, 0.09) * 0.7) * g }
        }
        for _ in 0..<60 { let at = 0.03 + 1.3 * pow(abs(random.next()), 1.7), pitch = 1400 + 2600 * abs(random.next()); add(&out, at: at, 0.12) { t in bell(t, pitch, 0.02) * 0.035 } }
        // Two low tones that do not agree.
        add(&out, at: 0.05, 2.1) { t in (Tone.sine(98, t) + 0.8 * Tone.sine(103.8, t) + 0.3 * Tone.sine(207.6, t)) * Tone.pluck(t, up: 0.03, down: 0.6) * 0.22 }
        return Tone.room(round_(out), size: 1.2, wet: 0.3).map { $0 * 0.9 }
    }
    static func ping() -> [Float] {
        var n = Tone.Noise(4), f = Tone.Filter(), hiss = Tone.Filter()
        return Tone.room(Tone.make(0.9, fade: 0.3) { t in
            let x = n.next(), fly = exp(-pow((t - 0.12) / 0.09, 2)) * min(t / 0.01, 1), land = t - 0.24
            return f.next(x, 350 + 1500 * fly, ring: 0.3) * fly * 0.5 + (land > 0 ? thud(land, 130, 60, 0.10) * 0.7 + (x - hiss.next(x, 3000)) * exp(-land / 0.16) * 0.05 : 0)
        }, size: 0.7, wet: 0.2).map { $0 * 0.9 }
    }
    static func on() -> [Float] {
        var n = Tone.Noise(6), f = Tone.Filter()
        return Tone.make(0.35) { t in f.next(n.next(), 2100, ring: 0.4) * exp(-t / 0.010) * 0.7 + thud(t, 180, 95, 0.05) * 0.4 + Tone.sine(440, t) * Tone.pluck(t, up: 0.02, down: 0.08) * 0.10 }
    }
    static func lock() -> [Float] {
        var n = Tone.Noise(8), f = Tone.Filter(), v = Tone.Voice()
        return Tone.room(Tone.make(0.8, fade: 0.3) { t in f.next(n.next(), 3000 * exp(-t / 0.09) + 120) * exp(-t / 0.12) * 0.7 + v.next(38 + 90 * exp(-t / 0.09)) * exp(-t / 0.22) * 0.8 }, size: 0.8, wet: 0.2).map { $0 * 0.9 }
    }
    static func act() -> [Float] {
        var n = Tone.Noise(12), f = Tone.Filter()
        return Tone.room(Tone.make(1.4, fade: 0.5) { t in
            _ = f.next(n.next(), 300 + 1700 * min(t / 0.9, 1), ring: 0.75)
            return f.middle * exp(-pow((t - 0.45) / 0.35, 2)) * 0.22 + (Tone.sine(196, t) + 0.7 * Tone.sine(294.2, t)) * Tone.pluck(t, up: 0.01, down: 0.4) * 0.14
        }, size: 1.1, wet: 0.3).map { $0 * 0.9 }
    }
}
