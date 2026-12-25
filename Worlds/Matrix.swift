import AppKit
import MetalKit

// Code that rains on a world nobody can see. The world shows only where the code lands on it and runs down it.
// The signs stand still and light falls through them. Some of the rain is what the AIs really do.

extension World {
    static var matrix: World {
        World(
            key: "matrix",
            color: NSColor(red: 0.22, green: 0.95, blue: 0.48, alpha: 1), second: NSColor(red: 0.80, green: 1, blue: 0.90, alpha: 1),
            hello: "The code is falling.", voice: (0.86, 0.47), board: "Code Vessels", shader: MatrixCode.shader,
            enter: 8.8, wake: 2.9, done: 3.4, alert: 3.4, ping: 1.5, act: 9, opens: 5.5,
            backRate: 20, panelRate: 30,
            glow: (show: [0.75, 0.40], back: [0.35, 0.22], panel: [0.50, 0.24]),
            dust: [.show: 14400, .back: 1600],
            sounds: MatrixSound.all,
            marks: MatrixPanel.marks, write: MatrixPanel.write, writes: [.panel],
            power: { MatrixPower($0) })
    }
}

/// Puts the words of the AIs into the rain.
@MainActor final class MatrixPower: Power {
    private static var signs: MTLTexture?, land: MTLTexture?
    /// Letters for the shader. Three rows for each AI: title, project, what it does. Row 36: news.
    private var strip: MTLTexture?
    private var rows: [String] = [], isStale = true
    private var headline = ""
    private var doing: [String: String] = [:]
    /// When an AI last began something else, and its place in the list.
    private var changed = (at: -100.0, row: 0), isPretending = false
    private var content = Board.Content()
    static let wide = 128, high = 64

    override func update(_ content: Board.Content) {
        self.content = content
        let all = content.sessions.prefix(12)
        for (index, one) in all.enumerated() {
            guard let now = one.doing, doing[one.id] != now else { continue }
            if doing[one.id] != nil { changed = (CACurrentMediaTime(), index) }
        }
        doing = Dictionary(all.compactMap { one in one.doing.map { (one.id, $0) } }, uniquingKeysWith: { $1 })
        let new = all.flatMap { [$0.title, $0.project, $0.doing ?? Say.state($0, at: content.now)] } + [String](repeating: "", count: 36 - all.count * 3) + [headline]
        if new != rows { (rows, isStale) = (new, true) }
    }
    override func news(_ sessions: [Agents.Session]) -> Bool {
        headline = (sessions.first { $0.state == .stopped } ?? sessions.first)?.title ?? ""
        update(content)
        return false
    }
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        let age = isPretending ? 3.5 : time - changed.at
        return (SIMD4(age >= 0 && age < 60 ? Float(age) : -1, Float(changed.row), Float(min(content.sessions.count, 12)), 0), SIMD4())
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        if Self.signs == nil { Self.signs = MatrixSigns.texture(device) }
        if Self.land == nil { Self.land = MatrixLand.texture(device) }
        if isStale || strip == nil { (strip, isStale) = (spell(device), false) }
        guard let signs = Self.signs, let land = Self.land, let strip else { return [] }
        return [signs, strip, land]
    }
    /// A new one each time, because the chip may still read the old one.
    private func spell(_ device: MTLDevice) -> MTLTexture? {
        var bytes = [UInt8](repeating: 64, count: Self.wide * Self.high)
        for (row, words) in rows.enumerated() {
            let plain = words.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).uppercased().unicodeScalars.prefix(120)
            for (index, letter) in plain.enumerated() {
                // Letters of other alphabets become signs.
                bytes[row * Self.wide + index] = (32...95).contains(letter.value) ? UInt8(letter.value + 32) : UInt8(letter.value % 64)
            }
            bytes[row * Self.wide + 127] = UInt8(plain.count)
        }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: Self.wide, height: Self.high, mipmapped: false)
        let texture = device.makeTexture(descriptor: form)
        texture?.replace(region: MTLRegionMake2D(0, 0, Self.wide, Self.high), mipmapLevel: 0, withBytes: bytes, bytesPerRow: Self.wide)
        return texture
    }
    override var commands: [Command] {
        [Command(title: "Show the Code", heard: ["show the code", "show me the code"]) { [weak self] in
            self?.host.effect(.act, at: nil, from: nil, size: .zero)
            self?.host.sound("rain", volume: 0.6)
        }, Command(title: "Read the Code", heard: ["read the code", "read me the code"]) { [weak self] in self?.read() }]
    }
    /// The rain, spoken: what each AI does right now.
    private func read() {
        let busy = content.sessions.filter { $0.state == .working }
        guard !busy.isEmpty else { return host.speak("No A.I. is working right now.") }
        host.speak(busy.prefix(4).map { "\($0.project): \($0.isWaiting ? "waits for a command" : $0.doing ?? Say.state($0, at: content.now))." }.joined(separator: " "))
    }
    override func pretend(_ what: String) {
        func many(_ count: Int) {
            let old = content.sessions
            var new = content
            new.sessions = (0..<count).map { index in
                let one = old[index % old.count]
                return .init(id: "p\(index)", title: one.title, project: one.project, state: one.state, date: one.date, helpers: one.helpers, left: one.left, isWaiting: one.isWaiting, progress: index % 4 == 3 ? nil : one.progress, doing: one.doing)
            }
            override = new
            update(new)
        }
        switch what {
        case "none": override = Board.Content(knowsCalendar: true, processor: 0.1, memory: 0.4, now: content.now); update(override!)
        case "one": many(1)
        case "three": many(3)
        case "eight": many(8)
        case "twelve": many(12)
        case "action": isPretending = true
        case "news": headline = content.sessions.first?.title ?? ""; update(content)
        default: break
        }
    }
    /// Only for pictures in a check: shown instead of the real ones.
    private(set) var override: Board.Content?
}

/// The signs: 64 of an alphabet of its own, and 64 letters, digits and points, in 16 columns.
@MainActor private enum MatrixSigns {
    static let cell = 128
    static func texture(_ device: MTLDevice) -> MTLTexture? {
        let w = cell * 16, h = cell * 8
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setFillColor(gray: 1, alpha: 1)
        context.setShouldSmoothFonts(false)
        for index in 0..<128 {
            context.saveGState()
            // Cells are shown narrower than they are high, so all is drawn wider here.
            context.translateBy(x: CGFloat(index % 16 * cell), y: CGFloat(h - (index / 16 + 1) * cell))
            context.scaleBy(x: 128.0 / 96, y: 1)
            if index < 64 { sign(context, frame: index % 8, mark: index / 8) } else { letter(context, UnicodeScalar(UInt8(index - 32))) }
            context.restoreGState()
        }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: form), let data = context.data else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w)
        if let buffer = device.makeCommandQueue()?.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        return texture
    }
    private static func letter(_ context: CGContext, _ one: UnicodeScalar) {
        let font = Canvas.font(104, .semibold, design: .monospaced)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(Character(one)), attributes: [.font: font, .foregroundColor: NSColor.white]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: 48 - width / 2, y: 27)
        CTLineDraw(line, context)
    }
    /// A frame of heavy strokes and a mark of light ones, in 96 x 128.
    private static func sign(_ c: CGContext, frame: Int, mark: Int) {
        func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat = 10.5) {
            c.setLineWidth(width)
            c.move(to: CGPoint(x: points[0].0, y: points[0].1))
            points.dropFirst().forEach { c.addLine(to: CGPoint(x: $0.0, y: $0.1)) }
            c.strokePath()
        }
        func curve(_ a: (CGFloat, CGFloat), _ by: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ width: CGFloat = 10.5) {
            c.setLineWidth(width)
            c.move(to: CGPoint(x: a.0, y: a.1))
            c.addQuadCurve(to: CGPoint(x: b.0, y: b.1), control: CGPoint(x: by.0, y: by.1))
            c.strokePath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat) {
            c.move(to: CGPoint(x: x - 8, y: y)); c.addLine(to: CGPoint(x: x, y: y + 9)); c.addLine(to: CGPoint(x: x + 8, y: y)); c.addLine(to: CGPoint(x: x, y: y - 9)); c.fillPath()
        }
        c.setLineCap(.butt)
        c.setLineJoin(.miter)
        switch frame {
        case 0: line([(48, 112), (48, 44)]); curve((48, 46), (48, 20), (18, 20))
        case 1: line([(18, 100), (76, 100), (76, 60)]); curve((76, 62), (76, 24), (34, 18))
        case 2: line([(22, 108), (22, 20)]); line([(22, 74), (58, 74), (78, 20)])
        case 3: line([(20, 20), (20, 96), (76, 96), (76, 20)])
        case 4: curve((18, 108), (18, 30), (78, 34)); line([(76, 108), (76, 58)])
        case 5: line([(74, 110), (24, 52), (24, 20), (78, 20)])
        case 6: line([(16, 104), (80, 104)]); line([(26, 64), (70, 64)]); line([(48, 64), (48, 22), (80, 22)])
        default: curve((78, 100), (14, 112), (20, 62)); curve((20, 64), (24, 16), (78, 30))
        }
        switch mark {
        case 1: dot(frame == 3 ? 48 : 62, frame == 3 || frame == 1 ? 70 : 88)
        case 2: line([(10, 82), (40, 82)], 7)
        case 3: line([(60, 42), (86, 56)], 7)
        case 4: dot(62, 44); dot(40, 118 - 6)
        case 5: line([(30, 38), (66, 38)], 7); line([(30, 52), (66, 52)], 7)
        case 6: curve((56, 88), (92, 84), (84, 112), 7)
        case 7: line([(36, 118), (36, 84)], 7); dot(58, 60)
        default: break
        }
    }
}

/// How high the pillars of the world are: a city, a canyon and a swell, in 256 x 256 cells that repeat.
@MainActor private enum MatrixLand {
    static func texture(_ device: MTLDevice) -> MTLTexture? {
        let n = 256
        func random(_ x: Int, _ y: Int, _ s: Int) -> Float {
            var k = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263 &+ s &* 2147483 &+ 1013904223)
            k = (k ^ (k >> 13)) &* 1274126177
            return Float((k ^ (k >> 16)) % 65536) / 65536
        }
        func noise(_ x: Int, _ y: Int, _ size: Int, _ s: Int) -> Float {
            let m = n / size, i = x / size, j = y / size, u = Float(x % size) / Float(size), v = Float(y % size) / Float(size)
            let a = u * u * (3 - 2 * u), b = v * v * (3 - 2 * v)
            let low = random(i, j, s) * (1 - a) + random((i + 1) % m, j, s) * a, high = random(i, (j + 1) % m, s) * (1 - a) + random((i + 1) % m, (j + 1) % m, s) * a
            return low * (1 - b) + high * b
        }
        var all = [SIMD4<Float>](repeating: SIMD4(), count: n * n)
        for y in 0..<n {
            let z = Float(y) + 0.5, middle = MatrixLand.path(z)
            for x in 0..<n {
                let away = abs(Float(x) + 0.5 - middle), r = random(x, y, 1), district = noise(x, y, 16, 2)
                // Streets every few blocks, and an avenue where the camera flies.
                let isStreet = x % 5 == 0 || y % 7 == 0
                let rise = min(1, max(0, (away - 1.5) / 6)), tall = random(x / 2, y / 2, 5)
                var city: Float = isStreet ? 0 : 0.5 + 0.9 * r + (0.25 + 0.75 * rise) * (1.8 * tall + pow(r, 4) * 6 + max(0, district - 0.42) * 14 * tall)
                if away < 1.7 { city = 0 }
                let ridge = 1 - abs(2 * noise(x, y, 32, 3) - 1), rough = noise(x, y, 8, 4)
                var canyon = max(0, ridge * 5.2 + rough * 2.6 - 1.6)
                canyon = (canyon * 1.6).rounded(.down) / 1.6 * min(1, max(0, (away - 1.4) / 7)) + 0.12 * r
                let stone: Float = random(x, y, 7) > 0.985 && away > 2.5 ? 5 + 4 * r : 0
                all[y * n + x] = SIMD4(city, canyon, stone, r)
            }
        }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: n, height: n, mipmapped: false)
        let texture = device.makeTexture(descriptor: form)
        texture?.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: all, bytesPerRow: n * 16)
        return texture
    }
    /// The same as `matrixPath` in the shader.
    static func path(_ z: Float) -> Float { 128 + 7 * sin(z * 2 * .pi / 128) + 3 * sin(z * 2 * .pi / 64 + 1) }
}

/// The live screen: a glass vessel for each AI, filled by its own words up to where its work is.
@MainActor private enum MatrixPanel {
    /// The vessel, and the block under it with the words.
    static func places(_ count: Int, _ size: CGSize) -> [(vessel: CGRect, block: CGRect)] {
        guard count > 0 else { return [] }
        let k = min(size.width / 1920, size.height / 1080), rows = count > 6 ? 2 : 1, each = rows == 2 ? (count + 1) / 2 : count
        let left = 575 * k, right = size.width - 60 * k, gap = (each > 4 ? 26 : 40) * k
        let wide = min(360 * k, (right - left - gap * CGFloat(each - 1)) / CGFloat(each)), begin = left + (right - left - wide * CGFloat(each) - gap * CGFloat(each - 1)) / 2
        let floor = 78 * k, high = (size.height - floor - 40 * k) / CGFloat(rows), block = (rows == 2 ? 186 : 208) * k
        return (0..<count).map { index in
            let row = index / each, x = begin + CGFloat(index % each) * (wide + gap), y = floor + CGFloat(rows - 1 - row) * high
            return (CGRect(x: x, y: y + block, width: wide, height: high - block - (rows == 2 ? 34 : 46) * k), CGRect(x: x, y: y, width: wide, height: block))
        }
    }
    /// Four for each AI: the two that all worlds have, the vessel (middle and half its size), and how high its block is.
    static func marks(_ place: Place, _ content: Board.Content, _ power: Power, _ size: CGSize) -> [SIMD4<Float>] {
        let content = (power as? MatrixPower)?.override ?? content
        let all = World.marks(content), boxes = place == .panel ? places(all.count / 2, size) : []
        return (0..<all.count / 2).flatMap { index -> [SIMD4<Float>] in
            let one = boxes.indices.contains(index) ? boxes[index] : (vessel: CGRect.zero, block: CGRect.zero), v = one.vessel
            return [all[index * 2], all[index * 2 + 1], SIMD4(Float(v.midX), Float(v.midY), Float(v.width / 2), Float(v.height / 2)), SIMD4(Float(one.block.height), 0, 0, 0)]
        }
    }
    static func lines(_ words: String, _ font: NSFont, wide: CGFloat, most: Int) -> [String] {
        let text = words as NSString, setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: font, .kern: 0]))
        var at = 0, all: [String] = []
        while at < text.length, all.count < most - 1 {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, at, Double(wide)))
            all.append(text.substring(with: NSRange(location: at, length: count)).trimmingCharacters(in: .whitespaces))
            at += count
        }
        if at < text.length { all.append(text.substring(from: at)) }
        return all
    }
    static func write(_ canvas: Canvas, _ content: Board.Content, _ power: Power) {
        let content = (power as? MatrixPower)?.override ?? content
        let k = canvas.unit, left = 64 * k, wide = 430 * k, high = canvas.size.height
        let white = NSColor(red: 0.90, green: 1, blue: 0.94, alpha: 1), soft = NSColor(red: 0.60, green: 0.90, blue: 0.72, alpha: 1)
        // The shader fills the clock with signs: red says where it is.
        canvas.text(Say.clock(content.now), Canvas.font(172 * k, .bold).fixedDigits, NSColor(red: 1, green: 0, blue: 0, alpha: 1), x: left - 8 * k, y: high - 200 * k, wide: 490 * k, spread: -4 * k)
        canvas.text(Say.day(content.now), Canvas.font(29 * k, .semibold), white, x: left, y: high - 262 * k, wide: wide)
        canvas.text(Say.summary(content), Canvas.font(20 * k, .medium), soft, x: left, y: high - 296 * k, wide: wide)
        var y = high - 392 * k
        canvas.text("Next", Canvas.font(20 * k, .semibold), soft, x: left, y: y)
        y -= 40 * k
        if content.events.isEmpty { canvas.text(content.knowsCalendar ? "No appointments" : "Calendar is not allowed", Canvas.font(24 * k, .medium), white, x: left, y: y, wide: wide) }
        for one in content.events.prefix(4) {
            canvas.text(Say.time(one.start), Canvas.font(20 * k, .medium).fixedDigits, soft, x: left, y: y, wide: 112 * k)
            canvas.text(one.title, Canvas.font(24 * k, .semibold), white, x: left + 120 * k, y: y, wide: wide - 120 * k)
            y -= 42 * k
        }
        for (name, share, at) in [("Processor", content.processor, 236.0), ("Memory", content.memory, 136.0)] {
            canvas.text(name, Canvas.font(20 * k, .medium), soft, x: left, y: at * k)
            canvas.text(Say.percent(share), Canvas.font(24 * k, .semibold).fixedDigits, white, x: left + 400 * k, y: at * k, .right)
        }
        let boxes = places(min(content.sessions.count, 12), canvas.size)
        for (one, box) in zip(content.sessions, boxes) {
            let area = box.block.insetBy(dx: (boxes.count > 4 ? 13 : 20) * k, dy: 0), isTight = boxes.count > 6
            let isWide = area.width > 260 * k, big = Canvas.font((isWide ? 27 : 24) * k, .semibold), small = Canvas.font(18 * k, .medium)
            let state = one.isWaiting ? NSColor(red: 1, green: 0.80, blue: 0.42, alpha: 1) : one.state == .working ? NSColor(red: 0.46, green: 1, blue: 0.62, alpha: 1) : one.state == .finished ? NSColor(red: 0.72, green: 0.95, blue: 1, alpha: 1) : NSColor(red: 1, green: 0.55, blue: 0.48, alpha: 1)
            var y = box.block.maxY - (isTight ? 31 : 38) * k
            for line in lines(one.title, big, wide: area.width, most: 2) { canvas.text(line, big, white, x: area.minX, y: y, wide: area.width); y -= 30 * k }
            canvas.text(one.project, small, soft, x: area.minX, y: y, wide: area.width - 56 * k)
            if let progress = one.progress { canvas.text(Say.percent(progress), Canvas.font(18 * k, .bold).fixedDigits, white, x: area.maxX, y: y, .right) }
            y -= 26 * k
            let words = lines((isTight ? Say.state(one, at: content.now).replacingOccurrences(of: "ETA about ", with: "ETA ") : Say.state(one, at: content.now)).capitalizedFirst, small, wide: area.width, most: 2)
            for line in words { canvas.text(line, small, state, x: area.minX, y: y, wide: area.width); y -= 23 * k }
            y -= 3 * k
            if let doing = one.doing, one.state == .working {
                for line in lines(doing, small, wide: area.width, most: isTight ? max(1, 3 - words.count) : 2) { canvas.text(line, small, white, x: area.minX, y: y, wide: area.width); y -= 23 * k }
            }
        }
    }
}
private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
private extension NSFont {
    /// All digits as wide as each other, so that nothing jumps.
    var fixedDigits: NSFont {
        let form = fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]])
        return NSFont(descriptor: form, size: pointSize) ?? self
    }
}

/// Grains like glass, each one a sign that lands, over something very deep.
private enum MatrixSound {
    static let notes = [220.0, 277.2, 329.6, 440, 493.9, 554.4, 659.3, 880, 987.8, 1108.7, 1318.5, 1760]
    /// Many short plucks. `when` says how many a second there are, and how loud.
    static func grains(_ into: inout [Double], seed: UInt64, high: ClosedRange<Double> = 0...1, when: (Double) -> (many: Double, loud: Double)) {
        var noise = Tone.Noise(seed), t = 0.0
        let end = Double(into.count) / Tone.rate
        while t < end {
            let (many, loud) = when(t)
            t += max(0.002, -log(max(1e-4, abs(noise.next()))) / max(many, 0.5))
            guard loud > 0.001, t < end else { continue }
            let pick = high.lowerBound + abs(noise.next()) * (high.upperBound - high.lowerBound), f = notes[min(11, Int(pick * 12))] * (1 + noise.next() * 0.006)
            let long = 0.03 + 0.10 * abs(noise.next()), gain = loud * (0.3 + 0.7 * abs(noise.next())), first = Int(t * Tone.rate)
            let a = 2 * Double.pi * f / Tone.rate, b = a * 2.76
            for i in 0..<Int(long * 5 * Tone.rate) where first + i < into.count {
                let s = Double(i) / Tone.rate
                into[first + i] += gain * min(1, s / 0.0015) * (sin(a * Double(i)) * exp(-s / long) + 0.35 * sin(b * Double(i)) * exp(-s / long * 3))
            }
        }
    }
    static func mix(_ length: Double, wet: Float, size: Double, fade: Double = 0.1, grains made: [Double] = [], _ wave: (Double) -> Double) -> [Float] {
        var index = 0
        let dry = Tone.make(length, fade: fade) { t in defer { index += 1 }; return wave(t) + (made.indices.contains(index) ? made[index] : 0) }
        return Tone.room(dry, size: size, wet: wet).map { $0 * 0.93 }
    }
    static func empty(_ length: Double) -> [Double] { [Double](repeating: 0, count: Int(length * Tone.rate)) }
    static func up(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = min(1, max(0, (t - a) / (b - a))); return x * x * (3 - 2 * x) }

    static let all: [String: @Sendable () -> [Float]] = [
        "enter": {
            var g = empty(8.6)
            grains(&g, seed: 3) { t in t < 2.4 ? (10 + 90 * t * t / 5, 0.05 + 0.05 * t) : t < 5.3 ? (60, 0.05) : t < 5.9 ? (1, 0) : (90 * (1 - up(6.2, 8.3, t)) + 1, 0.24 * (1 - up(6.6, 8.4, t))) }
            var a = Tone.Voice(), b = Tone.Voice(), c = Tone.Voice(), d = Tone.Voice(), hit = Tone.Voice(), wind = Tone.Noise(7), low = Tone.Filter(), air = Tone.Filter(), saws = Tone.Filter()
            return mix(8.6, wet: 0.36, size: 2.2, grains: g) { t in
                let rise = up(1.8, 5.35, t) * (t < 5.35 ? 1 : 0), fly = max(0, t - 2.2)
                var x = a.next(41) * 0.30 * up(0, 0.8, t) * (1 - up(5.2, 5.4, t))
                // Two voices that climb apart, and the wind of the fall.
                let pitch = 55 * pow(2, rise * 2.2)
                x += saws.next(b.saw(pitch) + c.saw(pitch * 1.503), 180 + 3200 * rise * rise, ring: 0.3) * 0.17 * rise
                _ = low.next(wind.next(), 240 + 3600 * rise * rise, ring: 0.55)
                x += low.middle * 0.30 * rise * rise
                // The rings that pass, at the same moments as in the picture.
                let ring = (2.2 * fly + 1.1 * fly * fly * fly) / 3, since = ring - ring.rounded(.down)
                if t > 2.6, t < 5.3 { x += d.next(74 - 24 * since) * exp(-since * 5) * 0.34 }
                let s = t - 5.35
                if s > 0 {
                    x += hit.next(29 + 74 * exp(-s * 7)) * exp(-s / 0.85) * min(1, s / 0.004) * 1.05
                    _ = air.next(wind.next(), 5200 * exp(-s * 1.4) + 200, ring: 0.1)
                    x += air.middle * exp(-s * 2.6) * 0.55
                    for (k, f) in [110.0, 164.8, 220, 277.2, 329.6, 493.9].enumerated() { x += Tone.sine(f * (1 + 0.0015 * sin(t * 3 + Double(k))), t) * 0.050 * min(1, s / 0.2) * exp(-s / 1.5) }
                }
                return x
            }
        },
        "wake": {
            var g = empty(2.4)
            grains(&g, seed: 11) { t in (70 * exp(-t * 1.2), 0.13 * exp(-t * 1.1)) }
            var a = Tone.Voice(), wind = Tone.Noise(5), f = Tone.Filter()
            return mix(2.4, wet: 0.34, size: 1.8, grains: g) { t in
                _ = f.next(wind.next(), 2600 * exp(-t * 1.8) + 130, ring: 0.4)
                var x = a.next(48 + 60 * exp(-t * 6)) * Tone.pluck(t, down: 0.6) * 0.7 + f.middle * 0.35 * Tone.pluck(t, up: 0.02, down: 0.55)
                for (k, f) in [220.0, 329.6, 440, 554.4].enumerated() { x += Tone.sine(f, t) * 0.07 * Tone.pluck(t - 0.35 - 0.09 * Double(k), up: 0.02, down: 0.8) }
                return x
            }
        },
        "away": {
            var g = empty(4)
            grains(&g, seed: 21, high: 0...0.7) { t in (60 * exp(-t * 0.5), 0.08 * (1 - up(1.5, 4, t))) }
            var a = Tone.Voice(), wind = Tone.Noise(9), f = Tone.Filter()
            return mix(4, wet: 0.45, size: 2.6, fade: 1, grains: g) { t in
                _ = f.next(wind.next(), 1800 * exp(-t * 0.9) + 90, ring: 0.5)
                return a.next(110 * exp(-t * 0.5) + 27) * 0.5 * min(1, t / 0.03) * exp(-t / 2.2) + f.middle * 0.3 * min(1, t / 0.05) * exp(-t / 1.4)
            }
        },
        "done": {
            var g = empty(1.8)
            grains(&g, seed: 31, high: 0.4...1) { t in (45 * exp(-t * 2.5), 0.06 * exp(-t * 2)) }
            return mix(1.8, wet: 0.38, size: 1.8, grains: g) { t in
                var x = Tone.sine(82.4, t) * Tone.pluck(t, down: 0.35) * 0.35
                for (k, f) in [329.6, 440, 554.4, 659.3].enumerated() { let s = t - Double(k) * 0.085; x += (Tone.sine(f, t) + 0.25 * Tone.sine(f * 2.76, t) * exp(-max(0, s) * 9)) * 0.17 * Tone.pluck(s, up: 0.004, down: 0.5) }
                return x
            }
        },
        "alert": {
            var a = Tone.Voice(), b = Tone.Voice(), c = Tone.Voice(), wind = Tone.Noise(3), f = Tone.Filter(), held = 0.0
            return mix(1.9, wet: 0.3, size: 1.5) { t in
                // A torn low chord: cut into uneven pieces.
                let piece = floor(t * 14), gate = sin(piece * 12.9898) * 43758.5453
                if gate - floor(gate) > 0.35 { held += (1 - held) * 0.01 } else { held *= 0.99 }
                let body = f.next(a.saw(58.3) + b.saw(61.7) + 0.6 * c.saw(87.3) + wind.next() * 0.5, 700 * exp(-t * 1.6) + 150, ring: 0.35)
                return body * 0.42 * min(1, t / 0.004) * exp(-t / 0.7) * (0.3 + 0.7 * held) + Tone.sine(46, t) * Tone.pluck(t, down: 0.4) * 0.6
            }
        },
        "ping": {
            var g = empty(0.9)
            grains(&g, seed: 41, high: 0.3...1) { t in t > 0.36 ? (70 * exp(-(t - 0.36) * 6), 0.13) : (40, 0.05) }
            var a = Tone.Voice(), wind = Tone.Noise(13), f = Tone.Filter()
            return mix(0.9, wet: 0.26, size: 0.9, grains: g) { t in
                _ = f.next(wind.next(), 500 + 5000 * t, ring: 0.5)
                let s = t - 0.4
                return f.middle * 0.35 * min(1, t / 0.015) * (t < 0.4 ? 1 : exp(-s * 18)) + (s > 0 ? a.next(52 + 90 * exp(-s * 22)) * Tone.pluck(s, up: 0.002, down: 0.13) * 0.9 : 0)
            }
        },
        "on": {
            var g = empty(0.5)
            grains(&g, seed: 51) { t in (50, 0.11 * exp(-t * 5)) }
            return mix(0.5, wet: 0.25, size: 0.8, grains: g) { t in Tone.sine(110, t) * Tone.pluck(t, down: 0.12) * 0.4 + Tone.sine(440, t) * Tone.pluck(t - 0.06, down: 0.2) * 0.2 + Tone.sine(659.3, t) * Tone.pluck(t - 0.12, down: 0.25) * 0.18 }
        },
        "lock": {
            var a = Tone.Voice(), wind = Tone.Noise(17), f = Tone.Filter()
            return mix(0.7, wet: 0.3, size: 1.2) { t in
                _ = f.next(wind.next(), 4000 * exp(-t * 14) + 80, ring: 0.3)
                return a.next(34 + 120 * exp(-t * 16)) * Tone.pluck(t, up: 0.003, down: 0.22) * 0.95 + f.middle * Tone.pluck(t, up: 0.002, down: 0.07) * 0.5
            }
        },
        "rain": {
            var g = empty(8.5)
            grains(&g, seed: 61) { t in (75 * up(0, 0.9, t) * (1 - up(6, 8.4, t)) + 2, 0.075 * (1 - up(6.5, 8.4, t))) }
            var a = Tone.Voice(), b = Tone.Voice(), wind = Tone.Noise(19), f = Tone.Filter()
            return mix(8.5, wet: 0.4, size: 2.2, fade: 1, grains: g) { t in
                let on = min(1, t / 0.02) * (1 - up(5.5, 8.4, t))
                _ = f.next(wind.next(), 900 + 300 * sin(t * 0.8), ring: 0.1)
                return (a.next(55) * 0.20 + b.next(82.4 + 0.3 * sin(t)) * 0.12 + f.middle * 0.06) * on + Tone.sine(41, t) * Tone.pluck(t, down: 0.5) * 0.5
            }
        },
    ]
}

private enum MatrixCode {
    static let shader = """
    constexpr sampler matrixSoft(filter::linear, mip_filter::linear, address::clamp_to_edge);

    // Sign `n`, `f` from 0 to 1 in its cell, y up. `px`: how many pixels the cell is high.
    float matrixInk(texture2d<float> signs, float n, float2 f, float px) {
        float2 c = float2(fmod(n, 16.), floor(n / 16.));
        f = clamp(f, .02, .98);
        return signs.sample(matrixSoft, (c + float2(f.x, 1 - f.y)) / float2(16, 8), level(clamp(log2(128. / max(px, 1.)) - .35, 0., 6.))).r;
    }
    // Which sign is in a cell now. Most change now and then, some all the time.
    float matrixSign(float2 cell, float t) {
        float h = hash2(cell + 3.7);
        return floor(hash3(float3(cell, floor(t * (h > .86 ? 7. : .3 + h * .5) + h * 37.))) * 63.99);
    }
    // Light that falls down a column of cells: how bright a cell is, and whether it is the head.
    float2 matrixFall(float col, float row, float t, float speed, float many) {
        float2 h = hash22(float2(col, 7.));
        float long_ = many * (.7 + 1.1 * h.x), x = (row + t * speed * (.55 + .9 * h.y)) / long_ + h.x * 31., n = floor(x), behind = (x - n) * long_;
        float strong = hash2(float2(col + 11., fmod(n, 512.)));
        strong = strong < .25 ? .12 : .35 + .65 * strong;
        // As phosphor: a quick fall and a long weak tail.
        float tail = .62 * exp(-behind * 7. / long_) + .38 / (1 + behind * .55);
        tail *= smoothstep(long_, long_ * .7, behind);
        return float2(tail * strong, exp(-behind * behind * .9) * strong);
    }
    float3 matrixGlow(float l, float head, float far) {
        float3 c = mix(float3(.10, 1., .40), float3(.03, .62, .56), far);
        return c * l * (.55 + .45 * l) + float3(.85, 1., .92) * head * 1.5;
    }
    uint matrixLetter(texture2d<uint> words, int row, int at) { return words.read(uint2(clamp(at, 0, 126), row)).r; }
    int matrixLong(texture2d<uint> words, int row) { return int(words.read(uint2(127, row)).r); }

    float3 matrixState(float s) { return s < .5 ? float3(.14, 1., .42) : s < 1.5 ? float3(.42, .86, 1.) : s < 2.5 ? float3(1., .12, .07) : float3(1., .62, .16); }

    // The world.

    float matrixPath(float z) { return 128 + 7 * sin(z * 6.2831853 / 128.) + 3 * sin(z * 6.2831853 / 64. + 1); }
    float3 matrixEye(float t, float speed) {
        float z = fmod(t * speed, 256.);
        return float3(matrixPath(z), 2.7 + .5 * sin(t * 6.2831853 / 90.), z);
    }
    float matrixHeading(float z) { return atan((matrixPath(z + 5) - matrixPath(z)) / 5) * .7; }
    // All screens are windows into one round picture. x: around, y: up.
    float2 matrixAngles(float2 p, constant World &u) {
        return (p - float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - .5 * min(u.all.w, 1100.))) / 1500.;
    }
    // Pillar by pillar from one land to the next.
    float matrixHeight(float4 l, float2 c, float t) {
        float x = fract(t / 360.) * 3, n = floor(x), f = smoothstep(0., 1., saturate((x - n - .72 - .16 * l.a) / .12));
        int a = int(n) % 3, b = (a + 1) % 3;
        float3 h = float3(l.r, l.g, 0);
        // The swell moves, the others stand.
        if (a == 2 || (b == 2 && f > 0)) h.z = l.b > 0 ? l.b : l.r <= 0 && l.g < .13 ? 0. : max(1.5 + .85 * sin(c.x * .42 + t * .5) + .95 * sin(c.y * .31 - t * .37 + 1.7 * sin(c.x * .19)), 0.) * step(.02, l.g);
        return mix(h[a], h[b], f);
    }
    // Goes from cell to cell. `rd.xz` has length 1, so this is a way along the ground. Below 0: nothing there.
    float matrixMarch(float3 ro, float3 rd, texture2d<float> land, float t, int steps, float far, thread float3 &n, thread float2 &cell, thread float &tall) {
        float2 c = floor(ro.xz), inv = 1. / select(rd.xz, float2(1e-5), abs(rd.xz) < 1e-5), s = sign(inv), next = (c + max(s, 0.) - ro.xz) * inv, add = abs(inv);
        for (int i = 0; i < steps; i++) {
            float out = min(next.x, next.y);
            float4 l = land.read(uint2(int2(c) & 255));
            float h = matrixHeight(l, c, t);
            if (h > .05) {
                float m = .03 + .10 * l.a * step(1.2, h);
                float2 a = (c + m - ro.xz) * inv, b = (c + 1 - m - ro.xz) * inv, lo = min(a, b), hi = max(a, b);
                float in = max(max(lo.x, lo.y), 0.), end = min(hi.x, hi.y);
                if (in < end) {
                    if (ro.y + rd.y * in < h) { n = lo.x > lo.y ? float3(-s.x, 0, 0) : float3(0, 0, -s.y); cell = c; tall = h; return in; }
                    float top = (h - ro.y) / rd.y;
                    if (rd.y < 0 && top < end) { n = float3(0, 1, 0); cell = c; tall = h; return top; }
                }
            }
            if (rd.y < 0 && -ro.y / rd.y < out) { n = float3(0, 1, 0); cell = c; tall = 0; return -ro.y / rd.y; }
            if (out > far || (rd.y > 0 && ro.y + rd.y * out > 16.)) break;
            if (next.x < next.y) { next.x += add.x; c.x += s.x; } else { next.y += add.y; c.y += s.y; }
        }
        return -1;
    }

    float matrixJoin(float a, float b, float k) { float h = saturate(.5 + .5 * (b - a) / k); return mix(b, a, h) - k * h * (1 - h); }
    // A whale, head along x, about 6 long.
    float matrixWhale(float3 p, float t) {
        float back = smoothstep(1.2, -3.2, p.x);
        p.y -= .34 * back * sin(t * .9 + p.x * .75);
        // Slim at the tail, widest behind the head, and a blunt round nose.
        float x = saturate((p.x + 3.1) / 5.7), nose = saturate((x - .56) / .44), r = .94 * (.10 + .90 * smoothstep(-.02, .64, x)) * sqrt(1 - pow(nose, 2.6));
        float3 q = p; q.y *= p.y < 0 ? 1.04 : 1.18;
        float d = (length(q.yz) - r) * mix(.72, .42, nose);
        d = max(d, abs(p.x + .25) - 2.88);
        // The tail, flat and swept back.
        float3 f = p - float3(-3.05, 0, 0); f.x += abs(f.z) * .55 - .15; f.y -= .22 * sin(t * .9 - 3.) * abs(f.z);
        float notch = smoothstep(.0, .3, abs(f.z));
        float fluke = (length(f / float3(.36 * (.5 + .5 * notch), .07, 1.25)) - 1) * .07;
        d = matrixJoin(d, max(fluke, length(f) - 1.5), .22);
        // The long fins, which row slowly.
        float3 g = float3(p.x - .95, p.y + .50, abs(p.z) - .55);
        float flap = .85 + .34 * sin(t * .55), sweep = .75;
        g.yz = float2(g.y * cos(flap) + g.z * sin(flap), g.z * cos(flap) - g.y * sin(flap));
        g.xz = float2(g.x * cos(sweep) + g.z * sin(sweep), g.z * cos(sweep) - g.x * sin(sweep));
        float tip = saturate(g.z / 2.1); g.x += .10 * sin(tip * 3.14) - .05;
        d = matrixJoin(d, max((length(g.xy / float2(.30 * (1.05 - .75 * tip), .075)) - 1) * .06, abs(g.z - 1.) - 1.05), .14);
        float3 e = p - float3(-1.45, .44, 0); e.x += e.y * 1.5;
        return matrixJoin(d, (length(e / float3(.30, .25, .045)) - 1) * .045, .13);
    }

    // The light of the code on a wall, a roof or a street. `far`: to the middle of the pillar, so that a wall has signs of one size.
    float3 matrixSurface(float3 p, float3 n, float2 cell, float tall, float d, float far, float t, float rich, float unit, float busy, texture2d<float> signs) {
        float size = .115, px = 1500. * size / max(far, .6) * unit;
        size *= exp2(clamp(ceil(log2(8.5 * unit / px)), 0., 5.));
        px = 1500. * size / max(d, .2) * unit;
        float2 g; float l = 0, head = 0;
        float squall = smoothstep(.22, .72, noise2(p.xz * .13 + float2(t * .05, -t * .07))), kind = hash2(cell + 31.);
        if (n.y > .5 && tall > .05) {
            // Where the rain hits: signs flash and go out.
            g = p.xz / float2(size * .75, size);
            float2 id = floor(g); float h = hash2(fmod(id, 311.)), x = fract(t * (.5 + h) + h * 17.);
            l = .22 + .9 * exp(-x * 5.) * step(.35, h); head = .6 * exp(-x * 16.) * step(.6, h);
            float2 m = abs(fract(p.xz) - .5); float edge = .5 - max(m.x, m.y);
            l += .55 * exp(-max(edge - .03, 0.) * 14.);
        } else if (n.y > .5) {
            g = float2(p.x / (size * .75), p.z / size);
            float2 f = matrixFall(floor(g.x), floor(g.y), t, 7. * .115 / size, 30.);
            l = f.x * .8; head = f.y * .6;
        } else {
            g = float2((n.x != 0 ? p.z : p.x) / (size * .75) + (n.x != 0 ? 57. : 0.), p.y / size);
            float2 f = matrixFall(floor(g.x) + cell.x * 3. * step(.5, abs(n.z)) + cell.y * 5. * step(.5, abs(n.x)), floor(g.y), t, 11. * .115 / size, 26.);
            float lit = n.x != 0 ? .62 : 1.;
            // Light gathers at the rim, and the feet stand in mist.
            l = (f.x * 1.5 + .55 * exp(-(tall - p.y) * 5.) + .10) * lit * (.5 + .5 * smoothstep(0., 1.6, p.y));
            head = f.y * lit;
            // Some pillars get far more of the rain than others.
            l *= .55 + .9 * kind * kind;
        }
        float2 id = fmod(abs(floor(g)), 512.);
        float ink = matrixInk(signs, matrixSign(id, t), fract(g), px), deep = 1 - exp(-d * .055), power_ = (.35 + 1.05 * squall) * busy;
        l *= power_; head *= power_;
        float3 c = matrixGlow(l, head, saturate(deep * .8 + step(.8, kind) * .5)) * ink * 1.35;
        // The wall itself is lit a little by its own signs.
        c += mix(float3(.015, .26, .12), float3(.01, .20, .19), deep) * (l * .42 + head * .12) + float3(.001, .010, .006);
        float2 m = abs(fract(p.xz) - .5);
        if (n.y < .5 && rich > .5) c += float3(.12, .9, .5) * .20 * power_ * exp(-abs(tall - p.y) * 1500. / d / 1.4);
        return c;
    }

    // `rich` 1: the walk-away scene. 0: behind windows.
    float3 matrixWorld(float2 ang, float t, float speed, float rich, float unit, float busy, texture2d<float> signs, texture2d<float> land) {
        float3 ro = matrixEye(t, speed);
        float yaw = ang.x + matrixHeading(ro.z) + .12 * sin(t * 6.2831853 / 120.);
        float3 rd = float3(sin(yaw), ang.y, cos(yaw)), n = 0;
        float2 cell = 0; float tall = 0, far = rich > .5 ? 60. : 21.;
        float d = matrixMarch(ro, rd, land, t, rich > .5 ? 64 : 24, far, n, cell, tall);
        float3 haze = float3(.003, .026, .020) + float3(.014, .105, .075) * exp(-abs(rd.y + .02) * 5.) * (.6 + .8 * noise2(float2(yaw * 2.2, t * .03)));
        float3 col = haze * .85;
        // The farthest rain, on the sky.
        if (d <= 0) {
            float2 g = float2(yaw * 1500. / 9., ang.y * 1500. / 12.), id = floor(g);
            float2 l = matrixFall(id.x, id.y, t, 9., 34.);
            col += matrixGlow(l.x * .20, l.y * .10, .8) * matrixInk(signs, matrixSign(fmod(abs(id), 512.), t), fract(g), 12. * unit) * exp(-max(ang.y, 0.) * 1.3);
        }
        if (d > 0) {
            float3 p = ro + rd * d;
            float3 light = matrixSurface(p, n, cell, tall, d, length(cell + .5 - ro.xz), t, rich, unit, busy, signs);
            if (rich > .5) {
                if (n.y > .5 && tall <= .05) {
                    // The streets are wet: what stands there is in them once more, blurred by drops.
                    float3 up = float3(rd.x, -rd.y, rd.z), m = 0; float2 other = 0; float high = 0;
                    up.xz = turn((noise2(p.xz * float2(9., 5.) + t * .4) - .5) * .05) * up.xz;
                    float e = matrixMarch(float3(p.x, .001, p.z), up, land, t, 22, 26., m, other, high);
                    if (e > 0 && m.y < .5) {
                        float3 q = float3(p.x, 0, p.z) + up * e;
                        light += matrixSurface(q, m, other, high, d + e, d + e, t, rich, unit * .55, busy, signs) * exp(-e * .08) * (.55 + .7 * noise2(p.xz * 3.1));
                    } else light += float3(.003, .024, .016);
                    // Rings where drops hit, near enough to be seen.
                    if (d < 14.) for (int k = 0; k < 2; k++) {
                        float2 a = p.xz * 2.6 + float(k) * 7.3, c = floor(a); float2 h = hash22(c + float(k) * 19.);
                        float x = fract(t * (.55 + .4 * h.x) + h.y * 9.), w; float2 o = fract(a) - .5 - (h - .5) * .35; w = length(o) - x * .34 + .02 * noise2(o * 14. + h * 9.);
                        light += float3(.22, 1., .62) * exp(-w * w * 9000.) * smoothstep(.30, .75, noise2(o * 9. + h * 31.)) * (1 - x) * (1 - x) * (1 - x) * .62 * smoothstep(14., 6., d) * smoothstep(0., .12, x);
                    }
                }
                // A ring of light that crosses everything now and then.
                float e = fract(t / 40.) * 40.;
                float2 from = ro.xz + (hash22(float2(floor(t / 40.), 3.)) - .5) * 26.;
                float w = length(p.xz - from) - e * 6., ring = exp(-w * w * 1.6) + .22 * exp(w * .35) * step(w, 0.);
                light = light * (1 + 5. * ring * exp(-e * .16)) + float3(.10, .80, .45) * ring * exp(-e * .16) * .16 * smoothstep(0., .4, e);
            }
            float clear = exp(-d * (rich > .5 ? .042 : .070));
            // The mist lies low.
            float mist = (1 - clear) * (.55 + .75 * exp(-p.y * .8));
            col = light * clear * (rich > .5 ? 1.45 : 1.) + haze * mist;
        }
        if (rich > .5) {
            float e = fract(t / 120. + .72) * 120.;
            if (e < 46.) {
                float around = mix(-2.9, 2.9, e / 46.), reach = 8.2 - 1.6 * sin(3.14159 * e / 46.), head0 = matrixHeading(ro.z);
                float a = around + head0;
                float3 at = ro + float3(sin(a) * reach, 1.35 + .5 * sin(e * .21), cos(a) * reach);
                float3 v = normalize(rd), o = ro - at;
                // Into its own directions: it swims along the circle, and leans a little.
                float2x2 r = turn(a);
                float3 lo = float3(o.xz * r, o.y).xzy, lv = float3(v.xz * r, v.y).xzy;
                float tilt = .16 * cos(e * .21);
                lo.xy = turn(-tilt) * lo.xy; lv.xy = turn(-tilt) * lv.xy;
                float b = dot(lo, lv), h = b * b - dot(lo, lo) + 3.7 * 3.7;
                if (h > 0) {
                    float s = max(-b - sqrt(h), 0.), end = -b + sqrt(h), near = 9;
                    bool hit = false;
                    for (int i = 0; i < 56 && s < end; i++) {
                        float q = matrixWhale(lo + lv * s, t);
                        near = min(near, q);
                        if (q < .006) { hit = true; break; }
                        s += max(q, .012);
                    }
                    float fade = smoothstep(0., 4., e) * smoothstep(46., 42., e);
                    float along = s * length(v.xz);
                    bool isHidden = d > 0 && along > d;
                    if (hit && !isHidden) {
                        float3 p = lo + lv * s; float2 k = float2(.012, 0);
                        float3 m = normalize(float3(matrixWhale(p + k.xyy, t) - matrixWhale(p - k.xyy, t), matrixWhale(p + k.yxy, t) - matrixWhale(p - k.yxy, t), matrixWhale(p + k.yyx, t) - matrixWhale(p - k.yyx, t)));
                        float down = atan2(abs(p.z), p.y), size = .066;
                        float2 g = float2(p.x / (size * .8) + 90., (3.2 - down) * .85 / size), id = floor(g);
                        float2 f = matrixFall(id.x + (p.z > 0 ? 200. : 0.), id.y, t, 13., 24.);
                        float ink = matrixInk(signs, matrixSign(id + 60., t), fract(g), 1500. * size / s * unit);
                        float rim = pow(saturate(1 + dot(m, lv)), 3.);
                        // Pleats under the throat.
                        float pleat = smoothstep(.2, 1.2, p.x) * smoothstep(-.1, -.4, p.y) * (.5 + .5 * sin(down * 46.));
                        float wet = .34 + .95 * saturate(m.y + .15);
                        float3 light = matrixGlow(f.x * wet * 2.3 + .42 * wet, f.y * wet * 1.2, .12) * (ink * 1.3 + .10) + float3(.10, .80, .50) * (rim * .75 + saturate(m.y) * .10 + pleat * .11);
                        light *= 1 - .9 * smoothstep(.060, .040, length(p.xy - float2(1.62, -.16)));
                        // The mouth.
                        light *= 1 - .75 * exp(-abs(p.y + .34 + .10 * (p.x - 1.5) * (p.x - 1.5) - .05 * p.x) * 60.) * smoothstep(1.35, 1.6, p.x);
                        col = mix(col, light * exp(-s * .030) + haze * .25, fade);
                    } else if (!isHidden) col += float3(.03, .22, .14) * exp(-near * 9.) * fade * .8;
                }
            }
        }
        return col;
    }

    // Rain in the air around the eye, for the two places that fly through the world.
    Dust matrixAir(uint vid, uint iid, constant World &u, float t, float speed, float rich) {
        float4 none = 0;
        uint many = rich > .5 ? 24 : 20;
        float s = float(iid / many), k = float(iid % many);
        float3 ro = matrixEye(t, speed);
        float2 h = hash22(float2(s, 1.)), h2 = hash22(float2(s, 2.));
        float box = 18., cellHigh = .15;
        float2 at = (fract(h - ro.xz / box) - .5) * box;
        // 256 is not a whole number of boxes, but nobody sees one jump in hours.
        float way = 9.5 / cellHigh, fall = (rich > .5 ? 24. : 5.) * (.6 + .8 * h2.x), x = t * fall / (way + 30.) + h2.y, row = floor(fract(x) * (way + 30.)) - k;
        if (row < 0 || row > way) return piece(vid, 0, 0, 0, none, u);
        float y = 9.5 - row * cellHigh - ro.y, dist = length(at);
        if (dist < 1.1) return piece(vid, 0, 0, 0, none, u);
        float yaw = atan2(at.x, at.y) - matrixHeading(ro.z) - .12 * sin(t * 6.2831853 / 120.);
        yaw -= 6.2831853 * floor(yaw / 6.2831853 + .5);
        float2 mid = float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - .5 * min(u.all.w, 1100.)) - u.frame.xy;
        float2 p = float2(yaw, y / dist) * 1500. + mid;
        // On a very wide wall the round picture begins again.
        if (p.x < -200) p.x += 6.2831853 * 1500.;
        if (p.x > u.frame.z + 200) p.x -= 6.2831853 * 1500.;
        float high = 1500. * cellHigh / dist, soft = abs(1. / dist - 1. / 4.6) * 74.;
        if (any(p < -high * 2) || any(p > u.frame.zw + high * 2)) return piece(vid, 0, 0, 0, none, u);
        float grow = 1 + soft / high * 1.1, light = k < .5 ? 1.5 : .62 * exp(-k * .24) + .16 * (1 - k / float(many));
        light *= smoothstep(1.1, 2.2, dist) * exp(-dist * .06) / (grow * grow) * (.4 + .6 * h.y);
        float3 c = k < .5 ? float3(.80, 1., .88) : float3(.12, 1., .42);
        float sign = floor(hash3(float3(s, row, floor(t * (k < 3 ? 12. : .7) + h.x * 9.))) * 63.99);
        return piece(vid, p, float2(high * .375, high * .5) * grow, float2(1, 0), float4(c * light * (rich > .5 ? 1. : .16), sign + 1 + 128 * floor(min(soft / high * 40., 200.))), u);
    }

    // A piece is a sign, more or less out of focus, or with an alpha below 1 a streak.
    fragment float4 matrixDustLight(Dust in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> signs [[texture(0)]]) {
        if (in.color.a < 1) { float r = length(in.at); return float4(in.color.rgb * exp(-r * r * 5.) * smoothstep(1., .8, r), 0); }
        float code = in.color.a - 1, soft = floor(code / 128.) / 40., n = code - 128. * floor(code / 128.), grow = 1 + soft * 1.1;
        float2 f = in.at * grow * .5 + .5;
        float ink = 0;
        if (all(f > 0) && all(f < 1)) ink = signs.sample(matrixSoft, (float2(fmod(n, 16.), floor(n / 16.)) + float2(f.x, 1 - f.y)) / float2(16, 8), level(clamp(log2(1 + soft * 26.) + .8, 0., 5.))).r;
        float r = length(in.at), disc = smoothstep(1., .72, r) * (.7 + .5 * smoothstep(.3, .85, r));
        return float4(in.color.rgb * mix(ink * grow, disc * .55, smoothstep(.15, .8, soft)), 0);
    }

    // The shows.

    // Columns of code eat the picture, from the origin outward. Cells since the head went by (below 0: not yet), and the column's place.
    float matrixEat(float2 p, constant World &u, float t, float reach, float2 cell) {
        float col = floor(p.x / cell.x);
        float wait = abs((col + .5) * cell.x - u.origin.x) / max(u.origin.z, 1.) * reach + .42 * hash2(float2(col, 5.));
        float s = max(t - wait, 0.), top = floor((u.frame.y + u.frame.w - p.y) / cell.y);
        return (s * 520. + s * s * 1500.) / cell.y - top - (t < wait ? 1. : 0.);
    }
    // Distance to the nearest window's edge, and whether it is inside one.
    float2 matrixWindow(float2 p, constant World &u, constant float4 *windows) {
        float edge = 1e4, in = 0;
        for (int i = 0; i < u.count.x; i++) {
            float d = toBox(p - windows[i].xy, windows[i].zw, 10.);
            edge = min(edge, abs(d)); if (d < 0) { in = 1; break; }
        }
        return float2(edge, in);
    }
    // How far down the tunnel, and how fast.
    float2 matrixDive(float t) { float s = max(t - 2.2, 0.); return float2(2.2 * s + 1.1 * s * s * s, 2.2 + 3.3 * s * s); }

    float3 matrixTunnel(float2 ang, float t, float unit, texture2d<float> signs) {
        float2 dive = matrixDive(t);
        float3 rd = normalize(float3(sin(ang.x), ang.y, cos(ang.x)));
        rd.xy = turn(.10 * (t - 2.2) * (t - 2.2)) * rd.xy;
        float3 col = 0;
        for (int i = 0; i < 4; i++) {
            float R = i == 0 ? .75 : i == 1 ? 1.25 : i == 2 ? 2.1 : 3.4;
            // The tunnel bends ahead.
            float s = R / max(length(rd.xy), 1e-3);
            float2 bend = float2(sin(dive.x * .10), cos(dive.x * .13)) * .012 * max(rd.z, 0.) * min(s, 30.);
            float2 q = rd.xy + bend * length(rd.xy);
            s = R / max(length(q), 1e-3);
            float z = dive.x + s * rd.z, round_ = floor(R * 34.), a = (atan2(q.x, q.y) / 6.2831853 + .5) * round_;
            float high = .24 * (1 + dive.y * .05);
            float2 g = float2(a, -z / high), id = floor(g);
            float gate = step(i == 3 ? .15 : .50, hash2(float2(id.x, float(i) * 9. + 2.)));
            float2 f = matrixFall(id.x + float(i) * 137., id.y, t, 14., 22.);
            float px = 1500. * (6.2831853 * R / round_) / max(s, .1) * unit * 1.2;
            float ink = mix(matrixInk(signs, matrixSign(float2(id.x, fmod(abs(id.y), 512.)) + float(i) * 40., t), fract(g), px), .28, smoothstep(4., 1.5, px));
            float fog = exp(-s * .055) * smoothstep(.2, 1.2, s);
            float ring = fract(z / 3.); ring = exp(-min(ring, 1 - ring) * min(ring, 1 - ring) * 900.);
            col += (matrixGlow(f.x * 1.2 + .05, f.y, saturate(s * .035)) * ink * gate + float3(.20, 1., .58) * ring * (ink * 1.4 + .05) * (i == 3 ? 1. : .35)) * fog * (i == 0 ? .8 : 1.15);
        }
        return col;
    }

    // One line of real words, that is found letter by letter.
    float2 matrixTitle(float2 p, float2 mid, float high, float t, int row, float unit, texture2d<float> signs, texture2d<uint> words) {
        int many = min(matrixLong(words, row), 44);
        if (many == 0) return 0;
        float wide = high * .66, x = (p.x - mid.x) / wide + float(many) * .5, y = (p.y - mid.y) / high + .5;
        float dark = smoothstep(high * 1.7, 0., abs(p.y - mid.y)) * smoothstep(float(many) * .5 * wide + 160., float(many) * .5 * wide - 40., abs(p.x - mid.x));
        if (x < 0 || y < 0 || y > 1 || x >= float(many)) return float2(0, dark);
        int i = int(x); float when = .25 + .028 * float(i) + .35 * hash1(float(i) + 3.);
        uint one = matrixLetter(words, row, i);
        if (t < when - .3) return float2(0, dark);
        float n = t < when ? floor(hash2(float2(float(i), floor(t * 26.))) * 63.99) : float(one);
        return float2(matrixInk(signs, n, float2(fract(x), y), high * unit) * (1 + 1.6 * exp(-max(t - when, 0.) * 7.)), dark);
    }

    bool matrixIsHere(constant World &u) { return all(u.origin.xy >= u.frame.xy) && all(u.origin.xy < u.frame.xy + u.frame.zw); }
    float3 matrixQuiet(float3 c) { return c * .19 / max(.19, max(c.r, max(c.g, c.b))); }
    // The light at the end of the tunnel. Only the screen where it starts gets full white, and only for a moment: rooms are dark.
    float3 matrixBurst(float2 ang, float t, bool isHere) {
        float s = saturate((t - 3.0) / 2.35), d = length(ang * float2(1, 1.15)), big = .004 + .05 * s * s + 1.6 * pow(s, 14.);
        float2 way = ang / max(d, 1e-3); float turn_ = atan2(way.x, way.y), ray = noise2(float2(turn_ * 9., t * 1.6)) * .6 + noise2(float2(turn_ * 31., t * 2.3)) * .4;
        float ease = t < 5.38 ? 1. : exp(-(t - 5.38) * 5.), most = isHere ? .55 : .17;
        float3 c = float3(.55, 1., .78) * big / (d * d * 1.6 + big * .55) * (.55 + .9 * ray * s) * (.25 + s);
        float3 top = most * float3(.62, 1., .80);
        c = top * (1 - exp(-c / top)) * mix(1., .45 + .9 * ray, s) * ease;
        float flash = isHere ? smoothstep(5.27, 5.34, t) * (t < 5.35 ? 1. : exp(-(t - 5.35) * 10.)) : 0.;
        return mix(c, float3(.96, 1., .97), flash);
    }

    float4 matrixEnter(float2 p, constant World &u, constant float4 *windows, texture2d<float> signs) {
        float t = u.time.x, unit = u.time.w;
        float2 cell = float2(16.5, 22);
        if (t < 3.) {
            // The plane of code tips toward us and flies past.
            float zoom = max(t - 1.85, 0.); zoom = 1.6 * zoom * zoom + 2.2 * zoom * zoom * zoom;
            float2 q = u.origin.xy + (p - u.origin.xy) * exp(-zoom);
            float since = matrixEat(p, u, t, .78, cell);
            float2 id = floor(q / cell), f = fract(q / cell);
            float2 w = matrixWindow((id + .5) * cell, u, windows);
            float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), t * 2.), f, cell.y * exp(zoom) * unit);
            float3 c = 0; float cover = 0;
            if (since > -1) {
                float s = max(since, 0.);
                cover = smoothstep(-1., 7., since + 3. * hash2(id));
                // What was there: windows stay as dense code, their edges bright.
                float2 again = matrixFall(id.x, id.y, t, 26., 30.);
                float edge = exp(-w.x / 9.), l = 1.2 * exp(-s * .14) + again.x * 1.05 + (w.y > .5 ? .46 : .10) + edge * 1.2;
                c = matrixGlow(l, exp(-s * s * .8) * 1.2 + again.y * .9, 0.) * ink + float3(.03, .4, .2) * (.20 * exp(-s * .12) + edge * .10 + (w.y > .5 ? .035 : 0.));
            } else {
                // Ahead of the front, small pieces are torn out.
                float early = matrixEat(p, u, t + .32, .78, cell), h = hash2(id + floor(t * 14.));
                if (early > 0 && h > .86) { cover = .85; c = float3(.18, 1., .5) * ink * .8; }
            }
            if (zoom > 0) {
                // More planes come after it, each from farther away and turned a little.
                for (int i = 1; i < 4; i++) {
                    float z = max(zoom * (1 - .24 * float(i)) - .10 * float(i), 0.);
                    float2 a = u.origin.xy + turn(z * .16 * (i % 2 ? 1. : -1.)) * (p - u.origin.xy) * exp(-z) + float(i) * float2(371., 137.), n = floor(a / cell);
                    float2 l = matrixFall(n.x + float(i) * 77., n.y, t, 26., 26.);
                    c += matrixGlow(l.x * 1.3, l.y, .15 * float(i)) * matrixInk(signs, matrixSign(fmod(abs(n), 512.), t * 2.), fract(a / cell), cell.y * exp(z) * unit) * smoothstep(0., .5, zoom) * (.95 - .2 * float(i));
                }
                c *= mix(1., .75, saturate(zoom));
            }
            float gone = smoothstep(2.4, 2.95, t);
            c *= 1 - gone;
            if (t > 2.3) c += matrixTunnel((p - u.origin.xy) / 1500., t, unit, signs) * smoothstep(2.3, 2.9, t);
            return float4(c, max(cover, smoothstep(1.7, 2.1, t)));
        }
        bool isHere = matrixIsHere(u);
        float3 before = 0, burst = t < 7. ? matrixBurst((p - u.origin.xy) / 1500., t, isHere) : float3(0);
        if (t < 5.62) {
            float shake = smoothstep(3.6, 5.2, t) * 9.;
            float2 q = p + shake * (float2(noise2(float2(t * 24., 1.)), noise2(float2(t * 24., 9.))) - .5) * 2.;
            before = matrixTunnel((q - u.origin.xy) / 1500., t, unit, signs);
            // Signs stay to be seen in the light, but the other screens do not get bright.
            if (!isHere) before = mix(before, matrixQuiet(before), smoothstep(4.7, 5.2, t));
            before += burst;
            if (t < 5.42) return float4(before, 1);
        }
        // White, then code, and then tile by tile the desktop.
        float2 big = cell * 3, tile = floor(p / big), f = fract(p / big) - .5;
        float2 middle = (tile + .5) * big;
        float h = hash2(tile + 9.), when = 5.98 + 1.42 * pow(length(middle - u.origin.xy) / max(u.origin.z, 1.), .85) + .42 * h * h, s = t - when;
        float2 id = floor(p / cell), w = matrixWindow(p, u, windows);
        float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), t * 3.), fract(p / cell), cell.y * unit);
        float2 fall = matrixFall(id.x, id.y, t, 30., 30.);
        float3 wall = matrixGlow(.25 + fall.x * .8, fall.y * .7, .1) * ink + float3(0, .02, .012);
        if (!isHere) wall = mix(matrixQuiet(wall), wall, smoothstep(5.6, 6.2, t));
        wall += burst;
        if (t < 5.62) wall = mix(before, wall, smoothstep(5.42, 5.62, t));
        wall += float3(.35, 1., .62) * exp(-max(-s, 0.) * 9.) * (.35 + ink) * .8;
        if (s < 0) return float4(wall, 1);
        // The tile turns away, edge on.
        float open = smoothstep(0., .34, s), half_ = .5 * (1 - open);
        float2 a = abs(f);
        bool isIn = h > .5 ? a.x < half_ : a.y < half_;
        float edge = exp(-abs((h > .5 ? a.x : a.y) - half_) * 26.) * (1 - open);
        float after = exp(-s * 3.4) * smoothstep(8.6, 7.9, t);
        float3 light = float3(.30, 1., .58) * (edge * .9 + after * (exp(-w.x / 1.6) * .9 + exp(-w.x / 14.) * .22) + ink * exp(-s * 7.) * .35);
        return isIn ? float4(wall * (1 - open * .6) + light, 1) : float4(light, 0);
    }

    // What the AIs do, over all screens, big enough to read.
    float4 matrixAct(float2 p, constant World &u, constant float4 *marks, texture2d<float> signs, texture2d<uint> words) {
        float t = u.time.x, end = u.time.y, unit = u.time.w, up = u.frame.y + u.frame.w - p.y;
        float on = smoothstep(0., .5, t) * smoothstep(end - .15, end - 1.5, t);
        float3 c = 0;
        int many = u.count.y / 4;
        for (int i = 0; i < 3; i++) {
            float high = i == 0 ? 19. : i == 1 ? 29. : 44.;
            float2 g = float2(p.x + float(i) * 311., up) / float2(high * .84, high), id = floor(g), f = float2(fract(g.x), 1 - fract(g.y));
            float2 h = hash22(float2(id.x, float(i) * 13. + 1.));
            // The nearest ones stand apart, so that they can be read.
            float share = i == 2 ? .36 : i == 1 ? .30 : .5;
            if (h.x > share || (i == 2 && fmod(abs(id.x), 2.) > .5)) continue;
            float speed = i == 2 ? 13. : i == 1 ? 15. : 18.;
            float s = (t - .1 - 2.6 * h.y) * speed * (.8 + .4 * fract(h.y * 17.)), row = id.y, behind = s - row;
            if (behind < 0) continue;
            int who = many > 0 ? int(fract(h.y * 7.31) * float(many)) : 0, part = int(fract(h.y * 23.7) * 3.);
            part = part == 1 ? 2 : part;
            int line = who * 3 + part, length_ = many > 0 ? matrixLong(words, line) : 0;
            float n = matrixSign(id + float(i) * 31., t);
            float3 tint = float3(.14, 1., .42);
            if (length_ > 0) {
                int at = int(row) % (length_ + 3);
                tint = matrixState(marks[who * 4].x);
                // Just found, it is a sign, and then the letter.
                n = at >= length_ ? 64. : behind < 1.6 ? floor(hash3(float3(id, floor(t * 22.))) * 63.99) : float(matrixLetter(words, line, at));
            }
            float ink = matrixInk(signs, n, f, high * unit), stay = exp(-behind * (i == 2 ? .035 : .06));
            float near = i == 2 ? 1. : i == 1 ? .50 : .20;
            if (i == 2) c *= .25 + .5 * (1 - stay);
            c = c * (1 - ink * near * stay) + (tint * stay * .85 + mix(tint, float3(1), .35) * .45 * exp(-behind * .09) + float3(.9, 1., .95) * 1.5 * exp(-behind * behind * .6)) * ink * near;
        }
        return float4(c * on, .82 * on);
    }

    fragment float4 matrixShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]],
                               texture2d<float> signs [[texture(0)]], texture2d<uint> words [[texture(1)]], texture2d<float> land [[texture(2)]]) {
        float2 p = globalPoint(in, u);
        float t = u.time.x, unit = u.time.w;
        int kind = u.kind.x;
        if (kind == enter) return matrixEnter(p, u, windows, signs);
        if (kind == act) return matrixAct(p, u, marks, signs, words);
        if (kind == away || kind == wake) {
            float2 cell = float2(16.5, 22), id = floor(p / cell);
            float cover = 1, light = 0;
            float3 extra = 0;
            if (kind == away) {
                float since = matrixEat(p, u, t, .9, cell);
                if (since < 0) return 0;
                cover = smoothstep(0., 6., since); light = smoothstep(1.2, 4.5, t);
                if (t < 5.) extra = matrixGlow(exp(-since * .10), exp(-since * since * .8), 0.) * matrixInk(signs, matrixSign(fmod(abs(id), 512.), t), fract(p / cell), 22. * unit);
            } else {
                // The scene falls down like a curtain that is let go, first where somebody looks.
                float col = id.x, wait = .22 + .95 * abs((col + .5) * cell.x - u.origin.x) / max(u.origin.z, 1.) + .30 * hash2(float2(col, 2.)), s = max(t - wait, 0.);
                float up = u.frame.y + u.frame.w - p.y, edge = 420. * s + 2700. * s * s, left = edge - up;
                cover = left < 0 ? 1. : 0.;
                light = 1 + .8 * exp(-t * 5.);
                float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), t * 4.), fract(p / cell), 22. * unit), out = smoothstep(2.8, 2.2, t);
                if (s > 0 && left >= 0) return float4(matrixGlow(.9 * exp(-left / 90.), exp(-left / 9.), 0.) * ink * out, 0);
                extra = float3(.4, 1., .66) * ink * exp(left / 40.) * step(.001, s);
            }
            float3 c = matrixWorld(matrixAngles(p, u), u.time.z, .248888889, 1., unit, 1., signs, land) * light;
            return float4((c + extra) * cover, cover);
        }
        if (kind == cut) {
            float2 cell = float2(16.5, 22), id = floor(p / cell);
            float when = .20 * hash2(float2(id.x, 4.)) * .7 + .06 * hash2(id), s = t - when;
            float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), 1.), fract(p / cell), 22. * unit);
            return float4(float3(.3, 1., .6) * ink * exp(-max(s, 0.) * 30.) * step(0., s) * smoothstep(.3, .2, t), max(step(0., s), smoothstep(.2, .28, t)));
        }
        float2 local = p - u.frame.xy, size = u.frame.zw, o = u.origin.xy;
        bool isHere = matrixIsHere(u);
        if (kind == ping) {
            float2 cell = float2(9, 12), id = floor(p / cell), f = fract(p / cell), a = u.from.xy, way = o - a, h = hash22(fmod(abs(id), 512.));
            float long_ = max(length(way), 1.), k = saturate(dot(p - a, way) / (long_ * long_));
            // `l`: light of the signs. `veil`: a smooth dark behind them, as light cannot be seen on a white window.
            float l = 0, veil = 0, head = 0, line = 0;
            // The window's own way, written in signs that then go out.
            float passed = t - .40 * (1 - sqrt(1 - k * .999)), side = length(p - a - way * k), wide = mix(40., u.from.w * .55, k);
            if (passed > 0) {
                float trail = exp(-side * side / (wide * wide)) * exp(-passed * 7.) * smoothstep(1., .72, k) * smoothstep(0., .07, passed);
                l = trail * step(.45, h.x); veil = trail * .60;
            }
            float s = t - .40, d = toBox(p - o, u.from.zw, 10.);
            if (s > 0) {
                float in_ = smoothstep(1., -1., d), rim = exp(-abs(d) / 11.) * exp(-s * 3.8);
                line = exp(-d * d / 2.2) * exp(-s * 3.2);
                l += rim * 1.3 * step(.25, h.y);
                head = exp(-abs(d) / 6.) * exp(-s * 11.) * .9;
                // Inside, a ring of signs runs to the middle, and the dark behind it clears.
                float inner = d + 760. * s, ring = exp(-inner * inner / 2600.) * exp(-s * 4.5) * in_;
                l += ring * step(.40, h.x);
                veil += in_ * .46 * smoothstep(.48, 0., s) + rim * .55 + ring * .25;
                // It splashes: a front runs out, and drops run down from the lower edge.
                float front = d - 279. * (1 - exp(-s * 3.2)), out_ = step(0., d) * exp(-front * front / 700.) * exp(-s * 4.2);
                l += out_ * step(.35, h.y) * .8; veil += out_ * .55;
                float under = o.y - u.from.w - p.y, drop = 900. * s * (.35 + .65 * hash2(float2(id.x, 3.)));
                if (abs(p.x - o.x) < u.from.z && under > 0 && under < drop) l += exp(-(drop - under) / 60.) * exp(-s * 3.) * step(.55, hash2(float2(id.x, 8.))) * .9;
            }
            float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), t * 5.), f, 12. * unit), out = smoothstep(1.48, 1.0, t);
            // Each sign has its own small soft dark.
            float there = smoothstep(.04, .30, l);
            float2 way_ = abs(f - .5) * 2; way_ *= way_;
            float halo = smoothstep(1.35, .55, dot(way_ * way_, float2(1))) * smoothstep(1., .8, max(way_.x, way_.y)) * there * .86;
            float cover = 1 - (1 - min(veil, .82)) * (1 - halo);
            float3 c = matrixGlow(max(l * 1.25, .95), head + .12, 0.) * ink * there + float3(.30, 1., .58) * line * 1.1;
            return float4(c * out, max(cover, line * .9) * out);
        }
        float out = smoothstep(u.time.y - .1, u.time.y - .9, t);
        float2 mid = isHere ? o - float2(0, size.y * .20) : float2(-1e5);
        if (kind == done) {
            // Rain that goes up again: the work is done, and the code returns.
            float2 cell = float2(16.5, 22), id = floor(p / cell);
            float far = abs((id.x + .5) * cell.x - o.x) / max(u.origin.z, 1.), h = hash2(float2(id.x, 6.));
            float s = t - far * .9 - .45 * h, row = floor(local.y / cell.y), behind = s * (52. + 34. * hash2(float2(id.x, 1.))) - row, l = 0, head = 0;
            float share = isHere ? .42 : .30;
            if (s > 0 && behind > 0 && h < share) { l = .85 * exp(-behind * .055); head = exp(-behind * behind * .5); }
            float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), t), fract(p / cell), 22. * unit);
            float3 c = (float3(.30, 1., .72) * l + float3(.9, 1., 1.) * head * 1.3) * ink * smoothstep(1.1, .1, local.y / size.y);
            c += float3(.05, .42, .30) * exp(-local.y / 150.) * smoothstep(0., .25, t) * exp(-t * 1.5) * .8;
            float2 title = matrixTitle(p, mid, 46., t, 36, unit, signs, words);
            float cover = title.y * .88 * smoothstep(0., .3, t);
            c = c * (1 - title.y * .7) + float3(.80, 1., .94) * title.x;
            return float4(c * out, max(cover, saturate(head * .9 + l * .50)) * out);
        }
        // An error: the code stops, turns red and tears sideways.
        float beat = floor(t * 13.), band = floor(local.y / 54. + 3. * hash1(beat)), h = hash2(float2(band, beat));
        float torn = exp(-t * 1.15), slip = (h > .62 ? (hash2(float2(band, beat + 7.)) - .5) * 260. : 0.) * torn;
        float2 cell = float2(16.5, 22), q = p + float2(slip, 0), id = floor(q / cell);
        float col = hash2(float2(id.x, 12.)), top = hash2(float2(id.x, 13.)), up = 1 - local.y / size.y;
        float near = exp(-length(p - o) / 1500.), hit = saturate((t * 9. - 4. * length(p - o) / max(u.origin.z, 1.)));
        float edges = pow(abs(in.at.x - .5) * 2, 3.) + pow(abs(in.at.y - .5) * 2, 4.);
        float reaches = .25 + .75 * top, l = step(.60, col) * step(up, reaches) * exp(-(reaches - up) * 5.) * hit;
        float dead = step(.18, hash2(id + floor(t * 5.) * step(.8, col)));
        float ink = matrixInk(signs, matrixSign(fmod(abs(id), 512.), .5), fract(q / cell), 22. * unit);
        float3 c = float3(1., .11, .06) * ink * dead * l * (1.0 + .5 * near) + float3(1., .75, .6) * ink * l * smoothstep(.05, 0., reaches - up) * 1.2;
        c += float3(1., .10, .05) * (h > .82 ? .16 : 0.) * torn * hit;
        c += float3(.80, .04, .02) * edges * .30 * hit * (.75 + .25 * sin(t * 9.));
        float2 title = matrixTitle(p + float2(slip * .25 * step(t, 1.2), 0), mid, 46., t, 36, unit, signs, words);
        c = c * (1 - title.y * .75) + float3(1., .80, .74) * title.x;
        float cover = max(saturate(edges * .42 * hit + l * .25 + .10 * hit), title.y * .88 * smoothstep(0., .2, t));
        return float4(c * out, cover * out);
    }

    fragment float4 matrixBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]],
                               texture2d<float> signs [[texture(0)]], texture2d<uint> words [[texture(1)]], texture2d<float> land [[texture(2)]]) {
        float2 p = globalPoint(in, u);
        float t = u.time.z;
        // The more AIs work, the more rain.
        float3 c = matrixWorld(matrixAngles(p, u), t, .0711111111, 0., u.time.w, .55 + .45 * saturate(u.look.w / 4.), signs, land) * .52;
        int many = u.count.y / 4;
        if (many > 0) {
            float high = 21, up = u.frame.y + u.frame.w - p.y;
            float2 g = float2(p.x / 15., up / high), id = floor(g);
            float2 h = hash22(float2(id.x, 21.));
            int who = -1; float l = 0;
            if (h.x < .045) {
                // Real words that drift by, very dim.
                float long_ = 110. + 60. * h.y, s = fmod(t * (2.2 + 1.6 * h.y) + h.y * 900., long_), behind = s - id.y;
                who = int(fract(h.y * 13.7) * float(many));
                if (behind > 0) l = .11 * exp(-behind * .05) + .10 * exp(-behind * behind * .5);
            }
            if (u.values.x >= 0 && u.values.x < 14 && id.x == floor((u.frame.x + u.frame.z - 34.) / 15.)) {
                // An AI has just begun something else: once, at the side.
                who = min(int(u.values.y), many - 1);
                float behind = u.values.x * 9. - id.y + 6.;
                l = behind > 0 ? .34 * exp(-behind * .02) * smoothstep(14., 9., u.values.x) : 0.;
                h.x = 0;
            }
            if (l > .002) {
                int row = who * 3 + (h.x == 0 || fract(h.y * 5.3) > .4 ? 2 : 0), long_ = max(matrixLong(words, row), 1), at = int(id.y) % (long_ + 6);
                float n = at < long_ ? float(matrixLetter(words, row, at)) : 64.;
                c = c * (1 - saturate(l * 2)) + mix(matrixState(marks[who * 4].x), float3(.8, 1., .9), .25) * l * matrixInk(signs, n, float2(fract(g.x), 1 - fract(g.y)), high * u.time.w);
            }
        }
        c *= 1.5; c = .42 * (1 - exp(-c / .42));
        float2 v = in.at - .5;
        return float4(c * (1 - .55 * dot(v, v) * 2), 1);
    }

    // One vessel. `p` in points, `eye` where all depth lines meet. Gives the color, and how much it hides.
    float4 matrixVessel(float2 p, float2 eye, thread float &first, int i, float t, constant World &u, constant float4 *marks, texture2d<float> signs, texture2d<uint> words) {
        float4 a = marks[i * 4], b = marks[i * 4 + 1], c = marks[i * 4 + 2]; float block = marks[i * 4 + 3].x;
        float state = a.x, k0 = min(u.frame.z / 1920., u.frame.w / 1080.);
        float2 lo = c.xy - c.zw - float2(0, block), hi = c.xy + c.zw, w = p - eye;
        w = select(w, float2(1e-3), abs(w) < 1e-3);
        // How deep the line of sight comes in, and how deep it goes out. 0 is the front.
        float2 s1 = (lo - eye) / w - 1, s2 = (hi - eye) / w - 1, near = min(s1, s2), far = max(s1, s2);
        const float deep = .17;
        float in = max(max(near.x, near.y), 0.), out = min(min(far.x, far.y), deep);
        if (in >= out || in > first) return 0;
        first = in;
        float2 q = eye + w * (1 + in);
        float3 tint = matrixState(state), col = 0;
        float foot = c.y - c.w, sideways = in > 0 && near.x > near.y ? 1. : 0., px = 1.2 / u.time.w;
        if (q.y < foot) {
            // The block with the words: dark stone, code only just seen in it, a lit rim.
            float2 g = float2(sideways > .5 ? in * 900. : q.x, q.y) / float2(9, 12) / k0, id = floor(g);
            float ink = matrixInk(signs, matrixSign(id, t * .3), fract(g), 12. * k0 * u.time.w);
            float up = (q.y - lo.y) / block;
            col = float3(.006, .020, .015) + tint * ink * (sideways > .5 ? .10 : .012) * up + tint * .05 * up * up * up;
            if (sideways < .5) {
                float2 e = min(q - lo, hi - q); float edge = min(e.x, foot - q.y);
                col += tint * (.75 * exp(-(foot - q.y) / 1.3) + .22 * exp(-e.x / 1.2) + .10 * exp(-(foot - q.y) / 16.));
                col += float3(.02, .05, .04) * smoothstep(.0, 1., 1 - edge / 200.) * .3;
            }
            return float4(col, 1);
        }
        bool isStopped = state > 1.5 && state < 2.5, isDone = state > .5 && state < 1.5, isWaiting = state > 2.5;
        float share = isDone ? 1. : a.y, level_ = share >= 0 ? foot + share * (hi.y - foot) * .965 : foot - 9.;
        level_ += share >= 0 && !isStopped ? k0 * (1.6 * sin(q.x * .035 + t * 1.6 + float(i)) + 1.1 * sin(q.x * .081 - t * 2.3)) : 0.;
        // From the back to the front: three sheets of code with air between.
        for (int j = 2; j >= 0; j--) {
            float z = j == 2 ? deep * .96 : j == 1 ? deep * .5 : .012;
            float2 r = eye + w * (1 + z);
            if (z < in || r.x < lo.x + 3 || r.x > hi.x - 3 || r.y < foot || r.y > hi.y) continue;
            float high = (j == 0 ? 23. : 20.) * k0;
            float2 g = float2(r.x - lo.x, hi.y - r.y) / float2(high * .80, high); float cols = floor((hi.x - lo.x) / (high * .80));
            g.x -= ((hi.x - lo.x) / (high * .80) - cols) * .5;
            float2 id = floor(g), f = float2(fract(g.x), 1 - fract(g.y));
            if (id.x < 0 || id.x >= cols) continue;
            float2 h = hash22(float2(id.x + float(j) * 17., b.x * 90. + 3.));
            // Which words: the front ones are read, so they have air between them.
            bool isWord = j == 0 ? fmod(id.x, 2.) < .5 : h.x > .35;
            int row = i * 3 + int(fmod(floor(id.x / (j == 0 ? 2. : 1.)) + float(j), 3.)), long_ = max(matrixLong(words, row), 1), at = int(id.y + floor(h.y * (j == 0 ? 3. : 20.))) % (long_ + 2);
            float n = isWord && at < long_ ? float(matrixLetter(words, row, at)) : isWord ? 64. : matrixSign(id + float(j) * 50. + b.x * 100., t);
            float speed = isStopped || isDone ? 0. : isWaiting ? 3.2 : 11. + 2. * min(a.w, 4.), many = isWaiting ? 44. : 34.;
            // Rows count downward here, so the light runs the other way.
            float2 l = matrixFall(id.x + float(j) * 31. + b.x * 300., -id.y, t, speed, many);
            if (isDone) { l = float2(.60 + .16 * sin(t * .8 - id.y * .22 + h.x * 5.), 0); }
            if (isStopped) { float dead = hash2(id + float(j)); l = float2((dead > .42 ? .55 : .05) * (.45 + .55 * smoothstep(0., 1., fract(id.y * .07 + h.x))) * (dead > .93 ? step(.5, hash2(float2(floor(t * 7.), dead * 99.))) : 1.), 0); }
            bool isUnder = r.y < level_;
            if (isUnder && !isDone && !isStopped) l.x = max(l.x, .42 + .14 * sin(t * 1.3 + id.y * .4 + h.x * 6.));
            if (!isWord && j == 0) l *= isUnder ? .28 : .40;
            float ink = matrixInk(signs, n, f, high * u.time.w), fade = j == 2 ? .24 : j == 1 ? .42 : 1.;
            if (r.x < lo.x + 6 || r.x > hi.x - 6) fade *= .4;
            float3 light = tint * l.x * (.50 + .60 * l.x) + mix(tint, float3(.92, 1., .95), .75) * l.y * 1.4;
            if (isUnder) light += mix(tint, float3(1), .35) * l.x * .25;
            col = col * (1 - ink * fade * .6) + light * ink * fade + (isUnder ? tint * .012 : float3(0));
        }
        // The surface, seen a little from above.
        float cross = (level_ - eye.y) / w.y - 1;
        if (share >= 0 && share < .995) {
            if (cross > in && cross < out) { float2 r = eye + w * (1 + cross); col += tint * (.16 + .34 * pow(noise2(float2(r.x * .05, cross * 60. + t * .8)), 2.)); }
            if (in <= 0) col += mix(tint, float3(1), .35) * (.95 * exp(-abs(p.y - level_) / 1.5) + .16 * exp(-abs(p.y - level_) / 12.));
        }
        // The far edges of the glass.
        { float2 r = eye + w * (1 + deep), e = min(r - float2(lo.x, foot), hi - r); if (all(e > -1.5)) col += tint * (.20 * exp(-abs(e.x) / 1.1) + .16 * exp(-abs(e.y) / 1.1)); }
        // Glass: light along the edges, a slow glint, drops where the rain comes in.
        if (in <= 0) {
            float2 e = min(p - float2(lo.x, foot), hi - p);
            col += tint * (.55 * exp(-e.x / px) + .06 * exp(-e.x / 14.)) + tint * .5 * exp(-(hi.y - p.y) / px);
            float shine = p.x * .8 + p.y * .28 - fmod(t * 60. + b.x * 2400., 2400.) + 300.;
            col += float3(.5, 1., .8) * .035 * exp(-shine * shine / 1600.);
            if (isStopped) {
                // A crack from the top.
                float y = (hi.y - p.y), x = p.x - mix(lo.x, hi.x, .35 + .3 * b.x) - (noise2(float2(y * .022, b.x * 50.)) - .5) * 90. * k0 - (noise2(float2(y * .11, 4.)) - .5) * 22. * k0;
                col += float3(1., .55, .42) * exp(-abs(x) / 1.1) * smoothstep(.62, .35, y / (hi.y - foot));
            }
        } else if (sideways > .5) col += tint * (.030 + .35 * exp(-(deep - in) * 260.) + .02 * exp(-in * 20.));
        // Light that lies on the bottom.
        if (q.y - foot < 60) col += tint * .10 * exp(-(q.y - foot) / 18.);
        return float4(col, .90);
    }

    fragment float4 matrixPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]],
                                texture2d<float> page [[texture(0)]], texture2d<float> signs [[texture(1)]], texture2d<uint> words [[texture(2)]], texture2d<float> land [[texture(3)]]) {
        float t = u.time.z, k = min(u.frame.z / 1920., u.frame.w / 1080.), floor_ = 78 * k;
        float2 size = u.frame.zw, p = in.at * size, eye = float2(size.x * .60, size.y * .60);
        bool isUnder = p.y < floor_;
        float2 q = p;
        if (isUnder) { q.y = floor_ + (u.count.y > 24 ? 186. : 208.) * k + (floor_ - p.y) * 3.; q.x += (noise2(float2(p.x * .02, p.y * .22 + t * .5)) - .5) * (floor_ - p.y) * .30; }
        float3 c = matrixWorld(matrixAngles(q + u.frame.xy, u), t, .0711111111, 0., u.time.w, .9, signs, land) * .66;
        // The words on the left stand on dark air.
        c *= mix(.30, 1., smoothstep(430. * k, 720. * k, p.x));
        int many = u.count.y / 4; float first = 9; float4 one = 0;
        for (int i = 0; i < many; i++) {
            float4 b = marks[i * 4 + 2];
            if (abs(q.x - b.x) > b.z + 170. * k) continue;
            // The nearest one counts.
            float4 new_ = matrixVessel(q, eye, first, i, t, u, marks, signs, words);
            if (new_.a > 0) one = new_;
            c += matrixState(marks[i * 4].x) * .030 * exp(-max(abs(q.x - b.x) - b.z, 0.) / 50. - max(abs(q.y - b.y) - b.w, 0.) / 50.);
        }
        c = one.rgb + c * (1 - one.a);
        if (isUnder) c = c * 1.1 * exp(-(floor_ - p.y) / (40. * k)) + float3(.02, .22, .13) * .10 * exp(-(floor_ - p.y) / 3.);
        // How busy the Mac is: two rows of signs.
        for (int i = 0; i < 2; i++) {
            float y = (i == 0 ? 206. : 106.) * k, x = (p.x - 64. * k) / (400. * k), share = i == 0 ? u.look.y : u.look.z;
            if (x < 0 || x > 1 || p.y < y || p.y > y + 20. * k) continue;
            float2 g = float2(x * 32., (p.y - y) / (20. * k)); float id = floor(g.x), on = step((id + .5) / 32., share);
            float ink = matrixInk(signs, matrixSign(float2(id, float(i) * 9. + 70.), t * (on > .5 ? 2. : .4)), float2(fract(g.x), g.y), 20. * k * u.time.w);
            float last = exp(-abs(id - share * 32.) * .8) * on;
            c = c * .5 + mix(float3(.02, .13, .08), mix(float3(.16, .95, .45), float3(.9, 1., .95), last), on) * ink + float3(.05, .5, .28) * .10 * on;
        }
        float4 page_ = sheet(page, in.at);
        // The clock is a hollow shape that the rain falls through.
        float mask = p.y > size.y - 215. * k && p.x < 580. * k ? page_.r : 0.;
        if (p.y > size.y - 215. * k && p.x < 580. * k) {
            float2 g = p / (float2(8.25, 11) * k), id = floor(g);
            float2 l = matrixFall(id.x + 700., id.y, t, 9., 26.);
            float ink = matrixInk(signs, matrixSign(id, t), fract(g), 11. * k * u.time.w);
            float2 px = 1.6 / size; float around = sheet(page, in.at + float2(px.x, 0)).r + sheet(page, in.at - float2(px.x, 0)).r + sheet(page, in.at + float2(0, px.y)).r + sheet(page, in.at - float2(0, px.y)).r;
            float rim = saturate(abs(around * .25 - mask) * 2.5) + (mask > .1 && mask < .9 ? .4 : 0.);
            float3 inside = float3(.10, .52, .28) + float3(.35, .95, .60) * ink * (.45 + .8 * l.x) + float3(.8, 1., .9) * l.y * ink * .9;
            c = mix(c, inside, mask) + float3(.55, 1., .75) * rim * .55;
        } else c = c * (1 - page_.a) + page_.rgb;
        return float4(c, 1);
    }

    vertex Dust matrixDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float4 none = 0;
        if (u.kind.y == 1) return matrixAir(vid, iid, u, u.time.z, .0711111111, 0.);
        int kind = u.kind.x; float t = u.time.x;
        if (kind == away && t > 1.2) {
            Dust d = matrixAir(vid, iid, u, u.time.z, .248888889, 1.);
            d.color.rgb *= smoothstep(1.2, 4., t);
            return d;
        }
        if (kind == wake && t < 1.) {
            Dust d = matrixAir(vid, iid, u, u.time.z, .248888889, 1.);
            d.color.rgb *= smoothstep(.7, .1, t);
            return d;
        }
        float i = float(iid); float2 h = hash22(float2(fmod(i, 997.), floor(i / 997.) + 1.)), h2 = hash22(float2(fmod(i, 991.), floor(i / 991.) + 40.));
        if (kind == enter && t > 2.4 && t < 5.4 && iid < 9000) {
            // Signs and sparks in the tunnel's air. They get long as it gets fast.
            float2 dive = matrixDive(t); float a = h.x * 6.2831853, r = .28 + 1.7 * h.y * h.y, long_ = 34;
            float z = fract(h2.x - dive.x / long_) * long_ - 4., back = z + dive.y * .020;
            float3 q = float3(cos(a) * r, sin(a) * r, z);
            float d1 = length(q.xz), d2 = length(float2(q.x, back));
            float2 one = float2(atan2(q.x, z), q.y / d1) * 1500., two = float2(atan2(q.x, back), q.y / d2) * 1500.;
            float2 way = one - two, mid = (one + two) * .5 + u.origin.xy - u.frame.xy;
            float wide = 9. / max(d1, .4) + .5, half_ = length(way) * .5 + wide;
            if (half_ > 900 || any(mid < -half_) || any(mid > u.frame.zw + half_)) return piece(vid, 0, 0, 0, none, u);
            float light = (matrixIsHere(u) ? 1. : mix(1., .10, smoothstep(4.6, 5.0, t))) * smoothstep(2.4, 3., t) * exp(-d1 * .07) * smoothstep(.2, 1., d1) * min(1., 14. * wide / half_ + .18) * (.5 + h2.y);
            return piece(vid, mid, float2(half_, wide), way, float4(mix(float3(.15, 1., .45), float3(.85, 1., .92), h2.y * h2.y) * light, .5), u);
        }
        if (kind == enter && t > 5.35 && t < 7.6 && iid < 7000) {
            // What the white leaves behind falls down.
            float s = t - 5.4 - h.y * .4; if (s < 0) return piece(vid, 0, 0, 0, none, u);
            float2 p = float2(h.x * u.frame.z, h2.x * u.frame.w * 1.3) - float2(-30. * sin(s * 2. + h.y * 9.), 90. * s + 260. * s * s);
            float light = (matrixIsHere(u) ? 1. : .4) * exp(-s * 1.7) * .9 * h2.y * smoothstep(7.6, 6.6, t);
            return piece(vid, p, float2(4.5, 6) * (.6 + h2.y), float2(1, 0), float4(float3(.4, 1., .65) * light, floor(h.y * 63.) + 1), u);
        }
        if (kind == ping && t > .4 && iid < 900) {
            // Drops off the edge where it lands.
            float s = t - .4; float2 c = u.origin.xy - u.frame.xy, w = u.from.zw; float at = h.x * 2 * (w.x + w.y); float2 p, out;
            if (at < 2 * w.x) { p = float2(at - w.x, h.y > .3 ? -w.y : w.y); out = float2(0, sign(p.y)); } else { p = float2(h.y > .5 ? w.x : -w.x, at - 2 * w.x - w.y); out = float2(sign(p.x), 0); }
            float2 v = (out * (90. + 420. * h2.x * h2.x) + (h2 - .5) * 190.) * (1 - exp(-s * 4.)) / 4. * 1.4;
            float light = exp(-s * (3.5 + 3. * h2.y)) * 1.1 * smoothstep(1.1, .7, s);
            return piece(vid, c + p + v - float2(0, 320. * s * s), float2(3.6, 4.8) * (.7 + .8 * h2.y), float2(1, 0), float4(float3(.45, 1., .70) * light, floor(h2.x * 63.) + 1), u);
        }
        return piece(vid, 0, 0, 0, none, u);
    }
    """
}
