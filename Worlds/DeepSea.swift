import AppKit
import MetalKit

// The ocean, from the sunlit reef down to the black deep with living light. It leads a breathing break.

extension World {
    static var deepSea: World {
        World(key: "deepSea", color: NSColor(red: 0.25, green: 0.82, blue: 0.95, alpha: 1), second: NSColor(red: 1.0, green: 0.62, blue: 0.36, alpha: 1),
              hello: "The water is clear today.", voice: (0.88, 0.44), board: "Fish Tank", shader: DeepSea.shader,
              enter: 29.6, wake: 3.4, done: 4.2, alert: 4.0, ping: 1.7, act: DeepSea.length, opens: 3.7, enterDetail: 0.8,
              backRate: 20, panelRate: 30, glow: ([0.75, 0.45], [0.35, 0.25], [0.6, 0.35]), dust: [.show: 26000, .back: 700, .panel: 900],
              sounds: DeepSea.sounds,
              marks: { place, content, power, size in place == .panel ? (power as? DeepSeaPower)?.marks(content, size) ?? [] : World.marks(content) },
              write: { canvas, content, power in (power as? DeepSeaPower)?.write(canvas, content) },
              writes: [.panel, .show], power: { DeepSeaPower($0) })
    }
}

/// How the breathing goes: 4 seconds in, 2 hold, 6 out, eight times. The shader has the same numbers.
enum DeepSea {
    static let lead = 5.0, inward = 4.0, hold = 2.0, outward = 6.0, times = 8
    static var breath: Double { inward + hold + outward }
    static var length: Double { lead + breath * Double(times) + 4 }
}

@MainActor final class DeepSeaPower: Power {
    private struct Spot { var x = 0.0, y = 0.0, radius = 0.0, label = 0.0, wide = 0.0 }
    private var breathing = false, turn = 0
    private var seen = 0.0, worked = 0.0, told = -1e9, tired = 0.0, wanted = 0.0, drawn = 0.0
    /// When everybody left, and how long the dive was when somebody came back.
    private var leftAt: Double?, dive = 0.0, opensBreath = false
    private var slots: [String: Int] = [:], places: [String: SIMD2<Double>] = [:], moved = 0.0
    private var later: [Agents.Session] = []
    private static let pause = 3600.0

    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        // Slow enough that nobody sees it change.
        let step = min(max(time - drawn, 0), 1)
        drawn = time
        tired += (wanted - tired) * (1 - exp(-step / 90))
        return (SIMD4(Float(tired), opensBreath ? 1 : 0, Float(dive), 0), SIMD4())
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] { DeepSeaBake.textures(device) }

    override func update(_ content: Board.Content) {
        let now = CACurrentMediaTime(), step = now - seen
        seen = now
        // It stood still, because the Mac slept or was locked: that was a break too. So is being away.
        if step > 180 || leftAt != nil { rested() } else { worked += max(0, step) }
        wanted = min(max((worked - Self.pause * 0.75) / (Self.pause * 0.5), 0), 1)
        if worked > Self.pause, now - told > Self.pause, !breathing {
            told = now
            host.tell("An hour without a break. Say \u{201C}breathe with me\u{201D} for two quiet minutes.")
        }
    }
    private func rested() { (worked, wanted) = (0, 0) }
    override func left() {
        if breathing { quit() }
        rested()
        opensBreath = false
        leftAt = CACurrentMediaTime()
    }
    override func back() {
        dive = leftAt.map { CACurrentMediaTime() - $0 } ?? 0
        leftAt = nil
        rested()
    }
    override func start() { seen = CACurrentMediaTime() }
    override func stop() { quit() }
    /// Someone who breathes with closed eyes is still there.
    override var staysAwake: Bool { breathing }
    override func news(_ sessions: [Agents.Session]) -> Bool {
        guard breathing else { return false }
        later += sessions
        return true
    }
    override var commands: [Command] {
        [Command(title: "Breathing Break", heard: ["breathe with me", "breathing break"] + (breathing ? ["end the break"] : []), isOn: breathing) { [weak self] in
            guard let self else { return }
            self.breathing ? self.end() : self.begin()
        }]
    }

    private func begin() {
        turn += 1
        (breathing, opensBreath) = (true, true)
        let mine = turn
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.sound("settle", volume: 0.5)
        func at(_ seconds: Double, _ action: @escaping (DeepSeaPower) -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                guard let self, self.turn == mine, self.breathing else { return }
                // No content for a while: the Mac is locked, and the show is gone.
                if CACurrentMediaTime() - self.seen > 5, self.seen > 0 { return self.quit() }
                action(self)
            }
        }
        for index in 0..<DeepSea.times {
            let start = DeepSea.lead + Double(index) * DeepSea.breath
            at(start) { $0.host.sound("in", volume: 0.45) }
            at(start + DeepSea.inward) { $0.host.sound("hold", volume: 0.3) }
            at(start + DeepSea.inward + DeepSea.hold) { $0.host.sound("out", volume: 0.45) }
        }
        at(DeepSea.length - 0.05) { $0.finish(); $0.opensBreath = false }
        host.refresh()
    }
    /// Asked for in the middle: the water opens at once.
    private func end() {
        finish()
        host.effect(.wake, at: nil, from: nil, size: .zero)
        host.sound("wake", volume: 0.4)
    }
    private func finish() {
        quit()
        rested()
        if !later.isEmpty {
            let done = later.filter { $0.state == .finished }.count, bad = later.filter { $0.state == .stopped }.count
            var parts: [String] = []
            if done > 0 { parts.append("\(done) finished") }
            if bad > 0 { parts.append("\(bad) stopped with an error") }
            host.tell("While you took a break: " + parts.joined(separator: ", "))
            later = []
        }
        host.refresh()
    }
    private func quit() {
        turn += 1
        breathing = false
    }

    // MARK: The live screen

    private var pretended: Int?
    override func pretend(_ what: String) {
        switch what {
        case "tired": (tired, wanted) = (1, 1)
        case "breath": opensBreath = true
        case "none": pretended = 0
        case "one": pretended = 1
        case "many": pretended = 12
        case "press": commands[0].action()
        default: break
        }
    }
    private func shown(_ content: Board.Content) -> Board.Content {
        guard let pretended else { return content }
        var new = content
        if pretended == 0 { new.events = [] }
        new.sessions = (0..<pretended).map { index in
            var one = content.sessions[index % content.sessions.count]
            one = .init(id: "p\(index)", title: one.title, project: one.project, state: one.state, date: one.date, helpers: index % 4, left: one.left, isWaiting: one.isWaiting, progress: one.state == .working ? Double(index) / 12 : one.progress, doing: one.doing)
            return one
        }
        return new
    }
    /// Each AI keeps its column, and has its height from how far it is.
    private func spots(_ content: Board.Content, _ size: CGSize) -> [Spot] {
        let all = Array(content.sessions.prefix(12)), unit = min(size.width / 1920, size.height / 1080)
        guard !all.isEmpty else { return [] }
        let columns = all.count <= 5 ? all.count : (all.count + 1) / 2, rows = all.count <= 5 ? 1 : 2, most = columns * rows
        slots = slots.filter { key, slot in slot < most && all.contains { $0.id == key } }
        for one in all where slots[one.id] == nil { slots[one.id] = (0..<most).first { slot in !slots.values.contains(slot) } }
        let side = 50 * unit, wide = (size.width - 2 * side) / Double(columns)
        let radius = (all.count <= 3 ? 104 : all.count <= 5 ? 78 : 46) * unit, words = ((all.count <= 5 ? 124 : 104) + Self.step(all.count)) * unit
        let low = 218 * unit + radius * 2.0, high = size.height - 176 * unit - words - radius * 1.02
        var result = [Spot](repeating: Spot(), count: all.count)
        for column in 0..<columns {
            let mine = all.indices.filter { (slots[all[$0].id] ?? 0) % columns == column }
            func depth(_ one: Agents.Session) -> Double {
                one.state == .finished ? 1 : one.state == .stopped ? -1 : 0.06 + 0.8 * ((one.progress ?? 0.42) * 20).rounded() / 20
            }
            func height(_ one: Agents.Session) -> Double { depth(one) < 0 ? 172 * unit + radius * 0.3 : low + (high - low) * depth(one) }
            let sorted = mine.sorted { (depth(all[$0]), all[$0].id) < (depth(all[$1]), all[$1].id) }
            var under = -Double.infinity
            let gap = radius * 3.1 + words
            for (index, one) in sorted.enumerated() {
                var y = max(height(all[one]), under + gap)
                if index == 0, sorted.count > 1 { y = min(y, high - gap) }
                y = min(y, high)
                under = y
                // Neighbours not all at the same place in their columns.
                let shift = columns > 1 ? (Double(World.seed(all[one].id)) - 0.5) * 0.02 * wide : -0.1 * size.width
                result[one] = Spot(x: side + (Double(column) + 0.5) * wide + shift, y: y, radius: radius, label: y + radius * 0.86, wide: min(wide - 26 * unit, 640 * unit))
            }
        }
        return result
    }
    private static func points(_ count: Int) -> CGFloat { count <= 3 ? 34 : count <= 5 ? 28 : 24 }
    private static func step(_ count: Int) -> CGFloat { count <= 3 ? 40 : count <= 5 ? 33 : 28 }
    private static func face(_ points: CGFloat) -> NSFont { Canvas.font(points, .semibold, design: .rounded) }
    private static var split: [String: [String]] = [:]
    /// A long title goes over two lines, broken between words so that both are about as long.
    private static func lines(_ title: String, _ wide: Double, _ count: Int, _ size: CGSize) -> [String] {
        let points = points(count) * min(size.width / 1920, size.height / 1080), key = "\(title)|\(Int(wide))|\(Int(points * 10))"
        if let old = split[key] { return old }
        if split.count > 200 { split = [:] }
        let font = face(points)
        func long(_ words: String) -> Double { (words as NSString).size(withAttributes: [.font: font]).width }
        var result = [title]
        if long(title) > wide {
            let words = title.split(separator: " ").map(String.init)
            let ways = words.count < 2 ? [] : (1..<words.count).map { [words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")] }
            // If even two lines are too short, the first is filled and only the second is cut.
            if let best = ways.filter({ long($0[1]) <= wide && long($0[0]) <= wide }).min(by: { max(long($0[0]), long($0[1])) < max(long($1[0]), long($1[1])) }) ?? ways.last(where: { long($0[0]) <= wide }) { result = best }
        }
        split[key] = result
        return result
    }
    func marks(_ real: Board.Content, _ size: CGSize) -> [SIMD4<Float>] {
        let content = shown(real), all = spots(content, size), now = CACurrentMediaTime(), pull = 1 - exp(-min(max(now - moved, 0), 0.2) / 0.9)
        moved = now
        places = places.filter { key, _ in content.sessions.contains { $0.id == key } }
        return zip(content.sessions, all).flatMap { one, spot -> [SIMD4<Float>] in
            let to = SIMD2(spot.x, spot.y), was = places[one.id] ?? to, at = was + (to - was) * pull
            places[one.id] = at
            // Where its words are, so that it can be darker behind them.
            let lines = Self.lines(one.title, spot.wide, content.sessions.count, size), unit = min(size.width / 1920, size.height / 1080)
            let tall = (content.sessions.count <= 5 ? 124 : 104) * unit + (lines.count > 1 ? Self.step(content.sessions.count) * unit : 0)
            let dark = SIMD4(Float(spot.x), Float(spot.label + tall * 0.46), Float(max(lines.map(\.count).max() ?? 0, 18)) * Float(Self.points(content.sessions.count) * unit) * 0.29, Float(tall * 0.5))
            let state: Float = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2
            return [SIMD4(Float(at.x), Float(at.y), Float(spot.radius), state), SIMD4(Float(one.progress ?? -1), Float(min(one.helpers, 6)), World.seed(one.id), 0), dark]
        }
    }
    func write(_ canvas: Canvas, _ real: Board.Content) {
        let w = canvas.size.width, h = canvas.size.height, unit = canvas.unit
        if canvas.place == .show {
            let font = Canvas.font(76 * unit, .light, design: .rounded)
            for (row, words) in ["Breathe in", "Hold", "Breathe out"].enumerated() {
                canvas.text(words, font, .white, x: w / 2, y: h * (0.75 - 0.25 * CGFloat(row)) - 26 * unit, .center, spread: 3 * unit)
            }
            canvas.text("Follow the light", Canvas.font(46 * unit, .light, design: .rounded), .white, x: w / 2, y: h * 0.92 - 15 * unit, .center, spread: 2 * unit)
            return
        }
        let content = shown(real)
        let bright = NSColor(red: 0.95, green: 0.99, blue: 1, alpha: 1), soft = NSColor(red: 0.74, green: 0.92, blue: 0.96, alpha: 1)
        func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { Canvas.font(size * unit, weight, design: .rounded) }
        let edge = 60 * unit
        let clock = canvas.text(Say.clock(content.now), font(116, .light), bright, x: edge, y: h - 128 * unit)
        canvas.text(Say.day(content.now), font(30, .medium), bright, x: edge + clock + 34 * unit, y: h - 84 * unit)
        canvas.text(Say.summary(content), font(24), soft, x: edge + clock + 34 * unit, y: h - 122 * unit, wide: 640 * unit)
        // Next appointments.
        let events = content.events.prefix(2)
        if events.isEmpty {
            if content.knowsCalendar { canvas.text("Nothing more in the calendar today", font(24), soft, x: w - edge, y: h - 84 * unit, .right, wide: 560 * unit) }
        }
        for (index, event) in events.enumerated() {
            canvas.text("\(Say.time(event.start))   \(event.title)", font(index == 0 ? 30 : 24, index == 0 ? .medium : .regular), index == 0 ? bright : soft, x: w - edge, y: h - (84 + 38 * CGFloat(index)) * unit, .right, wide: 600 * unit)
        }
        for (one, spot) in zip(content.sessions, spots(content, canvas.size)) {
            let big = content.sessions.count <= 3, few = content.sessions.count <= 5
            let color = one.state == .stopped ? NSColor(red: 1, green: 0.60, blue: 0.50, alpha: 1) : one.isWaiting ? NSColor(red: 1, green: 0.84, blue: 0.52, alpha: 1) : one.state == .finished ? NSColor(red: 0.80, green: 1, blue: 0.86, alpha: 1) : soft
            var y = spot.label + 10 * unit
            func line(_ words: String, _ font: NSFont, _ color: NSColor, _ high: CGFloat) {
                canvas.text(words, font, color, x: spot.x, y: y, .center, wide: spot.wide)
                y += high * unit
            }
            let small = font(big ? 22 : few ? 20 : 18)
            if one.state == .working, let doing = one.doing { line(doing, small, bright, big ? 30 : few ? 28 : 25) }
            // How long it takes comes before who does it, since the end may be cut off.
            let said = Say.state(one, at: content.now).components(separatedBy: ", ")
            let part = one.state == .working ? one.progress.map { [Say.percent($0)] } ?? [] : []
            line((part + said.reversed()).joined(separator: ", "), small, color, big ? 32 : few ? 30 : 26)
            let title = Self.lines(one.title, spot.wide, content.sessions.count, canvas.size)
            for (index, words) in title.enumerated().reversed() { line(words, Self.face(Self.points(content.sessions.count) * unit), bright, index == 0 ? (big ? 42 : few ? 36 : 28) : Self.step(content.sessions.count)) }
            line(one.project, font(big ? 22 : few ? 20 : 18, .medium), soft, 0)
        }
        // The two strings of pearls on the ground.
        canvas.text("Processor \(Say.percent(content.processor))", font(24, .medium), bright, x: edge, y: 34 * unit)
        canvas.text("Memory \(Say.percent(content.memory))", font(24, .medium), bright, x: w - edge, y: 34 * unit, .right)
        let more = content.sessions.count - 12
        if more > 0 { canvas.text("and \(more) more", font(22), soft, x: w / 2, y: 34 * unit, .center) }
    }
}

/// Two pictures that all parts of the shader read: rough things for stone and skin, and light that a moving water surface bundles, as a short film.
@MainActor enum DeepSeaBake {
    private static var made: [MTLTexture]?
    static func textures(_ device: MTLDevice) -> [MTLTexture] {
        if let made { return made }
        let new = bake(device) ?? []
        made = new
        return new
    }
    private static func bake(_ device: MTLDevice) -> [MTLTexture]? {
        guard let library = try? device.makeLibrary(source: source, options: nil), let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer() else { return nil }
        let side = 512, wide = 256, frames = 64, rays = 768
        let flat = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: side, height: side, mipmapped: true)
        flat.usage = [.shaderRead, .shaderWrite]
        flat.storageMode = .private
        let film = MTLTextureDescriptor()
        film.textureType = .type3D
        film.pixelFormat = .r16Float
        (film.width, film.height, film.depth) = (wide, wide, frames)
        film.mipmapLevelCount = 6
        film.usage = [.shaderRead, .shaderWrite]
        film.storageMode = .private
        guard let rough = device.makeTexture(descriptor: flat), let light = device.makeTexture(descriptor: film),
              let sums = device.makeBuffer(length: wide * wide * frames * 4, options: .storageModePrivate), let clear = buffer.makeBlitCommandEncoder() else { return nil }
        clear.fill(buffer: sums, range: 0..<sums.length, value: 0)
        clear.endEncoding()
        for (name, size) in [("rough", MTLSize(width: side, height: side, depth: 1)), ("throwLight", MTLSize(width: rays, height: rays, depth: frames)), ("collect", MTLSize(width: wide, height: wide, depth: frames))] {
            guard let function = library.makeFunction(name: name), let state = try? device.makeComputePipelineState(function: function), let encoder = buffer.makeComputeCommandEncoder() else { return nil }
            encoder.setComputePipelineState(state)
            encoder.setTexture(name == "rough" ? rough : light, index: 0)
            encoder.setBuffer(sums, offset: 0, index: 0)
            encoder.dispatchThreads(size, threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            encoder.endEncoding()
        }
        guard let last = buffer.makeBlitCommandEncoder() else { return nil }
        last.generateMipmaps(for: rough)
        last.generateMipmaps(for: light)
        last.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        return [rough, light] + [cards(device, queue)].compactMap { $0 }
    }
    /// Four kinds of coral side by side. Red: how light, green: tips.
    nonisolated private static func cards(_ device: MTLDevice, _ queue: MTLCommandQueue) -> MTLTexture? {
        let side = 512, info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: side * 4, height: side, bitsPerComponent: 8, bytesPerRow: side * 16, space: CGColorSpace(name: CGColorSpace.linearSRGB)!, bitmapInfo: info) else { return nil }
        var noise = Tone.Noise(42)
        func any(_ low: Double, _ high: Double) -> Double { low + (high - low) * (noise.next() + 1) / 2 }
        func color(_ light: Double, _ tip: Double) { context.setStrokeColor(red: light, green: tip, blue: 0, alpha: 1); context.setFillColor(red: light, green: tip, blue: 0, alpha: 1) }
        context.setLineCap(.round)
        /// Like a round stick with light from the upper left.
        var sticks: [(a: CGPoint, b: CGPoint, width: Double, light: Double, tip: Double)] = []
        func stick(_ a: CGPoint, _ b: CGPoint, _ width: Double, _ light: Double, tip: Double = 0) { sticks.append((a, b, width, light, tip)) }
        /// All dark edges first, so that no joints are seen.
        func paint() {
            for (part, bright) in [(1.0, 0.26), (0.80, 0.50), (0.56, 0.76), (0.28, 1.0)] {
                for one in sticks {
                    color(one.light * bright, one.tip * bright)
                    context.setLineWidth(one.width * part)
                    let shift = -one.width * (1 - part) * 0.22
                    context.move(to: CGPoint(x: one.a.x + shift, y: one.a.y - shift * 0.5))
                    context.addLine(to: CGPoint(x: one.b.x + shift, y: one.b.y - shift * 0.5))
                    context.strokePath()
                }
            }
            sticks = []
        }
        func part(_ index: Int, _ draw: () -> Void) {
            context.saveGState()
            context.clip(to: CGRect(x: index * side + 6, y: 0, width: side - 12, height: side - 6))
            context.translateBy(x: CGFloat(index * side + side / 2), y: 0)
            draw()
            context.restoreGState()
        }
        part(0) {
            func grow(_ from: CGPoint, _ angle: Double, _ long: Double, _ width: Double, _ level: Int) {
                let to = CGPoint(x: from.x + sin(angle) * long, y: from.y + cos(angle) * long)
                // Its edge is round.
                guard hypot(to.x / 235, (to.y - 262) / 238) < 1 else { return }
                stick(from, to, width, 0.55 + 0.05 * Double(level), tip: level > 5 ? 0.6 : 0)
                guard level < 8 else { return }
                let open = any(0.14, 0.40)
                grow(to, angle * 0.96 - open, long * any(0.80, 0.97), max(width * 0.78, 2.6), level + 1)
                grow(to, angle * 0.96 + open, long * any(0.80, 0.97), max(width * 0.78, 2.6), level + 1)
            }
            for angle in [-0.75, -0.35, 0, 0.38, 0.8] { grow(CGPoint(x: angle * 14, y: 0), angle, 62, 12, 0); paint() }
        }
        part(1) {
            func grow(_ from: CGPoint, _ angle: Double, _ long: Double, _ width: Double, _ level: Int) {
                let to = CGPoint(x: from.x + sin(angle) * long, y: from.y + cos(angle) * long), isEnd = level == 4
                let middle = CGPoint(x: (from.x + to.x) / 2 + any(-4, 4), y: (from.y + to.y) / 2)
                stick(from, middle, width, 0.55 + 0.09 * Double(level))
                stick(middle, to, width * 0.88, 0.60 + 0.09 * Double(level), tip: isEnd ? 0.9 : 0)
                guard !isEnd else { return }
                for _ in 0..<(any(0, 1) > 0.55 ? 3 : 2) { grow(to, angle * 0.72 + any(-0.62, 0.62), long * any(0.72, 0.94), width * 0.80, level + 1) }
            }
            for angle in [-1.05, 0.95, -0.6, 0.55, -0.25, 0.2, 0.0] { grow(CGPoint(x: angle * 40, y: 0), angle, any(82, 112), 27, 1); paint() }
        }
        part(2) {
            for index in 0..<11 {
                var at = CGPoint(x: any(-34, 34), y: 0), angle = (Double(index) - 5) * 0.11 + any(-0.08, 0.08)
                let bend = -angle * 0.012 + any(-0.006, 0.006), high = any(300, 490)
                while at.y < high, abs(at.x) < 235 {
                    let to = CGPoint(x: at.x + sin(angle) * 5, y: at.y + cos(angle) * 5), up = at.y / high
                    if at.y > 40 {
                        for hand in [-1.0, 1.0] {
                            let long = 27 * sin(.pi * min(0.12 + up * 0.88, 1)) * any(0.7, 1.1), turn = angle + hand * 0.95
                            stick(at, CGPoint(x: at.x + sin(turn) * long, y: at.y + cos(turn) * long), 2.6, 0.55 + 0.4 * up, tip: up > 0.55 ? up * 0.7 : 0)
                        }
                    }
                    stick(at, to, 6.5 - 4 * up, 0.75, tip: up > 0.9 ? 0.8 : 0)
                    (at, angle) = (to, angle + bend)
                }
                paint()
            }
        }
        part(3) {
            for (x, high, width, lean) in [(-120.0, 250.0, 62.0, -40.0), (105, 300, 66, 46), (-62, 400, 74, -22), (58, 440, 78, 18), (-8, 330, 80, 2), (-165, 150, 50, -26), (150, 170, 54, 22), (22, 205, 66, 8)] {
                let foot = CGPoint(x: x * 0.55, y: 0), top = CGPoint(x: x * 0.55 + lean, y: high)
                context.setLineCap(.butt)
                for step in 0..<12 {
                    let share = Double(step) / 11, w = width * (1 - share * 0.93)
                    color(0.20 + 0.72 * share, 0)
                    context.setLineWidth(w)
                    context.move(to: CGPoint(x: foot.x - (width - w) * 0.16, y: 0))
                    context.addQuadCurve(to: CGPoint(x: top.x - (width - w) * 0.16, y: high), control: CGPoint(x: foot.x + any(-0.4, 0.4), y: high * 0.6))
                    context.strokePath()
                }
                context.setLineCap(.round)
                // Pores.
                for _ in 0..<70 {
                    let up = any(0.05, 0.95), across = any(-0.42, 0.42)
                    color(0.28, 0)
                    context.fillEllipse(in: CGRect(x: foot.x + lean * up * up + across * width, y: high * up, width: 4.5, height: 3.4))
                }
                color(0.95, 0.75)
                context.fillEllipse(in: CGRect(x: top.x - width * 0.53, y: high - width * 0.19, width: width * 1.06, height: width * 0.38))
                color(0.10, 0)
                context.fillEllipse(in: CGRect(x: top.x - width * 0.38, y: high - width * 0.12, width: width * 0.76, height: width * 0.24))
            }
        }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side * 4, height: side, mipmapped: true)
        form.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: form), let data = context.data, let buffer = queue.makeCommandBuffer(), let maker = buffer.makeBlitCommandEncoder() else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, side * 4, side), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
        maker.generateMipmaps(for: texture)
        maker.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        return texture
    }
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    float2 rnd(int2 p, int n) { p = ((p % n) + n) % n; float3 q = fract(float3(p.xyx) * float3(.1031, .1030, .0973) + float(n) * .013); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
    float slope(float2 p, int n) {
        int2 i = int2(floor(p)); float2 f = fract(p), s = f * f * f * (f * (f * 6 - 15) + 10); float v[4];
        for (int k = 0; k < 4; k++) { int2 o = int2(k & 1, k >> 1); float a = rnd(i + o, n).x * 6.2832; v[k] = dot(float2(cos(a), sin(a)), f - float2(o)); }
        return mix(mix(v[0], v[1], s.x), mix(v[2], v[3], s.x), s.y) * 1.4;
    }
    float2 cells(float2 p, int n) {
        int2 i = int2(floor(p)); float2 f = fract(p); float a = 9, b = 9;
        for (int y = -1; y < 2; y++) for (int x = -1; x < 2; x++) {
            int2 o = int2(x, y); float d = length(float2(o) + .1 + .8 * rnd(i + o, n) - f);
            if (d < a) { b = a; a = d; } else b = min(b, d);
        }
        return float2(a, b - a);
    }
    // Clouds, ridges, how far the nearest cell is, and how far its edge.
    kernel void rough(texture2d<float, access::write> t [[texture(0)]], uint2 at [[thread_position_in_grid]]) {
        float2 p = float2(at) / 512.; float c = 0, r = 0, a = .5; int n = 4;
        for (int i = 0; i < 7; i++) { c += a * slope(p * n, n); r += a * (1 - 2 * abs(slope(p * n + .37 * i, n))); a *= .5; n *= 2; }
        float2 w = p + .012 * float2(slope(p * 16, 16), slope(p * 16 + 7., 16));
        float2 e = cells(w * 8, 8);
        t.write(float4(.5 + .6 * c, saturate(.5 + .5 * r), e), at);
    }
    // Every ray that falls on the water goes a little to where the surface leans.
    kernel void throwLight(device atomic_uint *sums [[buffer(0)]], uint3 at [[thread_position_in_grid]]) {
        const float3 w[14] = { float3(2,1,1), float3(-1,2,1), float3(-2,1,1), float3(3,0,2), float3(1,-3,2), float3(-3,2,2), float3(2,-4,2), float3(4,3,2), float3(0,5,2), float3(-5,-1,2), float3(5,-3,2), float3(3,6,3), float3(-6,3,3), float3(-2,-7,3) };
        float2 u = (float2(at.xy) + .5) / 768., p = u; float t = float(at.z) / 64.;
        for (int i = 0; i < 14; i++) { float2 k = w[i].xy; float a = 6.2832 * (dot(k, u) + w[i].z * t + fract(float(i) * .618)); p += k * 6.2832 * sin(a) * .0118 / dot(k, k); }
        p = fract(p) * 256. - .5; float2 f = fract(p); int2 c = int2(floor(p));
        for (int k = 0; k < 4; k++) {
            int2 o = int2(k & 1, k >> 1), q = (c + o + 256) % 256; float m = (o.x ? f.x : 1 - f.x) * (o.y ? f.y : 1 - f.y);
            atomic_fetch_add_explicit(&sums[at.z * 65536 + q.y * 256 + q.x], uint(m * 256.), memory_order_relaxed);
        }
    }
    kernel void collect(texture3d<float, access::write> t [[texture(0)]], const device uint *sums [[buffer(0)]], uint3 at [[thread_position_in_grid]]) {
        t.write(float4(min(float(sums[at.z * 65536 + at.y * 256 + at.x]) / 256. / 81., 1.)), at);
    }
    """
}

// MARK: The pictures

extension DeepSea {
    static let shader = sea + places
    private static let sea = """
    constexpr sampler deepSeaTile(filter::linear, mip_filter::linear, address::repeat);
    // Toward the sun, as seen under water.
    constant float3 deepSeaSun = float3(-.262, .866, .426);
    // Where the horizon is on the screens, how wide the view is.
    constant float deepSeaWide = .45, deepSeaHigh = .62;

    // A point among all screens to picture units, 1080 points each. The horizon runs through the upper row.
    float deepSeaUnit(constant World &u) { return u.all.w > 1600. ? 1080. : u.all.w; }
    float2 deepSeaView(float2 at, constant World &u) {
        float s = deepSeaUnit(u);
        return (at - float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - .62 * s)) / s;
    }
    float2 deepSeaUnview(float2 q, constant World &u) {
        float s = deepSeaUnit(u);
        return q * s + float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - .62 * s);
    }
    float3 deepSeaRay(float2 q, float lift) { float a = q.x * deepSeaWide; return normalize(float3(sin(a), q.y * deepSeaHigh + lift, cos(a))); }
    // The other way: x, y in the view, and how large 1 m is there.
    float3 deepSeaSpot(float3 p, float lift) {
        float r = max(length(p.xz), .05);
        return float3(atan2(p.x, p.z) / deepSeaWide, (p.y / r - lift) / deepSeaHigh, 1. / (r * deepSeaHigh));
    }

    // Even over a few pixels, so that the glow and the eye smooth it.
    float deepSeaGrain(float2 p, float t) { return fract(52.9829189 * fract(dot(p + fract(t * 7.3) * 97., float2(.06711056, .00583715)))); }
    float deepSeaCaustic(texture3d<float> k, float2 p, float t, float lod) {
        float a = k.sample(deepSeaTile, float3(p * .16, t * .085), level(lod)).r * 9.;
        float b = k.sample(deepSeaTile, float3(turn(1.1) * p * .117 + .3, t * .067 + .4), level(lod)).r * 9.;
        return sqrt(a * b);
    }
    // What water does to light on its way: red goes first.
    // Neighbours get numbers that have nothing in common.
    float deepSeaRandom(uint n) { n = n * 747796405u + 2891336453u; n = ((n >> ((n >> 28u) + 4u)) ^ n) * 277803737u; return float(((n >> 22u) ^ n) >> 8u) / 16777216.; }
    float3 deepSeaFade(float way) { return exp(-way * float3(.115, .040, .027)); }
    // The color of the open water toward a direction, `deep` meters down.
    float3 deepSeaWater(float3 d, float deep) {
        float3 up = float3(.46, .80, .90) * exp(-deep * float3(.034, .0125, .0088));
        float3 side = float3(.040, .300, .470) * exp(-deep * float3(.040, .0108, .0074));
        float3 down = float3(.003, .060, .150) * exp(-deep * float3(.040, .0095, .0062));
        float3 c = mix(down, side, smoothstep(-.75, .12, d.y));
        c = mix(c, up, pow(smoothstep(-.02, .95, d.y), 1.7));
        float s = saturate(dot(d, deepSeaSun));
        c += up * (.30 * pow(s, 6.) + .35 * pow(s, 40.)) * exp(-deep * .012);
        return c + float3(.0024, .0150, .0330) * (.6 + .8 * smoothstep(-.6, .7, d.y));
    }
    // Shafts of sun: the light that the surface bundles, followed along the view.
    float deepSeaShafts(texture3d<float> k, float3 eye, float3 d, float deep, float t, float jitter, int steps, float far) {
        float sum = 0, all = 0;
        for (int i = 0; i < steps; i++) {
            float x = (float(i) + jitter) / float(steps), s = far * x * x + .4, long1 = 2. * far * x / float(steps);
            float below = deep - d.y * s;
            float w = x * exp(-s * .030);
            all += w;
            if (below < 0) continue;
            float2 at = (eye + d * s).xz + deepSeaSun.xz / deepSeaSun.y * below;
            // As blurred as the step is long, or the shafts break into pieces.
            float lod = max(log2(length(d.xz - deepSeaSun.xz / deepSeaSun.y * d.y) * long1 * 11.), 0.);
            float a = k.sample(deepSeaTile, float3(at * .040, t * .03), level(lod + .8)).r * 9., b = k.sample(deepSeaTile, float3(at.yx * .11 + .2, t * .05), level(lod + 2.)).r * 9.;
            sum += w * max(a * (.35 + .65 * b) - .62, 0.) * smoothstep(0., 3., below);
        }
        return sum / max(all, .001);
    }
    // The surface from below: bright where the sky comes through, a mirror of the deep elsewhere.
    float3 deepSeaRoof(texture2d<float> n, float3 eye, float3 d, float deep, float t) {
        float s = deep / max(d.y, .001);
        float2 p = eye.xz + d.xz * s;
        float lod = clamp(log2(s * .05), 0., 6.);
        float2 e = float2(.006, 0), a = p * .021 + t * float2(.006, .004), b = p * .057 - t * float2(.009, -.013);
        float h = n.sample(deepSeaTile, a, level(lod)).r, h2 = n.sample(deepSeaTile, b, level(lod)).r;
        float2 g = float2(n.sample(deepSeaTile, a + e.xy, level(lod)).r - h, n.sample(deepSeaTile, a + e.yx, level(lod)).r - h) * 1.5
                 + float2(n.sample(deepSeaTile, b + e.xy, level(lod)).r - h2, n.sample(deepSeaTile, b + e.yx, level(lod)).r - h2) * 1.1;
        float3 m = normalize(float3(-g.x * 2.4, -1., -g.y * 2.4));
        float c = -dot(d, m), k = 1 - 1.42 * (1 - c * c);
        float open = smoothstep(-.10, .22, k);
        float3 out = normalize(d * 1.2 + m * .25);
        float3 sky = float3(.72, .97, 1.) * (.85 + 2.6 * pow(saturate(dot(out, deepSeaSun)), 22.));
        float3 mirror = deepSeaWater(reflect(d, m), deep + 4.) * 1.15;
        return mix(mirror, sky, open);
    }

    // The ground. Hills, a valley between them, and heads of coral.
    float deepSeaGround(texture2d<float> n, float2 p, float lod, float reef) {
        float4 a = n.sample(deepSeaTile, p * .0125, level(lod - 6.3)), b = n.sample(deepSeaTile, p * .047 + .31, level(lod - 4.4)), c = n.sample(deepSeaTile, p * .105 + .7, level(lod - 3.2));
        float side = smoothstep(4., 19., abs(p.x - 7. * sin(p.y * .021)));
        float h = (a.r - .5) * 5.5 + (a.g - .5) * 3.5 + side * (1. + 11. * a.r * a.r) * mix(.65, 1.15, reef) + (b.g - .5) * 1.7;
        float heads = smoothstep(.42, .62, a.g) * reef;
        h += sqrt(saturate(1 - b.b * b.b * 3.4)) * .85 * heads + sqrt(saturate(1 - c.b * c.b * 3.)) * .62 * smoothstep(.36, .56, b.r) * reef;
        return h;
    }
    // Everything finer, laid on from three sides, so that nothing runs down the walls. x: height, y to w: for the color.
    float4 deepSeaFine(texture2d<float> n, float3 p, float3 w, float lod) {
        float4 r = float4(0);
        for (int i = 0; i < 3; i++) {
            float m = i == 0 ? w.x : i == 1 ? w.y : w.z;
            if (m < .06) continue;
            float2 g = i == 0 ? p.zy : i == 1 ? p.xz : p.xy;
            float4 e = n.sample(deepSeaTile, g * .62 + .5, level(lod - .7)), f = n.sample(deepSeaTile, g * 2.3, level(lod + 1.2));
            r += m * float4((e.g - .5) * .16 + (.40 - e.b) * .20 + (f.g - .5) * .05 + (.35 - f.b) * .035, e.g, e.b, f.r * .5 + f.g * .5);
        }
        return r;
    }
    // Follows a ray to the ground. The color without water in between, and how far.
    bool deepSeaLand(texture2d<float> n, texture3d<float> k, float3 d, float2 base, float over, float deep, float reef, float t, float px, float day, thread float3 &c, thread float &x) {
        float was = 0, h = 0, limit = reef > .5 ? 80. : 46.;
        bool isHit = false;
        x = .3;
        // Over the highest hill nothing can be hit.
        if (d.y < 0) x = max(x, (over - 15.) / -d.y);
        for (int i = 0; i < 56 && x < limit; i++) {
            float y = d.y * x + over;
            if (y > 15. && d.y >= 0) break;
            h = y - deepSeaGround(n, base + d.xz * x, log2(max(x * px * 512., 1.)), reef);
            if (h < .004 * x) { isHit = true; break; }
            was = x;
            x += max(h * .58, .022 * x);
        }
        if (!isHit) return false;
        float a = was, b = x;
        for (int i = 0; i < 6; i++) { float m = (a + b) * .5; if (d.y * m + over < deepSeaGround(n, base + d.xz * m, log2(max(m * px * 512., 1.)), reef)) b = m; else a = m; }
        x = b;
        float2 g = base + d.xz * x;
        float lod = log2(max(x * px * 512. * 1.1, 1.)), e = max(.03, x * px * 1.6), f = max(.012, x * px * 1.2);
        float at = deepSeaGround(n, g, lod, reef);
        float3 m = normalize(float3(at - deepSeaGround(n, g + float2(e, 0), lod, reef), e, at - deepSeaGround(n, g + float2(0, e), lod, reef)));
        float3 v = float3(g.x, at, g.y), w = pow(abs(m), float3(4.)); w /= w.x + w.y + w.z;
        float4 a3 = deepSeaFine(n, v, w, lod);
        float3 bump = float3(deepSeaFine(n, v + float3(f, 0, 0), w, lod).x, deepSeaFine(n, v + float3(0, f, 0), w, lod).x, deepSeaFine(n, v + float3(0, 0, f), w, lod).x) - a3.x;
        bump /= f;
        m = normalize(m - (bump - m * dot(bump, m)) * .85);
        // What lies lower than what is around it gets less light.
        float low = saturate(.60 + (at - deepSeaGround(n, g, lod + 3.5, reef)) * .55 + a3.x * 2.2);
        float4 a1 = n.sample(deepSeaTile, g * .037, level(lod - 4.8)), a2 = n.sample(deepSeaTile, (g + at * .4) * .15 + .2, level(lod - 2.7));
        float3 stone;
        if (reef > .5) {
            // Corals: ochre, rose, moss, amber and violet, each in its own patches.
            stone = mix(float3(.50, .40, .24), float3(.66, .24, .30), smoothstep(.46, .56, a1.r));
            stone = mix(stone, float3(.26, .44, .22), smoothstep(.58, .70, a2.r) * .8);
            stone = mix(stone, float3(.90, .52, .14), smoothstep(.55, .68, a1.g) * smoothstep(.50, .25, a2.b));
            stone = mix(stone, float3(.50, .30, .74), smoothstep(.60, .72, a2.g) * smoothstep(.44, .52, a1.r) * .9);
            float tips = smoothstep(.34, .08, a3.z);
            stone = mix(stone * (.45 + .8 * a3.y), float3(1., .92, .78), tips * .32) * (.40 + 1.2 * a3.w) * mix(1., .55, smoothstep(.40, .75, a3.z));
            float sand = smoothstep(.72, .92, m.y) * smoothstep(.50, .38, a1.g);
            stone = mix(stone, float3(.80, .76, .62) * (.70 + .5 * a3.w), sand);
        } else stone = float3(.30, .33, .34) * (.35 + .75 * a2.g) * (.40 + .6 * a3.y + .6 * a3.w);
        float below = deep + over - at;
        if (reef > .5) {
            float bundle = deepSeaCaustic(k, (g + deepSeaSun.xz / deepSeaSun.y * below) * .62, t, clamp(lod - 4.4, 0., 5.));
            float3 sun = float3(2.7, 1.9, 1.45) * deepSeaFade(deep * .45) * day;
            c = stone * ((deepSeaWater(float3(0, 1, 0), deep) + float3(.22, .06, 0) * day) * (.10 + .32 * m.y) * low + sun * saturate(dot(m, deepSeaSun)) * low * (.22 + .62 * bundle));
            return true;
        }
        // Things that live on the ground and glow light it. A pale light of our own is on what is near.
        c = stone * float3(.34, .62, .76) * (saturate(dot(m, normalize(float3(-d.x, .5, -d.z)))) + .15) * low * exp(-x * .10);
        for (int i = 0; i < 2; i++) {
            float wide = i ? 1.7 : 4.6;
            float2 cell = floor(g / wide), in = (fract(g / wide) - .5) * wide;
            float r = hash2(cell + 3. + float(i) * 40.), on = step(i ? .74 : .46, r);
            float2 o = (hash22(cell + float(i) * 9.) - .5) * wide * .42;
            float near = dot(in - o, in - o), beat = .55 + .45 * sin(t * (.3 + r) + r * 40.);
            float3 hue = mix(mix(float3(.08, .52, 1.), float3(.16, 1., .62), step(.74, r)), float3(1., .36, .58), step(.93, r));
            float edge = smoothstep(wide * .5, wide * .22, max(abs(in.x), abs(in.y)));
            c += on * beat * hue * edge * (stone * (i ? .55 : 1.5) / (.25 + near * (i ? 9. : 1.6)) * low + (exp(-near * (i ? 260. : 60.)) * 1.3));
        }
        return true;
    }

    // Corals that stand on the ground: fans, branches, plumes and sponges, drawn once and set up like cards. Goes through them from near to far.
    // Gives light that is already covered by `a`, and `x` where the first one is.
    float4 deepSeaGarden(texture2d<float> n, texture3d<float> k, texture2d<float> cards, float3 d, float2 base, float over, float deep, float reef, float t, float px, float day, float far, float3 water) {
        float wide = reef > .5 ? 1.15 : 1.6;
        float4 sum = float4(0);
        float2 level2d = d.xz;
        float2 id = floor(base / wide), way = sign(level2d), each = abs(wide / level2d), next = ((id + max(way, 0.)) * wide - base) / level2d;
        float x = 0, end = min(far, 34.);
        float3 top = deepSeaWater(float3(0, 1, 0), deep);
        for (int i = 0; i < 44 && x < end; i++) {
            float2 h = hash22(id * 1.37 + 11.), h2 = hash22(id * 2.11 + 47.);
            float y0 = d.y * x + over;
            if (y0 > 16. && d.y > 0) break;
            float leave = min(next.x, next.y);
            if (h2.x < (reef > .5 ? .80 : .52) && leave > 1.2) {
                float2 c = (id + .5 + (h - .5) * .30) * wide, to = base - c;
                float size = mix(.42, .98, h2.y * h2.y) * wide / 1.15 * (reef > .5 ? 1.12 : 1.05), foot = 1e5;
                float low = min(y0, d.y * leave + over);
                // Seen from here, but each turned a little.
                float2 m = turn((h.x - .5) * 1.5) * normalize(to);
                float s = dot(c - base, m) / dot(level2d, m);
                // Most are passed at the side, which is known without the ground.
                float across = dot(base + level2d * s - c, float2(-m.y, m.x)) / size;
                if (s > .8 && s < end && low < 16. && abs(across) < .57) {
                    foot = deepSeaGround(n, c, 2., reef);
                    float v = (d.y * s + over - foot) / size + .07;
                    if (v > 0 && v < 1) {
                        int kind = h.y < .30 ? 0 : h.y < .62 ? 1 : h.y < .88 ? 2 : 3;
                        if (reef < .5) kind = kind == 3 ? 0 : kind;
                        float side = across;
                        side += (kind == 0 || kind == 2 ? .07 : .012) * v * v * sin(t * .8 + c.x * .6 + c.y * .4);
                        if (abs(side) < .49) {
                            float4 q = cards.sample(deepSeaTile, float2((float(kind) + .5 + side) * .25, max(1 - v, .03)), level(clamp(log2(s * px / size * 512.) - .3, 0., 5.)));
                            if (q.a > .02) {
                                float lum = q.r / max(q.a, .01), tip = q.g / max(q.a, .01), hue = fract(h.x * 7.3 + h2.y * 3.1);
                                float3 light;
                                if (reef > .5) {
                                    float3 skin = kind == 0 ? (hue < .5 ? float3(.72, .20, .52) : hue < .8 ? float3(.92, .62, .16) : float3(.46, .22, .78))
                                                : kind == 1 ? (hue < .5 ? float3(.76, .55, .30) : hue < .75 ? float3(.34, .44, .86) : float3(.52, .66, .30))
                                                : kind == 2 ? (hue < .6 ? float3(.60, .34, .66) : float3(.84, .66, .40)) : (hue < .5 ? float3(.95, .46, .14) : float3(.90, .74, .20));
                                    skin = mix(skin, float3(1., .95, .88), tip * .55);
                                    float2 g = base + level2d * s;
                                    float bundle = deepSeaCaustic(k, (g + deepSeaSun.xz / deepSeaSun.y * (deep + over - foot - v * size)) * .62, t, 1.);
                                    light = skin * lum * (top * (.10 + .30 * v) + float3(2.9, 2.0, 1.5) * deepSeaFade(deep * .45) * day * (.16 + .84 * v) * (.28 + .50 * bundle));
                                } else {
                                    float3 skin = hue < .45 ? float3(.10, .55, 1.) : hue < .75 ? float3(.12, .95, .72) : hue < .9 ? float3(.50, .38, 1.) : float3(1., .40, .55);
                                    // A pulse runs up through it and out at the tips.
                                    float beat = pow(.5 + .5 * sin(v * 5. - t * (.9 + h.x) + h.y * 40.), 5.);
                                    light = skin * lum * (.20 + .70 * beat * (.3 + v)) + skin * tip * (.30 + 1.6 * beat) + float3(.10, .16, .20) * lum * exp(-s * .12);
                                }
                                light = light * deepSeaFade(s * .55) + water * (1 - deepSeaFade(s * 1.15));
                                float a = q.a * smoothstep(34., 24., s);
                                sum += float4(light * a, a) * (1 - sum.a);
                                if (sum.a > .97) return sum;
                            }
                        }
                    }
                }
            }
            if (next.x < next.y) { x = next.x; next.x += each.x; id.x += way.x; } else { x = next.y; next.y += each.y; id.y += way.y; }
        }
        return sum;
    }

    // A whale 14 m long, its nose at z = 7. x: how far, y: 0 back, 1 fins, 2 tail.
    float deepSeaSwing(float z, float t) { float s = saturate((3. - z) / 10.); return s * s * 1.5 * sin(t * .95 + z * .22); }
    float2 deepSeaWhale(float3 p, float t) {
        p.y -= deepSeaSwing(p.z, t);
        float s = saturate((p.z + 6.6) / 13.6), side = abs(p.x);
        float r = 1.86 * pow(s, .82) * sqrt(saturate(1 - pow(s, 7.))) + .10;
        // Flatter on top at the head, full below.
        float nose = smoothstep(.62, 1., s);
        float2 q = float2(side * (1. + .10 * nose), p.y > 0 ? p.y * (1.12 + .75 * nose) : p.y * (1.0 - .06 * nose));
        float d = (length(q) - r) * .72;
        // The ends.
        d = max(d, abs(p.z) - 7.05);
        float part = 0;
        // Long fins, swept back and down.
        float3 f = float3(side - 1.15, p.y + .62, p.z - 1.75);
        float beat = .25 * sin(t * .95 + 1.2);
        f.xy = turn(.62 + beat) * f.xy;
        f.xz = turn(.98) * f.xz;
        float along = saturate(f.x / 4.3), wide = .62 * sqrt(saturate(1 - pow(abs(along * 1.15 - .22), 2.4))) * (1. + .07 * sin(along * 38.));
        float fin = max(length(float3(max(abs(f.z + .25 * along * along) - wide, 0.), f.y * 1.6, max(-f.x, 0.))) - .11 - .09 * (1 - along), f.x - 4.3) * .7;
        part = smoothstep(-.10, .10, d - fin);
        // It grows out of the body without an edge.
        d = -log(exp(-4.5 * d) + exp(-4.5 * fin)) / 4.5;
        // A small one on the back.
        float3 b = float3(side, p.y - 1.05, p.z + 2.3);
        float hump = -.75 + 1.2 * smoothstep(1.05, -.35, b.z) * smoothstep(-.95, -.40, b.z);
        float back = max(max(length(float2(side * 1.8, max(b.y - hump, 0.))) - .06, abs(b.z) - 1.1), -b.y - .9) * .36;
        d = min(d, back);
        // The tail, flat, with a notch.
        float3 k = float3(side, p.y, p.z + 6.35);
        float o = saturate(k.x / 2.45), chord = .95 * (1 - o * .82) * smoothstep(1.03, .75, o);
        float middle = -.10 - .95 * o * o + .25 * smoothstep(.16, 0., k.x);
        float tail = max(length(float2(max(abs(k.z - middle) - chord * .62, 0.), k.y * 1.6)) - .055 * (1.3 - o), k.x - 2.45) * .75;
        if (tail < d) part = 2;
        d = min(d, tail);
        return float2(d, part);
    }
    // The eye. How far a place is inside its opening, from the upper and the lower lid. e: 1 is the corner.
    float2 deepSeaLids(float2 e, float open) {
        float x = clamp(e.x, -1., 1.), arch = 1 - x * x;
        return float2(mix(-.39, .66, open) * pow(arch, .75) - e.y, e.y + .40 * arch);
    }
    // The relief of the skin in meters, how open to light it is, and barnacles. s: along and around, g: from the eye, wide: size of a pixel.
    float3 deepSeaHide(texture2d<float> n, float2 s, float2 q, float around, float flat, float2 g, float open, float wide) {
        float l = log2(wide * 512.);
        float4 big = n.sample(deepSeaTile, s * .83, level(l - .3)); float2 warp = big.rg - .5;
        float crease = n.sample(deepSeaTile, s * float2(1.1, 3.7) + warp * .22, level(l + 1.9)).g, pore = n.sample(deepSeaTile, s * 11. + .2, level(l + 3.5)).r;
        float plate = smoothstep(.52, .80, n.sample(deepSeaTile, s * float2(.45, 1.9) + warp * .30 + .6, level(l + .9)).g), small = smoothstep(.50, .85, n.sample(deepSeaTile, s * float2(2.3, 5.1) + warp * .35, level(l + 2.4)).g);
        float h = (.0045 * (1 - crease) - .0050 * plate - .0026 * small + .0022 * pore) * mix(1., .55, smoothstep(.0025, .006, wide));
        float air = (1 - .45 * plate) * (1 - .22 * small);
        // Deep grooves of the throat.
        float throat = smoothstep(-.50, -.66, around) * smoothstep(-1.2, .8, q.x) * (1 - flat), roll = abs(sin(3.14159 * (around * 10. + .12 * sin(q.x * .8) + warp.x * .5)));
        h += throat * .040 * pow(roll, .55); air *= mix(1., .10 + .90 * smoothstep(0., .55, roll), throat);
        // The mouth.
        float lip = q.y - (-.18 - .30 * smoothstep(6.6, 4.2, q.x) - .22 * smoothstep(4.7, 4., q.x)) + warp.y * .05, on = smoothstep(3.9, 4.3, q.x) * (1 - flat);
        float gap = exp(-lip * lip * 1500.) * on; h -= .05 * gap; h += .018 * exp(-pow((lip + .07) / .05, 2.)) * smoothstep(3.9, 5.4, q.x) * (1 - flat); air *= 1 - .85 * gap;
        // Heavy folds lie around the eye.
        float2 e = g / .13; float out = length(float2(e.x * .80, (e.y - .03) * mix(1.50, 1.12, smoothstep(-.5, .6, e.y)))) + warp.x * 1.5 * smoothstep(.8, 2.2, abs(e.x) + abs(e.y)) + (crease - .5) * .10;
        if (out < 7. && flat < .5) {
            float near = exp(-max(out - 1., 0.) * .62) * smoothstep(7., 3., out), wave = sin(3.14159 * (pow(max(out - 1., 0.), .85) * 1.05 + .10 * e.x * smoothstep(1., 2., out)));
            // Full rolls with narrow valleys, that run out unevenly.
            float fold = mix(.80, sqrt(wave * wave + .012), smoothstep(.98, 1.22, out) * (.45 + 1.1 * saturate(big.b * 1.6)));
            h = mix(h, h * .55 + .036 * fold, near); air *= mix(1., .22 + .78 * smoothstep(.05, .55, fold), near);
            h += .055 * exp(-out * out * .13);
            float2 lid = deepSeaLids(e, open);
            h += .012 * smoothstep(-.20, -.07, min(lid.x, lid.y)) * smoothstep(1.05, .80, abs(e.x));
        }
        // Barnacles: small cones with a hole, in groups.
        float2 c = turn(.6) * s * 7.5, id = floor(c); float a = hash2(id + 3.), b = hash2(id + 17.), rad = mix(.10, .27, a * a);
        float2 v = (fract(c) - .5 - (float2(a, fract(b * 7.)) - .5) * .46) / rad; float d = length(v) + (crease - .5) * .45;
        float group = smoothstep(.60, .68, n.sample(deepSeaTile, s * .31 + .13, level(1.)).r + .10 * smoothstep(4.6, 6.6, q.x)) * step(.35, b) * smoothstep(2.6, 3.2, out);
        float cone = (smoothstep(1., .50, d) - .80 * smoothstep(.40, .24, d)) * (1 + .13 * sin(atan2(v.y, v.x) * 9.));
        h += group * .034 * rad / .3 * cone;
        air *= 1 - group * (.65 * smoothstep(1.5, 1., d) * step(1., d) + .8 * smoothstep(.42, .26, d));
        return float3(h, air, group * smoothstep(1.03, .95, d));
    }
    // Its picture along a ray in its own space. rgb and how much it covers; `far` gets the distance. With `sparks` below 0 it is as for children: smooth and light, with a large round eye.
    float4 deepSeaWhaleSeen(texture2d<float> n, texture3d<float> k, float3 o, float3 d, float t, float deep, float3 sun, float3 sky, float lamp, float sparks, float px, float2 gaze, thread float &far) {
        bool isMild = sparks < 0; sparks = max(sparks, 0.);
        float3 a = (float3(-6., -3.6, -8.) - o) / d, b = (float3(6., 3.2, 7.3) - o) / d, lo = min(a, b), hi = max(a, b);
        float s = max(max(lo.x, lo.y), max(lo.z, .05)), end = min(min(hi.x, hi.y), hi.z);
        if (s > end) return float4(0);
        float2 h = float2(1, 0);
        float least = 9, i = 0;
        for (; i < 84 && s < end; i++) {
            h = deepSeaWhale(o + d * s, t);
            least = min(least, h.x / (s * px));
            if (h.x < .0025 + s * px * .4) break;
            s += h.x;
        }
        if (s >= end || (i >= 84 && h.x > s * px * 5.)) return float4(0);
        far = s;
        float3 p = o + d * s;
        float e1 = max(.018, s * px);
        float2 e = float2(e1, -e1);
        float3 m = normalize(e.xyy * deepSeaWhale(p + e.xyy, t).x + e.yyx * deepSeaWhale(p + e.yyx, t).x + e.yxy * deepSeaWhale(p + e.yxy, t).x + e.xxx * deepSeaWhale(p + e.xxx, t).x);
        float3 q = p; q.y -= deepSeaSwing(p.z, t);
        float lod = clamp(log2(s * px * 512. * .25), 0., 8.);
        float around = atan2(q.y, abs(q.x)), flat = h.y < 1.5 ? h.y : 0., seam = abs(flat * 2 - 1);
        float2 skin = float2(q.z, around * 1.5 + step(0., q.x) * 3.);
        // Fins are flat, so their skin is laid on flat.
        if (flat > .5) skin = float2(q.z, q.x + q.y * .4 + 5.);
        float4 n1 = n.sample(deepSeaTile, skin * .14, level(lod)), n2 = n.sample(deepSeaTile, skin * float2(.42, .62), level(lod + 1.3)), n3 = n.sample(deepSeaTile, skin * 1.7, level(lod + 3.)), n4 = n.sample(deepSeaTile, skin * 6.1 + .3, level(lod + 4.8)), n5 = n.sample(deepSeaTile, skin * 21. + .7, level(lod + 6.4));
        float wide = s * px, close = smoothstep(.012, .006, wide) * (isMild ? .30 * seam : 1.);
        float throat = smoothstep(-.50, -.66, around) * smoothstep(-1.2, .8, q.z) * (1 - flat), fold = abs(sin(3.14159 * (around * 10. + .12 * sin(q.z * .8))));
        float3 smooth1 = m;
        float3 slope3 = float3(n2.g - .5, n1.g - .5, n2.r - .5) * .22 + float3(n3.g - .5, n3.r - .5, n3.b - .4) * .14;
        m = normalize(m + slope3 * seam * smoothstep(8., 2., lod) * (1 - .8 * close) + float3(0, 1, 0) * throat * (fold - .5) * .55 * (1 - close));
        // The place of the eye, and the plane that it lies in.
        float who = q.x < 0 ? -1. : 1.;
        float3 out = float3(who * .934, -.357, 0), up = float3(who * .357, .934, 0), here = q - float3(who * 1.337, -.52, 3.92);
        float2 g = float2(here.z, dot(here, up));
        float air = mix(1., .35 + .65 * fold, throat * (1 - close)), crust = 0;
        if (close > 0) {
            float2 at = float2(q.z, around * 1.55 + (who < 0 ? 5. : 0.)); if (flat > .5) at = float2(q.z, q.x + q.y * .4 + 5.);
            float w1 = max(wide, .0011), arc = w1 / 1.55;
            float3 h0 = deepSeaHide(n, at, q.zy, around, flat, g, gaze.x, wide), h1 = deepSeaHide(n, at + float2(w1, 0), q.zy + float2(w1, 0), around, flat, g + float2(w1, 0), gaze.x, wide), h2 = deepSeaHide(n, at + float2(0, w1), q.zy + float2(0, w1 * .95), around + arc, flat, g + float2(0, w1), gaze.x, wide);
            float3 along = normalize(float3(0, 0, 1) - m * m.z), above = float3(0, 1, 0) - m * m.y; above = normalize(above - along * dot(above, along) + 1e-4);
            m = normalize(m - (along * clamp((h1.x - h0.x) / w1, -1.6, 1.6) + above * clamp((h2.x - h0.x) / w1, -1.6, 1.6)) * close * mix(.35, 1., seam));
            air *= mix(1., h0.y, close); crust = isMild ? 0. : h0.z * close;
        }
        // Dark above, pale below, with a torn border. Skin that has lived for eighty years.
        // Where a fin begins, the pattern changes: for children it fades out there.
        float even = isMild ? seam : 1.;
        float pale = smoothstep(-.10, -.95, around + (n1.r - .5) * 1.1 * even);
        pale = mix(pale, smoothstep(.45, -.5, smooth1.y + (n1.r - .5) * even) * .8, flat);
        float3 body = mix(float3(.055, .080, .105), float3(.36, .41, .43), pale) * (.55 + .70 * n2.g + .35 * (n3.r - .5)) * (.75 + .5 * n4.r);
        if (isMild) body = mix(float3(.115, .20, .27), float3(.60, .68, .70), pale) * (.95 + .30 * (n2.g - .5) * even);
        float scar = isMild ? 0. : smoothstep(.030, .0, abs(n1.a - .06)) * smoothstep(.55, .75, n2.r);
        body = mix(body, float3(.42, .47, .48), saturate(scar) * .45);
        body = mix(body, float3(.36, .34, .29) * (.35 + .9 * n5.g), crust * .85);
        float bundle = min(deepSeaCaustic(k, float2(p.z + p.y * .35, p.x * .45 + p.y * .62) * .85 + 3., t, clamp(lod - 1.5, 0., 4.)), 3.6);
        float top = .5 + .5 * m.y;
        // The light comes from above, and a little from the side of whoever looks.
        float3 toSun = normalize(float3(sign(o.x) * .50, .90, .22)), beam = normalize(float3(o.x * .8, o.y + 2.4, o.z + 1.4) - p);
        float3 light = sky * (.30 + .70 * top * top) + sun * pow(saturate(dot(m, toSun) * .82 + .18), 1.3) * mix(1., .40 + .75 * bundle, .8);
        light += float3(.56, .86, 1.) * lamp * saturate(dot(m, beam));
        // Below, the body goes over into the dark of the water.
        float under = mix(1., smoothstep(-1.0, -.35, smooth1.y), saturate(lamp * 2.5));
        float edge = pow(1 - saturate(-dot(smooth1, d)), 3.) * smoothstep(-.35, .55, smooth1.y);
        float wet = pow(saturate(dot(m, normalize(toSun - d))), 34.) * (.3 + n3.g) + .5 * pow(saturate(dot(m, normalize(beam - d))), 60.) * lamp;
        float3 c = body * light * air + (sky * .45 + float3(.05, .15, .21) * lamp) * edge + (sun * .16 * min(bundle, 2.) + float3(.03, .06, .07) * lamp) * wet * air;
        c *= under;
        if (isMild && flat < .5) {
            // gaze.x: how open it is, gaze.y: where it looks.
            float2 e = g / .185; float l = length(e), s1 = wide / .185 * 1.4, lid = 1.15 - 2.3 * gaze.x + .25 * e.x * e.x;
            c = mix(c, c * .50, smoothstep(1.42, 1.02, l)); float3 skin1 = float3(.20, .32, .40) * (sky * .8 + sun * .35);
            float2 w1 = e - float2(.14 * gaze.y, .02); float3 ball = mix(float3(.80, .90, .95) * (sky * .5 + sun * .20), float3(.055, .14, .22) * (sky + sun * .3), smoothstep(.93 + s1, .93 - s1, length(w1)));
            ball = mix(ball, float3(.004, .007, .012), smoothstep(.74 + s1, .74 - s1, length(w1))); ball += float3(1.15) * smoothstep(.23 + s1, .23 - s1, length(w1 - float2(-.22, .30))) + float3(.45) * smoothstep(.11 + s1, .11 - s1, length(w1 - float2(.26, -.26)));
            ball = mix(ball, skin1, smoothstep(-s1, s1, e.y + lid)); ball *= 1 - .6 * smoothstep(.05, .0, abs(e.y + lid));
            c = mix(c, ball, smoothstep(1. + s1, 1. - s1, l));
        }
        // The eye: a real ball, deep behind its lids.
        float2 e2 = g / .13, lid = deepSeaLids(e2, gaze.x); float inside = min(lid.x, lid.y), soft = max(wide / .13, .012);
        if (!isMild && inside > -.4 && flat < .5 && abs(e2.x) < 1.1) {
            // The wet edge of the lids.
            c = mix(c, c * .35, smoothstep(-.10, -.02, inside) * .7);
            c += (sun * .16 + float3(.05, .09, .10) * lamp) * exp(-pow((lid.y + .035) / .025, 2.)) * (.3 + .5 * bundle) * smoothstep(1., .6, abs(e2.x)) * step(-.2, lid.x);
            float3 ro = float3(g, dot(here, out)) + float3(0, 0, .155), rd = float3(d.z, dot(d, up), dot(d, out)); ro.z = .155;
            float bb = dot(ro, rd), hh = bb * bb - dot(ro, ro) + .0289;
            float3 ball;
            {
                float3 nb = normalize(ro + rd * (-bb - sqrt(max(hh, 0.))));
                float3 toEye = normalize(o - float3(who * 1.337, -.52 + deepSeaSwing(3.92, t), 3.92)), seen = float3(toEye.z, dot(toEye, up), dot(toEye, out));
                float2 ahead = float2(.52, -.10), goal = clamp(seen.xy / max(seen.z, .3) * float2(1., .30), -.55, .55); float3 axis = normalize(float3(mix(ahead, goal, gaze.y), 1.));
                float3 flat1 = nb - axis * dot(nb, axis); float2 iu = float2(flat1.x, flat1.y); float ir = length(iu) / .66, turn1 = atan2(iu.y, iu.x);
                float fibre = n.sample(deepSeaTile, float2(turn1 * .9549 * 2., ir * .10), level(2.)).g, cloud = n.sample(deepSeaTile, iu * .5, level(3.)).r;
                float3 iris = mix(float3(.009, .005, .0035), float3(.036, .0165, .0085), smoothstep(.30, .80, ir)) * (.45 + 1.1 * fibre) * (.7 + .6 * cloud);
                float pupil = smoothstep(.98, 1.10, length(iu * float2(1.0, 1.7)) / .27);
                iris = mix(float3(.0015, .003, .005), iris, pupil) * smoothstep(1.02, .84, ir);
                float3 white = float3(.030, .027, .027) * (.6 + .8 * cloud);
                ball = mix(iris, white, smoothstep(.96, 1.10, ir));
                float shade = smoothstep(-.10, .34, lid.x) * smoothstep(-.06, .14, lid.y);
                float3 lamp3 = float3(toSun.z, dot(toSun, up), dot(toSun, out)), back1 = reflect(rd, nb);
                ball *= 2.1 * (sun * 1.3 * (.35 + .65 * saturate(dot(nb, lamp3))) * (.5 + .5 * bundle) + sky * 1.5 + float3(.8, .95, 1.) * lamp * 1.5) * (.18 + .82 * shade);
                // The bright water above is mirrored on it, broken by waves; a blue shine lies deep in it.
                float fres = .05 + .95 * pow(1 - saturate(-dot(nb, rd)), 4.), wave = deepSeaCaustic(k, back1.xy * 1.3 + 1.7, t * 1.3, 1.);
                // Its shape is that of the waves, high up.
                float2 m1 = (nb.xy - float2(-.17, .14) - .05 * float2(sin(t * 2.3), cos(t * 1.7))) * float2(5.2, 11.) + (float2(cloud, n.sample(deepSeaTile, nb.xy * .7 + t * .02, level(3.)).g) - .5) * .9;
                float window = smoothstep(1.25, .35, length(m1) + .16 * sin(nb.x * 34. + t * 3.) - .22 * (min(wave, 2.) - 1.)), low = smoothstep(.10, .0, abs(length(nb.xy * float2(1., 1.5) - float2(.02, .10)) - .46)) * step(nb.y, -.05);
                ball += float3(.34, .60, .68) * window * (.35 + .65 * shade) * saturate(lamp * 3.) + float3(.05, .13, .17) * low * bundle * saturate(lamp * 3.) + sun * fres * .05;
                ball += float3(.012, .060, .125) * smoothstep(1.1, .1, ir) * (.5 + .7 * cloud) * (.3 + .7 * shade) * saturate(lamp * 2.5);
            }
            c = mix(c, ball, smoothstep(-soft, soft, inside));
        }
        // Plankton flashes where the water is stirred. Close by it would look painted on.
        float2 cell = skin * 7.; float r = hash2(floor(cell) + 7.), blink = pow(.5 + .5 * sin(t * (1.5 + 3. * r) + r * 80.), 6.);
        float2 mid = fract(cell) - .5;
        c += float3(.10, .75, 1.) * sparks * (step(.72, r) * exp(-dot(mid, mid) * 40.) * blink * 1.6 * (1 - close) + edge * .30 * (.4 + n2.r));
        return float4(c, 1);
    }

    float deepSeaErf(float x) { return tanh(clamp(1.2 * x, -8., 8.)); }
    // A jellyfish. p: from the middle of its rim, in radii of the bell. rgb light. `squeeze`: 0 wide, 1 drawn together.
    float3 deepSeaJelly(texture2d<float> n, float2 p, float seed, float t, float squeeze, float px, float3 tint, float3 inner, float rays) {
        if (abs(p.x) > 1.7 || p.y > 1.25 || p.y < -4.6) return float3(0);
        float sway = .16 * sin(t * .23 + seed * 40.);
        float2 b = turn(-sway) * p;
        float W = mix(1., .74, squeeze), H = mix(.66, .92, squeeze) * mix(.85, 1.15, fract(seed * 7.3));
        float3 light = float3(0);
        float spin = t * .05 + seed * 20.;
        if (abs(b.x) < 1.2 && b.y > -.55 && b.y < 1.2) {
            const float tilt = .34; float ct = cos(tilt), st = sin(tilt);
            const int steps = 18; float dz = 2.5 / float(steps), was = 0;
            float shell = 0, gel = 0, organ = 0, rim = 0, w = mix(.020, .042, saturate(px * 70. - .1));
            for (int i = 0; i <= steps; i++) {
                float z = -1.25 + dz * float(i);
                float3 q = float3(b.x, ct * b.y - st * z, st * b.y + ct * z);
                float r = length(q.xz), a = atan2(q.z, q.x) + spin;
                float lap = -.20 - .045 * cos(a * 16.) - .03 * squeeze;
                float f = q.y > 0 ? length(float2(r / W, q.y / H)) - 1. : r / W - 1. - q.y * (.10 + 1.3 * squeeze) - q.y * q.y * 1.5;
                if (i > 0) {
                    float inside = smoothstep(lap - .012, lap + .012, q.y), df = f - was;
                    float s = abs(df) > .004 ? (deepSeaErf(f / w) - deepSeaErf(was / w)) / df * w * .886 : exp(-f * f / (w * w));
                    s = abs(s) * dz * inside;
                    float canal = pow(abs(cos(a * 8. + .35 * sin(q.y * 9.))), 14.);
                    float fine = .5 + .5 * cos(a * 64.), dapple = n.sample(deepSeaTile, float2(a * .9, q.y * .8 + seed), level(1.)).g;
                    shell += s * (.20 + 1.15 * canal * smoothstep(1.05, .25, q.y / H) + .24 * fine * smoothstep(.40, 0., q.y) + .55 * max(dapple - .45, 0.)) * min(.040 / w, 1.5);
                    rim += s * exp(-pow((q.y - lap - .035) / .035, 2.)) * (.7 + .6 * canal);
                    gel += dz * smoothstep(.03, -.10, f) * step(lap, q.y) * step(0., q.y + .03);
                    // Four horseshoes inside.
                    float2 c4 = float2(r - .40 * W, q.y - .30 * H);
                    float curl = pow(.5 + .5 * cos(a * 4.), .6);
                    organ += dz * exp(-dot(c4, c4) / .010) * curl;
                }
                was = f;
            }
            light += tint * (shell * 3.0 + gel * .055 + rim * 5.) + inner * organ * 2.6;
            light *= .72 + .45 * smoothstep(-.2, .9, b.y / H);
        }
        if (p.y < .12) {
            float y = -p.y, l = 1.2 + 2.6 * fract(seed * 3.7);
            // What hangs down follows late.
            float drag = squeeze * exp(-y * .7) * .22;
            float2 c = p; c.x -= sway * -.6 * y * exp(-y * .3);
            // Thin ones from the rim, near and far.
            float lines = 0;
            const int many = 22;
            for (int i = 0; i < many; i++) {
                float a = 6.2832 * (float(i) + .35 * hash1(float(i) + seed * 9.)) / float(many) + spin, own = hash1(float(i) * 1.7 + seed * 50.);
                float side = cos(a), near = .5 - .5 * sin(a), end = l * (.55 + .9 * own);
                if (y > end) continue;
                float x = side * W * (.93 - drag) * (1 - .13 * y) + (.03 + .055 * y) * sin(y * (2.1 + own) - t * (.7 + .3 * own) + own * 30.) + .02 * y * sin(y * 7. - t * 1.3 + own * 9.);
                float e = abs(c.x - x), thin = (.0055 + .007 * near) * (1 - .6 * y / end) + px * .6;
                float knot = .55 + .9 * smoothstep(.80, 1., sin(y * 46. + own * 60.));
                lines += exp(-e * e / (thin * thin)) * (.18 + .55 * near) * knot * smoothstep(end, end * .35, y) * min(1., (.0055 + .007 * near) / (thin - px * .3));
            }
            light += tint * lines * smoothstep(-.10, .22, y + .05) * 1.0 * rays;
            // Four ruffled arms from the middle.
            float arms = 0, folds = 0;
            for (int i = 0; i < 4; i++) {
                float own = hash1(float(i) * 3.1 + seed * 70.), a = 1.5708 * float(i) + spin + .4, end = l * (.62 + .4 * own);
                if (y > end || y < -.10) continue;
                float x = cos(a) * (.17 + .10 * y) + (.03 + .10 * y) * sin(y * 1.6 - t * .55 + own * 20.);
                float g = n.sample(deepSeaTile, float2(y * .55 - t * .012 + own * 7., own * 3.), level(1.)).r;
                float curl = n.sample(deepSeaTile, float2(y * 2.7 - t * .03 + own * 3., own * 5. + step(x, c.x) * .37), level(2.)).r;
                float wide = (.125 + .10 * (g - .5) * 4. * smoothstep(0., .5, y) + .11 * (curl - .5)) * (1 - .8 * y / end), begin = smoothstep(-.10, .22, y);
                float e = (c.x - x) / max(wide, .004);
                if (abs(e) > 1.35) continue;
                float body = smoothstep(1.08, .85, abs(e)), hem = exp(-pow((abs(e) - .92) / .13, 2.));
                float ruffle = n.sample(deepSeaTile, float2(e * .16 + own + sin(y * 9.) * .03, y * .75 - t * .012), level(1.2)).g;
                arms += begin * body * (.10 + .75 * ruffle * ruffle) * smoothstep(end, end * .3, y);
                folds += begin * hem * (.15 + 1.1 * ruffle) * smoothstep(end, end * .4, y);
            }
            light += mix(tint, inner, .55) * (arms * .70 + folds * .50);
        }
        return light;
    }
    // Quick together, slow apart, and a rest, as they swim.
    float deepSeaPulse(float t, float seed) {
        float p = fract(t / (2.8 + 1.6 * fract(seed * 5.1)) + seed);
        return smoothstep(0., .20, p) * (1 - smoothstep(.22, .80, p));
    }
    // A colony of many small animals, as long as a whale. `p` in view units along x, light at every bell and threads below.
    float3 deepSeaChain(texture2d<float> n, float2 p, float t, float px, float size) {
        float2 q = p / size;
        float y = .55 * sin(q.x * .55 + t * .11) + .24 * sin(q.x * 1.37 - t * .16) + .06 * sin(q.x * 4.1 + t * .3);
        float lean = .55 * .55 * cos(q.x * .55 + t * .11) + .24 * 1.37 * cos(q.x * 1.37 - t * .16) + .06 * 4.1 * cos(q.x * 4.1 + t * .3);
        float s = sqrt(1 + lean * lean), d = (q.y - y) / s;
        if (d > .3 || d < -2.6) return float3(0);
        px /= size;
        float3 c = float3(0);
        float run = pow(.5 + .5 * sin(q.x * .9 + t * 1.7), 5.), glow = .35 + 1.6 * run;
        // The bells: pairs of clear drops, packed like scales.
        for (int i = 0; i < 2; i++) {
            float x = q.x * 11. + float(i) * .5, id = floor(x), r = hash1(id + float(i) * 37.);
            float2 g = float2(fract(x) - .5, d * 11. * (i ? 1. : -1.) - .42);
            g = turn(.5) * g;
            float o = length(g * float2(1., .72)), w = .07 + px * 9.;
            c += float3(.22, .62, .95) * (exp(-pow((o - .40) / w, 2.)) * .40 + smoothstep(.42, .1, o) * .07) * (.4 + .6 * glow);
            c += mix(float3(1., .42, .20), float3(.35, .95, 1.), step(.35, r)) * exp(-dot(g, g) * 60.) * (.4 + glow) * .9;
        }
        c += float3(.45, .85, 1.) * exp(-d * d / (.0004 + px * px)) * .5;
        // Threads that hang down, and curl.
        if (d < 0) for (int i = -1; i < 2; i++) {
            float id = floor(q.x * 5.5) + float(i), r = hash1(id * 1.3), x0 = (id + .5) / 5.5, down = -d, end = .5 + 1.9 * r * r;
            if (down > end) continue;
            float x = q.x - x0 - (.02 + .09 * down) * sin(down * 4. + t * .5 + r * 20.) - .05 * down * sin(t * .21);
            float thin = .0045 + px * .7;
            c += float3(.30, .62, .90) * exp(-x * x / (thin * thin)) * smoothstep(end, end * .2, down) * (.35 + .5 * glow);
            float drop = exp(-(x * x + pow(fract(down * 9. + r) / 9. - .055, 2.)) / (.00008 + px * px));
            c += float3(1., .55, .35) * drop * .55 * smoothstep(end, end * .5, down);
        }
        return c;
    }

    // How deep the walk-away scene is, in meters. Ten minutes for all of it.
    float deepSeaDive(float t) {
        float p = fract(t / 600.), s = smoothstep(.09, .50, p) * (1 - smoothstep(.68, .98, p));
        return 9. + 860. * s * sqrt(s);
    }
    float3 deepSeaTint(float seed) {
        float r = fract(seed * 13.7);
        return r < .34 ? float3(.16, .62, 1.) : r < .58 ? float3(.38, .40, 1.) : r < .80 ? float3(.12, .90, .86) : float3(.80, .34, .78);
    }
    float3 deepSeaInner(float seed) {
        float r = fract(seed * 29.3);
        return r < .4 ? float3(1., .46, .22) : r < .7 ? float3(1., .34, .56) : float3(.55, .95, 1.);
    }
    // The way of a school of fish. 0: far, others nearer.
    float3 deepSeaSchool(float w, int which) {
        float o = float(which) * 2.4;
        return float3((11. + 6. * o) * sin(w * .061 + o + .7 * sin(w * .023)), 1.6 + 2.6 * sin(w * .083 + o * 2.) + .8 * o, 13. + 4.5 * o + 5. * cos(w * .053 + o)) * (which == 0 ? .80 - .24 * cos(w * .0465 + 2.6) : 1.);
    }

    struct DeepSeaScene { float deep, over, lift, ahead, whale, chain, jellies, sparks; };
    DeepSeaScene deepSeaPlan(float t) {
        DeepSeaScene s;
        s.deep = deepSeaDive(t);
        float down = s.deep - 9.;
        // The reef ends at a cliff, and much later the ground of the deep comes.
        s.over = s.deep < 430. ? 4.6 + 9. * (1 - exp(-down * .095)) + 90. * smoothstep(34., 72., s.deep) : 4.2 + (869. - s.deep) * .55;
        s.lift = mix(.23, .03, smoothstep(10., 130., s.deep));
        s.ahead = t * .55;
        s.jellies = smoothstep(28., 90., s.deep);
        s.sparks = smoothstep(130., 330., s.deep);
        return s;
    }

    float deepSeaCrag(texture2d<float> n, float2 p) {
        float a = n.sample(deepSeaTile, p * float2(.21, .36), level(0.)).r;
        float4 b = n.sample(deepSeaTile, p * .27 + a * .12, level(0.)), c = n.sample(deepSeaTile, p * .81 + .4, level(0.)), d = n.sample(deepSeaTile, p * 2.6 + .1, level(1.));
        return a * 1.1 + sqrt(saturate(1 - b.b * b.b * 2.2)) * .16 + sqrt(saturate(1 - c.b * c.b * 2.6)) * .060 + c.g * .05 + sqrt(saturate(1 - d.b * d.b * 2.6)) * .018 + d.g * .014;
    }
    // Rock walls beside the dive, far apart. They go by while it goes down.
    float3 deepSeaWalls(texture2d<float> n, float3 c, float3 water, float2 q, float deep, float t) {
        float in = smoothstep(13., 40., deep) * (1 - smoothstep(330., 440., deep)); if (in <= 0) return c;
        for (int i = 0; i < 4; i++) {
            float f = float(i), near = f / 3., side = i % 2 ? 1. : -1., v = q.y - deep * mix(.014, .046, near) + f * 3.7;
            float a = n.sample(deepSeaTile, float2(f * .31 + .1, v * .085), level(0.)).r, b = n.sample(deepSeaTile, float2(f * .17 + .4, v * .42), level(0.)).r;
            float edge = mix(1.05, 2.75, near) + (1 - in) * 3. - (a - .5) * 4.2 - (b - .5) * .55;
            float2 at = float2(q.x + f * 1.4, v); float e = .004, r = deepSeaCrag(n, at);
            float h = side * q.x - edge + (r - .75) * .7; if (h < -.02) continue;
            // Lit from above; what lies deeper in the rock, and what is under a ledge, is dark.
            float3 m = normalize(float3(r - deepSeaCrag(n, at + float2(e, 0)), r - deepSeaCrag(n, at + float2(0, e)), e * 1.5));
            m.x += side * -.35 * exp(-h * 5.); float lit = pow(saturate(m.y * .80 + m.z * .16 + .06), 1.3) * smoothstep(.50, .95, r + .12) * (.6 + .8 * n.sample(deepSeaTile, at * 1.9, level(1.)).g);
            float3 stone = water * mix(.78, .24, near) + deepSeaWater(float3(0, 1, 0), deep) * lit * mix(.14, .62, near) * float3(1.25, .95, .85);
            // Small lives with light of their own sit on it.
            float2 cell = float2(q.x, v) * 9.; float2 id = floor(cell) + f * 31.; float w = hash2(id); float2 o = fract(cell) - .3 - .4 * hash22(id + 7.);
            stone += mix(float3(.10, .55, 1.), float3(.20, 1., .70), step(.93, w)) * step(.86, w) * exp(-dot(o, o) * 260.) * (.5 + .5 * sin(t * (.3 + w) + w * 90.)) * near * smoothstep(80., 170., deep) * .9;
            c = mix(c, stone, smoothstep(0., .012, h));
        }
        return c;
    }
    // A ray, half as wide as 1, that flies through the water. p: right, up, ahead.
    float2 deepSeaWing(float x, float beat) {
        float a = abs(x);
        return float2(.34 * a * a * sin(beat - a * 1.5) + .05 * a, .115 * exp(-a * a * 13.) + .034 * (1 - a) + .003);
    }
    float deepSeaRayBody(float3 p, float beat) {
        float a = abs(p.x); float2 w = deepSeaWing(min(a, 1.05), beat);
        float front = .40 - .10 * smoothstep(.0, .16, a) - .62 * pow(a, 1.55), back = -.42 + .30 * smoothstep(0., .75, a) - .14 * a * a * a;
        float mid = (front + back) * .5, half_ = max((front - back) * .5, .0), z = (p.z - mid) / max(half_, .02);
        float thick = w.y * sqrt(saturate(1 - z * z)) * (1 + .35 * z);
        float body = max(abs(p.y - w.x) - thick, max(abs(p.z - mid) - half_, a - 1.)) * .55;
        // The tail, and the two horns at the mouth.
        float s = saturate((-.36 - p.z) / 1.15); float tail = length(p - float3(.05 * sin(beat * .5 - s * 3.) * s, .02 - .04 * s, -.36 - 1.15 * s)) - mix(.020, .004, s);
        float k = saturate((p.z - .26) / .24); float horn = length((float3(a, p.y, p.z) - float3(.125 - .035 * k * k, -.045 * k, .26 + .24 * k)) * float3(1., .55, 1.)) - .027 * (1 - .72 * k);
        return min(body, min(tail, horn) * .8);
    }
    float4 deepSeaRaySeen(texture2d<float> n, float3 o, float3 d, float beat, float own, float3 above, float3 around, float px, thread float &far) {
        float b = dot(o, d), c = dot(o, o) - 2.2, h = b * b - c; if (h < 0) return float4(0);
        float s = max(-b - sqrt(h), 0.), end = -b + sqrt(h), least = 1e3;
        for (int i = 0; i < 44; i++) {
            float x = deepSeaRayBody(o + d * s, beat); least = min(least, x / s);
            if (x < px * s * .4) { least = 0; break; }
            s += max(x, .004); if (s > end) break;
        }
        if (least > 0 && s > end) return float4(0);
        float3 p = o + d * s; float2 e = float2(max(.016, px * s * 2.), 0);
        float at = deepSeaRayBody(p, beat);
        float3 m = normalize(float3(deepSeaRayBody(p + e.xyy, beat) - at, deepSeaRayBody(p + e.yxy, beat) - at, deepSeaRayBody(p + e.yyx, beat) - at) + 1e-6);
        float a = abs(p.x); float2 w = deepSeaWing(min(a, 1.), beat); bool isBack = p.y > w.x;
        // The wings are thin: their sides count, not their edge.
        float slope = (deepSeaWing(a + .01, beat).x - w.x) / .01 * sign(p.x); m = normalize(mix(m, normalize(float3(-slope, 1, 0)) * (isBack ? 1. : -1.), smoothstep(.08, .24, a) * .97));
        float4 r = n.sample(deepSeaTile, p.xz * .35 + own, level(2.)), r2 = n.sample(deepSeaTile, p.xz * 1.6 + own, level(2.));
        // Nearly black above with two pale shoulders, white below with grey edges, gills and spots.
        float3 skin = mix(float3(.035, .045, .055), float3(.17, .19, .21), smoothstep(.12, .0, abs(p.z - .16 + .35 * a) - .02) * smoothstep(.08, .22, a) * smoothstep(.60, .30, a) * smoothstep(.42, .62, r.r + .25 * (r2.r - .3)));
        if (!isBack) {
            skin = mix(float3(.74, .78, .80), float3(.13, .15, .17), smoothstep(.45, .85, a + (r.r - .5) * .7 - p.z * .4));
            skin *= 1 - .85 * smoothstep(.60, .70, r2.r) * smoothstep(.12, -.08, p.z) * smoothstep(.75, .45, a) - .55 * smoothstep(.17, .05, abs(fract((p.z + .05 + a * .25) * 17.) - .5)) * smoothstep(.055, .03, abs(a - .14)) * smoothstep(-.09, -.05, p.z) * smoothstep(.22, .18, p.z);
        }
        skin = mix(skin, float3(.045, .055, .065), max(smoothstep(-.36, -.42, p.z), smoothstep(.27, .33, p.z)));
        skin *= .8 + .5 * r2.g;
        float3 light = above * (.14 + .86 * saturate(m.y)) * (.75 + .5 * r.g) + around * (.55 + .45 * m.y);
        far = s;
        return float4(skin * light + around * .22 * pow(1 - saturate(-dot(m, d)), 3.), 1);
    }
    // A stream of fish across the screens. Those in front cover those behind.
    float3 deepSeaStream(texture2d<float> n, float3 c, float3 water, float2 q, float deep, float t, float px) {
        float round = fmod(t + 45., 80.), nth = floor((t + 45.) / 80.), side = fmod(nth, 2.) < .5 ? 1. : -1.;
        float show = smoothstep(14., 22., deep) * (1 - smoothstep(300., 380., deep)); if (show <= 0) return c;
        float x = q.x * side, head = -4.4 + round * .155, high = .02 + .16 * sin(nth * 2.7) + .20 * sin(x * .9 + t * .10) + .07 * sin(x * 2.3 - t * .23);
        float dim = smoothstep(60., 150., deep);
        float3 sky = deepSeaWater(float3(0, 1, 0), deep);
        for (int i = 0; i < 4; i++) {
            float f = float(i), near = f / 3., S = mix(.034, .135, near * near);
            float2 v = float2(x - round * mix(.155, .20, near) + f * 3.3, q.y - high * mix(.8, 1.1, near) + .035 * (n.sample(deepSeaTile, float2(x * .23 - t * .012, f * .3), level(1.)).r - .5) * 6.);
            float row = floor(v.y / (S * .46)); v.x += S * (hash1(row + f * 17.) * 3. + .10 * sin(t * (.5 + hash1(row + 3.)) + row));
            float2 id = float2(floor(v.x / S), row) + f * 57.; float r = hash2(id), r2 = hash2(id + 11.3);
            // Thick in the middle, some stragglers.
            float2 mid = float2(x, (row + .5) * S * .46); float body = exp(-pow(mid.y / (.17 + .08 * sin(x * 1.7 + f)), 2.)) * smoothstep(head + .3, head - .7, x) * smoothstep(head - 4.2, head - 2.2, x);
            if (r > body * mix(.86, .34, near)) continue;
            float2 p = (float2(fract(v.x / S), v.y / (S * .46) - row) - .5) * float2(S, S * .46);
            p -= float2((r2 - .5) * .16, (fract(r2 * 7.) - .5) * .13) * S;
            float len = S * mix(.30, .40, fract(r * 91.)); p = turn((fract(r2 * 31.) - .5) * .3) * p / len; float e = px / len;
            // The tail beats, the head hardly moves.
            float bend = saturate(.35 - p.x); p.y += .11 * bend * bend * sin(t * (5. + 3. * r2) + r * 60. + p.x * 2.2);
            float u1 = (p.x + .62) / 1.62, half_ = .30 * pow(saturate(u1), .75) * pow(saturate(1 - u1), .55) * 1.55 + .022 * step(0., u1) * step(u1, 1.);
            float fin = (p.x < -.55 && p.x > -1.) ? smoothstep(e, -e, abs(abs(p.y) - (-.55 - p.x) * .62) - .045 - (p.x + 1.) * .09) : 0.;
            fin = max(fin, .8 * smoothstep(e, -e, max(abs(p.x - .02 + p.y * .5) - .20, abs(abs(p.y) - half_ * .9) - .09 * smoothstep(.26, -.2, p.x - .02 + p.y * .5))));
            float on = max(smoothstep(e, -e, abs(p.y) - half_) * step(-.62, p.x), fin); if (on <= 0) continue;
            float y = p.y / max(half_, .02), flash = pow(.5 + .5 * sin(x * 2.1 + q.y * 5. - t * 1.1 + r * 1.5), 4.);
            float scale = .82 + .30 * n.sample(deepSeaTile, p * float2(.8, 1.3) + r, level(clamp(log2(e * 500.), 0., 6.))).g;
            float3 skin = mix(float3(.55, .72, .78), float3(.06, .17, .25), smoothstep(-.25, .75, y) * (1 - fin)) * scale;
            skin += float3(.95, .74, .20) * (exp(-pow((y - .22) / .13, 2.)) * .55 + fin * .5) * (1 - dim);
            skin *= 1 - .25 * exp(-pow((p.x - .56 + .10 * y * y) / .022, 2.));
            float eye = length((p - float2(.76, .035)) * float2(1., 1.)); skin = mix(skin, float3(.85, .88, .80), smoothstep(.075, .06, eye)); skin *= smoothstep(.028, .045, eye);
            float3 lit = skin * sky * (.55 + .30 * clamp(y, -1., 1.) * (1 - fin) + 1.5 * flash * exp(-pow((y + .1) / .5, 2.))) * mix(1.15, 3.8, dim) + water * .60 * dim;
            // In the twilight they carry a row of blue lamps along the belly.
            lit += float3(.12, .60, 1.) * dim * exp(-pow((y + .62) / .20, 2.)) * pow(.5 + .5 * cos(p.x * 34.), 6.) * step(-.5, p.x) * step(p.x, .7) * (.5 + .5 * r2) * .9;
            c = mix(c, mix(water, lit, mix(.42, 1., near)), on * show);
        }
        return c;
    }

    // The whole sea. q: view, `t`: seconds of the dive.
    float3 deepSeaSea(float2 q, float t, float px, float jitter, texture2d<float> n, texture3d<float> k, texture2d<float> cards, DeepSeaScene s, bool isFull) {
        float3 d = deepSeaRay(q, s.lift), eye = float3(sin(t * .031) * 2., 0, s.ahead);
        float3 water = deepSeaWater(d, s.deep);
        // The glow of all that lives on the ground hangs over it.
        if (s.deep > 430.) water += float3(.004, .040, .062) * exp(-abs(d.y + .06) * 5.) * smoothstep(60., 6., s.over) * (.6 + .8 * n.sample(deepSeaTile, float2(q.x * .09 + t * .0011, d.y * .2), level(1.)).r);
        float3 c = water;
        float day = exp(-s.deep * .011), far = 1e5;
        if (d.y > .02 && s.deep < 60.) {
            float way = s.deep / d.y;
            c = mix(c, deepSeaRoof(n, eye, d, s.deep, t), exp(-way * .017) * smoothstep(60., 35., s.deep));
        }
        // The ground.
        if (s.over < 60. && d.y < .85) {
            float reef = s.deep < 430. ? 1. : 0., x; float3 land;
            if (deepSeaLand(n, k, d, eye.xz, s.over, s.deep, reef, t, px, day, land, x)) {
                far = x;
                c = land * deepSeaFade(x * .55) + water * (1 - deepSeaFade(x * 1.15));
                c = mix(c, water, smoothstep(reef > .5 ? 45. : 24., reef > .5 ? 80. : 46., x));
            }
            float4 garden = deepSeaGarden(n, k, cards, d, eye.xz, s.over, s.deep, reef, t, px, day, far, water);
            c = c * (1 - garden.a) + garden.rgb;
        }
        // Now and then something very large crosses all screens.
        float turnW = fmod(t + 92., 135.);
        if (turnW < 62. && isFull) {
            float w = turnW / 62., nth = floor((t + 92.) / 135.), side = fmod(nth, 2.) < .5 ? 1. : -1.;
            float a = side * mix(-2.5, 2.5, w), r = 11.5 + 2.5 * hash1(nth + 3.);
            if (s.deep < 60.) r = max(r, 14.);
            float up = r * (s.lift + deepSeaHigh * (.10 + .12 * sin(nth * 2.3) + .15 * sin(w * 5.)));
            float3 at = float3(sin(a) * r, up, cos(a) * r);
            float3 ahead = normalize(float3(cos(a) * side, .10 * cos(w * 5.), -sin(a) * side)), right = normalize(cross(float3(0, 1, 0), ahead)), top = cross(ahead, right);
            float roll = .16 * sin(w * 7.);
            float3 r2 = right * cos(roll) + top * sin(roll); top = top * cos(roll) - right * sin(roll); right = r2;
            if (acos(clamp(dot(d, normalize(at)), -1., 1.)) < .85) {
                float3 o = float3(dot(-at, right), dot(-at, top), dot(-at, ahead)), e = float3(dot(d, right), dot(d, top), dot(d, ahead));
                float hit = 1e5;
                float4 seen = deepSeaWhaleSeen(n, k, o, e, t, s.deep, float3(.42, .84, 1.05) * deepSeaFade(s.deep * .5) * day + float3(.85, 1.75, 2.10) * s.sparks, deepSeaWater(float3(0, 1, 0), s.deep) * .8 + float3(.07, .20, .28) * s.sparks, s.sparks * .95, s.sparks, px * deepSeaHigh, float2(1 - .95 * exp(-pow((fmod(t, 7.3) - 3.) / .13, 2.)), .5 + .5 * sin(t * .4)), hit);
                if (seen.a > 0 && hit < far) { c = seen.rgb * mix(float3(1), float3(.42, .84, 1.35), day) * deepSeaFade(hit * .45) + water * (1 - exp(-hit * .036)); far = hit; }
            }
        }
        float middle = smoothstep(45., 110., s.deep) * (1 - smoothstep(330., 450., s.deep));
        if (isFull) {
            // Clouds in the water, the walls, and rays that pass between them.
            if (middle > 0) c *= 1 + middle * .9 * (n.sample(deepSeaTile, q * float2(.10, .16) + float2(t * .0012, s.deep * .0045), level(1.)).r - .42);
            if (far > 40.) c = deepSeaWalls(n, c, water, q, s.deep, t);
            if (turnW > 60. && s.deep > 14. && s.deep < 420.) {
                float nth = floor((t + 92.) / 135.), side = fmod(nth, 2.) < .5 ? 1. : -1.;
                float4 all = float4(0);
                for (int i = 0; i < 6; i++) {
                    float f = float(i), h = hash1(f * 2.3 + nth * 5. + 1.), r = i == 0 ? 6.4 : 9. + 4.6 * f, w = (turnW - 60.) / 75.;
                    float a = side * (mix(-2.6, 2.5, w) - .10 * f * (h - .1) - .16 * sin(f * 2.4)), beat = t * mix(1.25, 1.7, h) + f * 2.;
                    float up = r * (s.lift + deepSeaHigh * (.06 + .30 * (h - .5) + .10 * sin(w * 6. + f)));
                    float3 at = float3(sin(a) * r, up, cos(a) * r), toEye = -normalize(at); if (dot(d, -toEye) < cos(min(3.4 / r, 1.2))) continue;
                    float3 ahead = normalize(float3(cos(a) * side, .16 * sin(w * 9. + f), -sin(a) * side) + toEye * (.42 - .8 * w + .2 * h)), right = normalize(cross(float3(0, 1, 0), ahead)), top = cross(ahead, right);
                    float roll = side * (.50 * sin(w * 7. + f * 1.7 + 2.2)) + .10 * sin(beat * .5); float3 r2 = right * cos(roll) + top * sin(roll); top = top * cos(roll) - right * sin(roll); right = r2;
                    float big = mix(1.7, 2.3, h), hit = 1e5; float3 o = float3(dot(-at, right), dot(-at, top), dot(-at, ahead)) / big, e = float3(dot(d, right), dot(d, top), dot(d, ahead));
                    float3 sky = deepSeaWater(float3(0, 1, 0), s.deep);
                    float4 one = deepSeaRaySeen(n, o, e, beat, h, sky * 1.5 + float3(1., .8, .6) * day * day * .5, water * .9 + float3(.004, .014, .022), px * deepSeaHigh, hit); hit *= big;
                    if (one.a <= 0 || hit > far) continue;
                    float haze = exp(-hit * .040); one.rgb = one.rgb * haze + water * (1 - haze);
                    all += one * (1 - all.a); if (all.a > .99) break;
                }
                c = c * (1 - all.a) + all.rgb;
            }
        }
        // Shafts of light in front of all that is far.
        if (s.deep < 330.) {
            float shafts = deepSeaShafts(k, eye, d, s.deep, t, jitter, 20, min(far, 60.));
            c += float3(.55, .90, 1.) * shafts * (1 + 1.5 * middle) * mix(.75, 1.05, smoothstep(10., 60., s.deep)) * exp(-s.deep * float3(.024, .0085, .0060)) * (.30 + .9 * pow(saturate(d.y * .8 + .45), 1.5));
        }
        if (isFull) c = deepSeaStream(n, c, water, q, s.deep, t, px);
        // A crowd of small ones far away, in clouds, and one that is close.
        if (middle > 0 && isFull) {
            for (int i = 0; i < 48; i++) {
                float f = float(i), g = floor(f / 12.), r = hash1(f + 71.), r2 = hash1(f * 1.7 + 9.), size = mix(.010, .042, r * r * r);
                float2 o = float2(hash1(g + 40.) * 7. - 3.5 + .06 * sin(t * .03 + g), fmod(g * 1.13 + s.deep * .0052 + t * .0012, 2.9) - 1.9);
                float2 at = o + (float2(r2, hash1(f * 2.9 + 3.)) + float2(hash1(f * 3.7), hash1(f * 5.1)) - 1.) * float2(1.15, .55) + .02 * float2(sin(t * .07 + f), cos(t * .05 + f)), p = (q - at) / size;
                if (abs(p.x) > 1.7 || p.y > 1.25 || p.y < -4.) continue;
                c += deepSeaJelly(n, p, r2, t, deepSeaPulse(t, r2), px / size, float3(.07, .30, .52), float3(.34, .26, .34), .7) * middle * mix(.45, .95, r);
            }
            float size = .37; float2 at = float2(.62 + .16 * sin(t * .021), -1.72 + .0072 * s.deep + .03 * sin(t * .13)), p = (q - at) / size; float squeeze = deepSeaPulse(t * .6, .52);
            p.y += squeeze * .12;
            c += deepSeaJelly(n, p, .52, t * .7, squeeze, px / size, float3(.20, .52, .95), float3(1., .42, .30), .8) * middle * .75;
        }
        // Jellyfish, near and far. They rise past while the dive goes down.
        if (s.jellies > 0) {
            float past = s.deep / 60.;
            for (int i = 0; i < 22; i++) {
                float f = float(i), near = fract(f * .618 + .1), size = mix(.050, .20, near * near) * (i == 4 ? 2.1 : 1.), r = hash1(f + 5.);
                float2 at;
                at.y = fmod(r * 5. + past * mix(.3, 1.2, near) + t * .006 * (1. + r), 3.7);
                float round = floor((r * 5. + past * mix(.3, 1.2, near) + t * .006 * (1. + r)) / 3.7), own = fract(r + round * .37);
                at.y = at.y - 2.2;
                at.x = (fract(own * 3.7 + f * .211 + t * .00035 * (r - .5)) - .5) * 8.2 + .12 * sin(t * .05 + f);
                float2 p = (q - at) / size;
                if (abs(p.x) > 1.8 || p.y > 1.3 || p.y < -4.6) continue;
                float squeeze = deepSeaPulse(t, own);
                p.y += (squeeze - .4) * .10;
                float haze = mix(.30, 1., near);
                float3 tint = deepSeaTint(own), inner = deepSeaInner(own);
                float3 j = deepSeaJelly(n, p, own, t, squeeze, px / size, mix(float3(.10, .34, .60), tint, haze), inner * haze, 1.);
                // A wheel of alarm light, sometimes.
                float alarm = fmod(t + r * 47., 47.);
                if (alarm < 5. && s.sparks > .3) {
                    float a = atan2((p.y + .05) * 2.8, p.x), l = length(float2(p.x, (p.y + .05) * 2.8));
                    j += float3(.08, .55, 1.) * pow(.5 + .5 * cos(a * 3. - alarm * 9.), 8.) * exp(-pow((l - .93) / .12, 2.)) * 2.2 * smoothstep(0., .4, alarm) * smoothstep(5., 3.4, alarm);
                }
                c += j * s.jellies * mix(.55, 1., near) * mix(.45, 1., s.sparks);
            }
        }
        // The long one, across all screens.
        if (s.sparks > .1 && isFull) {
            float turnC = fmod(t + 40., 230.);
            if (turnC < 130.) {
                float w = smoothstep(0., 14., turnC) * smoothstep(130., 112., turnC);
                float head = -5.5 + turnC * .12;
                float in = smoothstep(head, head - 1.2, q.x) * smoothstep(head - 8.5, head - 6.5, q.x);
                if (in > 0) c += deepSeaChain(n, q - float2(t * .004, .02), t, px, .40) * w * in * s.sparks * .9;
            }
        }
        return c;
    }
    """
    private static let places = """

    // How far somebody has breathed in, from 0 to 1. x: that, y: 0 in, 1 hold, 2 out, z: how strong the word is, w: which breath.
    float4 deepSeaBreath(float t) {
        float s = t - 5.;
        if (s < 0) return float4(.10 * smoothstep(-5., -1., s) * smoothstep(0., -1., s), 3, smoothstep(-4., -3., s) * smoothstep(-.1, -.7, s), 0);
        float nth = floor(s / 12.), p = s - nth * 12.;
        if (nth > 7.) return float4(0, 3, 0, 8);
        if (p < 4.) { float x = p / 4.; return float4(x * x * x * (x * (x * 6 - 15) + 10), 0, smoothstep(0., .5, p) * smoothstep(4., 3.4, p), nth); }
        if (p < 6.) return float4(1, 1, smoothstep(4., 4.4, p) * smoothstep(6., 5.5, p), nth);
        float x = (p - 6.) / 6.; return float4(1 - x * x * x * (x * (x * 6 - 15) + 10), 2, smoothstep(6., 6.6, p) * smoothstep(12., 11., p), nth);
    }
    bool deepSeaHome(constant World &u) { float2 o = u.origin.xy - u.frame.xy; return all(o >= 0) && all(o < u.frame.zw); }
    float3 deepSeaRest(Corner in, constant World &u, float t, texture2d<float> n, texture3d<float> k, float px, float jitter) {
        float2 q = deepSeaView(globalPoint(in, u), u), c = centered(in, u);
        float4 b = deepSeaBreath(t);
        bool home = deepSeaHome(u);
        float swell = b.x, slow = t * .5;
        float3 d = deepSeaRay(q, .10), eye = float3(0, 0, slow * .3);
        float deep = 120. - 34. * swell;
        float3 light = deepSeaWater(d, deep) * (.55 + .5 * swell);
        float shafts = deepSeaShafts(k, eye, d, deep, slow, jitter, 14, 50.);
        light += float3(.20, .62, .85) * shafts * (.06 + .34 * swell) * (.3 + saturate(d.y + .5));
        float2 m = home ? float2(0, .10 + .035 * swell) : float2(.9 * (fract(float(u.count.z) * .618 + .2) - .5), .16 * (fract(float(u.count.z) * .377) - .3) + .02 * swell);
        float size = home ? .175 + .115 * swell : (.085 + .050 * swell) * (.7 + .8 * fract(float(u.count.z) * .53)), r = length(c - m);
        // The swell of light around it.
        light += (float3(.05, .30, .42) * exp(-r * r / (.10 + .30 * swell)) + float3(.08, .30, .36) * exp(-r * r / (.02 + .055 * swell))) * (.12 + .62 * swell) * (home ? 1. : .45);
        float own = home ? .13 : .13 + .27 * float(u.count.z);
        float2 p = (c - m) / size;
        float3 j = deepSeaJelly(n, p, own, t * .7, (1 - swell) * .62, px / size, float3(.26, .74, 1.), float3(1., .60, .36), 1.);
        if (home) j *= mix(.10, 1., smoothstep(.17, .36, in.at.y));
        light += j * (.40 + .16 * swell) * (home ? 1. : .8);
        // Far ones breathe too.
        for (int i = 0; i < 4; i++) {
            float h = hash1(float(i) + float(u.count.z) * 9. + 2.), s = (.018 + .02 * h) * (1 + .5 * swell);
            float2 a = float2((fract(h * 7.7 + float(i) * .27) - .5) * 1.7, (fract(h * 3.3) - .45) * .8 + .03 * swell);
            light += deepSeaJelly(n, (c - a) / s, h, t * .7, (1 - swell) * .62, px / s, float3(.06, .26, .40), float3(.18, .20, .22), .6) * (.35 + .4 * swell);
        }
        return light;
    }

    // The waterline of the start: rises, and slops from screen to screen.
    float deepSeaLevel(float x, float T, constant World &u) {
        float rise = ease(.35, 3.25, T), unit = deepSeaUnit(u);
        float base = mix(u.all.y - .28 * unit, u.all.y + u.all.w + .34 * unit, pow(rise, 1.25));
        float a = x / unit, wild = .5 + .5 * smoothstep(.3, 1.4, T);
        float s = .150 * sin(a * 1.05 - T * 3.3) + .080 * sin(a * 2.3 + T * 4.1 + 1.) + .034 * sin(a * 5.3 - T * 6.4) + .014 * sin(a * 11.7 + T * 9.) + .006 * sin(a * 27. - T * 13.);
        return base + s * wild * unit;
    }
    // Water that is pressed in at the edges of a screen. Each screen has three large jets of its own, and some leaks.
    struct DeepSeaJet { float2 from, v; float start, wide, own; };
    // Edge (0 top, 1 left, 2 right), where on it, how it leans, how strong.
    constant float4 deepSeaJets[15] = {
        float4(0, .24, .30, 1.0), float4(2, .66, .10, .85), float4(0, .80, -.10, .55),
        float4(1, .56, .38, 1.15), float4(0, .70, -.35, .70), float4(0, .30, .05, .40),
        float4(0, .55, -.12, 1.35), float4(1, .82, -.15, .60), float4(2, .40, .50, .55),
        float4(2, .78, .22, 1.2), float4(0, .16, .45, .65), float4(1, .34, .55, .50),
        float4(0, .72, -.55, 1.1), float4(1, .60, .12, .80), float4(0, .36, .15, .45) };
    constant float deepSeaFall = 2.3;
    DeepSeaJet deepSeaJet(int i, int screen, float2 size) {
        float own = hash1(float(i) * 3.1 + 11. * float(screen) + 2.), r = hash1(own * 57.), r2 = hash1(own * 31.);
        float4 w = i < 3 ? deepSeaJets[(screen % 5) * 3 + i] : float4(r < .6 ? 0 : r < .8 ? 1 : 2, .06 + .88 * r2, (own - .5) * 1.1, .10 + .22 * fract(own * 7.3));
        int edge = int(w.x);
        float2 in = edge == 0 ? float2(0, -1) : edge == 1 ? float2(1, 0) : float2(-1, 0), side = edge == 0 ? float2(1, 0) : float2(0, 1);
        DeepSeaJet j; j.own = own; j.start = i < 3 ? .06 + .22 * float(i) + .12 * r : .02 + 1.1 * fract(own * 17.);
        float2 dir = normalize(in + side * w.z);
        j.v = dir * (edge == 0 ? 1.0 + .5 * w.w : 1.15 + .85 * w.w);
        j.wide = .075 + .115 * w.w;
        // It begins a little outside, so that it is as wide as the crack.
        j.from = (edge == 0 ? float2(size.x * w.y, size.y) : edge == 1 ? float2(0, size.y * w.y) : float2(size.x, size.y * w.y)) - dir * (.05 + .22 * w.w);
        return j;
    }
    // Where it meets the water, and when. x: place, y: seconds of its way, less than 0 if it does not.
    float2 deepSeaHit(DeepSeaJet j, float water) {
        float high = j.from.y - water; if (high < 0) return float2(j.from.x, -1);
        float f = (j.v.y + sqrt(j.v.y * j.v.y + 2 * deepSeaFall * high)) / deepSeaFall;
        return float2(j.from.x + j.v.x * f, f);
    }
    float4 deepSeaSpray(texture2d<float> n, float2 s, float T, int screen, float2 size, float px) {
        float4 all = float4(0);
        for (int i = 0; i < 7; i++) {
            DeepSeaJet j = deepSeaJet(i, screen, size);
            float age = T - j.start; if (age < 0) continue;
            float2 to = s - j.from; float V = length(j.v); float2 dir = j.v / V, across = float2(-dir.y, dir.x);
            float D = dot(to, dir), root = V * V - 2 * deepSeaFall * dir.y * D; if (D <= .01 || root < 0) continue;
            // Each drop flies its own bow. `f`: how long the one that is here has been under way, `a`: how far it left the middle.
            float f = 2 * D / (V + sqrt(root)), a = dot(to / f + float2(0, .5 * deepSeaFall * f) - j.v, across) / V, label = age - f;
            if (abs(a) > j.wide * 3. || label < -.22) continue;
            float surge = n.sample(deepSeaTile, float2(label * .55, j.own), level(1.)).r;
            float wide = j.wide * clamp(.95 + (surge - .5) * 3.4, .45, 1.7), torn = smoothstep(.08, .75, f), fast = length(j.v - float2(0, deepSeaFall * f));
            float2 at = float2(a * V * 1.15 + j.own * 7., label * 1.05), grain = float2(1.15 / max(f, .03), 1.05 / fast) * px * 512.;
            float l = log2(max(grain.x, grain.y));
            float n1 = n.sample(deepSeaTile, at, level(max(l, 0.))).r - .5;
            float2 bend = float2(n1 * .10, 0);
            float n2 = n.sample(deepSeaTile, at * 2.3 + bend + .31, level(max(l + 1.2, 0.))).r - .5;
            float n3 = n.sample(deepSeaTile, at * float2(5.3, 7.9) + bend * 2. + float2(0, f * .5), level(max(l + 2.4, 0.))).r - .5, n3b = n.sample(deepSeaTile, at * float2(5.3, 7.9) + bend * 2. + float2(0, f * .5) + float2(.022, -.022), level(max(l + 2.4, 1.))).r - .5;
            float n4 = n.sample(deepSeaTile, at * float2(12.7, 23.) + float2(f * .7, 0), level(max(l + 4.3, 0.))).r - .5;
            float e = (a + n1 * j.wide * 1.6) / wide;
            float x = .95 - e * e + n1 * 1.5 + n2 * (1.1 + 2.0 * torn) + n3 * (.6 + 2.0 * torn) + n4 * (.3 + 1.6 * torn) - .62 * torn;
            // The front is torn, and what comes first is thin.
            x -= 2.2 * smoothstep(.16, -.10, label + (n1 + n2) * .5 + n3 * .3) + 1.3 * smoothstep(2.0, 2.4, label + n1);
            float body = smoothstep(0., .34, x), thick = saturate(x * .9);
            float shade = saturate(.40 + (n3 - n3b) * 4.6 + n2 * 2.0 + n1 * 1.4 + n4 * 1.7 + .10 * thick - .30 * e * sign(dir.x + .01));
            float3 c = mix(mix(float3(.10, .27, .37), float3(.45, .63, .71), smoothstep(0., .5, shade)), float3(.86, .91, .92), smoothstep(.40, 1., shade));
            // Mist goes with it, slower and wider.
            float2 e2 = float2(a / (j.wide * 1.45), 0); float cloud = n.sample(deepSeaTile, s * .9 + float2(-T * .12, T * .25) + j.own, level(2.)).r;
            float mist = exp(-dot(e2, e2)) * smoothstep(.05, .55, f) * smoothstep(-.12, .3, label) * smoothstep(.30, .72, cloud + n1 * .4) * .42 * min(j.wide * 9., 1.) * smoothstep(2.5, 2.1, label);
            float4 one = over(float4(c, 1) * body * (.50 + .48 * thick), float4(float3(.74, .84, .88), 1) * mist);
            all = over(one, all);
        }
        return all;
    }

    // MARK: The reef of the start, with friendly animals. It lasts 20 seconds, between the flood and the large eye.
    constant float deepSeaStay = 20.;
    // Kinds of fish: 0 clownfish, 1 blue tang, 2 butterflyfish, 3 moorish idol, 4 pufferfish, 5 parrotfish, 6 chromis, 7 yellow tang. p: nose at x = 1, tail at -1.1.
    // `live`: 0 as in a picture book, with large eyes and a smile, 1 as in an aquarium.
    float4 deepSeaFish(texture2d<float> n, texture3d<float> k, float2 p, int kind, float beat, float own, float e, float puff, float3 sky, float3 sun, float t, float live) {
        if (p.x < -1.35 || p.x > 1.12 || abs(p.y) > 1.6) return float4(0);
        // The tail swings toward the eye and away, so it is seen shorter and longer.
        float back = max(.20 - p.x, 0.), swing = sin(beat - back * 1.3);
        if (p.x < .20) p.x = .20 - back / (1 - .24 * (.5 + .5 * swing) * smoothstep(0., .9, back));
        p.y += .045 * back * back * swing;
        const float4 form[8] = { float4(.40, .72, .52, .13), float4(.49, .80, .62, .12), float4(.64, 1.0, .86, .15), float4(.68, 1.05, .98, .12), float4(.44, .62, .46, .06), float4(.40, .70, .50, .12), float4(.31, .74, .60, .08), float4(.60, .92, .74, .16) };
        float4 f = form[kind]; float H = f.x + (kind == 4 ? .34 * puff : 0.), a = f.y, b = f.z;
        float x = p.x, y = p.y, u1 = saturate((x + .66) / 1.66), top = pow(a / (a + b), a) * pow(b / (a + b), b);
        float h = H * pow(u1, a) * pow(1 - u1, b) / top + .085 * smoothstep(-.70, -.60, x) * smoothstep(1., .55, x);
        bool tall = kind == 2 || kind == 3 || kind == 7;
        if (tall) h = max(h, .10 * smoothstep(1.02, .93, x) * step(.3, x));
        float soft = e * 1.6, body = smoothstep(soft, -soft, abs(y) - h) * step(-.68, x) * step(x, 1.02);
        // Fins, with rays in them.
        float tx = (-.56 - x) / .52, wide = kind == 0 || kind == 4 ? .10 + .20 * sqrt(saturate(tx)) : .08 + (tall ? .24 : .36) * saturate(tx), ty = abs(y) / max(wide, .01);
        float ends = kind == 0 || kind == 4 ? 1. - .30 * ty * ty : kind == 1 || kind == 5 ? .60 + .40 * ty * ty : kind == 6 ? .42 + .58 * ty * ty : .88 + .08 * ty;
        float tail = tx > 0 ? smoothstep(1. + e * 5., 1. - e * 5., ty) * smoothstep(ends + e * 3., ends - e * 3., tx) : 0.;
        float rise = smoothstep(-.64, -.42, x) * smoothstep(.62, .20, x) * (1 + .12 * sin(x * 42.)), sink = smoothstep(-.62, -.44, x) * smoothstep(.18, -.10, x);
        float up = f.w * rise * (tall ? 1.4 - x : 1.), low = f.w * sink * (tall ? 1.5 : 1.), over1 = y > 0 ? up : low, fy = (abs(y) - h) / max(over1, .004);
        float fin = max(tail, over1 > .006 ? smoothstep(1. + soft / over1, 1. - soft / over1, fy) * step(0., fy + .3) : 0.);
        // The long white ribbon of the idol.
        float ribbon = 0;
        if (kind == 3 && x < .16 && x > -1.25) {
            float g = .16 - x, line = .60 + .82 * g - .40 * g * g + .05 * sin(g * 4. - beat * .4) * g; ribbon = smoothstep(soft, -soft, abs(y - line) - mix(.085, .008, saturate(g / 1.35)));
            fin = max(fin, ribbon);
        }
        // Spikes, when it has made itself round.
        if (kind == 4) { float around = atan2(y, x - .18), len = length(float2(x - .18, y)); fin = max(fin, puff * smoothstep(e, -e, abs(y) - h - .055 * pow(abs(cos(around * 13.)), 5.)) * step(-.5, x) * step(x, .8) * step(.1, len)); }
        float on = max(body, fin); if (on < .004) return float4(0);
        float v = clamp(y / max(h, .03), -1., 1.), z = sqrt(saturate(1 - v * v)), rough1 = n.sample(deepSeaTile, p * .6 + own, level(clamp(log2(e * 300.), 0., 6.))).r;
        // Scales, as long as they are large enough to be seen.
        float2 g = p * mix(float2(13., 15.), float2(24., 28.), live); g.x += .5 * fmod(floor(g.y) + 40., 2.); float2 c1 = fract(g) - float2(.35, .5); float scale = kind == 4 ? .5 : smoothstep(.62, .30, length(c1)) * smoothstep(mix(.055, .030, live), mix(.015, .008, live), e);
        float rays = .82 + .18 * sin(tx > 0 ? atan2(y, .45 - x - .56 + .1) * 60. : x * 85. + y * 14.);
        float3 skin, finc;
        if (kind == 0) {
            skin = mix(float3(1., .24, .015), float3(1., .46, .06), smoothstep(.3, -.8, v)); finc = mix(float3(1., .32, .03), float3(.02), max(smoothstep(.72, .90, fy) * step(tx, 0.), smoothstep(ends - .20, ends - .06, tx) * step(0., tx)));
            float w1 = abs(x - .40 + .13 * y * y * 4. - .02), w2 = abs(x + .10 - .10 * (1 - v * v)), w3 = abs(x + .53);
            float white = max(smoothstep(.085, .070, w1), max(smoothstep(.095, .080, w2), smoothstep(.050, .038, w3))), dark = max(smoothstep(.120, .105, w1), max(smoothstep(.130, .115, w2), smoothstep(.080, .068, w3)));
            skin = mix(skin, float3(.015), dark); skin = mix(skin, float3(.95, .97, 1.), white);
        } else if (kind == 1) {
            skin = mix(float3(.015, .10, .95), float3(.06, .34, 1.), smoothstep(.4, -.9, v)); finc = tx > 0 ? mix(float3(1., .80, .03), float3(.01, .01, .05), smoothstep(.80, .92, ty)) : mix(float3(.02, .12, .92), float3(.01, .01, .05), smoothstep(.60, .85, fy));
            float loop1 = length((p - float2(-.10, .13)) * float2(1., 1.75)), mark = smoothstep(.12, .09, abs(loop1 - .43)) * smoothstep(-.16, -.06, y + .12 * x) + smoothstep(.10, .07, abs(y - .20 + .16 * x)) * step(x, .60) * step(.1, x);
            skin = mix(skin, float3(.008, .010, .05), saturate(mark)); skin = mix(skin, float3(1., .80, .03), smoothstep(-.44, -.52, x + .5 * abs(y)));
        } else if (kind == 2) {
            skin = mix(float3(1., .97, .88), float3(1., .72, .02), smoothstep(.34, -.05, x + .35 * y)); finc = mix(float3(1., .74, .02), float3(1., .95, .7), smoothstep(.78, .9, max(fy, tx * 1.05)));
            float lines = smoothstep(.36, .20, abs(fract((x + y * .75) * 7.5) - .5)) * .45 * smoothstep(-.30, -.05, x) * smoothstep(.50, .36, x); skin = mix(skin, float3(.45, .38, .42), lines);
            skin = mix(skin, float3(.015), smoothstep(.070, .050, abs(x - .62 + .10 * y)) * .96); skin = mix(skin, float3(.015), smoothstep(.115, .095, length(p - float2(-.36, .20))));
        } else if (kind == 3) {
            skin = mix(float3(1., .97, .84), float3(1., .80, .08), smoothstep(.12, -.22, x)); finc = tx > 0 ? mix(float3(.015), float3(.9, .95, 1.), smoothstep(ends - .16, ends - .10, tx)) : mix(float3(1., .85, .2), float3(.98), ribbon);
            skin = mix(skin, float3(.012, .012, .02), max(smoothstep(.155, .135, abs(x - .50 + .10 * y)), smoothstep(.095, .075, abs(x + .40 - .10 * y)))); if (tx <= 0) finc = mix(finc, float3(.012, .012, .02), smoothstep(.095, .075, abs(x + .42 - .10 * y)) * (1 - ribbon));
            skin = mix(skin, float3(1., .45, .05), smoothstep(.80, .84, x) * smoothstep(.02, .06, y + .02));
        } else if (kind == 4) {
            skin = mix(float3(1., .97, .88), float3(.98, .66, .20), smoothstep(-.35, .10, v + (rough1 - .5) * .5)); finc = float3(1., .74, .26);
            float2 sp = p * 6.5 + float2(own * 9., 0), id = floor(sp); float2 o = fract(sp) - .5 - .25 * (hash22(id + 3.) - .5); skin = mix(skin, float3(.50, .22, .05), smoothstep(.27, .19, length(o)) * smoothstep(-.05, .25, v) * .85);
        } else if (kind == 6) {
            skin = mix(float3(.62, .86, .88), float3(.10, .52, .66), smoothstep(-.5, .6, v)); finc = float3(.45, .74, .80);
        } else if (kind == 7) {
            skin = mix(float3(1., .84, .16), float3(.98, .68, .02), smoothstep(-.6, .6, v)); finc = float3(1., .74, .04);
        } else {
            skin = mix(float3(.02, .66, .62), float3(.20, .86, .42), smoothstep(-.3, .5, x)); skin = mix(skin, float3(1., .34, .58), (1 - scale) * smoothstep(.055, .015, e) * .60 * smoothstep(.55, .35, x));
            skin = mix(skin, float3(1., .80, .22), smoothstep(.30, .10, length((p - float2(.56, -.12)) * float2(1., 1.4))) * .8); finc = mix(float3(1., .30, .55), float3(.05, .55, 1.), smoothstep(.45, .75, max(fy, ty)));
        }
        skin *= 1 + mix(kind == 0 || kind == 5 ? .10 : .22, .085, live) * (scale - .5) * smoothstep(.65, .45, x);
        skin *= .90 + .25 * rough1;
        if (live > 0) {
            // Real skin is less even: darker on the back, with a fine line along the side.
            float fine = n.sample(deepSeaTile, p * float2(1.3, 2.6) + own * 3., level(clamp(log2(e * 700.), 0., 6.))).g;
            skin = mix(float3(dot(skin, float3(.30, .55, .15))), skin, .86) * mix(1., (.74 + .46 * fine) * (1 - .30 * smoothstep(.1, .95, v)), live);
            skin *= 1 - live * .20 * smoothstep(.022, .008, abs(y - .10 * H / .5 * (1 - x * x * .6) - .02)) * smoothstep(.40, .25, x) * smoothstep(.03, .01, e);
            finc = mix(float3(dot(finc, float3(.30, .55, .15))), finc, .86);
        }
        // The edge of the gills.
        if (kind != 4) skin *= 1 - mix(.28, .16, live) * exp(-pow((x - .36 - .16 * (1 - v * v)) / .018, 2.)) * smoothstep(.9, .5, abs(v));
        // The lit back, the round side, and light from the waves that runs over it.
        float net = deepSeaCaustic(k, p * 1.6 + own * 5. + float2(t * .5, 0), t * 1.3, 1.2);
        float3 light = sky * (.62 + .18 * v) + float3(.16, .20, .20) * saturate(-v) + sun * saturate(.48 * v + .62 * z) * (.55 + .55 * net);
        float3 c = skin * light + sun * pow(saturate(.55 * v + .80 * z - .02), 14.) * mix(.13, .15 * (.8 + .4 * scale), live) * (.5 + net);
        c *= mix(1., .50 + .50 * pow(z, .55), live);
        float3 finl = finc * rays * (sky * .7 + sun * (.62 + .25 * net));
        c = mix(finl, c, body);
        // A fin at the side that paddles.
        float flap = .55 + .45 * sin(beat * .8 + 1.); float2 w = p - float2(.24, -.10 * H / .4); w = turn(-(2.75 + .5 * flap)) * w; w.x /= mix(.55, 1., flap);
        float r1 = saturate(w.x / .30), side = smoothstep(soft, -soft, abs(w.y) - .115 * sqrt(r1) * sqrt(saturate(1.02 - r1 * r1))) * step(0., w.x) * step(w.x, .31);
        float3 sidec = kind == 1 ? mix(float3(.02, .10, .8), float3(1., .8, .05), smoothstep(.4, .7, r1)) : kind == 3 ? float3(1., .9, .5) : finc;
        if (kind == 0) sidec = mix(float3(1., .36, .04), float3(.02), smoothstep(.84, .95, r1));
        c = mix(c, sidec * (.80 + .20 * sin(atan2(w.y, w.x + .02) * 34.)) * (sky * .7 + sun * .85), side * body * .90);
        // Large, shiny eyes and a small smile.
        float2 q = p - float2(tall ? .64 : .63, .09 + (kind == 4 ? .07 : 0.)); float big = (kind == 4 ? .135 : tall ? .105 : .100) * (kind == 6 ? 1.2 : 1.) * mix(1., .62, live), l = length(q) / big, s1 = e / big * 1.2;
        float3 iris = kind == 1 ? float3(.95, .75, .25) : kind == 4 ? float3(.25, .75, .80) : kind == 5 ? float3(1., .55, .25) : float3(.96, .62, .20);
        if (live > 0) iris = kind == 1 ? float3(.28, .20, .10) : kind == 7 ? float3(.55, .36, .05) : iris * .55;
        float3 ball = mix(mix(float3(.96, .98, 1.), iris * .8, live), iris, smoothstep(.76 + s1, .76 - s1, l)); ball = mix(ball, float3(.008, .010, .018), smoothstep(.56 + s1, .56 - s1, length(q - big * float2(.08, .0)) / big));
        ball *= (sky * .6 + sun * .75); ball += float3(1.1) * smoothstep(.24 + s1, .24 - s1, length(q / big - float2(-.20, .30))) * mix(1., .6, live) + float3(.35) * (1 - live) * smoothstep(.13 + s1, .13 - s1, length(q / big - float2(.26, -.24)));
        c = mix(c, c * .35, smoothstep(1.22, 1.02, l) * body); c = mix(c, ball, smoothstep(1. + s1, 1. - s1, l) * body);
        float2 m = p - float2(tall ? .93 : .86, -.015); float smile = smoothstep(.013 + e, .013 - e * .3, abs(length(m) - .115)) * smoothstep(-.02, -.05, m.y) * smoothstep(.09, .05, m.x);
        c = mix(c, c * .18, smile * body * (1 - live));
        // A small mouth, a little open.
        if (live > 0) { float2 m2 = p - float2(.97, -.02); c = mix(c, c * .25, live * body * smoothstep(.012 + e, .012 - e * .3, abs(m2.y + .25 * m2.x)) * smoothstep(-.12, -.09, m2.x)); }
        // Light comes through the fins.
        return float4(c, 1) * on * mix(1., mix(.74, 1., max(body, ribbon)), live);
    }
    // Small groups that swim by. Kind, when it is nearest, where that is; how near in meters, which way, how many, how long half a fish is.
    constant float4 deepSeaGroups[36] = {
        float4(1, 13.6, -2.35, .12), float4(4.6, 1, 6, .27),   float4(2, 7.6, -1.95, .20), float4(4.2, -1, 4, .24),
        float4(3, 10.4, 2.70, .18), float4(4.4, -1, 3, .30),   float4(1, 8.4, .22, .24), float4(4.2, -1, 6, .27),
        float4(5, 18.2, -1.35, -.02), float4(3.8, 1, 2, .38),   float4(5, 9.6, 1.55, .06), float4(3.8, -1, 2, .38),
        float4(0, 17.0, 2.15, -.06), float4(3.4, 1, 4, .23),   float4(3, 12.2, .45, .30), float4(4.0, -1, 3, .30),
        float4(2, 11.0, -.38, -.06), float4(3.6, 1, 4, .24),   float4(0, 9.0, -.10, -.86), float4(3.2, 1, 3, .22),
        float4(2, 14.0, .25, -.78), float4(3.4, -1, 3, .24),   float4(4, 17.2, -.12, -.84), float4(2.9, 1, 1, .28),
        float4(1, 21.0, .10, -.80), float4(3.8, -1, 5, .26),   float4(0, 5.9, -.22, -.04), float4(3.0, 1, 3, .24),
        float4(5, 20.4, .60, .22), float4(4.0, -1, 2, .36),    float4(2, 21.4, -.62, .24), float4(4.2, 1, 5, .24),
        float4(3, 21.2, 1.90, .10), float4(3.8, -1, 3, .30),   float4(4, 21.6, .04, -.05), float4(2.6, 1, 1, .32) };
    float4 deepSeaFriends(texture2d<float> n, texture3d<float> k, float2 q, float T, float px, float deep, float3 water, float limit) {
        float4 all = float4(0);
        float3 sky = deepSeaWater(float3(0, 1, 0), deep) * .72, sun = float3(.98, .88, .78);
        for (int i = 0; i < 18; i++) {
            float4 a = deepSeaGroups[i * 2], b = deepSeaGroups[i * 2 + 1]; float s = T - a.y; if (abs(s) > 5.6) continue;
            // It comes out of the blue, passes, and goes back into it.
            float r = b.x + .26 * s * s, f = float(i), way = b.y, fast = .62; float2 mid = a.zw + float2(way * s * fast / (b.x * .45 + .12 * abs(s)), .035 * sin(s * .8 + f) + .010 * s * (hash1(f + 4.) - .5) * 4.);
            if (r > limit) continue;
            float show = smoothstep(5.6, 4.0, abs(s)), size = b.w / (r * deepSeaHigh), group = size * (b.z > 1. ? 2.3 + .75 * b.z : 1.7);
            if (abs(q.x - mid.x) > group || abs(q.y - mid.y) > max(size * 3.6, .1)) continue;
            // Turned away or toward the eye, it is seen shorter.
            float turned = fast / length(float2(fast, .52 * s)), hazeAt = r;
            for (int j = 0; j < int(b.z); j++) {
                float g = float(j), h = hash1(f * 7. + g * 3.3 + 1.), h2 = hash1(f * 5. + g * 1.9 + 8.);
                float2 at = mid + size * float2(-way * g * 1.25 + .4 * (h - .5) + .12 * sin(T * .9 + h * 20.), (j % 2 ? 1. : -1.) * (g > 0 ? .55 + .75 * h2 : 0.) + .10 * sin(T * 1.3 + h * 30.));
                float own = size * (.86 + .28 * h); float2 p = (q - at) / own; p.x *= way; p = turn(-.10 * cos(T * 1.3 + h * 30.) - .05 * sin(T * .7 + g)) * p; p.x /= clamp(turned + .12, .42, 1.);
                float puff = int(a.x) == 4 ? smoothstep(-1.5, -.7, s) * smoothstep(1.9, 1.2, s) : 0.; if (puff > 0) p /= 1 + .16 * puff;
                float4 one = deepSeaFish(n, k, p, int(a.x), T * ((int(a.x) == 4 ? 7. : 5.) + 2. * h) + h * 40., h, px / own, puff, sky, sun, T, 0.); if (one.a <= 0) continue;
                one.rgb = one.rgb * deepSeaFade(hazeAt * .60) + water * (1 - deepSeaFade(hazeAt * .95)) * one.a;
                all = over(all, one * show);
            }
        }
        return all;
    }

    float deepSeaEgg(float3 p, float3 r) { float a = length(p / r), b = length(p / (r * r)); return a * (a - 1) / max(b, .001); }
    float deepSeaJoin(float a, float b, float k) { float h = max(k - abs(a - b), 0.) / k; return min(a, b) - h * h * k * .25; }
    // A turtle, its shell 2 long. x to the right, y up, z ahead. y of the result: 0 shell, 1 skin.
    float3 deepSeaPaddle(float3 p, float beat) {
        float3 f = float3(abs(p.x) - .52, p.y + .06, p.z - .52); f.xy = turn(-.50 * sin(beat) + .05) * f.xy; f.xz = turn(.42 + .22 * cos(beat)) * f.xz; f.z += .30 * f.x * f.x; f.y += .16 * sin(beat - 1.) * f.x * f.x; return f;
    }
    float2 deepSeaTurtle(float3 p, float beat) {
        float side = abs(p.x), slim = 1 + .24 * smoothstep(.1, -1., p.z);
        float shell = deepSeaEgg(float3(p.x * slim, p.y - .02, p.z), float3(.80, p.y > .02 ? .40 : .17, 1.)) * .85;
        float skin = deepSeaEgg(p - float3(0, .07, 1.30), float3(.205, .185, .28));
        skin = deepSeaJoin(skin, deepSeaEgg(p - float3(0, -.01, .95), float3(.19, .15, .36)), .12);
        float3 f = deepSeaPaddle(p, beat); skin = min(skin, deepSeaEgg(f - float3(.60, 0, 0), float3(.72, .050, .20)) * .75);
        float3 b = float3(side - .42, p.y + .07, p.z + .84); b.xy = turn(.22 * sin(beat * .5)) * b.xy; b.xz = turn(-.85) * b.xz; skin = min(skin, deepSeaEgg(b - float3(.24, 0, 0), float3(.32, .045, .15)) * .8);
        skin = min(skin, deepSeaEgg(p - float3(0, -.05, -1.05), float3(.05, .04, .14)));
        return shell < skin ? float2(shell, 0) : float2(skin, 1);
    }
    float4 deepSeaTurtleSeen(texture2d<float> n, texture3d<float> k, float3 o, float3 d, float beat, float t, float3 sky, float3 sun, float px) {
        float b = dot(o, d), h = b * b - dot(o, o) + 4.4; if (h < 0) return float4(0);
        float s = max(-b - sqrt(h), 0.), end = -b + sqrt(h), least = 9; float2 at = float2(1, 0);
        for (int i = 0; i < 64; i++) { at = deepSeaTurtle(o + d * s, beat); least = min(least, at.x / (s * px)); if (at.x < s * px * .3) break; s += at.x * .9; if (s > end) return float4(0); }
        if (at.x > s * px * 3.) return float4(0);
        float3 p = o + d * s; float2 e = float2(1, -1) * max(.004, s * px * .8);
        float3 m = normalize(e.xyy * deepSeaTurtle(p + e.xyy, beat).x + e.yyx * deepSeaTurtle(p + e.yyx, beat).x + e.yxy * deepSeaTurtle(p + e.yxy, beat).x + e.xxx * deepSeaTurtle(p + e.xxx, beat).x);
        float lod = clamp(log2(s * px * 512.), 0., 7.); float4 r1 = n.sample(deepSeaTile, p.xz * .5, level(lod - 1.)); float3 skin;
        if (at.y < .5) {
            // Plates: a row down the middle, and one at each side.
            float2 v = float2(p.x, p.z + .04) / float2(.46, .40); float row = abs(v.x) < .5 ? 0. : 1.; float2 id = float2(row ? sign(v.x) : 0., floor(v.y + (row ? .5 : 0.))), in = float2(row ? (abs(v.x) - .5) / 1.1 - .5 : v.x, fract(v.y + (row ? .5 : 0.)) - .5);
            float seam = min(.5 - abs(in.x) + .10 * (abs(in.y) - .25) * (row ? 1. : -1.), .5 - abs(in.y)), rim = smoothstep(.80, .86, length(float2(p.x * (1 + .24 * smoothstep(.1, -1., p.z)) / .80, p.z)));
            float own = hash2(id + 7.), fan = n.sample(deepSeaTile, float2(atan2(in.y + .45, in.x) * .55 + own, length(in) * .12), level(max(lod - 1., 1.))).g;
            skin = mix(float3(.20, .085, .025), float3(.86, .50, .13), smoothstep(.34, .74, fan)) * (.85 + .3 * own); skin = mix(float3(.95, .78, .42), skin, smoothstep(.015, .055, seam));
            if (rim > 0) { float a = atan2(p.x, p.z) * 4.; skin = mix(skin, mix(float3(.95, .78, .42), float3(.42, .22, .07), smoothstep(.04, .12, .5 - abs(fract(a) - .5))), rim); }
            if (p.y < -.02) skin = float3(.96, .86, .60); m = normalize(m + float3(in.x, 0, in.y) * .25 * smoothstep(.12, .0, seam) * step(0., p.y));
        } else {
            float3 f = deepSeaPaddle(p, beat); float2 v = abs(p.x) > .55 && p.z > -.3 ? f.xz : float2(p.x + p.y * .8, p.z); float c = n.sample(deepSeaTile, v * .75 + .2, level(max(lod - .5, 0.))).a;
            skin = mix(float3(.93, .90, .62), float3(.20, .40, .20), smoothstep(.05, .16, c)); skin = mix(skin, float3(.95, .92, .70), smoothstep(.2, -.7, m.y) * .8);
        }
        float net = deepSeaCaustic(k, p.xz * 1.2 + p.y, t * 1.2, 1.);
        float3 c = skin * (sky * (.60 + .40 * m.y) + sun * saturate(dot(m, normalize(float3(.15, .85, .25))) * .75 + .25) * (.55 + .60 * net)) * (.85 + .3 * r1.g);
        // A round dark eye, and a mouth that smiles.
        if (at.y > .5 && p.z > 1.) {
            float3 g = float3(abs(p.x) - .165, p.y - .125, p.z - 1.40); float l = length(g.yz);
            if (abs(p.x) > .07) {
                c = mix(c, float3(.95, .92, .72) * (sky + sun) * .6, smoothstep(.088, .078, l)); c = mix(c, float3(.012, .012, .016), smoothstep(.062, .054, l)); c += float3(1.1) * smoothstep(.022, .015, length(g.yz - float2(.022, .012)));
                float curve = .005 + .85 * pow(max(1.47 - p.z, 0.), 2.); c *= 1 - .75 * smoothstep(.014, .006, abs(p.y - curve)) * smoothstep(1.24, 1.28, p.z);
            }
        }
        c += (sky * .5 + sun * .1) * pow(1 - saturate(-dot(m, d)), 3.) * .5;
        return float4(c, 1);
    }
    // One whale that crosses: `size` 1 is a grown one.
    float4 deepSeaPass(texture2d<float> n, texture3d<float> k, float3 d, float a, float r, float up, float side, float roll, float size, float t, float deep, float px, float3 water, thread float &far) {
        float3 at = float3(sin(a) * r, up * r, cos(a) * r); if (dot(d, normalize(at)) < cos(min(9.2 * size / r, 1.5))) return float4(0);
        float3 ahead = normalize(float3(cos(a) * side, .07 * cos(t * .5), -sin(a) * side) - normalize(at) * .16), right = normalize(cross(float3(0, 1, 0), ahead)), top = cross(ahead, right);
        float3 r2 = right * cos(roll) + top * sin(roll); top = top * cos(roll) - right * sin(roll); right = r2;
        float3 o = float3(dot(-at, right), dot(-at, top), dot(-at, ahead)) / size, e = float3(dot(d, right), dot(d, top), dot(d, ahead)); float hit = 1e5;
        float4 c = deepSeaWhaleSeen(n, k, o, e, t, deep, float3(.62, .74, .72), deepSeaWater(float3(0, 1, 0), deep) * .72 + .04, 0., -1., px * deepSeaHigh, float2(1 - .95 * exp(-pow((fmod(t, 4.3) - 2.) / .13, 2.)), .6), hit);
        hit *= size; if (c.a <= 0 || hit > far) return float4(0);
        far = hit; return float4(c.rgb * deepSeaFade(hit * .30) + water * (1 - exp(-hit * .030)), 1);
    }
    float3 deepSeaReef(float2 q, float T, float px, float jitter, texture2d<float> n, texture3d<float> k, texture2d<float> cards) {
        float deep = 8.5, over1 = 4.4, day = 1.; float3 d = deepSeaRay(q, .21), eye = float3(sin(T * .10) * .8, 0, 3. + T * .55), water = deepSeaWater(d, deep) * float3(1.05, 1.08, 1.08), c = water;
        if (d.y > .02) c = mix(c, deepSeaRoof(n, eye, d, deep, T), exp(-deep / d.y * .017));
        float far = 1e5;
        if (d.y < .85) {
            float x; float3 land;
            if (deepSeaLand(n, k, d, eye.xz, over1, deep, 1., T, px, day, land, x)) { far = x; land = land * .92 + dot(land, float3(.3, .5, .2)) * float3(.02, .06, .08); land /= 1 + .35 * max(land.r, max(land.g, land.b)); c = land * deepSeaFade(x * .50) + water * (1 - deepSeaFade(x * 1.1)); c = mix(c, water, smoothstep(45., 80., x)); }
            float4 garden = deepSeaGarden(n, k, cards, d, eye.xz, over1, deep, 1., T, px, day, min(far, 25.), water);
            c = c * (1 - garden.a) + garden.rgb * 1.12;
        }
        // A mother and her calf.
        float w = T - 17.6;
        if (abs(w) < 8.5) {
            float whale = 1e5; float a = -.165 * w;
            float4 calf = deepSeaPass(n, k, d, a * 1.06 - .16 + .03 * sin(T * .7), 12.0, .200 + .035 * sin(T * .9), -1., -.22 + .22 * sin(T * .8), .40, T * 1.7, deep, px, water, whale);
            float4 one = calf.a > 0 ? calf : deepSeaPass(n, k, d, a, 16.5, .335 + .02 * sin(T * .4), -1., -.16, 1., T * 1.15, deep, px, water, whale);
            float show = smoothstep(8.5, 7., abs(w)); c = mix(c, one.rgb, one.a * show * (whale < far ? 1. : 0.));
            if (one.a > 0) far = min(far, whale);
        }
        c += float3(.60, .90, .95) * deepSeaShafts(k, eye, d, deep, T, jitter, 9, min(far, 45.)) * .85 * mix(.30, 1., smoothstep(4., 24., far)) * (.30 + .9 * pow(saturate(d.y * .8 + .45), 1.5));
        // A turtle comes close and looks in.
        float s = T - 13.2;
        if (abs(s) < 5.4) {
            float a = (-.02 + .30 * s) * deepSeaWide * 1.0, r = 3.7 + .22 * s * s, up = .21 + deepSeaHigh * (-.02 - .030 * s + .05 * sin(s * .7)); float3 at = float3(sin(a) * r, up * r, cos(a) * r), toEye = -normalize(at);
            if (dot(d, -toEye) > cos(min(1.5 / r, 1.2))) {
                float3 ahead = normalize(float3(cos(a), -.10, -sin(a)) + toEye * clamp(.42 - .14 * s, -.5, .9)), right = normalize(cross(float3(0, 1, 0), ahead)), top = cross(ahead, right);
                // It leans over, so that its shell is seen.
                float lean = .80 + .16 * sin(s * .8); float3 r2 = right * cos(lean) - top * sin(lean); top = top * cos(lean) + right * sin(lean); right = r2;
                float size = .62; float3 o = float3(dot(-at, right), dot(-at, top), dot(-at, ahead)) / size, e = float3(dot(d, right), dot(d, top), dot(d, ahead));
                float4 one = deepSeaTurtleSeen(n, k, o, e, T * 1.9, T, deepSeaWater(float3(0, 1, 0), deep) * .60, float3(.60, .54, .47), px * deepSeaHigh);
                if (one.a > 0 && abs(s) < 4.6) far = min(far, r);
                if (one.a > 0) c = mix(c, one.rgb * deepSeaFade(r * .55) + water * (1 - deepSeaFade(r * .9)), smoothstep(5.4, 4.2, abs(s)));
            }
        }
        float4 fish = deepSeaFriends(n, k, q, T, px, deep, water, far);
        return c * (1 - fish.a) + fish.rgb;
    }
    float4 deepSeaEnter(Corner in, constant World &u, texture2d<float> n, texture3d<float> k, texture2d<float> cards, constant float4 *windows) {
        // `L`: the time of the end, which the reef comes before.
        float T = u.time.x, L = T - deepSeaStay, unit = deepSeaUnit(u), px = 1. / unit;
        if (L > 9.25) return float4(0);
        float2 g = globalPoint(in, u), local = in.at * u.frame.zw;
        float2 q = deepSeaView(g, u);
        float jitter = deepSeaGrain(in.position.xy, T);
        float crest = deepSeaLevel(g.x, T, u), below = (crest - g.y) / unit;
        float2 z = g / unit, s = local / unit, size = u.frame.zw / unit, w2 = float2(0); float splash = 0, w3 = 0;
        if (T < 3.6) {
            for (int i = 0; i < 3; i++) {
                DeepSeaJet j = deepSeaJet(i, u.count.z, size); float2 to = deepSeaHit(j, (deepSeaLevel(j.from.x * unit + u.frame.x, T, u) - u.frame.y) / unit);
                float a = (s.x - to.x) / (j.wide * 1.2 + .04);
                if (to.y > 0) splash += exp(-a * a) * ease(j.start + to.y, j.start + to.y + .3, T) * (1 - ease(2.3, 2.8, T)) * j.wide * 6.5;
            }
            // It churns: the line itself is torn and rolls over.
            float2 w1 = n.sample(deepSeaTile, z * float2(.9, .75) + float2(-T * .22, T * .12), level(0.)).rg - .5;
            w2 = n.sample(deepSeaTile, z * 2.7 + w1 * .3 + float2(T * .35, -T * .45), level(0.)).rg - .5; w3 = n.sample(deepSeaTile, z * 8.3 + w2 * .4 + float2(-T * .5, -T * .9), level(0.)).r - .5;
            below += .16 * w1.x + (.10 + .10 * splash) * w2.x + .045 * w3 + .05 * splash;
        }
        float4 all = float4(0);
        // Under water.
        if (below > 0) {
            // The reef comes out of the bubbles from below, and goes again the same way.
            float edge = (n.sample(deepSeaTile, q * .22 + T * .02, level(0.)).r - .5) * 1.4 + (n.sample(deepSeaTile, q * .9 - T * .05, level(0.)).r - .5) * .35;
            float reef = smoothstep(.16, -.16, q.y + edge - mix(-2.4, 1.6, ease(3.0, 4.9, T))) * smoothstep(-.20, .20, q.y + edge - mix(-2.5, 1.7, ease(22.7, 24.6, T)));
            if (T < 3.0 || T > 24.6) reef = 0;
            if (reef >= .999) return float4(deepSeaReef(q, T, px, jitter, n, k, cards), 1);
            float deep = 3. + 6. * smoothstep(1.6, 3.4, T) + 34. * smoothstep(2.6, 5.4, L);
            float3 d = deepSeaRay(q, mix(.21, .06, smoothstep(3., 5., L))), eye = float3(0, 0, T * 2.);
            float3 water = deepSeaWater(d, deep), c = water;
            if (deep < 60. && d.y > .02) c = mix(c, deepSeaRoof(n, eye, d, deep, T * 2.2), exp(-deep / d.y * .03));
            if (deep < 330.) c += float3(.42, .92, 1.) * deepSeaShafts(k, eye, d, deep, T * 1.8, jitter, 16, 45.) * 1.1 * exp(-deep * float3(.03, .012, .008)) * (.3 + saturate(d.y + .5));
            // Water that rushes in is full of air.
            float airy = 0;
            float2 rush = float2(g.x + 60. * sin(T * 2. + g.y * .004), g.y) / unit;
            float a1 = n.sample(deepSeaTile, rush * float2(.55, .30) + float2(-T * .16, T * .42), level(0.)).r;
            float a2 = n.sample(deepSeaTile, rush * float2(1.7, 1.0) + float2(T * .21, T * .80), level(0.)).g;
            float a3 = n.sample(deepSeaTile, rush * float2(4.6, 3.4) + float2(-T * .3, T * 1.5), level(0.)).b;
            float air = smoothstep(.42, .74, a1 * .62 + a2 * .42 + .24 * exp(-below * 5.) - .10 * smoothstep(0., 1.2, below));
            air *= (1 - smoothstep(3.0, 4.4, T)) * exp(-below * 1.1);
            float small = smoothstep(.34, .10, a3);
            c = mix(c, float3(.50, .82, .90) * (.35 + .6 * a2) * exp(-below * float3(1.2, .35, .2)), saturate(air * (.42 + .25 * small)));
            // Foam: thick at the top, lace further down, lit from above.
            if (T < 3.6) {
                float2 roll = z * float2(3.4, 4.2) + w2 * .55 + float2(-T * .30, T * .38);
                float4 f1 = n.sample(deepSeaTile, roll, level(0.)), f2 = n.sample(deepSeaTile, roll * 2.9 + .3 + float2(0, T * .3), level(0.));
                float f3 = n.sample(deepSeaTile, roll + float2(-.018, .030), level(1.)).r, f4 = n.sample(deepSeaTile, roll * 2.9 + .3 + float2(-.02, .035 + T * .3), level(1.)).r;
                float thick = saturate(below / (.17 + .22 * splash + .14 * (w2.y + .5)));
                float lace = f1.b * .75 + f2.b * .55 + (f1.r - .5) * .7;
                float foam = smoothstep(-.16, .16, lace - mix(-.10, 1.05, pow(thick, .8))) * (1 - ease(2.7, 3.5, T));
                float relief = clamp((f1.r - f3) * 3.2 + (f2.r - f4) * 2.2, -.5, .5);
                float3 white = mix(float3(.30, .50, .60), float3(.80, .87, .89), saturate(.58 + relief + .16 * (1 - thick))) * (.90 + .25 * (f2.r - .5));
                // Green light shines through the thin wave under it.
                c = mix(c, c + float3(.06, .24, .24), exp(-below * 9.) * (1 - foam));
                c = mix(c, white, foam * .94);
                airy = foam;
            }
            // The mother comes back, very near, and looks in.
            float w = L - 6.0;
            if (abs(w) < 2.6) {
                float2 o = deepSeaView(u.origin.xy, u);
                float z = 4.4 + .5 * w * w, home = clamp(o.x * deepSeaWide, -1.1, 1.1);
                float3 front = float3(sin(home), 0, cos(home)), side = float3(cos(home), 0, -sin(home));
                float yaw = -.13 - .10 * w; float3 ahead = side * cos(yaw) - front * sin(yaw), across = -cross(ahead, float3(0, 1, 0));
                float along = 1.25 * w + 1.95 * w * w * w, height = (mix(o.y, 0., .12) * deepSeaHigh) * z;
                // The middle of the animal, so that its eye is where the user looks.
                float3 at = front * z + side * along - ahead * 3.92 - across * 1.45 + float3(0, height + .52, 0);
                float3 l = float3(dot(-at, across), dot(-at, float3(0, 1, 0)), dot(-at, ahead)), e = float3(dot(d, across), d.y, dot(d, ahead));
                float far = 1e5;
                float4 seen = deepSeaWhaleSeen(n, k, l, e, T * 1.1, deep, float3(1.5, 1.75, 1.75), float3(.55, .95, 1.10), 0., -1., px * deepSeaHigh, float2(1 - .98 * exp(-pow((w - .22) / .10, 2.)), .5 * smoothstep(-.9, .5, w)), far);
                if (seen.a > 0) c = seen.rgb * deepSeaFade(far * .35) + water * (1 - deepSeaFade(far * .6));
            }
            // What is behind is seen bent: the edges of the windows wobble, and in them it is a little clearer.
            float full = smoothstep(1.3, 2.9, T), cover = 1;
            if (full < 1) {
                float2 bent = g + (w2 * float2(.115, .080) + w3 * .035) * unit * smoothstep(0., .06, below); float pane = 0;
                for (int i = 0; i < min(u.count.x, 32); i++) { float2 e = abs(bent - windows[i].xy) - windows[i].zw; pane = max(pane, smoothstep(2., -2., max(e.x, e.y))); }
                c += float3(.05, .12, .14) * pane * (1 - full) * exp(-below * 1.5);
                cover = mix(mix(.93, .60 + .25 * smoothstep(0., .8, below), pane), 1., max(full, airy));
                cover *= smoothstep(0., .006, below);
            }
            if (reef > 0) c = mix(c, deepSeaReef(q, T, px, jitter, n, k, cards), reef);
            all = float4(c * cover, cover);
        } else {
            // Lumps of water that the crest throws up.
            if (T < 3.4) {
                float up = -below, lump = n.sample(deepSeaTile, z * float2(4.6, 3.7) + float2(-T * .35, -T * .95), level(0.)).r + .5 * w3, fine = n.sample(deepSeaTile, z * float2(15., 12.) + float2(T * .4, -T * 2.2), level(0.)).r;
                float throwing = smoothstep(.25, .8, T) * (.65 + .8 * splash), some = max(smoothstep(.0, .05, lump - .60 - up * 4.2 / throwing), smoothstep(.0, .06, fine - .66 - up * 1.9 / throwing));
                float bright = saturate(.45 + (lump - .6) * 2. + (fine - .5) * 1.2);
                all = float4(mix(float3(.28, .46, .55), float3(.80, .88, .90), bright), 1) * some * .88;
            }
        }
        // It bursts in at the edges.
        if (T < 3.2) all = over(deepSeaSpray(n, s, T, u.count.z, size, px) * smoothstep(.05, -.03, below) * (1 - ease(2.8, 3.2, T)), all);
        // Its wake opens the water to the desktop.
        if (L > 6.5) {
            float front = mix(-4.9, 5.4, pow(ease(6.55, 9.2, L), .95));
            float a = n.sample(deepSeaTile, q * .16 + float2(-T * .05, 0), level(0.)).r - .5, b = n.sample(deepSeaTile, q * .60 + float2(-T * .13, .3), level(0.)).g - .5, c = n.sample(deepSeaTile, q * 2.4 + float2(-T * .3, T * .1), level(0.)).r - .5;
            float f = q.x - front + a * 2.3 + b * .7 + c * .22;
            float open = smoothstep(.42, -.10, f), rim = exp(-pow((f - .10) / .16, 2.));
            all *= 1 - open;
            float net = deepSeaCaustic(k, q * 7. + float2(-T * .8, a * 2.), T * 5., .5), foam = n.sample(deepSeaTile, q * 5.5 + float2(-T * .7, T * .2), level(0.)).b;
            all.rgb += (float3(.10, .46, .62) * max(net - .55, 0.) * .62 + float3(.55, .85, .92) * smoothstep(.30, .08, foam) * smoothstep(-.12, .2, b + c) * .55) * rim * (1 - ease(8.6, 9.2, L));
        }
        return all;
    }

    float4 deepSeaWake(Corner in, constant World &u, texture2d<float> n, texture3d<float> k, texture2d<float> cards) {
        float T = u.time.x, unit = deepSeaUnit(u), px = 1. / unit;
        float2 g = globalPoint(in, u), v = (g - u.origin.xy) / unit;
        float l = length(v), a = atan2(v.y, v.x);
        // A bubble of air grows around whoever comes back.
        float grow = max(T - .12, 0.) / 2.75, R = (u.origin.z / unit + .5) * (.16 * smoothstep(0., .16, grow) + .84 * grow * grow * (1.6 - .6 * grow));
        float bend = 1 + .035 * sin(a * 3. + T * 5.) * exp(-T * .8) + .020 * sin(a * 5. - T * 7.) + .008 * sin(a * 13. + T * 9.);
        R *= bend;
        float f = l - R;
        if (T > 3.3 || f < -.9) return float4(0);
        float4 c = float4(0);
        float jitter = deepSeaGrain(in.position.xy, T);
        if (f > -.03) {
            Corner at = in;
            // Around its edge the water is seen bent.
            float2 push = -v / max(l, .01) * .16 * exp(-max(f, 0.) * 7.);
            at.at += push * unit / u.frame.zw;
            float t = u.values.y > .5 ? 60. + T : (u.values.z > 0 ? u.values.z : 150.) + T;
            float3 s = u.values.y > .5 ? deepSeaRest(at, u, 20. + T * .2, n, k, px, jitter) : deepSeaSea(deepSeaView(globalPoint(at, u), u), t, px, jitter, n, k, cards, deepSeaPlan(t), true);
            s *= 1 + .8 * ease(.1, 1.4, T);
            float cover = smoothstep(-.004, .004, f) * (1 - ease(2.6, 3.2, T));
            c = float4(s * cover, cover);
        }
        // Its skin: bright at the edge, with what is above mirrored in it.
        float lit = .45 + .55 * sin(a * 1. + .6) + .35 * sin(a * 3. - T * 2.);
        float skin = exp(-abs(f) * 300.) * .7 + exp(-max(-f, 0.) * 9.) * step(f, 0.) * .16 + exp(-abs(f) * 34.) * .16;
        float swirl = n.sample(deepSeaTile, float2(a * .5, f * 1.4 + T * .1), level(0.)).g;
        c.rgb += float3(.45, .92, 1.) * skin * saturate(.35 + lit) * (.5 + swirl) * (1 - ease(2.4, 3.2, T));
        float net = deepSeaCaustic(k, v * 6. - float2(0, T * .8), T * 4., .5);
        c.rgb += float3(.12, .50, .64) * max(net - .45, 0.) * exp(-abs(f + .03) * 11.) * .75 * (1 - ease(2.2, 3.1, T));
        return c;
    }

    // News, thrown windows, and what is bad: light in the water between here and the desktop.
    float4 deepSeaSignal(Corner in, constant World &u, texture2d<float> n, texture3d<float> k, constant float4 *windows) {
        float T = u.time.x, unit = deepSeaUnit(u), px = 1. / unit;
        float2 g = globalPoint(in, u), v = (g - u.origin.xy) / unit;
        float l = length(v);
        if (u.kind.x == done) {
            float gone = 1 - ease(2.9, 4., T), up = ease(0., 2.6, T);
            float2 at = float2(.05 * sin(T * 2.), mix(-.62, .10, up) + .5 * pow(ease(2.4, 4.2, T), 2.));
            float squeeze = pow(.5 + .5 * sin(T * 5.2), 2.) * (1 - .6 * up), size = .135;
            float2 p = (v - at) / size; p.y += squeeze * .12;
            float3 c = deepSeaJelly(n, p, .37, T * 1.6, squeeze, px / size, float3(.42, 1., .86), float3(1., .82, .46), 1.) * ease(0., .5, T);
            float cover = saturate(max(c.r, max(c.g, c.b)) * .9) * .75;
            // Its light runs out through the plankton.
            float wave = l - max(T - .9, 0.) * 1.55;
            float2 cell = (g / 11.) + 1.5 * float2(sin(g.y * .01), cos(g.x * .012)); float r = hash2(floor(cell)), dot1 = exp(-dot(fract(cell) - .5, fract(cell) - .5) * (30. + 60. * r));
            float lit = exp(-pow(wave / .16, 2.)) + .30 * exp(min(wave, 0.) * 2.6) * step(wave, 0.);
            c += mix(float3(.12, .85, 1.), float3(.4, 1., .6), r) * dot1 * step(.80, r) * lit * 1.5 * step(.9, T) * exp(-l * .28);
            c += float3(.10, .55, .60) * exp(-pow(wave / .05, 2.)) * .10 * step(.9, T) * exp(-l * .5);
            c += float3(.05, .30, .32) * exp(-dot(v - at, v - at) * 9.) * .55;
            return float4(c, cover) * gone;
        }
        if (u.kind.x == alert) {
            float on = ease(0., .18, T) * (1 - ease(3., 3.9, T));
            // Ink comes in from the edges.
            float2 e2 = min(in.at, 1 - in.at) * u.frame.zw / unit;
            float e = min(e2.x, e2.y);
            float a1 = n.sample(deepSeaTile, g / unit * .34 + float2(T * .05, -T * .03), level(0.)).r, a2 = n.sample(deepSeaTile, g / unit * 1.1 - float2(T * .06, T * .04), level(0.)).g;
            float ink = smoothstep(.0, .30, ease(0., 1.3, T) * (.16 + .34 * smoothstep(.40, .70, a1 * .7 + a2 * .3)) - e * .9);
            float beat = pow(.5 + .5 * cos(T * 5.6), 3.);
            // A jelly of the deep that calls for help: light runs around it like a wheel. Here it is red, and it sinks.
            float size = .155, r = l / .29;
            float2 p = (v - float2(.02 * sin(T * 3.), .05 - .055 * T * T * .5)) / size;
            float3 c = deepSeaJelly(n, p, .61, T * 1.3, beat * .8, px / size, float3(1., .17, .08), float3(1., .50, .20), 1.) * .85;
            float2 e3 = float2(p.x, (p.y + .06) * 2.6); float a = atan2(e3.y, e3.x), l3 = length(e3);
            for (int i = 0; i < 3; i++) {
                float f = float(i), at = 1.04 + .46 * f, head = fract(a / 6.2832 * (2. + f) - T * (1.15 - .2 * f) + f * .3);
                float bead = .4 + .6 * pow(.5 + .5 * cos(a * (40. + 14. * f)), 2.);
                c += float3(1., .22, .09) * pow(head, 2.4) * exp(-pow((l3 - at) / (.050 + .02 * f), 2.)) * bead * (1.9 - .5 * f);
            }
            c += float3(.60, .035, .015) * exp(-r * 1.15) * (.25 + .45 * beat);
            float dark = max(ink * .80, .74 * exp(-r * r * .30));
            c += float3(.75, .05, .02) * smoothstep(.14, .0, abs(e - .02)) * (.15 + .5 * beat) * (.4 + a2) + float3(.45, .03, .02) * ink * (1 - ink) * 1.6;
            return float4(c, dark) * on;
        }
        // A window lands.
        float land = .42, away1 = 1 - ease(1.1, 1.65, T);
        float2 from = (u.from.xy - u.origin.xy) / unit, half_ = max(u.from.zw / unit, .04);
        float now = ease(0., land, T);
        float3 c = float3(0); float cover = 0;
        // The tunnel it tears into the water.
        float2 way = -from; float len = length(way);
        if (len > .05) {
            float2 d = way / len; float along = dot(v - from, d), off = dot(v - from, float2(-d.y, d.x));
            float x = along / len, tail = ease(.10, .95, T);
            if (x > 0 && x < now) {
                float wide = .10 * (.35 + .65 * x) * (1 + 1.1 * (now - x));
                float a = n.sample(deepSeaTile, float2(along * .5 - T * .3, off * 1.2), level(0.)).g, b = n.sample(deepSeaTile, float2(along * 5.5, off * 8.) - T * .4, level(0.)).b;
                float body = smoothstep(wide, wide * .15, abs(off) + (a - .5) * .12) * smoothstep(tail - .22, tail + .1, x);
                float foam = body * (.20 + .9 * smoothstep(.42, .16, b));
                c += float3(.62, .93, 1.) * foam * .62; cover = max(cover, foam * .4);
            }
        }
        float after = T - land;
        if (after > 0) {
            float box = toBox(v, half_, .012), a = n.sample(deepSeaTile, v * .8 + float2(0, -T * .5), level(0.)).r;
            float wave = box - after * 1.1 * exp(-after * .6) - (a - .5) * .06;
            float fall = exp(-after * 2.8);
            c += float3(.55, .95, 1.) * (exp(-pow(wave / .016, 2.)) * .75 + exp(-abs(wave) * 16.) * .22) * fall * step(-.004, box);
            // Light from the moving water on the window for a moment.
            float b = deepSeaCaustic(k, v * 13., T * 3., 0.);
            c += float3(.40, .85, .95) * max(b - .75, 0.) * .30 * smoothstep(.0, -.03, box) * exp(-after * 2.6);
            c += float3(.6, 1., 1.) * exp(-abs(box) * 300.) * fall;
        }
        return float4(c, cover) * away1;
    }

    fragment float4 deepSeaShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], texture2d<float> words [[texture(0)]], texture2d<float> n [[texture(1)]], texture3d<float> k [[texture(2)]], texture2d<float> cards [[texture(3)]]) {
        float T = u.time.x, unit = deepSeaUnit(u), px = 1. / unit, jitter = deepSeaGrain(in.position.xy, T);
        if (u.kind.x == enter) return deepSeaEnter(in, u, n, k, cards, windows);
        if (u.kind.x == wake) return deepSeaWake(in, u, n, k, cards);
        if (u.kind.x == away) {
            float2 q = deepSeaView(globalPoint(in, u), u);
            float3 c = deepSeaSea(q, T, px, jitter, n, k, cards, deepSeaPlan(T), true);
            // It rises over the desktop from below.
            float a = n.sample(deepSeaTile, q * .3, level(0.)).r - .5;
            float open = smoothstep(-.02, .30, ease(0., 2.3, T) * 3.0 - (q.y + 1.8) + a * .7);
            open = max(open, ease(2., 2.45, T));
            return float4(c * open, open);
        }
        if (u.kind.x == cut) {
            // The last light draws together.
            float x = ease(0., .30, T), l = length(centered(in, u));
            return float4(float3(.25, .85, 1.) * exp(-pow((l - .75 * (1 - x)) / .09, 2.)) * .28 * (1 - x), max(x * x, smoothstep(.75 * (1 - x) - .05, .80 * (1 - x) + .02, l) * ease(0., .08, T)));
        }
        if (u.kind.x == act) {
            float open = ease(0., 3.2, T) * (1 - ease(u.time.y - 3.6, u.time.y - .3, T));
            if (open <= 0) return float4(0);
            float3 c = deepSeaRest(in, u, T, n, k, px, jitter);
            if (deepSeaHome(u)) {
                float4 b = deepSeaBreath(T);
                float2 s = centered(in, u);
                float y = in.at.y - .165;
                if (abs(y) < .11) {
                    float row = b.y > 2.5 ? .92 : .75 - .25 * b.y;
                    float2 at = float2(in.at.x + .0008 * sin(in.at.y * 60. + T * 1.4), row + y * (b.y > 2.5 ? .6 : 1.));
                    float w = sheet(words, at).a;
                    c = mix(c, float3(.90, .99, 1.), w * b.z * .95);
                }
                // One small light for each breath that is left.
                for (int i = 0; i < 8; i++) {
                    float2 e = s - float2((float(i) - 3.5) * .032, -.445);
                    float on = float(i) >= b.w ? 1. : .16;
                    c += float3(.30, .85, 1.) * exp(-dot(e, e) * 90000.) * on * .9;
                }
            }
            return float4(c * open, open);
        }
        return deepSeaSignal(in, u, n, k, windows);
    }

    fragment float4 deepSeaBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> n [[texture(0)]], texture3d<float> k [[texture(1)]], texture2d<float> cards [[texture(2)]]) {
        float2 q = deepSeaView(globalPoint(in, u), u);
        float t = u.time.z * .5, px = 1. / deepSeaUnit(u), jitter = deepSeaGrain(in.position.xy, 0.);
        float tired = u.values.x, hour = u.origin.w, night = 1 - smoothstep(5., 9., hour) * smoothstep(23., 17., hour);
        float deep = 52. + 26. * night + 105. * tired;
        float3 d = deepSeaRay(q, .10), eye = float3(0, 0, t * .12);
        float3 water = deepSeaWater(d, deep), c = water;
        float shafts = deepSeaShafts(k, eye, d, deep, t * .8, jitter, 9, 46.);
        c += float3(.24, .72, .95) * shafts * .62 * exp(-tired * 1.4) * (.25 + saturate(d.y * 1.2 + .35));
        // Cliffs, one behind the other in the haze.
        for (int i = 0; i < 6; i++) {
            // The two nearest lie on the lower screen.
            float f = float(i), near = min(f / 3., 1.), lower = max(f - 3., 0.) * .33;
            if (lower > 0 && q.y > .1 - lower) continue;
            float x = q.x * mix(.13, .34, near) + f * 3.7 + t * .0006 * (1 + f);
            float a = n.sample(deepSeaTile, float2(x, f * .27), level(0.)).r, b = n.sample(deepSeaTile, float2(x * 4.1, f * .27 + .13), level(1.)).g;
            float top = mix(-.02, -.62, near) - lower + (a - .5) * mix(.75, .95, near) + (b - .5) * .10;
            float h = top - q.y;
            // What grows on them.
            float cell = mix(.075, .23, near), row = q.x / cell + f * 7.3, own = hash1(floor(row) + f * 31.), tall = cell * (.7 + .5 * own);
            float foot = mix(-.02, -.62, near) - lower + (n.sample(deepSeaTile, float2(((floor(row) + .5 - f * 7.3) * cell) * mix(.13, .34, near) + f * 3.7 + t * .0006 * (1 + f), f * .27), level(0.)).r - .5) * mix(.75, .95, near);
            float2 card = float2(fract(row) - .5 + .03 * sin(t * .5 + own * 30.) * saturate((q.y - foot) / tall), (q.y - foot) / tall + .12);
            float4 leaf = own > .35 && card.y > 0 && card.y < 1 ? cards.sample(deepSeaTile, float2((floor(own * 47.) - 4. * floor(own * 47. / 4.) + .5 + card.x * .96) * .25, 1 - card.y), level(near > .5 ? 0. : 2.)) : float4(0);
            float plant = leaf.a, lit = hash1(floor(row) * 1.7 + f * 9.);
            if (h < -.01 && plant <= 0) continue;
            float4 r = n.sample(deepSeaTile, float2(q.x * mix(.55, 1.2, near) + f, q.y * mix(.8, 1.6, near)), level(1.2 * (1 - near)));
            float3 stone = water * mix(.82, .30, near) + float3(.10, .34, .42) * exp(-deep * .012) * mix(.10, .12, near) * smoothstep(.35, .75, r.g) * exp(-h * 3.2);
            stone += float3(.15, .5, .6) * exp(-h * 60.) * .11 * exp(-tired);
            c = mix(c, h < 0 ? water * mix(.80, .24, near) : stone, max(plant * .92, smoothstep(-px * 1.5, px * 1.5, h)));
            // Some of the near ones glow, each in its own slow time.
            if (near > .5) c += mix(float3(.02, .20, .30), float3(.10, .07, .30), step(.6, lit)) * plant * (.05 + leaf.g * 1.2 + leaf.r * .25) * step(.35, lit) * (.65 + .35 * sin(t * (.10 + .1 * lit) + lit * 40.)) * 2.6;
        }
        // A few far animals.
        for (int i = 0; i < 5; i++) {
            float f = float(i), r = hash1(f + 21.), size = .030 + .034 * r;
            float2 at = float2((fract(r * 5.3 + f * .23 + t * .0006) - .5) * 8., .42 * sin(t * .013 + f * 2.) + .05);
            float2 p = (q - at) / size;
            if (abs(p.x) < 1.8 && p.y < 1.3 && p.y > -4.6) c += deepSeaJelly(n, p, r, t * .8, deepSeaPulse(t * .8, r), px / size, float3(.10, .34, .46), float3(.24, .22, .24), .8) * .34;
        }
        // Never quite black, however deep.
        c += float3(.006, .034, .060) * smoothstep(.1, -.9, q.y);
        c *= float3(.62, .60, .62) * (1 - .30 * smoothstep(.35, .75, length(in.at - .5)));
        return float4(c, 1);
    }

    // Fish of the aquarium, that swim in long loops: away from the glass, back to it, and turn where they want.
    // Kind, how many, and the middle of the loop; how wide and high it is, seconds for one, how long half a fish is.
    constant float4 deepSeaLoops[16] = {
        float4(6, 9, -.05, .50), float4(.72, .050, 58, .024),   float4(1, 4, -.22, .63), float4(.58, .045, 66, .036),
        float4(2, 2, .34, .70), float4(.44, .040, 71, .040),    float4(5, 1, .05, .40), float4(.74, .070, 83, .060),
        float4(7, 3, .12, .31), float4(.62, .045, 54, .040),    float4(3, 2, .42, .43), float4(.38, .050, 49, .046),
        float4(6, 7, .20, .24), float4(.60, .035, 47, .020),    float4(0, 2, -.50, .20), float4(.16, .025, 23, .034) };
    // One fish on its loop. `a`: where on it. Depth goes with it, so that it turns in space and not on paper.
    float4 deepSeaSwim(texture2d<float> n, texture3d<float> k, float2 q, float2 mid, float2 wide, float a, int kind, float size, float beat, float own, float px, float t, float3 sky, float3 sun, float lean) {
        float near = cos(a), own1 = size * (1 + .16 * near); float2 at = mid + wide * float2(sin(a), sin(a * 2. + own * 6.)) , p = q - at;
        if (abs(p.x) > own1 * 1.4 || abs(p.y) > own1 * 1.7) return float4(0);
        float2 v = float2(cos(a), -.42 * sin(a)); float turned = abs(v.x) / max(length(v), .01);
        p /= own1; p.x *= v.x < 0 ? -1. : 1.; p = turn(lean - 2. * wide.y / max(wide.x, .01) * cos(a * 2. + own * 6.) * .5) * p; p.x /= sqrt(turned * turned * .90 + .10);
        return deepSeaFish(n, k, p, kind, beat, own, px / own1, 0., sky, sun, t, 1.);
    }
    fragment float4 deepSeaPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture2d<float> n [[texture(1)]], texture3d<float> k [[texture(2)]], texture2d<float> cards [[texture(3)]]) {
        float2 g = in.at * u.frame.zw;
        float unit = min(u.frame.z / 1920., u.frame.w / 1080.), t = u.time.z, px = 1. / u.frame.w;
        float2 q = float2((in.at.x - .5) * u.frame.z / u.frame.w, in.at.y);
        // Clear water, lit from above.
        float down = 1 - q.y;
        float3 water = mix(float3(.105, .500, .620), float3(.022, .190, .330), smoothstep(0., .85, down)) * (1 - .25 * smoothstep(.45, .95, abs(q.x))), c = water;
        c *= .90 + .20 * n.sample(deepSeaTile, q * float2(.35, .22) + t * .0012, level(2.)).r;
        float sum = 0;
        for (int i = 0; i < 5; i++) {
            float f = float(i), x = q.x + (1.12 - q.y) * (.20 + .03 * f) + f * 2.3;
            float a = k.sample(deepSeaTile, float3(x * mix(.26, .60, f / 4.), f * .37 + q.y * .015, t * .020 + f * .17), level(1.6)).r * 9.;
            sum += max(a - .80, 0.) * exp(-down * (1.5 + .35 * f));
        }
        c += float3(.30, .58, .60) * sum * .075;
        // The surface, seen from below.
        float roof = smoothstep(.925, 1., q.y);
        if (roof > 0) c += float3(.42, .72, .74) * roof * .22 * deepSeaCaustic(k, float2(q.x * 5., 1. / (1.045 - q.y) * .6), t, 1.5);
        float deep = 6.; float3 sky = deepSeaWater(float3(0, 1, 0), deep) * .70, sun = float3(1.02, .95, .84);
        int many = u.count.y / 3;
        // The reef, as it is behind glass: near, and soon lost in the blue.
        if (q.y < .74) {
            float edge = smoothstep(.74, .56, q.y);
            float3 d = normalize(float3(q.x * .74, (q.y - .43) * .74, 1.)), land; float x, far = 1e5; float2 base = float2(2.6, 61.);
            float3 back = c;
            if (deepSeaLand(n, k, d, base, 3.7, deep, 1., t, px * .74, 1., land, x)) {
                far = x; land *= 1.45; land /= 1 + .50 * max(land.r, max(land.g, land.b));
                c = mix(back, land * deepSeaFade(x * .7), exp(-x * .060) * smoothstep(30., 15., x) * edge);
            }
            float4 garden = deepSeaGarden(n, k, cards, d, base, 3.7, deep, 1., t, px * .74, 1., min(far, 20.), back);
            garden *= edge; c = c * (1 - garden.a) + garden.rgb * 1.25;
            // Dark where the words are.
            c *= 1 - .62 * smoothstep(.125, .055, q.y);
        }
        // Quiet water behind the words, and fish in the shade there.
        float calm = .50 * smoothstep(.80, .97, q.y) * max(smoothstep(.52, .20, in.at.x), smoothstep(.58, .80, in.at.x));
        for (int i = 0; i < many; i++) { float4 b = marks[i * 3 + 2]; float2 e = (g - b.xy) / (b.zw * float2(1.25, 1.35) + 30. * unit); calm = max(calm, .52 * exp(-pow(dot(e, e), 1.5) * .95)); }
        c = mix(c, c * float3(.30, .42, .50), calm);
        float dim = 1 - 1.15 * calm, veil = saturate(calm * 1.5);
        // Fish that only swim. Those behind first.
        for (int i = 0; i < 8; i++) {
            float4 a = deepSeaLoops[i * 2], b = deepSeaLoops[i * 2 + 1]; int kind = int(a.x); float f = float(i), way = i % 2 ? -1. : 1., S = b.w;
            if (abs(q.y - a.w) > b.y + S * 4.6 || abs(q.x - a.z) > b.x + S * 5.) continue;
            for (int j = 0; j < int(a.y); j++) {
                float e = float(j), h = hash1(f * 7. + e * 3.3 + 1.), h2 = hash1(f * 5. + e * 1.9 + 8.);
                // A school keeps together, and still each has its own way.
                float at = way * (t * 6.2832 / b.z + .10 * sin(t * .23 + h * 20.)) + f * 1.9 - way * e * S * 1.5 / b.x * (.7 + .6 * h);
                float2 mid = a.zw + float2(.3 * S * sin(t * .31 + h * 30.), (h2 - .5) * S * (kind == 6 ? 5. : 3.4) + .16 * S * sin(t * .7 + h * 40.));
                float4 one = deepSeaSwim(n, k, q, mid, b.xy, at, kind, S * (.84 + .32 * h), t * (3.2 + 1.6 * h) + h * 40., h, px, t, sky, sun, 0.); if (one.a <= 0) continue;
                float haze = mix((S < .03 ? .34 : .20) - .10 * cos(at), .72, veil); c = c * (1 - one.a) + (one.rgb * (1 - haze) + water * haze * one.a) * dim;
            }
        }
        // Load, as two strings of pearls on the ground.
        for (int i = 0; i < 2; i++) {
            float share = i ? u.look.z : u.look.y, x = (i ? (u.frame.z - g.x) : g.x) / unit - 60., y = g.y / unit - 84. - 4. * sin(x * .021 + float(i));
            if (x < -20 || x > 620 || abs(y) > 30) continue;
            float cell = floor(x / 12.), inside = step(0., cell) * step(cell, 49.), on = step((cell + .5) / 50., share) * inside;
            float2 e = float2(fract(x / 12.) * 12. - 6., y); float l = length(e), ball = smoothstep(4.8, 3.9, l) * inside;
            float3 h2 = share > .85 ? float3(1., .56, .40) : float3(.90, .97, .95); float round = sqrt(saturate(1 - l * l / 23.));
            float3 pearl = h2 * (.30 + .60 * round) + .5 * exp(-dot(e - float2(-1.4, 1.6), e - float2(-1.4, 1.6)) * .9);
            c = mix(c, mix(float3(.10, .20, .24) * (.5 + .7 * round), pearl, on), ball * mix(.62, .96, on));
        }
        // Each AI is a larger fish that stays near its words.
        for (int i = 0; i < many; i++) {
            float4 a = marks[i * 3], b = marks[i * 3 + 1];
            float seed = b.z, size = a.z * 1.02 / u.frame.w; float2 at = float2((a.x / u.frame.z - .5) * u.frame.z / u.frame.w, a.y / u.frame.w);
            if (abs(q.x - at.x) > size * 3.6 || abs(q.y - at.y) > size * 2.4) continue;
            bool isBad = a.w == 2., isDone = a.w == 1., waits = a.w == 3.;
            const int kinds[6] = { 1, 7, 3, 5, 2, 0 }; int kind = kinds[int(fract(seed * 17.31) * 5.99)];
            // Who works swims to and fro, who waits hangs in the water, and who stopped rests on the ground.
            float turn1 = isBad ? .35 + (seed > .5 ? 3.1416 : 0.) : (seed > .5 ? 1. : -1.) * (waits ? .25 * sin(t * .13 + seed * 9.) + (seed > .75 ? 3.1416 : 0.) : t * (isDone ? .16 : .30) + seed * 40.);
            float2 wide = isBad ? float2(0) : size * (waits ? float2(.20, .05) : float2(.80, .09));
            // Its sub-agents are small ones that follow.
            for (int j = int(b.y) - 1; j >= 0; j--) {
                float s = float(j), h = hash1(s * 3.7 + seed * 50.), w = turn1 - (seed > .5 ? 1. : -1.) * (.75 + .42 * s);
                float4 one = deepSeaSwim(n, k, q, at + size * float2(.12 * sin(t * .5 + s), -.62 - .26 * float(j % 3) + .06 * sin(t * .8 + h * 20.)), wide * float2(1.75, 1.), w, 6, size * .27, t * (4.5 + h) + h * 30., h, px, t, sky, sun, 0.);
                c = c * (1 - one.a) + one.rgb;
            }
            if (isBad) { float2 e = (q - at + float2(0, size * .52)) / size; c *= 1 - .45 * exp(-dot(e * float2(.9, 4.), e * float2(.9, 4.))); }
            // Who is done has the light on it.
            if (isDone) { float2 e = (q - at) / size; c += float3(.34, .32, .16) * exp(-dot(e, e) * .55) * .34; }
            float4 one = deepSeaSwim(n, k, q, at, wide, turn1, kind, size, t * (isBad ? .7 : waits ? 1.3 : isDone ? 2.2 : 3.4) + seed * 40., seed, px, t, sky, sun * (isDone ? 1.15 : 1.), isBad ? .10 : 0.);
            one.rgb *= mix(dim, 1., .5);
            if (isBad) one.rgb = mix(float3(dot(one.rgb, float3(.3, .55, .15))), one.rgb, .35) * .62;
            c = c * (1 - one.a) + one.rgb;
        }
        float2 bend = float2(sin(g.y * .021 + t * .8), cos(g.x * .017 + t * .7)) * .35 / u.frame.zw;
        float4 w = sheet(words, in.at + bend);
        float2 s = float2(2.2, 0) / u.frame.zw * unit;
        float shade = 0;
        for (int i = 0; i < 8; i++) { float a = float(i) * .7854; shade += sheet(words, in.at + float2(cos(a), sin(a) * u.frame.z / u.frame.w) * s.x * (1. + float(i % 2) * 1.8)).a; }
        c *= 1 - .76 * saturate(shade * .24);
        c = c * (1 - w.a) + w.rgb * .96;
        return float4(c, 1);
    }

    // Small things. What they are is in color.a: 1 light, 2 a fish, 3 a bubble.
    fragment float4 deepSeaDustLight(Dust in [[stage_in]]) {
        float2 p = in.at;
        // Water in the air covers a little.
        if (in.color.a > 4.) { float r = dot(p, p), m = exp(-r * 3.2) * smoothstep(1., .6, r); return float4(float3(.80, .89, .92), 1) * m * in.color.r; }
        if (in.color.a > 3.3) { float r = dot(p, p), m = smoothstep(1., .25, r) * (in.color.a - 3.4) * 2.; return float4(in.color.rgb * m * (.75 + .5 * exp(-dot(p - float2(.2, .3), p - float2(.2, .3)) * 7.)), m * .80); }
        if (in.color.a > 2.5) {
            float r = length(p), px = fwidth(r);
            float rim = smoothstep(1., 1. - px * 1.5, r) * (pow(smoothstep(.45, .98, r), 3.) * .8 + .03);
            float2 a = p - float2(-.32, .42), b = p - float2(.30, -.48);
            return float4(in.color.rgb * (rim + 1.5 * exp(-dot(a, a) * 26.) + .4 * exp(-dot(b, b) * 14.) * step(r, 1.)), 0);
        }
        if (in.color.a > 1.5) {
            float x = p.x, body = .80 * pow(saturate(1 - pow(abs(x * 1.12 - .14), 2.1)), .75), px = fwidth(p.y) + .02;
            float tail = x < -.55 ? (abs(abs(p.y) - (-.55 - x) * 1.7) < .16 + .1 * (x + 1.) ? 1. : 0.) : 0.;
            float in1 = max(smoothstep(body + px, body - px, abs(p.y)) * step(-.80, x), tail);
            float side = .35 + .65 * smoothstep(.5, -.4, p.y) + .5 * exp(-pow((p.y - .05) * 6., 2.));
            return float4(in.color.rgb * in1 * side, 0);
        }
        float r = length(p);
        return float4(in.color.rgb * exp(-r * r * 5.) * smoothstep(1., .8, r), 0);
    }
    // Many small fish that turn as one.
    Dust deepSeaShoal(uint vid, uint iid, float h1, float h2, float h3, float h4, float T, DeepSeaScene s, float open, bool isStart, constant World &u) {
        float unit = deepSeaUnit(u), day = 1 - smoothstep(180., 330., s.deep); float2 zero = float2(0), size = u.frame.zw; float4 none = float4(0);
        int which = int(iid % 5u); which = which < 3 ? 0 : which - 2;
        float w = T * 1.0 - h4 * mix(5.5, 3., float(which) * .5), e = .12;
        float ring = 6.2832 * h1, wide = mix(.5, 3.1, sqrt(h2)) * (1. - .22 * float(which)), high = (h3 - .5) * 2.7;
        float fast = .55 / (.5 + .3 * wide);
        float3 o = float3(cos(ring + w * fast) * wide, high * (.55 + .45 * sin(w * .21 + ring)), sin(ring + w * fast) * wide * .8);
        float3 o2 = float3(cos(ring + (w + e) * fast) * wide, high * (.55 + .45 * sin((w + e) * .21 + ring)), sin(ring + (w + e) * fast) * wide * .8);
        float3 p = deepSeaSchool(w, which) + o, p2 = deepSeaSchool(w + e, which) + o2;
        p.y -= smoothstep(9., 330., s.deep) * -9.; p2.y -= smoothstep(9., 330., s.deep) * -9.;
        float3 a = deepSeaSpot(p, s.lift), b = deepSeaSpot(p2, s.lift);
        float2 at = deepSeaUnview(a.xy, u) - u.frame.xy, way = b.xy - a.xy;
        if (any(at < -40) || any(at > size + 40) || abs(a.x - b.x) > 1.) return piece(vid, zero, zero, zero, none, u);
        float far = length(p), long1 = .155 * (.8 + .4 * h2) * a.z * unit;
        // Turned toward the eye they are short.
        float3 v = normalize(p2 - p); long1 *= mix(.35, 1., sqrt(saturate(1 - pow(dot(v, normalize(p)), 2.))));
        float wave = pow(.5 + .5 * sin(dot(o, float3(.9, .7, .5)) * 1.15 - T * 1.9 + 2. * sin(T * .37)), 7.);
        float3 sky = deepSeaWater(float3(0, 1, 0), s.deep), c = sky * (.05 + .05 * h4) + (sky * .35 + float3(1.0, .80, .66) * deepSeaFade(s.deep * .6) * exp(-s.deep * .010)) * wave * .75;
        c *= exp(-far * float3(.07, .042, .032)) * day * open * .5 * smoothstep(3., 8., far) * min(1., pow(far / 15., 2.));
        // At the start they are gold, rose and silver.
        if (isStart) c *= (which == 0 ? float3(1.9, 1.35, .55) : which == 1 ? float3(1.9, .95, 1.25) : float3(1.2, 1.3, 1.3)) * 1.25;
        return piece(vid, at, float2(max(long1, 1.2), max(long1 * .27, .8)), way, float4(c, long1 > 3. ? 2. : 1.), u);
    }
    vertex Dust deepSeaDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float i = float(iid), h1 = deepSeaRandom(iid * 4), h2 = deepSeaRandom(iid * 4 + 1), h3 = deepSeaRandom(iid * 4 + 2), h4 = deepSeaRandom(iid * 4 + 3);
        float T = u.time.x, unit = deepSeaUnit(u);
        float4 none = float4(0);
        float2 zero = float2(0), size = u.frame.zw;
        if (u.kind.y == 2) {
            float t = u.time.z, near = h3 * h3;
            if (iid < 150) {
                // Air from two stones on the ground, in strings of bubbles.
                float side = iid % 2 ? .905 : .055, y = fract(h2 + t * mix(.055, .085, h3)), big = mix(1.6, 6., h4 * h4 * h4) * (.75 + .45 * y);
                float2 at = float2(side * size.x + (h1 - .5) * size.y * (.008 + .045 * y) + 5. * sin(t * (1.6 + h4) + i) * y, (.10 + .92 * y) * size.y);
                return piece(vid, at, float2(big, big * .92), zero, float4(float3(.50, .74, .78) * .55 * smoothstep(0., .04, y) * smoothstep(1., .93, y), 3), u);
            }
            // Fine dust in the water.
            float2 at = float2(fract(h1 + .012 * sin(t * .1 + i)) * size.x, fract(h2 - t * mix(.0016, .006, near)) * size.y);
            float deep = 1 - at.y / size.y;
            return piece(vid, at, float2(mix(1.1, 3.2, near)), zero, float4(float3(.40, .62, .66) * mix(.05, .16, near) * (.5 + .5 * deep), 1), u);
        }
        if (u.kind.y == 1) {
            float t = u.time.z, near = h3 * h3;
            float2 at = float2(fract(h1 + .010 * sin(t * .05 + i)) * size.x, fract(h2 - t * mix(.0008, .0026, near)) * size.y);
            return piece(vid, at, float2(mix(.9, 2.4, near)), zero, float4(float3(.16, .42, .50) * mix(.10, .24, near), 1), u);
        }
        if (u.kind.x == enter) {
            float L = T - deepSeaStay;
            if (L > 9.2) return piece(vid, zero, zero, zero, none, u);
            if (iid >= 18000 && T > 3.4) {
                DeepSeaScene s; s.deep = 8.5; s.over = 4.4; s.lift = .21; s.ahead = 0; s.whale = 0; s.chain = 0; s.jellies = 0; s.sparks = 0;
                return deepSeaShoal(vid, iid, h1, h2, h3, h4, T - 5., s, ease(4.4, 6., T) * (1 - ease(22.8, 24.2, T)), true, u);
            }
            if (iid < 5000 || iid >= 18000) {
                // Drops around the jets, some ahead of them, mist, and what jumps up where they hit the water.
                float round = .55 + .6 * h4, age = T - h3 * round;
                if (age < 0 || T > 3.1) return piece(vid, zero, zero, zero, none, u);
                float turn1 = floor(age / round); uint more = uint(turn1) * 7919;
                float r = deepSeaRandom(iid * 2 + 90001 + more), r2 = deepSeaRandom(iid * 2 + 90002 + more); age -= turn1 * round;
                float born = T - age, side = r + fract(r * 37.) + fract(r * 91.) - 1.5;
                DeepSeaJet j = deepSeaJet(iid % 10 < 8 ? int(iid % 3) : 3 + int(iid / 10 % 4), u.count.z, size / unit);
                float2 v = j.v, o = j.from; float start = j.start;
                bool jumps = iid % 4 == 0, isMist = iid % 23 == 1;
                if (jumps) {
                    float2 to = deepSeaHit(j, (deepSeaLevel(j.from.x * unit + u.frame.x, born, u) - u.frame.y) / unit); start += max(to.y, 0.);
                    if (to.y < 0) return piece(vid, zero, zero, zero, none, u);
                    o = float2(to.x + side * j.wide * .9, 0); o.y = (deepSeaLevel(o.x * unit + u.frame.x, born, u) - u.frame.y) / unit;
                    v = float2(side * .8 + j.v.x * .22, .25 + 1.15 * r2 * r2);
                    if (o.y < -.05) return piece(vid, zero, zero, zero, none, u);
                } else v = turn((side * 1.5 + .55 * sign(side)) * j.wide * (.7 + 1.1 * age)) * v * (.86 + .42 * r2 * r2);
                if (born < start || born > start + 2.2) return piece(vid, zero, zero, zero, none, u);
                float2 at = (o + v * age - float2(0, .5 * deepSeaFall * age * age)) * unit; v = (v - float2(0, deepSeaFall * age)) * unit;
                if (at.y < deepSeaLevel(at.x + u.frame.x, T, u) - u.frame.y - 6. || any(at < -80) || any(at > size + 80)) return piece(vid, zero, zero, zero, none, u);
                float on = smoothstep(round, round * .7, age) * (1 - ease(2.7, 3.1, T)) * smoothstep(0., .06, age);
                if (isMist) return piece(vid, at, float2(mix(26., 85., h2) * (.4 + age)), zero, float4(float3(.10 * on), 4.5), u);
                float big = mix(.7, 3.6, pow(h2, 9.));
                return piece(vid, at, float2(big + length(v) * .0030, big), v, float4(mix(float3(.24, .40, .50), float3(.66, .76, .80), fract(h4 * 13.)), on > .01 ? 3.4 + .5 * on : 0.), u);
            }
            if (iid < 15000) {
                // Bubbles. First everywhere, then they rush up while it goes down.
                float big1 = pow(h3, 42.), near = mix(.15, 1., h3), rise = .25 + .5 * near + .5 * big1, dive = (1.3 * ease(2.7, 4.6, T) + 2.4 * ease(22.6, 26.2, T)) * (.35 + near);
                // They come in plumes, and few are alone.
                float plume = floor(h1 * 9.), y = fract(h2 + T * rise * .45 + dive), own = hash1(plume + 13. * float(u.count.z));
                float spread = (h4 + fract(h4 * 17.) + fract(h4 * 41.) - 1.5) * mix(.05, .16, y) * (.5 + own);
                float2 at = float2((own + spread) * size.x + 16. * sin(T * (3. + 4. * h4) + i) * near, y * (size.y + 80.) - 40.);
                if (iid % 4 == 0) at.x = fract(h1 * 9.) * size.x;
                float crest = deepSeaLevel(at.x + u.frame.x, T, u) - u.frame.y;
                // Few of them over the reef, and many again on the way down.
                float few = .07 + .93 * max(1 - ease(3.6, 5.6, T), ease(22.4, 23.4, T) * (1 - .8 * ease(24.6, 25.8, T)));
                float on = smoothstep(.6, 1.4, T) * (1 - ease(6.6, 7.4, L)) * smoothstep(few + .02, few - .02, fract(h4 * 7.));
                if (at.y > crest - 8. || on <= 0) return piece(vid, zero, zero, zero, none, u);
                float big = 1.0 + 2.2 * h3 * h3 + 24. * big1;
                float3 c = mix(float3(.60, .95, 1.), float3(.36, .72, .88), ease(3.2, 4.8, T)) * mix(.55, .75, near) * on;
                float fast = (rise * .45 + (1.0 * ease(2.7, 3.4, T) * (1 - ease(3.8, 4.6, T)) + 1.0 * ease(22.8, 23.8, T) * (1 - ease(25., 26.2, T))) * (.35 + near)) * size.y;
                if (big < 6.) return piece(vid, at, float2(big + fast * .006, big), float2(0, 1), float4(c * .8, 1), u);
                return piece(vid, at, float2(big, big * (.82 + .12 * sin(T * 9. + i))), zero, float4(c * .9, 3), u);
            }
            // Sparks of plankton in the wake.
            float x = mix(-4.2, 4.2, h1) , front = mix(-4.9, 5.4, pow(ease(6.55, 9.2, L), .95)), age = (front - x) / 3. + .1;
            float2 at = deepSeaUnview(float2(x + .20 * age * (h4 + .3) + .06 * sin(T * 3. + i), mix(-1.5, .7, h2) + .07 * sin(T * 2. + i * 2.)), u) - u.frame.xy;
            float lit = smoothstep(-.12, .05, age) * exp(-max(age, 0.) * 3.6) * (1 - ease(8.4, 9.1, L)) * step(6.4, L);
            if (lit < .01 || any(at < -20) || any(at > size + 20)) return piece(vid, zero, zero, zero, none, u);
            return piece(vid, at, float2(mix(1.4, 5., h3 * h3 * h3)), zero, float4(mix(float3(.10, .65, 1.), float3(.30, 1., .80), h4) * lit * 1.7, 1), u);
        }
        if (u.kind.x == wake || u.kind.x == ping || u.kind.x == done) {
            if (u.kind.x == wake) {
                // Small bubbles that the large one leaves behind.
                if (iid > 9000) return piece(vid, zero, zero, zero, none, u);
                float grow = max(T - .12, 0.) / 2.75, R = (u.origin.z / unit + .5) * (.16 * smoothstep(0., .16, grow) + .84 * grow * grow * (1.6 - .6 * grow));
                float far = sqrt(h1) * (u.origin.z / unit + .2), a = h2 * 6.2832, since = R - far;
                float2 at = u.origin.xy + unit * (far * float2(cos(a), sin(a)) + float2(.02 * sin(T * 8. + i), max(since, 0.) * .22)) - u.frame.xy;
                float lit = smoothstep(0., .05, since) * exp(-max(since, 0.) * 1.9) * (1 - ease(2.5, 3.2, T));
                if (lit < .01) return piece(vid, zero, zero, zero, none, u);
                return piece(vid, at, float2(mix(2., 20., pow(h3, 7.))), zero, float4(float3(.55, .95, 1.) * lit, 3), u);
            }
            if (u.kind.x == ping) {
                if (iid > 2600) return piece(vid, zero, zero, zero, none, u);
                float x = h1, born = .42 * sqrt(x) + .02, age = T - born;
                float2 way = u.origin.xy - u.from.xy, across = normalize(float2(-way.y, way.x) + 1e-4);
                bool isLast = iid > 1500;
                float2 at = u.from.xy + way * x + across * (h2 - .5) * unit * .13;
                if (isLast) { age = T - .42; float2 e = h4 < .6 ? float2(h1 * 2 - 1, h2 < .5 ? -1. : 1.) : float2(h2 < .5 ? -1. : 1., h1 * 2 - 1); at = u.origin.xy + e * u.from.zw + e * unit * .16 * (1 - exp(-max(age, 0.) * 4.)) * h3; }
                at.y += unit * .22 * max(age, 0.) * (.4 + h3);
                at.x += 5. * sin(T * 9. + i);
                float lit = step(0., age) * exp(-max(age, 0.) * 2.6) * (1 - ease(1.2, 1.65, T));
                if (lit < .01) return piece(vid, zero, zero, zero, none, u);
                return piece(vid, at - u.frame.xy, float2(mix(1.6, 10., h3 * h3 * h3)), zero, float4(float3(.60, .95, 1.) * lit, 3), u);
            }
            if (iid > 900) return piece(vid, zero, zero, zero, none, u);
            float age = T - h1 * 1.8, up = ease(0., 2.6, T - age * .5);
            float2 at = u.origin.xy + unit * float2((h2 - .5) * .22 + .02 * sin(T * 6. + i), mix(-.75, -.05, up) + age * (.10 + .2 * h3)) - u.frame.xy;
            float lit = step(0., age) * exp(-max(age, 0.) * 1.5) * (1 - ease(2.8, 3.8, T));
            if (lit < .01) return piece(vid, zero, zero, zero, none, u);
            return piece(vid, at, float2(mix(1.4, 8., h3 * h3 * h3)), zero, float4(float3(.45, 1., .90) * lit * .8, 3), u);
        }
        if (u.kind.x == act) {
            if (iid > 2200) return piece(vid, zero, zero, zero, none, u);
            float b = deepSeaBreath(T).x, near = h3 * h3;
            float2 at = float2(h1 * size.x + 10. * sin(T * .2 + i), fract(h2 - T * .002) * size.y + (30. + 90. * near) * b);
            float open = ease(1.5, 4., T) * (1 - ease(u.time.y - 4., u.time.y - 1.5, T));
            return piece(vid, at, float2(mix(1., 3.4, near)), zero, float4(float3(.25, .62, .75) * mix(.10, .34, near) * (.5 + .8 * b) * open, open > 0 ? 1. : 0.), u);
        }
        if (u.kind.x != away) return piece(vid, zero, zero, zero, none, u);
        DeepSeaScene s = deepSeaPlan(T);
        float open = ease(1.6, 3.2, T);
        if (iid >= 18000) {
            // Large flakes close by, out of focus, and much fine dust.
            float middle = smoothstep(20., 90., s.deep) * (1 - smoothstep(600., 800., s.deep)); bool isNear = iid % 60 == 0;
            if (middle <= 0 || iid > 23000) return piece(vid, zero, zero, zero, none, u);
            float par = isNear ? mix(.012, .022, h3) : mix(.003, .010, h3);
            float2 at = float2(fract(h1 + .02 * sin(T * .06 + i) + T * .0006 * (h4 - .3)), fract(h2 + s.deep * par + T * .001)) * (size + 80) - 40;
            float r = isNear ? mix(5., 20., h4 * h4) : mix(.8, 1.9, h4 * h4);
            float3 c = (deepSeaWater(float3(0, 1, 0), s.deep) * .9 + float3(.03, .10, .15)) * (isNear ? .10 : mix(.15, .75, h3));
            return piece(vid, at, float2(r), zero, float4(c * middle * open, 1), u);
        }
        if (iid < 6000) {
            // Snow in a box of water that goes along.
            float3 box = float3(26., 15., 26.);
            float3 p = (fract(float3(h1, h2, h3) + float3(.02 * sin(T * .05 + i), s.deep / box.y * .5 - T * .004, -s.ahead / box.z)) - .5) * box;
            float far = length(p);
            float3 v = deepSeaSpot(p, s.lift);
            float2 at = deepSeaUnview(v.xy, u) - u.frame.xy;
            if (far < .8 || any(at < -20) || any(at > size + 20)) return piece(vid, zero, zero, zero, none, u);
            float r = mix(.004, .016, h4 * h4 * h4) * v.z * unit, seen = min(r / .9, 1.);
            float3 c = (deepSeaWater(float3(0, 1, 0), s.deep) * .55 + float3(.50, .95, 1.15) * s.jellies * exp(-far * .16)) * exp(-far * .10) * smoothstep(13., 9., far);
            return piece(vid, at, float2(clamp(r, .9, 9.)), zero, float4(c * seen * seen * open * mix(1., .55, smoothstep(3., 9., r)), 1), u);
        }
        float day = 1 - smoothstep(180., 330., s.deep);
        if (day > 0) {
            return deepSeaShoal(vid, iid, h1, h2, h3, h4, T, s, open, false, u);
        }
        // Down there: clouds of plankton that flash when something touches them.
        float own = floor(i / 150.), round = 5. + 6. * hash1(own + 3.), age = fmod(T + hash1(own) * 40., round), nth = floor((T + hash1(own) * 40.) / round);
        float2 middle = float2((hash2(float2(own, nth)) - .5) * 7.8, hash2(float2(nth, own + 5.)) * 1.9 - 1.35);
        float a = 6.2832 * h1 + h2, l = sqrt(h2) * mix(.05, .26, hash1(own + 9.));
        float2 v = middle + float2(cos(a), sin(a) * .6) * l * (.55 + .45 * smoothstep(0., 2., age)) + .02 * float2(sin(T + i), cos(T * .8 + i));
        float2 at = deepSeaUnview(v, u) - u.frame.xy;
        float since = age - l * 5. - h3 * .5, lit = step(0., since) * exp(-max(since, 0.) * 2.2) * s.sparks;
        if (lit < .01 || iid > 13000 || any(at < -20) || any(at > size + 20)) return piece(vid, zero, zero, zero, none, u);
        return piece(vid, at, float2(mix(1.6, 5.5, h4 * h4 * h4)), zero, float4(mix(float3(.08, .45, 1.), float3(.16, .95, .90), hash1(own + 1.)) * lit * 2.2, 1), u);
    }
    """

    // MARK: Sounds

    static let sounds: [String: @Sendable () -> [Float]] = [
        "enter": { enterSound() },
        "away": {
            var a = Tone.Noise(3), f = Tone.Filter(), v = Tone.Voice(), w = Tone.Voice()
            return Tone.room(Tone.make(4.2, fade: 1.5) { t in
                let up = min(t / 1.4, 1) * exp(-t / 2.4)
                return f.next(a.next(), 90 + 420 * exp(-t * 0.9)) * 0.9 * up + (v.next(62 - 6 * t) + 0.5 * w.next(93 - 9 * t)) * 0.22 * up
            }, size: 2.6, wet: 0.45)
        },
        "wake": {
            // Air that rises, and opens.
            var a = Tone.Noise(5), f = Tone.Filter(), v = Tone.Voice(), low = Tone.Voice()
            let bubbles = drops(3.0, count: 60, seed: 8) { 0.2 + 2.4 * $0 }
            return Tone.room(Tone.make(3.2, fade: 0.8) { t in
                let i = Int(t * Tone.rate), swell = min(t / 0.02, 1) * exp(-t / 1.1)
                return f.next(a.next(), 200 + 1500 * min(t / 1.6, 1), ring: 0.25) * 0.42 * swell + low.next(48 + 10 * t) * 0.42 * exp(-t / 0.7) * min(t / 0.015, 1)
                    + v.next(t < 0.5 ? 196 : 293.7) * 0.05 * min(t / 0.4, 1) * exp(-t / 1.4) + (i < bubbles.count ? bubbles[i] : 0) * 0.30
            }, size: 1.8, wet: 0.34)
        },
        "done": {
            let notes: [(Double, Double)] = [(0, 392), (0.16, 587.3), (0.34, 880)]
            let bubbles = drops(1.6, count: 22, seed: 4) { 0.1 + 1.3 * $0 }
            return Tone.room(Tone.make(2.4, fade: 0.8) { t in
                let i = Int(t * Tone.rate)
                return notes.reduce(0.0) { sum, one in
                    let s = t - one.0
                    return s < 0 ? sum : sum + (Tone.sine(one.1, s) + 0.30 * Tone.sine(one.1 * 2.003, s) * exp(-s * 5)) * Tone.pluck(s, up: 0.012, down: 0.55) * 0.17
                } + (i < bubbles.count ? bubbles[i] : 0) * 0.22
            }, size: 2.2, wet: 0.42)
        },
        "alert": {
            // Steel under too much pressure, and two low calls.
            var a = Tone.Noise(9), f = Tone.Filter(), v = Tone.Voice(), w = Tone.Voice(), g = Tone.Voice()
            return Tone.room(Tone.make(3.0, fade: 0.7) { t in
                let call = Tone.pluck(t, up: 0.02, down: 0.42) + Tone.pluck(t - 0.75, up: 0.02, down: 0.55)
                let creak = f.next(a.next() * (0.5 + 0.5 * g.next(23 - 5 * t)), 310 - 50 * t, ring: 0.94) * 0.16 * exp(-t / 0.9)
                return (v.next(110 - 8 * t) + 0.55 * w.next(155.6 - 12 * t)) * 0.36 * call + creak + Tone.sine(41, t) * 0.4 * exp(-t / 0.8) * min(t / 0.01, 1)
            }, size: 1.8, wet: 0.36)
        },
        "ping": {
            var a = Tone.Noise(11), f = Tone.Filter(), v = Tone.Voice()
            let bubbles = drops(1.2, count: 26, seed: 21) { 0.42 + 0.6 * $0 }
            return Tone.room(Tone.make(1.3, fade: 0.4) { t in
                let i = Int(t * Tone.rate), rush = t < 0.42 ? min(t / 0.006, 1) * (0.32 + t) : 0.67 * exp(-(t - 0.42) * 9)
                return f.next(a.next(), 260 + 1700 * min(t / 0.42, 1) * exp(-max(0, t - 0.42) * 5), ring: 0.2) * 0.55 * rush
                    + (t > 0.42 ? v.next(150 * exp(-(t - 0.42) * 7) + 44) * 0.62 * exp(-(t - 0.42) * 7) : 0) + (i < bubbles.count ? bubbles[i] : 0) * 0.25
            }, size: 0.9, wet: 0.26)
        },
        "on": {
            let bubbles = drops(0.5, count: 5, seed: 31) { 0.01 + 0.3 * $0 }
            return Tone.room(bubbles.enumerated().map { i, one in
                let t = Double(i) / Tone.rate
                return Float(one * 0.6 + 0.22 * Tone.sine(520 + 900 * t, t) * Tone.pluck(t, up: 0.003, down: 0.05))
            }, size: 0.7, wet: 0.3)
        },
        "lock": {
            var a = Tone.Noise(13), f = Tone.Filter(), v = Tone.Voice()
            return Tone.room(Tone.make(0.9, fade: 0.3) { t in
                f.next(a.next(), 900 * exp(-t * 7) + 60) * 0.6 * min(t / 0.01, 1) * exp(-t * 3) + v.next(120 * exp(-t * 5) + 38) * 0.6 * min(t / 0.01, 1) * exp(-t * 4)
            }, size: 1.0, wet: 0.3)
        },
        "settle": {
            Tone.room(Tone.make(4.0, fade: 1.6) { t in
                [110.0, 164.8, 220.6].enumerated().reduce(0.0) { $0 + Tone.sine($1.1, t) * 0.10 / (1 + 0.5 * Double($1.0)) } * min(t / 1.2, 1) * exp(-t / 2.6)
            }, size: 2.4, wet: 0.45)
        },
        // A wave that comes, one that rests, one that goes.
        "in": { breathSound(4.0, from: 180, to: 900, notes: [146.8, 220], isOut: false) },
        "hold": {
            Tone.room(Tone.make(1.8, fade: 0.9) { t in (Tone.sine(293.7, t) + 0.35 * Tone.sine(440.4, t)) * 0.13 * min(t / 0.10, 1) * exp(-t / 0.7) }, size: 1.8, wet: 0.45)
        },
        "out": { breathSound(6.0, from: 820, to: 130, notes: [146.8, 110], isOut: true) },
    ]
    private static func breathSound(_ length: Double, from: Double, to: Double, notes: [Double], isOut: Bool) -> [Float] {
        var a = Tone.Noise(isOut ? 17 : 19), f = Tone.Filter(), g = Tone.Filter()
        return Tone.room(Tone.make(length, fade: 0.6) { t in
            let x = t / length, shape = isOut ? min(t / 0.5, 1) * pow(1 - x, 1.2) : pow(sin(.pi * min(x * 0.62 + 0.02, 1)), 1.6)
            let air = g.next(f.next(a.next(), from * pow(to / from, x)), 1400)
            return air * 0.75 * shape + notes.reduce(0.0) { $0 + Tone.sine($1, t) + 0.25 * Tone.sine($1 * 2.004, t) } * 0.065 * shape
        }, size: 1.6, wet: 0.35)
    }
    /// Bubbles: each a short tone that goes up as it gets free.
    private static func drops(_ length: Double, count: Int, seed: UInt64, _ when: (Double) -> Double) -> [Double] {
        var out = [Double](repeating: 0, count: Int(length * Tone.rate)), noise = Tone.Noise(seed)
        for _ in 0..<count {
            let start = when((noise.next() + 1) / 2), size = pow((noise.next() + 1) / 2, 2), pitch = 1500 - 1150 * size, long = 0.03 + 0.09 * size, loud = 0.25 + 0.6 * size
            var phase = 0.0
            let first = Int(start * Tone.rate)
            for i in 0..<Int(long * 4 * Tone.rate) where first + i < out.count {
                let t = Double(i) / Tone.rate
                phase += pitch * (1 + 2.4 * t / (long * 4)) / Tone.rate
                out[first + i] += sin(2 * .pi * phase) * loud * min(t / 0.002, 1) * exp(-t / long)
            }
        }
        return out
    }
    /// In time with the picture: the edges break at 0.1, the water closes at 3.2, the reef is there from 4 to 24, the whale looks in at 26, open at 29.
    private static func enterSound() -> [Float] {
        var a = Tone.Noise(1), b = Tone.Noise(2), c = Tone.Noise(3), rush = Tone.Filter(), spray = Tone.Filter(), deep = Tone.Filter(), wake = Tone.Filter()
        var v = Tone.Voice(), mother = Tone.Voice(), high = Tone.Voice(), calf = Tone.Voice(), last = Tone.Voice()
        let length = 29.4, music = tune(length), bubbles = drops(length, count: 420, seed: 77) { $0 < 0.4 ? 0.9 + 9 * $0 : $0 < 0.65 ? 5 + 72 * ($0 - 0.4) : 22.6 + 14 * ($0 - 0.65) }
        func ease(_ from: Double, _ to: Double, _ t: Double) -> Double { let x = min(max((t - from) / (to - from), 0), 1); return x * x * (3 - 2 * x) }
        return Tone.room(Tone.make(length, fade: 0.8) { t in
            let i = Int(t * Tone.rate), n = a.next()
            var x = 0.0
            // The edges give way.
            if t < 2 { for (at, loud) in [(0.10, 0.9), (0.22, 0.6), (0.41, 0.8), (0.63, 0.5)] where t > at { x += b.next() * exp(-(t - at) * 38) * loud * 0.5 } }
            if t < 4 { x += v.next(72 * exp(-max(0, t - 0.1) * 2.4) + 34) * 0.5 * ease(0.08, 0.12, t) * exp(-max(0, t - 0.1) * 2.2) }
            // Water, brighter in the air than once it is over the ears.
            let flood = ease(0.08, 0.5, t) * (1 - 0.88 * ease(2.8, 3.5, t)) * (1 - 0.6 * ease(3.5, 6, t))
            x += rush.next(n, 420 + 1500 * ease(0.1, 2.2, t) * (1 - ease(2.6, 3.3, t)) - 200 * ease(2.9, 3.4, t)) * 0.62 * flood * (0.8 + 0.2 * sin(t * 7.1) * sin(t * 3.3))
            x += (n - spray.next(n, 3200)) * 0.10 * flood * (1 - ease(2.6, 3.1, t))
            // Under water it hums, soft and low.
            x += deep.next(c.next(), 110) * 0.45 * ease(3, 5, t) * (1 - ease(27, 29, t))
            // The mother sings, the calf answers, and at the end she says hello from near.
            let one = ease(12.6, 13.3, t) * (1 - ease(14.6, 15.6, t))
            if one > 0 { let f = 196 + 98 * ease(12.8, 14.0, t) - 74 * ease(14.2, 15.4, t) + 2.2 * sin(t * 26); x += (mother.next(f) + 0.35 * high.next(f * 2.005)) * 0.12 * one }
            let two = ease(16.4, 16.7, t) * (1 - ease(17.4, 18.0, t))
            if two > 0 { x += calf.next(392 + 196 * ease(16.5, 17.1, t) - 90 * ease(17.2, 17.9, t) + 5 * sin(t * 33)) * 0.085 * two }
            let near = ease(24.8, 25.5, t) * (1 - ease(26.8, 27.8, t))
            if near > 0 { let f = 147 + 73 * ease(25.0, 26.0, t) - 50 * ease(26.4, 27.6, t) + 1.8 * sin(t * 24); x += last.next(f) * 0.20 * near }
            // Its wake, from one side to the other.
            x += wake.next(n, 160 + 900 * ease(26.4, 27.6, t) * (1 - ease(27.8, 29.2, t)), ring: 0.2) * 0.42 * ease(26.4, 27.3, t) * (1 - ease(27.7, 29.2, t))
            return x * 0.72 + (i < bubbles.count ? bubbles[i] : 0) * 0.15 + (i < music.count ? music[i] : 0)
        }, size: 1.6, wet: 0.28)
    }
    /// A small tune of our own on something like a music box, over slow chords.
    private static func tune(_ length: Double) -> [Double] {
        var out = [Double](repeating: 0, count: Int(length * Tone.rate))
        func add(_ note: Double, at start: Double, long: Double, _ sound: (Double, Double) -> Double) {
            let pitch = 440 * pow(2, (note - 69) / 12), first = Int(start * Tone.rate)
            for i in 0..<Int(long * Tone.rate) where first + i < out.count { out[first + i] += sound(pitch, Double(i) / Tone.rate) }
        }
        let beat = 0.5, begin = 4.6
        for (bar, chord) in [[50.0, 57, 62, 66], [55, 59, 62, 67], [47, 54, 59, 62], [57, 61, 64, 69], [50, 57, 62, 66], [55, 59, 62, 67], [57, 61, 64, 67], [50, 57, 62, 66], [55, 59, 62, 66], [50, 57, 62, 69]].enumerated() {
            for note in chord { add(note, at: begin - 0.4 + Double(bar) * 4 * beat, long: 3.2) { f, t in Tone.sine(f, t) * 0.020 * min(t / 0.8, 1) * min((3.2 - t) / 1.2, 1) } }
        }
        // Note, and on which beat.
        let melody: [(Double, Double)] = [(74, 0), (78, 1), (81, 1.5), (79, 2.5), (78, 3.5), (79, 4), (83, 5), (81, 5.5), (79, 6.5), (74, 7.5), (78, 8), (81, 9), (86, 9.5), (85, 10.5), (83, 11.5), (81, 12), (76, 13), (79, 13.5), (78, 14.5), (76, 15.5),
            (74, 16), (78, 17), (81, 17.5), (86, 18.5), (85, 19.5), (83, 20), (79, 21), (83, 21.5), (88, 22.5), (86, 23.5), (85, 24), (81, 25), (79, 25.5), (76, 26.5), (73, 27.5), (74, 28), (81, 29), (86, 30), (83, 32), (81, 33), (78, 34), (74, 36), (81, 37), (86, 38)]
        for (note, on) in melody {
            add(note, at: begin + on * beat, long: 1.8) { f, t in (Tone.sine(f, t) + 0.28 * Tone.sine(f * 3.01, t) * exp(-t * 9) + 0.12 * Tone.sine(f * 2, t)) * 0.085 * min(t / 0.004, 1) * exp(-t * 2.6) * min((1.8 - t) / 0.2, 1) }
        }
        return out
    }
}
