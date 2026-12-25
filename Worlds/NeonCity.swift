import AppKit
import MetalKit
import MetalPerformanceShaders

// Neon City: a narrow street at night after rain. Its signs are real glass tubes, and on the live screen they are the AIs.

extension World {
    static var neonCity: World {
        World(key: "neonCity", color: NSColor(srgbRed: 1, green: 0.16, blue: 0.5, alpha: 1), second: NSColor(srgbRed: 0.1, green: 0.8, blue: 1, alpha: 1),
              hello: "The city is lit.", voice: (0.95, 0.49), board: "Street of Signs", shader: NeonCity.shader,
              enter: 8.5, wake: 4, done: 4, alert: 3.6, ping: 1.4, act: 3.2, opens: 6.35, backRate: 20, panelRate: 30,
              glow: ([0.6, 0.5], [0.35, 0.4], [0.5, 0.42]),
              dust: [.show: 9000, .back: 260, .panel: 700],
              sounds: NeonCitySounds.all,
              marks: { place, content, power, size in place == .panel ? NeonCity.Plan((power as? NeonCity)?.shown ?? content, size).marks : [] },
              write: { canvas, content, power in (power as? NeonCity)?.write(canvas, content) },
              writes: [.panel, .show],
              power: { NeonCity($0) })
    }
}

/// The signs say what is going on, and can be read out.
@MainActor final class NeonCity: Power {
    private var atlas: MTLTexture?, blurred: MTLTexture?, spare: MTLTexture?, small: MTLTexture?, queue: MTLCommandQueue?
    private var written: MTLTexture?, isBlurOld = false
    private var content = Board.Content()
    private var read = -100.0
    /// What the sign says that strikes on when something has ended.
    private var headline = "", isBad = false

    override func update(_ content: Board.Content) { self.content = content }
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        let since = CACurrentMediaTime() - read
        return (SIMD4(since < 60 ? Float(since) : -1, 0, 0, 0), SIMD4())
    }
    override func news(_ sessions: [Agents.Session]) -> Bool {
        let bad = sessions.first { $0.state == .stopped }, one = bad ?? sessions.first
        (headline, isBad) = (one?.title ?? "", bad != nil)
        return false
    }
    override var commands: [Command] {
        [Command(title: "Read the Signs", heard: ["read the signs", "read me the signs", "what do the signs say"]) { [weak self] in self?.readSigns() }]
    }
    private func readSigns() {
        read = CACurrentMediaTime()
        host.sound("signs", volume: 0.6)
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.speak(Self.words(content))
    }
    /// Two short sentences at most.
    static func words(_ content: Board.Content) -> String {
        var first = "It is \(Say.time(content.now))"
        if let next = content.events.first(where: { $0.start > content.now }) { first += ", and \(next.title) is \(left(next.start.timeIntervalSince(content.now)))" }
        func many(_ state: Agents.State) -> Int { content.sessions.filter { $0.state == state && !$0.isWaiting }.count }
        let waiting = content.sessions.filter(\.isWaiting).count
        let parts = [(many(.working), "working"), (waiting, "waiting"), (many(.finished), "finished"), (many(.stopped), "stopped with an error")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        guard !parts.isEmpty else { return first + ". No AIs today." }
        return first + ". AIs: " + (parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts.last! : parts[0]) + "."
    }
    /// "in 50 minutes"
    static func left(_ seconds: Double) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        if minutes == 0 { return "now" }
        if minutes < 60 { return "in \(minutes) minute\(minutes == 1 ? "" : "s")" }
        let hours = minutes / 60, rest = minutes % 60
        return "in \(hours) hour\(hours == 1 ? "" : "s")" + (rest == 0 ? "" : " and \(rest) minute\(rest == 1 ? "" : "s")")
    }
    override func pretend(_ what: String) {
        read = -100
        switch what {
        case "none": content.sessions = []; content.events = []; shown = content
        case "one": content.sessions = Array(content.sessions.prefix(1)); shown = content
        case "many":
            content.sessions = (0..<12).map { i in
                var one = content.sessions[i % 5]
                one = .init(id: "x\(i)", title: one.title, project: one.project, state: one.state, date: one.date, helpers: i == 6 ? 5 : one.helpers, left: one.left, isWaiting: one.isWaiting, progress: i % 4 == 3 ? nil : one.progress, doing: one.doing)
                return one
            }
            shown = content
        case "read": read = CACurrentMediaTime() - 1
        case "bad": (headline, isBad) = ("Faster search", true)
        case "title": headline = "Invoices as PDF files with the new logo"
        default: break
        }
    }
    /// Only in checks: instead of what is really there.
    private(set) var shown: Board.Content?

    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        if atlas == nil { makeAtlas(device) }
        guard let atlas else { return [] }
        guard place == .panel else { return [atlas] }
        if isBlurOld || blurred == nil { blur(device) }
        return [atlas] + (blurred.map { [$0] } ?? [])
    }
    override func stop() { (atlas, blurred, spare, small, written) = (nil, nil, nil, nil, nil) }
}

// MARK: - The invented signs of the street, bent once from lines

private extension NeonCity {
    static let side = 2048
    /// Tiles from the top left: 8 upright ones (256 x 768), 12 wide ones (512 x 256), 16 square ones (256 x 256).
    static let upright = ["喫茶店", "夜市", "麺処", "薬局", "海鮮", "꽃집", "서점", "茶樓"]
    static let wide = ["NOODLES", "OPEN", "커피", "24時間", "BOOKS", "TEA ROOM", "RECORDS", "약국", "花屋", "MIDNIGHT", "24 HOURS", "라면"]
    static let square = ["茶", "麺", "花", "湯", "本", "魚", "빵", "夜"]

    /// Red: how far the nearest tube is. Green: its near glow. Blue: which color. Alpha: its wide glow.
    func makeAtlas(_ device: MTLDevice) {
        let n = Self.side
        func sheet(_ gray: CGFloat) -> CGContext {
            let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            c.setFillColor(gray: gray, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            return c
        }
        let lines = sheet(0), groups = sheet(0)
        lines.setStrokeColor(gray: 1, alpha: 1)
        lines.setLineCap(.round)
        lines.setLineJoin(.round)
        func tile(_ x: Int, _ top: Int, _ w: Int, _ h: Int) -> CGRect { CGRect(x: x, y: n - top - h, width: w, height: h) }
        func bend(_ path: CGPath, gaps: CGFloat = 210, _ group: CGFloat = 0) {
            lines.addPath(path)
            lines.setLineWidth(2.4)
            lines.setLineDash(phase: gaps * 0.4, lengths: [gaps, 9])
            lines.strokePath()
            if group > 0 {
                groups.setStrokeColor(gray: group, alpha: 1)
                groups.setLineWidth(26)
                groups.addPath(path)
                groups.strokePath()
            }
        }
        /// Heavy letters as outlines, and one more tube along their middle.
        func letters(_ words: String, in area: CGRect, inner: Bool = true) {
            // Letters with many strokes are bent from one tube, or nobody could read them.
            let isDense = "喫茶店夜薬海鮮樓麺処時間湯魚屋".contains { words.contains($0) }
            func shape(_ weight: NSFont.Weight) -> CGPath {
                let font = Canvas.font(100, weight, design: .rounded), all = CGMutablePath()
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: font, .kern: words.count > 4 ? 7 : 3]))
                for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                    let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont, count = CTRunGetGlyphCount(run)
                    var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
                    CTRunGetGlyphs(run, CFRange(), &glyphs)
                    CTRunGetPositions(run, CFRange(), &places)
                    for (glyph, place) in zip(glyphs, places) { if let one = CTFontCreatePathForGlyph(used, glyph, nil) { all.addPath(one, transform: CGAffineTransform(translationX: place.x, y: place.y)) } }
                }
                return all
            }
            let heavy = shape(isDense ? .light : .heavy), box = heavy.boundingBoxOfPath, scale = min(area.width / box.width, area.height / box.height)
            guard box.width > 1 else { return }
            var move = CGAffineTransform(translationX: area.midX, y: area.midY).scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
            if let path = heavy.copy(using: &move) {
                if isDense {
                    lines.addPath(path)
                    lines.setFillColor(gray: 1, alpha: 1)
                    lines.fillPath()
                    return
                }
                bend(path)
            }
            guard inner else { return }
            let thin = shape(.ultraLight), other = thin.boundingBoxOfPath
            var fit = CGAffineTransform(translationX: area.midX, y: area.midY).scaledBy(x: scale * box.width / other.width * 0.93, y: scale * box.height / other.height * 0.9).translatedBy(x: -other.midX, y: -other.midY)
            if let path = thin.copy(using: &fit) {
                lines.addPath(path)
                lines.setFillColor(gray: 1, alpha: 1)
                lines.fillPath()
                groups.addPath(path)
                groups.setStrokeColor(gray: 0.5, alpha: 1)
                groups.setLineWidth(5)
                groups.setLineDash(phase: 0, lengths: [])
                groups.strokePath()
            }
        }
        func frame(_ r: CGRect, _ round: CGFloat, double: Bool = false) {
            bend(CGPath(roundedRect: r.insetBy(dx: 17, dy: 17), cornerWidth: round, cornerHeight: round, transform: nil), gaps: 330, 1)
            if double { bend(CGPath(roundedRect: r.insetBy(dx: 29, dy: 29), cornerWidth: max(2, round - 10), cornerHeight: max(2, round - 10), transform: nil), gaps: 260, 1) }
        }
        for (i, words) in Self.upright.enumerated() {
            let r = tile(i * 256, 0, 256, 768), parts = Array(words), room = r.insetBy(dx: 46, dy: 54)
            frame(r, i % 3 == 0 ? 90 : 14, double: i % 2 == 0)
            let high = room.height / CGFloat(parts.count)
            for (j, one) in parts.enumerated() { letters(String(one), in: CGRect(x: room.minX, y: room.maxY - CGFloat(j + 1) * high, width: room.width, height: high).insetBy(dx: 0, dy: 14)) }
        }
        for (i, words) in Self.wide.enumerated() {
            let r = tile(i % 4 * 512, 768 + i / 4 * 256, 512, 256)
            frame(r, i % 3 == 1 ? 100 : 16, double: i % 4 == 3)
            letters(words, in: r.insetBy(dx: i % 3 == 1 ? 74 : 50, dy: i % 4 == 3 ? 62 : 54), inner: words.count < 7)
        }
        for i in 0..<16 {
            let r = tile(i % 8 * 256, 1536 + i / 8 * 256, 256, 256)
            if i < 8 {
                if i % 2 == 0 { bend(CGPath(ellipseIn: r.insetBy(dx: 16, dy: 16), transform: nil), gaps: 330, 1) } else { frame(r, 24) }
                letters(Self.square[i], in: r.insetBy(dx: 58, dy: 58))
            } else {
                for (path, group) in Self.drawing(i - 8) {
                    var move = CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: 2.56, y: 2.56)
                    if let path = path.copy(using: &move) { bend(path, gaps: 230, group) }
                }
            }
        }
        guard let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer() else { return }
        func texture(_ format: MTLPixelFormat, _ context: CGContext? = nil, mips: Bool = false) -> MTLTexture {
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: n, height: n, mipmapped: mips)
            form.usage = [.shaderRead, .shaderWrite]
            form.storageMode = context == nil ? .private : .shared
            let one = device.makeTexture(descriptor: form)!
            if let context { one.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: context.bytesPerRow) }
            return one
        }
        let line = texture(.r8Unorm, lines), group = texture(.r8Unorm, groups), far = texture(.r32Float), near = texture(.r16Float), wide = texture(.r16Float), done = texture(.rgba8Unorm, mips: true)
        MPSImageEuclideanDistanceTransform(device: device).encode(commandBuffer: buffer, sourceTexture: line, destinationTexture: far)
        MPSImageGaussianBlur(device: device, sigma: 7).encode(commandBuffer: buffer, sourceTexture: line, destinationTexture: near)
        MPSImageGaussianBlur(device: device, sigma: 24).encode(commandBuffer: buffer, sourceTexture: line, destinationTexture: wide)
        guard let library = try? device.makeLibrary(source: Self.pack, options: nil), let function = library.makeFunction(name: "neonCityPack"),
              let state = try? device.makeComputePipelineState(function: function), let encoder = buffer.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(state)
        for (i, one) in [far, near, group, wide, done].enumerated() { encoder.setTexture(one, index: i) }
        encoder.dispatchThreadgroups(MTLSize(width: n / 16, height: n / 16, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        if let blit = buffer.makeBlitCommandEncoder() { blit.generateMipmaps(for: done); blit.endEncoding() }
        buffer.commit()
        // Another queue reads it.
        buffer.waitUntilCompleted()
        (self.queue, atlas) = (queue, done)
    }
    static let pack = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void neonCityPack(texture2d<float> far [[texture(0)]], texture2d<float> near [[texture(1)]], texture2d<float> group [[texture(2)]], texture2d<float> wide [[texture(3)]], texture2d<float, access::write> to [[texture(4)]], uint2 at [[thread_position_in_grid]]) {
        to.write(float4(saturate(far.read(at).r / 32.), saturate(near.read(at).r * 2.6), group.read(at).r, saturate(wide.read(at).r * 4.)), at);
    }
    """
    /// Line drawings in a square of 100, y up.
    static func drawing(_ number: Int) -> [(CGPath, CGFloat)] {
        func line(_ draw: (CGMutablePath) -> Void) -> CGPath { let p = CGMutablePath(); draw(p); return p }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch number {
        case 0: // A bowl with steam and sticks.
            return [(line { $0.move(to: at(14, 48)); $0.addCurve(to: at(86, 48), control1: at(20, 4), control2: at(80, 4)); $0.closeSubpath(); $0.move(to: at(36, 13)); $0.addLine(to: at(64, 13)) }, 0),
                    (line { p in for x in [32.0, 48, 64] { p.move(to: at(x, 56)); p.addCurve(to: at(x, 86), control1: at(x + 12, 66), control2: at(x - 12, 74)) } }, 1),
                    (line { $0.move(to: at(60, 54)); $0.addLine(to: at(90, 82)); $0.move(to: at(70, 53)); $0.addLine(to: at(94, 74)) }, 0.5)]
        case 1: // A fish.
            return [(line { $0.move(to: at(10, 48)); $0.addCurve(to: at(70, 50), control1: at(26, 80), control2: at(54, 76)); $0.addLine(to: at(90, 70)); $0.addCurve(to: at(90, 28), control1: at(80, 54), control2: at(80, 44)); $0.addLine(to: at(70, 46)); $0.addCurve(to: at(10, 48), control1: at(54, 20), control2: at(26, 20)) }, 0),
                    (line { p in p.addEllipse(in: CGRect(x: 23, y: 50, width: 7, height: 7)); for x in [40.0, 50, 60] { p.move(to: at(x, 61)); p.addQuadCurve(to: at(x, 36), control: at(x + 9, 48)) } }, 1)]
        case 2: // The moon and a star.
            return [(line { $0.move(to: at(58, 90)); $0.addCurve(to: at(66, 14), control1: at(4, 84), control2: at(10, 8)); $0.addCurve(to: at(58, 90), control1: at(36, 28), control2: at(34, 72)) }, 0),
                    (line { p in for i in 0..<10 { let a = Double(i) * .pi / 5 + .pi / 2, r = i % 2 == 0 ? 15.0 : 6; let q = at(70 + r * cos(a), 58 + r * sin(a)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }; p.closeSubpath() }, 1)]
        case 3: // An umbrella.
            return [(line { $0.move(to: at(10, 46)); $0.addCurve(to: at(90, 46), control1: at(18, 98), control2: at(82, 98)); $0.addQuadCurve(to: at(63, 46), control: at(76, 56)); $0.addQuadCurve(to: at(37, 46), control: at(50, 56)); $0.addQuadCurve(to: at(10, 46), control: at(24, 56)) }, 0),
                    (line { $0.move(to: at(50, 50)); $0.addLine(to: at(50, 18)); $0.addCurve(to: at(34, 18), control1: at(50, 6), control2: at(34, 6)) }, 1)]
        case 4: // A cup.
            return [(line { $0.move(to: at(18, 54)); $0.addLine(to: at(70, 54)); $0.addCurve(to: at(18, 54), control1: at(70, 8), control2: at(18, 8)); $0.move(to: at(69, 48)); $0.addCurve(to: at(62, 27), control1: at(94, 52), control2: at(84, 22)); $0.move(to: at(12, 14)); $0.addLine(to: at(78, 14)) }, 0),
                    (line { p in for x in [34.0, 52] { p.move(to: at(x, 62)); p.addCurve(to: at(x, 90), control1: at(x + 12, 72), control2: at(x - 12, 80)) } }, 1)]
        case 5: // A cat that looks back.
            return [(line { $0.move(to: at(24, 12)); $0.addCurve(to: at(34, 58), control1: at(14, 36), control2: at(30, 44)); $0.addLine(to: at(30, 84)); $0.addLine(to: at(42, 74)); $0.addLine(to: at(54, 74)); $0.addLine(to: at(66, 84)); $0.addLine(to: at(62, 56)); $0.addCurve(to: at(70, 12), control1: at(74, 44), control2: at(78, 26)); $0.closeSubpath() }, 0),
                    (line { $0.move(to: at(70, 14)); $0.addCurve(to: at(86, 46), control1: at(96, 12), control2: at(94, 34)); $0.move(to: at(39, 62)); $0.addLine(to: at(44, 62)); $0.move(to: at(52, 62)); $0.addLine(to: at(57, 62)) }, 1)]
        case 6: // A flower.
            return [(line { p in for i in 0..<5 { let a = Double(i) * 2 * .pi / 5 + .pi / 2, b = 0.62; p.move(to: at(50 + 9 * cos(a), 54 + 9 * sin(a))); p.addCurve(to: at(50 + 9 * cos(a), 54 + 9 * sin(a)), control1: at(50 + 56 * cos(a - b), 54 + 56 * sin(a - b)), control2: at(50 + 56 * cos(a + b), 54 + 56 * sin(a + b))) } }, 0),
                    (line { $0.addEllipse(in: CGRect(x: 44, y: 48, width: 12, height: 12)) }, 1)]
        default: // An arrow that points down to a door.
            return [(line { $0.move(to: at(20, 88)); $0.addCurve(to: at(50, 44), control1: at(60, 92), control2: at(66, 70)); $0.move(to: at(20, 74)); $0.addCurve(to: at(36, 46), control1: at(44, 76), control2: at(48, 60)); $0.addLine(to: at(20, 46)); $0.addLine(to: at(46, 10)); $0.addLine(to: at(70, 44)); $0.addLine(to: at(50, 44)) }, 0),
                    (line { p in for (x, y) in [(76.0, 82.0), (80, 64), (84, 46)] { p.addEllipse(in: CGRect(x: x, y: y, width: 9, height: 9)) } }, 1)]
        }
    }
    /// The words again, drawn long and soft, for the wet street.
    func blur(_ device: MTLDevice) {
        guard let written, let queue, let buffer = queue.makeCommandBuffer() else {
            // The shader names it, so there has to be one.
            if blurred == nil {
                let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
                blurred = device.makeTexture(descriptor: form)
            }
            return
        }
        let w = 480, h = 270
        if small == nil {
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            form.usage = [.shaderRead, .shaderWrite]
            form.storageMode = .private
            (small, spare) = (device.makeTexture(descriptor: form), device.makeTexture(descriptor: form))
            if blurred?.width != w { blurred = nil }
        }
        guard let small, let new = spare ?? { () -> MTLTexture? in
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            form.usage = [.shaderRead, .shaderWrite]
            form.storageMode = .private
            return device.makeTexture(descriptor: form)
        }() else { return }
        isBlurOld = false
        MPSImageBilinearScale(device: device).encode(commandBuffer: buffer, sourceTexture: written, destinationTexture: small)
        MPSImageBox(device: device, kernelWidth: 3, kernelHeight: 31).encode(commandBuffer: buffer, sourceTexture: small, destinationTexture: new)
        // The old one stays until the new one is ready.
        spare = nil
        guard blurred != nil else {
            buffer.commit()
            buffer.waitUntilCompleted()
            blurred = new
            return
        }
        nonisolated(unsafe) let ready = new
        buffer.addCompletedHandler { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.written != nil else { return }
                (self.blurred, self.spare) = (ready, self.blurred)
            } }
        }
        buffer.commit()
    }
}

// MARK: - The street, for the graphics chip. In meters, z along the street, y up.

private extension NeonCity {
    static let shader = """
    constexpr sampler neonCityTiles(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(16));
    constant float neonCityHalf = 5.;      // half the width of a street
    constant float neonCityStep = 2.6;     // from sign to sign
    constant float neonCityLeg = 74.;      // from corner to corner
    constant float neonCityBend = 4.;      // how wide the way turns

    struct neonCityEye {
        float3 at; float yaw, leg, length, turn, from;   // which street, how long it is, where it turns to, where it came from
        float2 middle; float zoom;                       // of the picture, in points
        float focus, open;                               // depth of field
        float rush;                                      // meters it moves while one picture is taken
        float time, clock;
        int mode;                                        // 0: walk, 1: start, 2: still
    };
    struct neonCitySign { float2 at, size; float2 tile, tiles; float3 a, b; float on, plate, light, seed, edge, flip, free, wall; bool there; };

    float3 neonCityColor(float n) {
        int i = int(fract(n) * 8.);
        const float3 all[8] = { float3(1, .10, .46), float3(.05, .75, 1), float3(1, .13, .07), float3(1, .42, .06), float3(.14, 1, .44), float3(1, .64, .32), float3(.13, .27, 1), float3(.58, .17, 1) };
        return all[i];
    }
    // The two leading colors of this stretch.
    float2 neonCityMood(float z, float leg) {
        float n = floor(z / 21. + hash1(leg + .3) * 3.), r = hash2(float2(n + 40., leg * 3. + 5.));
        return r < .3 ? float2(.01, .13) : r < .5 ? float2(.26, .64) : r < .7 ? float2(.13, .52) : r < .85 ? float2(.01, .9) : float2(.39, .13);
    }
    // The light that hangs in the wet air.
    float3 neonCityAir(float z, float leg) {
        float a = noise2(float2(z * .06 + 9., leg * 3.7)), b = noise2(float2(z * .045 + 31., leg * 5.1));
        float3 c = mix(float3(.34, .05, .24), float3(.03, .20, .30), smoothstep(.3, .7, a));
        return mix(c, float3(.36, .17, .05), smoothstep(.52, .8, b) * .8);
    }
    // How a tube strikes: `x` seconds after the current is there.
    float neonCityStrike(float x, float h) {
        if (x < 0) return 0;
        if (x > 2.5) return 1;
        float tries = step(.52, hash1(floor(x * 24.) + h * 57.)) * (.25 + x * 1.1);
        return x < .75 ? tries : 1. + .7 * exp(-(x - .75) * 4.);
    }
    // The current in this place: strikes at the start, and fails now and then in the walk.
    float neonCityPower(float z, float side, float h, thread const neonCityEye &e) {
        float ahead = max(z - e.at.z, 0.);
        if (e.mode == 1) {
            float on = 1.4 + abs(z - 6.) / 24. + h * .5;
            float over_ = smoothstep(5.7, 6.35, e.time);
            return neonCityStrike(e.time - on, h) * (1. + over_ * 1.6 + over_ * 1.6 * step(.5, hash1(floor(e.time * 30.) + h * 9.)));
        }
        float hum = h > .93 ? .35 + .65 * step(.3, hash1(floor(e.clock * 13.) + h * 77.)) * step(.35, noise2(float2(e.clock * .9, h * 90.))) : 1.;
        if (e.mode == 0) {
            float q = fmod(e.clock + 60., 170.) - 160.;
            if (q > 0) {
                float off = min(ahead / 45., 1.2) + h * .15, on = 4.2 + min(ahead / 16., 3.) + h * .6;
                return hum * (q < off ? 1. : neonCityStrike(q - on, h));
            }
        }
        return hum;
    }
    float neonCityCurrent(thread const neonCityEye &e) {
        if (e.mode == 1) return .07 * smoothstep(.7, 1.5, e.time) + .93 * smoothstep(1.7, 3.8, e.time) + 1.1 * smoothstep(5.7, 6.35, e.time);
        if (e.mode == 0) { float q = fmod(e.clock + 60., 170.) - 160.; return q > 0 ? max(max(smoothstep(.8, .0, q), smoothstep(4.4, 7., q)), .10 + (q > 2.3 && q < 2.95 ? .75 * step(.4, hash1(floor(q * 16.))) : 0.)) : 1.; }
        return 1.;
    }
    // The sign that hangs at this height on plane k. `side` is -1 or 1.
    neonCitySign neonCityPick(float k, float side, float y, thread const neonCityEye &e) {
        neonCitySign s; s.there = false; s.on = 0; s.edge = 0; s.flip = 1; s.free = 9; s.wall = 9;
        float2 id = float2(k + 300., side * 4. + e.leg * 9. + 7.);
        float h = hash2(id);
        bool tall = h < .42;
        float high = tall ? 5.3 : 2.35, low = 2.0 + 1.5 * hash2(id + 71.);
        float j = floor((y - low) / high);
        if (j < 0 || j > (tall ? 2. : 5.)) return s;
        float2 r = hash22(id * 1.7 + j * 19.3), q = hash22(id * 2.3 + j * 7.1 + 50.);
        if (r.x < .20 && !(e.mode == 1 && k < 9.)) return s;
        // Corners of streets stay free, and the bridge.
        float z = k * neonCityStep;
        if (e.mode == 0 && k > 10.5 && k < 16.5 && y > 4.6 && j > 0) return s;
        if (abs(z) < neonCityHalf + 1. && side * e.from > 0) return s;
        s.there = true;
        float inside = fract((y - low) / high) * high;
        s.edge = smoothstep(0., .45, min(inside, high - inside));
        s.free = min(inside, high - inside);
        s.seed = q.x;
        float pick = floor(r.y * 7.99);
        if (tall) {
            float hh = mix(4.1, 4.9, q.y);
            s.size = float2(hh / 3., hh) * .5;
            s.tile = float2(pick * 256., 0); s.tiles = float2(256, 768);
        } else if (q.x < .62) {
            float w = mix(2.9, 4.1, q.y);
            pick = floor(r.y * 11.99);
            s.size = float2(w, w * .5) * .5;
            s.tile = float2(fmod(pick, 4.) * 512., 768. + floor(pick / 4.) * 256.); s.tiles = float2(512, 256);
        } else {
            float w = mix(1.6, 2.1, q.y);
            pick = floor(r.y * 15.99);
            s.size = float2(w * .5);
            s.tile = float2(fmod(pick, 8.) * 256., 1536. + floor(pick / 8.) * 256.); s.tiles = float2(256);
        }
        float reach = neonCityHalf - .3 - s.size.x - .7 * q.x;
        s.at = float2(side * reach, low + (j + .5) * high);
        float2 mood = neonCityMood(z, e.leg);
        float c = hash2(id + j * 3.3 + 11.);
        s.a = neonCityColor(c < .42 ? mood.x : c < .76 ? mood.y : c * 7.3);
        s.b = neonCityColor(c < .42 ? mood.y : c < .76 ? mood.x + .001 : c * 3.1 + .4);
        s.plate = step(.12, hash2(id + j * 5.7 + 23.));
        s.light = step(.86, hash2(id + j * 8.1 + 37.));
        s.on = neonCityPower(z, side, hash2(id + j * 2.9 + 3.), e);
        // The very first one.
        if (e.mode == 1 && k == 3. && side > 0 && j == 0 && e.time < 2.8) { s.on = neonCityStrike(e.time - .7, .31) * 1.25; s.light = 0; s.plate = 1; }
        return s;
    }
    // One sign at `p`. `thin` is how soft it is across, `way` how far it is smeared. Color in front, and what it covers.
    float4 neonCityGlass(neonCitySign s, float2 p, float thin, float2 way, texture2d<float> t) {
        float2 q = p - s.at, soft = thin + abs(way);
        float2 in_ = smoothstep(s.size + soft, s.size - soft * .9, abs(q)) * min(1., s.size / max(soft, .001));
        float cover = in_.x * in_.y * smoothstep(0., .10, s.free);
        float3 light = float3(0);
        if (cover > .002) {
            float2 to = s.tiles / 2048. / (2. * s.size) * float2(1, -1), at = (s.tile + s.tiles * .5) / 2048. + q * float2(s.flip, 1) * to;
            float2 low = (s.tile + 3.) / 2048., high = (s.tile + s.tiles - 3.) / 2048.;
            float2 a = way * to, b = length(way) > thin ? normalize(float2(-way.y, way.x)) * thin * abs(to) : float2(0, thin) * to;
            if (length(way) <= thin) a = float2(thin, 0) * to;
            float4 v = t.sample(neonCityTiles, clamp(at, low, high), gradient2d(a * 1.3, b * 1.3));
            float d = v.r * 32. / 3.4, px = thin * s.tiles.y / (2. * s.size.y) / 3.4;
            float glass = smoothstep(1. + px, max(1. - px, 0.), d) / (1. + px * .35);
            float3 c = mix(s.a, s.b, smoothstep(.25, .75, v.b));
            // Glass that is dark still shows a little.
            float3 core = mix(c, float3(1), .72 * smoothstep(.95, .1, d)) * 1.75;
            if (s.light > .5) {
                // A box with tubes inside and dark letters on it.
                float3 face = mix(s.a, float3(1, .95, .86), .5) * (.78 + .10 * sin(q.y / s.size.y * 9. + 1.));
                light = face * s.on * mix(1., .08, glass) + s.a * v.g * .1;
            } else {
                light = glass * (core * s.on + .05) + c * s.on * (v.g * .46 + v.a * .24);
                light *= .8 + .2 * smoothstep(-1., .6, q.y / s.size.y + s.seed);
            }
            // The painted box, its folds and its rim.
            float rim = smoothstep(.07, .02, min(s.size.x - abs(q.x), s.size.y - abs(q.y)));
            light += s.plate * (float3(.012, .013, .017) + rim * (float3(.02) + s.a * .12 * s.on));
            light *= cover;
            cover *= max(s.plate, max(s.light, glass));
            if (s.plate < .5) cover = max(cover, in_.x * in_.y * smoothstep(0., .10, s.free) * .55);
        }
        // Light in the wet air around it.
        float away = max(toBox(q, s.size, .05), 0.);
        light += (s.a + s.b * .4) * s.on * exp(-away * 1.7) * .11 * s.edge * smoothstep(0., 1., s.wall) * (1. - cover);
        return float4(light, cover);
    }
    float neonCityOver(float r, float from) { return smoothstep(from, from * .6, r); }

    // Somebody with an umbrella, seen from behind. `p` from their feet, in meters. Light (x), how much is covered (y), and how much of the light comes through the cloth (z).
    float3 neonCityWalker(float2 p, float h, float time, float px) {
        px += .006;
        p /= .92 + .14 * fract(h * 7.3);
        // Two steps in each round: the weight goes from foot to foot, the head follows late.
        float beat = time * (5.3 + .7 * fract(h * 3.1)) + h * 40., sway = sin(beat), bob = .016 * cos(beat * 2.);
        p.x -= .020 * sway * smoothstep(0., .9, p.y);
        float2 q = p - float2(0, bob);
        bool isLong = fract(h * 5.7) > .4;
        float hem = isLong ? .46 : .74, down = saturate((1.42 - q.y) / (1.42 - hem));
        // The coat: round shoulders, a waist, and a hem that swings.
        float wide = mix(.185, .235, smoothstep(.0, .18, down)) - .040 * exp(-pow((q.y - 1.02) / .13, 2.)) + (isLong ? .055 : .02) * smoothstep(.45, 1., down);
        float coat = max(abs(q.x + .018 * sway * down * down) - wide, max(q.y - 1.455 + 1.2 * q.x * q.x, hem - q.y + .014 * sin(q.x * 21. + beat))) * .92;
        coat = max(coat, length(float2(q.x, (q.y - 1.12) * .52)) - .30 * (1. + .25 * step(q.y, 1.12)));
        float body = min(coat, max(abs(q.x) - .052, abs(q.y - 1.47) - .06));
        body = min(body, length((q - float2(.006 * sway, 1.60)) * float2(1.12, .90)) - .102);
        // The legs: one carries, the other bends its knee and comes forward.
        for (int i = 0; i < 2; i++) {
            float way = i == 0 ? 1. : -1., lift = smoothstep(.15, 1., way * sway), x = way * .078;
            float2 hip = float2(x, .84), knee = float2(x + way * .018 * lift, .47 + .035 * lift), foot = float2(x * .72, .075 + .17 * lift);
            body = min(body, toLine(p, hip, knee) - .078);
            body = min(body, toLine(p, knee, foot) - mix(.048, .064, smoothstep(foot.y, knee.y, p.y)));
            body = min(body, length((p - foot + float2(-way * .012, .030)) * float2(.80, 1.35)) - .058);
        }
        // One arm holds the umbrella, the other one hangs, sometimes with a bag.
        float hand = fract(h * 11.) > .5 ? 1. : -1.;
        float2 grip = float2(hand * .135, 1.24 + bob), elbow = float2(hand * .265, 1.10 + bob), top = float2(hand * .035, 2.12 + bob);
        body = min(body, toLine(p, float2(hand * .185, 1.37 + bob), elbow) - .052);
        body = min(body, toLine(p, elbow, grip) - .044);
        float2 low = float2(-hand * (.262 + .012 * sway), .84 + bob);
        body = min(body, toLine(p, float2(-hand * .195, 1.36 + bob), low) - .046);
        if (fract(h * 23.) > .55) body = min(body, min(toBox(p - low - float2(0, -.24), float2(.10, .13), .02), abs(length((p - low - float2(0, -.09)) * float2(1, .8)) - .07) - .008));
        float shaft = toLine(p, grip - float2(0, .05), top) - .009;
        // The cloth: a flat bow over the head, with points where the ribs end.
        float2 u = turn(-(hand * .05 + .03 * sin(beat * .5 + h * 9.) + .16 * (fract(h * 17.) - .5))) * (p - top);
        float half_ = .56, high = .285, r = (half_ * half_ + high * high) / (2. * high), at = clamp(u.x / half_, -1., 1.);
        float fan = asin(at) * 2.55, tip = abs(cos(fan * 3.14159 * .5 + 1.5708));
        float bow = length(u - float2(0, -r)) - r, rim = -high + .045 * pow(tip, .7);
        float cloth = max(bow, rim - u.y), roof = smoothstep(px, -px, cloth);
        float rib = smoothstep(.10 + px * 6., .0, abs(fract(fan * .5 + .5) - .5) < .001 ? 0. : abs(abs(fract(fan * .5) - .5) - .5) * 2.) * roof;
        float spike = toLine(u, float2(0), float2(0, .055)) - .007;
        float dark = smoothstep(px, -px, min(body, min(shaft, spike)));
        bool isClear = fract(h * 13.) > .62;
        float cover = max(dark, roof * (isClear ? .50 + .35 * rib : .96));
        // Light from the signs above: on the upper side, on the shoulders, and through thin cloth.
        float edge = smoothstep(.030 + px, .0, abs(bow)) * smoothstep(rim - px, rim + px + .01, u.y) * (.45 + .55 * smoothstep(-1., .6, at * hand));
        float hemline = smoothstep(.012 + px, .0, abs(u.y - rim)) * smoothstep(half_ + px, half_ - .02, abs(u.x));
        float skin = smoothstep(-.030 - px, .0, body) * dark * (1. - roof) * (.25 + .75 * smoothstep(.7, 1.45, p.y));
        float light = edge * .85 + hemline * .22 + roof * (1. - dark) * (isClear ? .34 : .07) * (1. - .55 * rib) + skin * .34;
        return float3(light, cover, roof);
    }

    // A band in the middle of a cell, 0 at its borders however soft it is.
    float neonCityBand(float f, float half_, float soft) { soft = clamp(soft, .004, .5 - half_); return smoothstep(half_ + soft, half_ - soft, abs(f - .5)); }
    // Leaves, as a dark and a lit part.
    float2 neonCityLeaves(float2 p, float soft) {
        float far = smoothstep(.03, .10, soft); if (far > .99) return float2(.55, .13);
        float2 g = p * 7.; float most = 0, lit = 0;
        for (int i = 0; i < 2; i++) {
            float2 c = g * (1. + .6 * i) + i * 5.7, n = floor(c), f = fract(c) - .5, r = hash22(n + 3.);
            float2 v = turn(r.x * 6.28) * (f - (r - .5) * .3);
            float leaf = smoothstep(.10 + soft * 7., -.10 - soft * 7., length(v * float2(1., 2.4)) - .40) * smoothstep(.5, .44, max(abs(f.x), abs(f.y)));
            most = max(most, leaf); lit = max(lit, leaf * (.35 + .65 * r.y) * (.5 + v.y));
        }
        return mix(float2(most, lit), float2(.55, .13), far);
    }

    // Colors of flowers.
    float3 neonCityBloom(float k) {
        return k < .22 ? float3(1, .12, .16) : k < .42 ? float3(1, .36, .56) : k < .58 ? float3(1, .93, .84) : k < .74 ? float3(1, .66, .14) : k < .88 ? float3(.60, .28, .95) : float3(1, .40, .20);
    }

    // What is behind the glass. `o` on the pane, `d` leads in (z is 1).
    float3 neonCityRoom(int type, float3 o, float3 d, float shop, float3 tint, float2 id, float px, thread const neonCityEye &e) {
        float deep = type == 1 ? 2.2 : mix(2.3, 3.3, fract(shop * 7.)), blur_ = px * 1.6 + .006;
        float tx = ((d.x > 0 ? 2.05 : -2.05) - o.x) / (abs(d.x) < 1e-4 ? 1e-4 : d.x), ty = ((d.y > 0 ? 2.75 : 0.) - o.y) / (abs(d.y) < 1e-4 ? 1e-4 : d.y);
        float s = max(min(deep, min(tx, ty)), 0.);
        float3 h = o + d * s;
        float lamp = exp(-abs(h.y - 2.7) * .55), corner = 1.;
        float3 look;
        if (s >= ty) {
            if (d.y > 0) look = tint * (.20 + 2. * smoothstep(.10 + blur_, .04, abs(abs(h.x) - .9)) * smoothstep(.0, .25, abs(fract(h.z * .8) - .5)));
            else look = tint * .14;
        } else {
            // Back and sides are one long wall that is folded, so nothing breaks in the corners.
            if (s < deep) { corner = smoothstep(-.1, .7, deep - h.z); h.x = sign(d.x) * (2.05 + deep - h.z); blur_ *= 1.8; }
            else corner = smoothstep(-.1, .7, 2.05 - abs(h.x));
            float3 mean = tint * .17 * (.35 + lamp * .9);
            if (type == 0) {
                // Washing machines, two rows, some of them turn.
                float2 m = float2(h.x / .82 + .5, (h.y - .12) / .86), n = floor(m), f = (fract(m) - .5) * float2(.82, .86); float r = hash2(n + id), ring = length(f - float2(0, -.04));
                float3 front = float3(.40, .46, .44) * (.30 + lamp * .5) * (.8 + .3 * hash2(n + 4.));
                front = mix(front, float3(.02, .03, .035), smoothstep(.27 + blur_, .27 - blur_, ring));
                float a = atan2(f.y + .04, f.x) + e.clock * (r > .4 ? 3.4 : 0.);
                front += (.10 + .16 * smoothstep(.2, .9, sin(a * 2. + ring * 9.))) * neonCityColor(r * 7.) * smoothstep(.22 + blur_, .20 - blur_, ring);
                front += .3 * smoothstep(.03 + blur_, .0, abs(ring - .27)) + float3(.1, 1, .5) * smoothstep(.02 + blur_, .0, length(f - float2(.26, .33)));
                front *= smoothstep(0., .03 + blur_, .41 - abs(f.x)) * smoothstep(0., .03 + blur_, .43 - abs(f.y));
                look = mix(mean * (1. + .4 * smoothstep(.1, .0, abs(h.y - 2.1))), front, smoothstep(1.86 + blur_, 1.84 - blur_, h.y));
            } else if (type == 3) {
                // Games in a row: bright screens in dark boxes.
                float m = h.x / .82 + .5, n = floor(m), x = (fract(m) - .5) * .82, r = hash2(float2(n, id.x));
                float3 glow_ = neonCityColor(r * 8.3), box_ = glow_ * .05 + tint * .02;
                float2 g = float2(x * 11., h.y * 11. + e.clock * (1. + r)), gn = floor(g);
                float dots = step(.80, hash2(gn + n * 5.)) * neonCityBand(fract(g.x), .36, blur_ * 11.) * neonCityBand(fract(g.y), .36, blur_ * 11.);
                float play = .20 + .5 * smoothstep(1.05, 1.5, h.y) + 1.2 * dots;
                box_ = mix(box_, mix(glow_, neonCityColor(hash2(gn + n) * 8.), .5 * dots) * play * 1.1, smoothstep(blur_, -blur_, toBox(float2(x, h.y - 1.28), float2(.25, .22), .03)));
                box_ += glow_ * 1.1 * smoothstep(blur_, -blur_, toBox(float2(x, h.y - 1.78), float2(.30, .08), .02)) + float3(1, .8, .3) * .5 * smoothstep(.022 + blur_, .0, abs(h.y - .86));
                look = mix(mean * .4, box_ * smoothstep(.41, .36, abs(x)), smoothstep(1.96 + blur_, 1.92 - blur_, h.y));
            } else if (type == 4) {
                // Flowers in buckets on three steps, each bucket of one color.
                float2 leaf = neonCityLeaves(h.xy, blur_);
                float3 sum = tint * .035 + float3(.03, .11, .045) * leaf.y * leaf.x;
                float many = smoothstep(.035, .08, blur_);
                for (int i = 0; i < 3 && many < .99; i++) {
                    float2 g = turn(.35 * i) * h.xy * (4.2 + 1.1 * i) + i * 3.3, n = floor(g), f = fract(g) - .5, r = hash22(n + id + i * 7.);
                    float2 v = f - (r - .5) * .36; float a = atan2(v.y, v.x), long_ = length(v), b = blur_ * 5.;
                    float size = .23 + .09 * r.x, bloom = smoothstep(size + b + .02, size - b - .03, long_ + .014 * cos(a * 7. + r.x * 9.)) * smoothstep(.5, .42, max(abs(f.x), abs(f.y)));
                    // Which bucket it stands in.
                    float2 c = h.xy - turn(-.35 * i) * (v / (4.2 + 1.1 * i)); float2 pot = floor(c / float2(.46, .70)); float2 in_ = fract(c / float2(.46, .70));
                    float kind = hash2(pot + id * 1.7);
                    float3 color = neonCityBloom(kind);
                    float folds = .62 + .38 * sin(long_ * 34. + a * 2. + r.y * 6.) * smoothstep(.09, .02, b);
                    sum *= 1. - .55 * smoothstep(size + .14, size - .05, long_) * step(.35, in_.y);
                    sum = mix(sum, color * (.35 + .55 * r.y) * folds * (.7 + .8 * v.y / size), bloom * step(.35, in_.y) * step(.18, r.x));
                }
                float2 f = h.xy / float2(.46, .70); float2 pot = floor(f); f = fract(f);
                // Far or fast they are only spots of color.
                float2 mid = float2(f.x - .5, f.y - .68) * float2(1., 1.25);
                sum = mix(sum, neonCityBloom(hash2(pot + id * 1.7)) * .34 * smoothstep(.55, .10, length(mid)) + float3(.01, .03, .015), many);
                float can = neonCityBand(f.x, .30 + .06 * f.y, blur_ * 2.2) * smoothstep(.40 + blur_, .36 - blur_, f.y);
                sum = mix(sum, float3(.10, .11, .12) * (.4 + 1.4 * smoothstep(.45, .0, abs(f.x - .36))), can);
                look = mix(mean, sum * (.6 + 1.1 * lamp), smoothstep(2.2, 2.0, h.y));
            } else {
                // Shelves: bowls and bottles, or books.
                float cells = type == 1 ? 5.4 : 10., rows = type == 1 ? 2.1 : 2.9, bw = blur_ * cells;
                float2 g = float2(h.x * cells, h.y * rows), n = floor(g), f = fract(g);
                float r = hash2(n + id * 1.3), high = .45 + .36 * hash2(n + 9.);
                float round_ = type == 1 ? .30 + .10 * step(f.y, high * .7) : .44;
                float thing = neonCityBand(f.x, round_, bw) * smoothstep(high + min(bw, .12), high - min(bw, .12), f.y) * smoothstep(.0, .06, f.y) * step(.12, r);
                float3 color = mix(tint, neonCityColor(r * 5.3), type == 1 ? .18 : .30) * (.2 + .9 * fract(r * 13.)) * (.6 + .6 * f.y) * (.7 + .5 * smoothstep(.3, .0, abs(f.x - .36)));
                float board = smoothstep(.05, .0, min(f.y, 1. - f.y));
                float3 sharp_ = mix(tint * .16, color * .75, thing) * (1. - .75 * board) * (.35 + lamp * .9);
                look = mix(sharp_, mean, max(smoothstep(.25, .9, bw), smoothstep(2.2, 2.35, h.y)));
            }
        }
        look *= .35 + .65 * corner;
        if (type == 1 || type == 2) {
            // A counter, somebody behind it, and lamps over it.
            float3 q = o + d * .95;
            if (.95 < s) {
                float who = fract(shop * 11.);
                float2 w = q.xy - float2((who - .5) * 2.2 + .12 * sin(e.clock * .4 + who * 9.), 1.42);
                float body = min(length(w * float2(1.1, .9)) - .115, toBox(w - float2(0, -.55), float2(.21 - .1 * smoothstep(-.3, -.1, w.y), .40), .10));
                look = mix(look, tint * .03, smoothstep(blur_, -blur_, body));
                look = mix(look, tint * .06, smoothstep(blur_, -blur_, q.y - .92));
                look += tint * .42 * smoothstep(.03 + blur_, .0, abs(q.y - .94));
                float f = (fract(q.x / .95) - .5) * .95, b = min(blur_, .30);
                float2 l = float2(f, q.y - 2.05);
                float shade = smoothstep(b, -b, length(l * float2(1, 1.3)) - .10) * smoothstep(.47, .36, abs(f)), cord = smoothstep(.012 + b, 0., abs(f)) * step(2.12, q.y) * .6;
                look *= 1. - cord;
                look = mix(look, mix(tint, float3(1, .8, .55), .5) * 1.7, shade);
                if (type == 1) {
                    // Steam from the pots.
                    float puff = noise2(float2(q.x * 2.2, q.y * 1.7 - e.clock * .8)) * .6 + noise2(float2(q.x * 5., q.y * 3.6 - e.clock * 1.5)) * .4;
                    float steam = smoothstep(.38, .8, puff) * exp(-pow((q.x - (who - .5) * 2.) / .8, 2.)) * smoothstep(.9, 1.2, q.y);
                    look = mix(look, tint * .75, steam * .75);
                }
            }
        }
        return look;
    }

    // A way between two houses, open to the sky.
    float3 neonCityAlley(float3 o, float3 d, float side, float shop, float px, float current, thread const neonCityEye &e, texture2d<float> t) {
        const float wide = 1.075, deep = 15.;
        float tx = ((d.x > 0 ? wide : -wide) - o.x) / (abs(d.x) < 1e-4 ? 1e-4 : d.x), ty = d.y < -1e-4 ? -o.y / d.y : 1e5, s = clamp(min(deep, min(tx, ty)), 0., deep);
        float3 h = o + d * s, warm = neonCityColor(shop * 6.1), haze = mix(warm, float3(.5, .28, .3), .5) * (.10 + .30 * exp(-h.y * .22)) * current;
        float3 look = haze;
        if (s >= ty) look = float3(.010) + warm * .10 * current * smoothstep(.3, .7, noise2(float2(h.x * 6., h.z * 1.2)));
        else if (s < deep) {
            float bpx = px * 1.5 + s * .001;
            float2 g = float2(h.z / .24 + .5 * floor(h.y / .08), h.y / .08), j = abs(fract(g) - .5);
            float brick = mix(.8, (.6 + .5 * hash2(floor(g))) * (1. - .6 * max(smoothstep(.44, .48, j.x), smoothstep(.38, .46, j.y))), smoothstep(.025, .006, bpx));
            float near = .35 + .65 * (exp(-pow((h.z - 2.2) / 1.3, 2.)) + exp(-pow((h.z - 5.6) / 1.5, 2.)));
            look = (float3(.018) + warm * .085 * near * current) * brick;
            // Back doors and windows with light.
            float2 c = float2(h.z / 2.9 + shop * 5., h.y / 2.6), n = floor(c), f = fract(c); float r = hash2(n + side + shop * 31.);
            float lit = step(.42, r) * neonCityBand(f.x, .17, bpx / 2.9) * neonCityBand(f.y, .24, bpx / 2.6);
            // Bars, a blind that is half down, and a sill.
            float2 v = (f - .5) / float2(.17, .24); float bars = max(smoothstep(.07, .03, abs(v.x)), smoothstep(.06, .025, abs(v.y - .15)));
            float blind = smoothstep(-.02, .02, v.y - .9 + 1.3 * fract(r * 23.));
            lit *= (1. - .9 * bars) * mix(.55 + .45 * smoothstep(-1., .8, v.y), .30 + .06 * sin(v.y * 60.) * smoothstep(.03, .008, bpx), blind);
            look += mix(float3(1, .58, .25), float3(.65, .95, .8), step(.8, r)) * lit * (.22 + .35 * fract(r * 9.)) * min(current + .1, 1.4);
            look *= 1. - .7 * smoothstep(.03, .02, abs(f.y - .235)) * smoothstep(.21, .20, abs(f.x - .5));
        }
        look = mix(haze, look, exp(-s * .075));
        // Small signs, lamps on a string and somebody far in, from the back to the front.
        for (int i = 3; i >= 0; i--) {
            float z = 1.3 + 2.7 * i + .8 * fract(shop * (13. + i));
            // The light of a sign that is behind this wall still falls on it.
            float past = max(z - s, 0.);
            if (past > 2.5) continue;
            float2 q = o.xy + d.xy * min(z, s); float r = fract(shop * (37. + 11. * i)), b = px * (1. + z * .10), fog = exp(-z * .06);
            if (i == 2 && past <= 0.) {
                float3 w = neonCityWalker(float2(q.x - (r - .5) * .8, q.y), r, e.clock, b + .01);
                look = look * (1. - w.y) + haze * w.x * 2.2;
            }
            neonCitySign a; a.there = true; a.seed = r; a.edge = 1; a.free = 9; a.wall = 9; a.flip = -side; a.plate = 1; a.light = 0;
            a.a = neonCityColor(shop * 6.1 + i * .27); a.b = neonCityColor(r * 8.); a.on = neonCityPower(e.at.z, side, r, e) * fog;
            float hang = i % 2 == 0 ? 1. : -1.; bool isTall = r > .5;
            a.size = isTall ? float2(.25, .75) : float2(.40, .40); a.at = float2(hang * (wide - .1 - a.size.x), 2.5 + 1.5 * fract(r * 7.));
            float pick = floor(fract(r * 19.) * 7.99);
            if (isTall) { a.tile = float2(pick * 256., 0); a.tiles = float2(256, 768); } else { a.tile = float2(pick * 256., 1536. + 256. * step(.25, r)); a.tiles = float2(256); }
            float4 g = neonCityGlass(a, q, b, float2(0), t);
            if (past > 0.) { look += g.rgb * (1. - g.a) * exp(-past * 2.2) * smoothstep(2.5, 1.8, past); continue; }
            look = look * (1. - g.a) + g.rgb;
            // Paper lamps.
            float y = 3.35 + .5 * r + .10 * q.x * q.x, f = (fract(q.x / .54) - .5) * .54;
            float ball = length(float2(f, (q.y - y + .17) * .85)) - .10, soft = min(b, .12);
            look *= 1. - .7 * smoothstep(.010 + b, 0., abs(q.y - y)) * min(1., .012 / b);
            if (i % 2 == 1) look = mix(look, float3(1, .30, .07) * (1.1 - ball * -2.) * min(current, 1.5) * fog, smoothstep(soft, -soft, ball) * smoothstep(.27, .2, abs(f)));
        }
        return look;
    }

    // Steps that lead up behind an open door, with a lit edge on each.
    float3 neonCityStairs(float3 o, float3 d, float shop, float3 tint, float px, thread const neonCityEye &e) {
        const float wide = 1.02; float blur_ = px * 1.4 + .004;
        float tx = ((d.x > 0 ? wide : -wide) - o.x) / (abs(d.x) < 1e-4 ? 1e-4 : d.x), s = 6., n = 20.; bool isTop = false;
        for (int i = 0; i < 18; i++) {
            float z = .35 + .29 * i, y = o.y + d.y * z;
            if (y < .185 * (i + 1)) { isTop = y < .185 * i; n = i; s = isTop && d.y < 0 ? max((.185 * i - o.y) / d.y, 0.) : z; break; }
        }
        // The ceiling goes up with the steps.
        float slope = .185 / .29, tc = d.y > slope ? (2.45 - slope * .35 - o.y) / (d.y - slope) : 1e5;
        float3 color = neonCityColor(shop * 5.7), h; float end = max(min(s, min(tx, tc)), 0.);
        h = o + d * end;
        float up = h.y - slope * (h.z - .35), glow_ = .35 + .65 * exp(-end * .22);
        if (tc <= min(s, tx)) return tint * (.10 + 1.7 * smoothstep(.05 + blur_, .02, abs(h.x)) * smoothstep(.02, .10, abs(fract(h.z * .9) - .5))) * glow_;
        if (tx < s) {
            // Tiles to the height of a hand, and a tube as a rail.
            float2 g = float2(h.z, up) / .16, j = abs(fract(g) - .5); float joint = max(smoothstep(.42, .48, j.x), smoothstep(.42, .48, j.y)) * smoothstep(.05, .01, px);
            float3 look = tint * (up < 1.0 ? .20 * (1. - .5 * joint) : .13) * (.6 + .5 * smoothstep(.2, 2.4, up));
            return (look + color * (1.5 * smoothstep(.028 + blur_, .008, abs(up - 1.04)) * min(1., .03 / blur_) + .22 * exp(-abs(up - 1.04) * 5.))) * glow_;
        }
        float in_ = fract((h.y - .001) / .185);
        float3 look = tint * (isTop ? .22 : .085) + color * (.9 * smoothstep(.75 - blur_ * 4., 1., in_) * (isTop ? 0. : 1.) + .05);
        return look * glow_ * (.65 + .35 * smoothstep(wide, wide - .4, abs(h.x)));
    }

    // Walls with windows and shops. `at.x` along the street, `at.y` up. `way` leads into the wall: along, up, in.
    float3 neonCityWall(float2 at, float3 way, float side, float px, thread const neonCityEye &e, texture2d<float> t, float current) {
        float z = at.x, y = at.y;
        const float wide = 4.3;
        float bay = floor(z / wide); float2 id = float2(bay + 200., side * 3. + e.leg * 5. + 4.);
        // Neighbors are never of the same kind.
        float shop = hash2(id), kind = fract(hash2(float2(id.y, 33.)) + bay * .61803), in_ = fract(z / wide), x = (in_ - .5) * wide;
        float own = min(neonCityPower(z, side, .1 + .8 * fract(shop * 41.), e), 2.), soft = px + .012;
        int type = kind < .11 ? 0 : kind < .25 ? 1 : kind < .35 ? 2 : kind < .44 ? 3 : kind < .55 ? 4 : kind < .72 ? 5 : kind < .84 ? 6 : 7;
        float3 tint = type == 0 ? float3(.66, .96, .84) : type == 1 ? float3(1, .52, .20) : type == 4 ? float3(.95, .85, .66) : shop < .34 ? float3(.66, .96, .84) : shop < .74 ? float3(1, .60, .27) : neonCityColor(shop * 9.);
        float3 c = float3(.012, .012, .016) * (.6 + .8 * noise2(at * float2(.9, .35)));
        float3 o = float3(x, y, 0), d = float3(way.xy / max(way.z, .05), 1.);
        float alley = type == 5 ? smoothstep(1.075 + px, 1.075 - px, abs(x)) : 0.;
        if (alley > .999) return neonCityAlley(o, d, side, shop, px, current, e, t);
        if (y < 3.62) {
            float glass = smoothstep(1.96 + soft, 1.96 - soft, abs(x)) * smoothstep(.42 - soft, .42 + soft, y) * smoothstep(2.62 + soft, 2.62 - soft, y);
            if (type == 5) {
                // Beside the alley: a tiled corner with a lamp, and pots with plants.
                float2 q = float2(abs(x) - 1.55, y - 2.25);
                c += tint * own * (.9 * smoothstep(soft, -soft, toBox(q, float2(.07, .16), .05)) + .10 * exp(-length(q) * 2.2));
                float2 leaf = neonCityLeaves(at + shop, px); float bush = smoothstep(.75, .5, length((float2(abs(x) - 1.62, y - .72)) * float2(1.6, 1.)));
                c = mix(c, float3(.03, .09, .04) * leaf.y * (.4 + own), leaf.x * bush);
            } else if (type == 6) {
                float door = smoothstep(1.02 + soft, 1.02 - soft, abs(x)) * smoothstep(2.62 + soft, 2.62 - soft, y);
                if (door > .001) c = mix(c, neonCityStairs(float3(x, max(y, 0.), 0), d, shop, tint, px, e) * own, door);
                float frame_ = max(abs(x) - 1.12, y - 2.72);
                c += neonCityColor(shop * 5.7) * own * (1.2 * smoothstep(.024 + px, .006, abs(frame_)) * min(1., .026 / (px + .014)) + .13 * exp(-abs(frame_) * 7.)) * (1. - door);
            } else if (type == 7) {
                // Closed: a shutter, wet and dented, with posters.
                float ribs = .5 + .5 * sin(y * 58.), clear = smoothstep(.05, .0, px);
                float3 metal = float3(.030, .032, .037) * mix(.75, .35 + .8 * ribs, clear) * (.6 + .8 * noise2(at * 2.3));
                float2 q = float2(x * -side, y - .5) / float2(.68, .92); q.x += .23 * floor(q.y); float2 n = floor(q), f = fract(q), h = hash22(n + id * 3.1);
                float sheet_ = neonCityBand(f.x, .43, px * 1.5) * neonCityBand(f.y, .44, px * 1.1) * step(.50, h.x) * smoothstep(2.36, 2.33, y) * smoothstep(.48, .52, y) * step(abs(q.x * .68), 1.75);
                if (sheet_ > .001) {
                    float2 v = (f - .5) * float2(1.05, -1.3) * 256. + float2(floor(h.y * 7.99) * 256. + 128., 1920.);
                    float ink = smoothstep(.22, .06, t.sample(neonCityTiles, v / 2048., gradient2d(float2(px * .18, 0), float2(0, px * .18))).r) * step(max(abs(f.x - .5) * 1.05, abs(f.y - .5) * 1.3), .49);
                    float3 paper = mix(float3(.16, .15, .13), neonCityColor(h.y * 9.) * .22, step(.5, fract(h.x * 7.))) * (.6 + .6 * noise2(at * 5.)) * (.12 + .7 * min(current, 1.5));
                    metal = mix(metal, mix(paper, float3(.012), ink * .85), sheet_);
                }
                c = mix(c, metal, smoothstep(2.0 + soft, 2.0 - soft, abs(x)) * smoothstep(2.7 + soft, 2.7 - soft, y));
                // A lamp over it, and its light on the wet metal.
                float2 l = float2(x, y - 2.96); float fall = max(2.9 - y, 0.);
                float pool = exp(-pow(x / (.55 + .42 * fall), 2.)) * exp(-fall * .55) * smoothstep(-.02 - soft, .05 + soft, 2.92 - y);
                c += (c * 9. + .012) * float3(1, .66, .34) * pool * own;
                c = mix(c, float3(.008), smoothstep(soft, -soft, max(abs(l.x) - .10 - .55 * max(.10 - l.y, 0.), abs(l.y) - .10)));
                c += float3(1, .72, .4) * own * 1.3 * smoothstep(.16 + soft, .12, abs(l.x)) * smoothstep(.03 + soft, .0, abs(l.y + .10)) * min(1., .05 / (soft + .02));
                // A bicycle leans on it.
                float2 b = float2(x - (shop - .5) * 1.4, y - .34);
                if (abs(b.x) < 1.1 && b.y < 1.) {
                    float w = min(abs(length(b - float2(-.54, 0)) - .33), abs(length(b - float2(.54, 0)) - .33)) - .016;
                    w = min(w, min(min(toLine(b, float2(-.54, 0), float2(-.02, -.04)), toLine(b, float2(-.02, -.04), float2(-.20, .46))), min(toLine(b, float2(-.16, .36), float2(.38, .42)), toLine(b, float2(-.02, -.04), float2(.40, .34)))) - .014);
                    w = min(w, min(min(toLine(b, float2(.54, 0), float2(.36, .62)), toLine(b, float2(.36, .62), float2(.24, .66))), toLine(b, float2(-.54, 0), float2(-.16, .36))) - .013);
                    w = min(w, min(toLine(b, float2(-.30, .50), float2(-.12, .49)) - .030, toBox(b - float2(.60, .50), float2(.14, .11), .03)));
                    c = mix(c, float3(.004) + neonCityAir(z, e.leg) * .16 * smoothstep(-.03, .0, w) * current, smoothstep(px + .004, -px - .004, w));
                }
            } else if (glass > .001) {
                float3 look = neonCityRoom(type, float3(x, y - .1, 0), d, shop, tint, id, px, e);
                // Frames, and the wet pane itself.
                float bar = type == 1 ? 0. : smoothstep(.045 + soft, .045 - soft, abs(abs(x) - .68)) + smoothstep(.03 + soft, .03 - soft, abs(y - 2.18));
                float mist = noise2(at * float2(3., 1.4)) * smoothstep(1.5, .4, y);
                look = mix(look, tint * .20, mist * .5) * (1. - .94 * saturate(bar));
                if (type == 1) {
                    // A short curtain in five parts that moves a little, and red lamps in front.
                    float2 f = float2(fract(x / .78 + .5) - .5, y); float part = floor(x / .78 + .5), low = 1.80 + .03 * sin(e.clock * 1.1 + part * 1.7), folds = .75 + .25 * sin(x * 31. + part) * smoothstep(.05, .01, px);
                    float cloth_ = neonCityBand(f.x + .5, .465, px / .78) * smoothstep(low - soft, low + soft, y);
                    float disc = smoothstep(.15 + soft, .15 - soft, length(float2(f.x * .78, y - 2.2)));
                    look = mix(look, mix(neonCityColor(shop * 3.) * .13, float3(.62, .52, .42), disc) * folds, cloth_ * .97);
                    float2 l = float2(abs(x) - 1.62, y - 2.0); float ball = length(l * float2(1.1, .82)) - .21;
                    look += float3(1, .2, .04) * .20 * exp(-max(ball, 0.) * 5.);
                    look = mix(look, mix(float3(1, .16, .03), float3(1, .55, .2), saturate(-ball * 6.)) * (.85 + .15 * sin(l.y * 60.) * smoothstep(.04, .01, px)), smoothstep(soft, -soft, ball));
                }
                if (type == 4) {
                    // Plants that hang down from the frame.
                    float2 leaf = neonCityLeaves(at * 1.1, px); float fall = 2.75 - .35 - .55 * noise2(float2(z * 2.3, 4.));
                    look = mix(look, float3(.05, .20, .07) * leaf.y * 1.3, leaf.x * smoothstep(fall - .2, fall + .25, y));
                }
                c = mix(c, look * own * .92, glass);
            }
            // The board over the shop: a lit box with tubes on it.
            float board = smoothstep(2.05 + soft, 2.05 - soft, abs(x)) * smoothstep(2.74 - soft, 2.74 + soft, y) * smoothstep(3.52 + soft, 3.52 - soft, y);
            if (board > .001 && type < 5) {
                float3 a = neonCityColor(shop * 7.7), b = neonCityColor(shop * 5.1 + .3);
                float2 q = float2(x, y - 3.13);
                float pick = type == 0 ? 10. : type == 1 ? (shop > .5 ? 0. : 11.) : type == 2 ? 4. : type == 3 ? 9. : 8.;
                neonCitySign s; s.there = true; s.at = float2(0); s.size = float2(.80, .40); s.a = a; s.b = b; s.on = neonCityPower(z, side, shop, e); s.plate = 0; s.light = 0; s.seed = shop; s.edge = 1; s.free = 9; s.wall = 9; s.flip = 1;
                s.tile = float2(fmod(pick, 4.) * 512., 768. + floor(pick / 4.) * 256.); s.tiles = float2(512, 256);
                bool isLit = fract(shop * 13.) < .3;
                float3 face = isLit ? tint * (.20 + .10 * cos(q.x * 3.)) * own : float3(.016) + a * .035 * own;
                if (!isLit) {
                    float ends = min(abs(q.x) - 1.06, 1.93 - abs(q.x));
                    face += neonCityColor(shop * 3.7) * own * .9 * smoothstep(.022 + px, .008, abs(abs(q.y) - .27)) * smoothstep(-px - .01, px + .03, ends) * min(1., .03 / (px + .02));
                }
                float4 g = neonCityGlass(s, float2(x * -side, q.y), px, float2(0), t);
                face = face * (1. - g.a) + g.rgb * 1.1;
                c = mix(c, face, board);
            }
            // Tubes that stand at both sides of it.
            if (fract(shop * 17.) > .5 && type < 5) {
                float v = max(abs(abs(x) - 2.07), abs(y - 1.6) - 1.15);
                c += neonCityColor(shop * 3.7) * own * (1.5 * smoothstep(.020 + px, .008, v) * min(1., .026 / (px + .014)) + .16 * exp(-max(v, 0.) * 9.) * smoothstep(0., .08, 2.15 - abs(x)));
            }
        } else {
            float2 cell = float2(wide * .25, 2.7), g = float2(z, y - 3.62) / cell, k = floor(g), f = fract(g), w = px / cell;
            float lit = hash2(k + id.yy * 3.), pane = neonCityBand(f.x, .36, w.x) * neonCityBand(f.y + .06, .26, w.y);
            float cross_ = smoothstep(.02 + w.x, .012, abs(f.x - .5));
            float3 room = lit > .92 ? float3(.75, .95, .80) : float3(1, .60, .28);
            float on = step(.66, lit) * (.12 + .5 * fract(lit * 37.)) * (.55 + .45 * smoothstep(.3, .8, f.y)) * min(current + .12, 1.5);
            // Curtains, and now and then somebody at the window.
            on *= 1. - .55 * smoothstep(.10, .06, abs(abs(f.x - .5) - .30) ) - .8 * step(.93, fract(lit * 91.)) * smoothstep(.06, .0, length((f - float2(.42, .56)) * float2(1, 1.9)) - .10);
            c = mix(c, room * on * (1. - .7 * cross_) + float3(.006, .009, .014), pane);
            // Under the windows: coolers, or boxes with plants.
            float what = fract(lit * 11.);
            if (what > .62) {
                float box = neonCityBand(f.x, .34, w.x) * smoothstep(w.y, -w.y, abs(f.y - .13) - .10);
                c = mix(c, float3(.026, .029, .033) * (.55 + 2.8 * f.y) * (.7 + .3 * sin(f.x * 60.) * step(px, .02)), box);
            } else if (what > .34) {
                float2 leaf = neonCityLeaves(at, px); float bush = neonCityBand(f.x, .40, .10) * smoothstep(.40, .22, f.y + .10 * noise2(at * 3.)) * smoothstep(.04, .10, f.y);
                c = mix(c, float3(.03, .10, .045) * leaf.y * (.25 + min(current, 1.5)), leaf.x * bush);
            }
            // Signs flat on the wall, over the middle of a shop.
            float has = fract(shop * 29.);
            if (has > .30 && y < 9. && type != 5) {
                bool isTall = has > .66;
                neonCitySign s; s.there = true; s.at = float2((bay + .5) * wide + (isTall ? .9 * (fract(shop * 53.) - .5) : 0.), 6.1); s.size = isTall ? float2(.80, 2.4) : float2(1.15, 1.15); s.plate = 1; s.light = 0; s.seed = has; s.edge = smoothstep(0., .5, wide * .5 - abs(x)); s.free = 9; s.wall = 9; s.flip = 1;
                float2 mood = neonCityMood(s.at.x, e.leg); s.a = neonCityColor(fract(shop * 7.) < .5 ? mood.x : mood.y); s.b = neonCityColor(shop * 9.);
                float pick = floor(fract(shop * 31.) * 7.99); s.on = neonCityPower(z, side, has, e);
                if (isTall) { s.tile = float2(pick * 256., 0); s.tiles = float2(256, 768); } else { s.tile = float2(pick * 256., 1792.); s.tiles = float2(256); }
                float4 v = neonCityGlass(s, float2(s.at.x + (z - s.at.x) * -side, y), px, float2(0), t);
                v *= smoothstep(3.60, 3.74 + px * 2.5, y);
                c = c * (1. - v.a) + v.rgb;
            }
        }
        // Drain pipes where two houses meet.
        if (fract(shop * 19.) > .45) { float pipe = x + 2.03; c = mix(c, float3(.022) * (1.3 - abs(pipe) * 11.), smoothstep(.09 + px, .09 - px, abs(pipe)) * smoothstep(3.55, 3.65, y)); }
        // What the nearest signs throw on it.
        float k = z / neonCityStep;
        float3 wash = float3(0);
        for (int i = 0; i < 2; i++) {
            float n = floor(k) + i;
            neonCitySign s = neonCityPick(n, side, y, e);
            float dz = abs(k - n) * neonCityStep;
            if (s.there) wash += (s.a + s.b * .3) * s.on * exp(-dz * 1.1) * smoothstep(neonCityStep, neonCityStep * .4, dz) * s.edge;
        }
        // Small tiles, wet, each a little different.
        float2 tile = float2(z / .30 + .5 * floor(y / .15), y / .15), joint = abs(fract(tile) - .5);
        float clear = smoothstep(.05, .008, px), rough = mix(.75, (.55 + .5 * hash2(floor(tile))) * (1. - .75 * max(smoothstep(.455, .485, joint.x), smoothstep(.42, .47, joint.y))), clear);
        c += wash * (.15 * rough + .35 * c);
        return alley > .001 ? mix(c, neonCityAlley(o, d, side, shop, px, current, e, t), alley) : c;
    }

    // What the ground is like here: how it leans (xy), how much of a puddle it is (z), and how bright its own paint is (w).
    float4 neonCityGround(float2 at, float px, thread const neonCityEye &e) {
        float pool = noise2(at * float2(.62, .34) + e.leg * 7.) * .65 + noise2(at * 1.9 + 5.) * .35;
        pool = smoothstep(.50, .62, pool + smoothstep(3.2, 3.6, abs(at.x)) * .06 * (abs(at.x) < 3.7 ? 1. : -3.));
        float fine = smoothstep(.05, .004, px), time = e.clock;
        // Slow swell in the deep parts, sharp grain on the stones.
        float2 swell = float2(noise2(at * 2.3 + float2(time * .5, 0)), noise2(at * 2.3 + float2(40., time * .6))) - .5;
        float2 grain = (float2(noise2(at * 83.), noise2(at * 83. + 5.)) - .5) * smoothstep(.02, .004, px) + (float2(noise2(at * 31.), noise2(at * 31. + 9.)) - .5) * fine;
        float2 lean = mix(grain * .085 + swell * .035, swell * .022, pool);
        // Rings where drops fall into water.
        if (px < .05) for (int i = 0; i < 2; i++) {
            float2 g = at * (2.1 + .9 * i) + i * 3.7, id = floor(g), f = fract(g) - .5;
            float beat = time * 1.3 + hash2(id + 3. * i) * 9., age = fract(beat);
            float2 d = f - (hash22(id + floor(beat) * 1.7) - .5) * .5;
            float r = length(d), w = r - age * .42;
            lean += d / max(r, .01) * sin(w * 62.) * exp(-w * w * 420.) * (1. - age) * .11 * (.25 + .75 * pool) * fine;
        }
        float paint = 0;
        paint += smoothstep(.06 + px, .06 - px, abs(at.x)) * step(fract(at.y / 6.), .5);
        paint += smoothstep(.05 + px, .05 - px, abs(abs(at.x) - 3.1));
        float cross_ = smoothstep(2.6, 2.5, abs(at.y - (e.length - neonCityHalf - 4.)));
        paint = max(paint * (1. - cross_), cross_ * smoothstep(.27 + px, .27 - px, abs(fract(at.x / 1.1) - .5) ) * step(abs(at.x), 3.));
        return float4(lean, pool, paint * (.45 + .55 * noise2(at * 7.)));
    }

    struct neonCityRay { float3 light; float left; };

    // Along one street, from the front to the back. Under the ground is the same street again, mirrored.
    void neonCityRun(thread neonCityRay &ray, float3 from, float3 way, float t0, float end, bool isWall, thread const neonCityEye &e, thread float2 &lean, thread float &rough, thread bool &isWet, float ground, int most, texture2d<float> t) {
        float dir = way.z >= 0 ? 1. : -1.;
        float k = dir > 0 ? floor((from.z + way.z * t0) / neonCityStep) + 1. : ceil((from.z + way.z * t0) / neonCityStep) - 1.;
        float current = neonCityCurrent(e), last = t0;
        bool wasStopped = false;
        for (int i = 0; i <= most; i++, k += dir) {
            float z = k * neonCityStep, d = (z - from.z) / (abs(way.z) < 1e-4 ? 1e-4 * dir : way.z);
            bool isEnd = d >= end || i == most;
            float here = min(d, end);
            if (!isWet && here > ground) {
                // Down to the wet stones.
                isWet = true;
                float3 g = from + way * ground;
                float thick = 1. - exp(-max(ground - last, 0.) * .021);
                ray.light += ray.left * thick * neonCityAir(g.z, e.leg) * (current * 1.4 + .05);
                ray.left *= 1. - thick;
                last = ground;
                float px = ground / e.zoom;
                float4 w = neonCityGround(g.xz, px / max(-way.y, .08) * .7 + px, e);
                lean = w.xy;
                float flat = 1. - saturate(-way.y / length(way));
                float shine = mix(.34, .97, pow(flat, 2.6)) * mix(.72, 1.15, w.z);
                rough = mix(.085, .012, w.z);
                float3 air = neonCityAir(g.z, e.leg) * current;
                float3 own = (float3(.012, .013, .016) + w.w * float3(.13, .13, .12) * (.18 + air * 1.4)) + air * .075 * (1. - .7 * w.z);
                ray.light += ray.left * own;
                ray.left *= saturate(shine);
            }
            // The air between.
            float thick = 1. - exp(-max(here - last, 0.) * .021);
            float3 p = from + way * here;
            p.y = abs(p.y);
            ray.light += ray.left * thick * neonCityAir(p.z, e.leg) * (current * (.5 + .9 * exp(-p.y * .11)) + .05);
            ray.left *= 1. - thick;
            last = here;
            if (isEnd || ray.left < .012) { wasStopped = d >= end || ray.left < .012; break; }
            if (d < .55 || abs(way.z) < .06) continue;
            float beyond = isWet ? max(d - ground, 0.) : 0.;
            p.xy += lean * beyond * float2(1., 1.6);
            p.y = abs(p.y);
            float side = p.x < 0 ? -1. : 1.;
            float thin = d / e.zoom * .8 + e.open * abs(d - e.focus) + beyond * rough * .10;
            float2 smear = isWet ? float2(0, beyond * rough * 1.15) : float2(0);
            if (e.rush > 0) smear += (p.xy - from.xy) * min(e.rush / d, .5);

            // Walkers between the last sign and this one, on both sides.
            if (p.y < 2.6 && abs(p.x) > .6) {
                float move = side * (e.clock * .62), n = floor((z - move) / neonCityStep), h = hash2(float2(fmod(n + 5000., 997.), side + 3. + e.leg));
                if (h > .50) {
                    float x = side * mix(1.6, 3.7, fract(h * 17.));
                    float3 w = neonCityWalker(float2((p.x - x) * abs(way.z) / length(way.xz), p.y), fract(h * 31.), e.clock, thin * .8 + abs(smear.y) * .3 + .016 * max(5. - d, 0.));
                    float3 air = neonCityAir(z + 6., e.leg) * current;
                    // Who is very near is a dark shape as a whole, and gone before the lens touches it.
                    float there = smoothstep(1.5, 2.5, d);
                    w.y = mix(max(w.y, w.z * .94), w.y, smoothstep(4., 9., d));
                    ray.light += ray.left * (air * w.x * 1.35 * there * smoothstep(2., 6.5, d));
                    ray.left *= 1. - w.y * there;
                }
            }
            neonCitySign s = neonCityPick(k, side, p.y, e);
            s.flip = dir; s.wall = neonCityHalf - abs(p.x);
            float3 near = float3(0);
            if (s.there) {
                // Brackets to the wall.
                float arm = min(abs(abs(p.y - s.at.y) - s.size.y * .62), 9.);
                float hold = smoothstep(.035 + thin, .0, arm) * step(s.size.x, side * (p.x - s.at.x)) * smoothstep(0., .10 + thin * 3., s.wall) * min(1., .04 / max(thin, .001));
                ray.left *= 1. - hold * .9;
                float4 g = neonCityGlass(s, p.xy, thin, smear, t) * smoothstep(0., .22, abs(p.x));
                ray.light += ray.left * g.rgb;
                ray.left *= 1. - g.a;
                near = (s.a + .3 * s.b) * s.on * exp(-max(toBox(p.xy - s.at, s.size, .1), 0.) * 1.3) * s.edge * smoothstep(0., .5, abs(p.x));
            }
            // Lit boxes that stand on the pavement.
            float stand = hash2(float2(k + 410., side + e.leg * 3.));
            if (p.y < 1.9 && stand > .52) {
                neonCitySign b; b.there = true; b.seed = stand; b.edge = 0; b.free = 9; b.wall = 9; b.flip = dir; b.size = float2(.34, .52); b.at = float2(side * (3.75 + .4 * fract(stand * 9.)), .68); b.plate = 1; b.light = step(.80, stand);
                float2 mood = neonCityMood(z, e.leg); b.a = neonCityColor(fract(stand * 23.) < .5 ? mood.x : mood.y); b.b = neonCityColor(fract(stand * 41.));
                b.tile = float2(floor(fract(stand * 57.) * 7.99) * 256., 0); b.tiles = float2(256, 768); b.size = float2(.27, .62);
                b.on = neonCityPower(z, side, fract(stand * 5.), e);
                float4 g = neonCityGlass(b, p.xy, thin, smear, t);
                ray.light += ray.left * g.rgb;
                ray.left *= 1. - g.a;
            }
            // Rain is there only where light meets it.
            if (e.mode != 2 && !isWet && d < 26.) {
                float2 g = float2(p.x * 13. + p.y * .7, p.y * .55 + e.clock * (7.5 + k * .0) ) * (d < 9. ? 1. : .6);
                float col = floor(g.x), drop = hash2(float2(col + k * 7., 3.)), fall = g.y + drop * 31.;
                float lw = max(.045, thin * 9.);
                float line = smoothstep(lw, lw * .3, abs(fract(g.x) - .5)) * min(1., .16 / lw) * step(.72, hash2(float2(col + k * 13., fmod(floor(fall), 512.)))) * smoothstep(0., .5, fract(fall)) * smoothstep(1., .9, fract(fall));
                float wet = e.mode == 1 ? smoothstep(2.6, 3.6, e.time) : 1.;
                ray.light += ray.left * line * wet * (near * .42 + neonCityAir(z, e.leg) * current * .05);
            }
            // Cables across the street, some with lamps.
            float2 r = hash22(float2(k + 90., e.leg + 2.));
            if (r.x > .35 && p.y > 3.) {
                float y = 4.4 + 7. * r.y + .055 * p.x * p.x * (.4 + r.x) + p.x * (r.y - .5) * .25, c = abs(p.y - y);
                ray.left *= 1. - .85 * smoothstep(.022 + thin, 0., c) * min(1., .03 / max(thin, .001));
                if (r.x > .80) {
                    float lamp = fract(p.x / 1.15) - .5;
                    float2 q = float2(lamp * 1.15 + .03 * sin(e.clock * 1.3 + floor(p.x / 1.15)), p.y - y + .32);
                    float ball = length(q * float2(1, .82)) - .2, on = neonCityPower(z, 1., .4, e);
                    float in_ = smoothstep(.02 + thin, -thin, ball) * min(1., .2 / max(thin, .01));
                    float3 paper = mix(float3(1, .17, .04), float3(1, .55, .2), saturate(-ball * 5.)) * (.8 + .2 * sin(q.y * 70.) * step(thin, .02)) * on;
                    ray.light += ray.left * (paper * in_ * 1.15 + float3(1, .22, .05) * on * .06 * exp(-max(ball, 0.) * 5.) * step(abs(p.x), 4.6));
                    ray.left *= 1. - in_ * .9;
                }
            }
            // Steam from a vent.
            if (r.y > .86 && p.y < 5.) {
                float x = p.x - (r.x - .5) * 5., up = p.y;
                float puff = noise2(float2(x * 1.4 - e.clock * .15, up * 1.1 - e.clock * .9) + k) * .6 + noise2(float2(x * 3.2, up * 2.4 - e.clock * 1.6) + k) * .4;
                float amount = smoothstep(.30, .85, puff) * exp(-x * x / (.25 + up * .35)) * smoothstep(5., 1., up) * .8;
                ray.light += ray.left * amount * (neonCityAir(z + 9., e.leg) * 1.25 + .05) * current;
                ray.left *= 1. - amount * .7;
            }
            // A bridge for trains, once in each street.
            if (e.mode != 1 && k == 15. && p.y > 5.4) {
                float deck = smoothstep(5.5 - thin, 5.5 + thin, p.y) * smoothstep(6.8 + thin, 6.8 - thin, p.y);
                float ribs = .5 + .5 * smoothstep(.1, .14 + thin, abs(fract(p.x / 1.3) - .5));
                float3 under = near * .09 + neonCityAir(z - 8., e.leg) * current * .10 * ribs + float3(.008);
                ray.light += ray.left * deck * under;
                ray.left *= 1. - deck;
                float when = fmod(e.clock + e.leg * 11., 46.), head = (when - 9.) * 17. - 40.;
                float along = head - p.x * (fract(e.leg * .5) > .2 ? 1. : -1.), y = p.y - 7.05;
                if (along > 0 && along < 118.) {
                    float body = smoothstep(-thin, thin, y) * smoothstep(3.1 + thin, 3.1 - thin, y), car = fract(along / 19.7) * 19.7, seat = fract(along / 1.5);
                    float blur_ = .30;
                    float win = smoothstep(.12 - blur_, .12 + blur_, seat) * smoothstep(.9 + blur_, .9 - blur_, seat) * smoothstep(1.2 - thin, 1.2 + thin, y) * smoothstep(2.35 + thin, 2.35 - thin, y) * step(.9, car);
                    float3 train = float3(.03, .034, .04) + near * .1 + float3(.9, 1, .92) * win * 1.05 + neonCityColor(e.leg * .37) * .5 * smoothstep(.09 + thin, .0, abs(y - .75));
                    ray.light += ray.left * body * train;
                    ray.left *= 1. - body;
                }
            }
        }
        if (!wasStopped || !isWall || ray.left < .012) return;
        float3 p = from + way * end;
        float beyond = isWet ? max(end - ground, 0.) : 0.;
        p.z += lean.x * beyond; p.y = abs(p.y + lean.y * beyond * 1.6);
        float side = p.x < 0 ? -1. : 1.;
        if (abs(p.z) < neonCityHalf && side * e.from > 0) { ray.light += ray.left * neonCityAir(9., e.leg - 1.) * .6 * current; ray.left = 0; return; }
        float roof = 17. + 16. * hash2(float2(floor(p.z / 12.9) + 60., side + e.leg));
        float px = end / e.zoom / max(abs(way.x), .12) * .6 + e.open * abs(end - e.focus) + beyond * rough * .25 + e.rush * .2;
        if (p.y < roof) ray.light += ray.left * neonCityWall(p.zy, float3(way.z, isWet ? -way.y * sign(way.y) * -1. : way.y, abs(way.x)), side, px, e, t, current);
        else {
            // The sky takes the color of the city, and lightning is far away.
            float far = fmod(e.clock + 20., 57.), bolt = e.mode == 0 && far < .7 ? step(.45, hash1(floor(far * 17.))) * (1. - far) : 0.;
            ray.light += ray.left * (float3(.035, .022, .042) * (.3 + .7 * current) + float3(.35, .4, .6) * bolt);
        }
        ray.left = 0;
    }

    float3 neonCityStreet(float2 point, thread const neonCityEye &e, int most, texture2d<float> t) {
        float2 q = (point - e.middle) / e.zoom;
        float c = cos(e.yaw), s = sin(e.yaw);
        float3 way = float3(q.x * c + s, q.y, c - q.x * s), from = e.at;
        neonCityRay ray; ray.light = float3(0); ray.left = 1;
        float2 lean = float2(0); float rough = 0; bool isWet = false;
        float ground = way.y < -1e-4 ? from.y / -way.y : 1e6;
        float wall = abs(way.x) < 1e-5 ? 1e6 : ((way.x > 0 ? neonCityHalf : -neonCityHalf) - from.x) / way.x;
        float corner = e.length - neonCityHalf, out = way.z > 1e-5 ? (corner - from.z) / way.z : 1e6;
        bool isIn = from.z < corner;
        float t0 = 0;
        if (isIn) {
            bool stays = wall < out;
            neonCityRun(ray, from, way, 0, min(wall, min(out, 95.)), stays && wall < 95., e, lean, rough, isWet, ground, most, t);
            t0 = out;
            if (stays) t0 = 1e6;
        }
        if (ray.left > .012 && t0 < 95.) {
            // Around the corner, where the next street begins.
            neonCityEye n = e;
            n.leg = e.leg + 1.; n.from = e.turn; n.length = 1e4;
            float3 from2 = float3(-e.turn * (from.z - e.length), from.y, e.turn * from.x), way2 = float3(-e.turn * way.z, way.y, e.turn * way.x);
            n.at = from2;
            float wall2 = abs(way2.x) < 1e-5 ? 1e6 : ((way2.x > 0 ? neonCityHalf : -neonCityHalf) - from2.x) / way2.x;
            neonCityRun(ray, from2, way2, t0, min(wall2, 95.), wall2 < 95., n, lean, rough, isWet, ground, most, t);
        }
        ray.light += ray.left * neonCityAir(e.at.z + 60., e.leg) * .8 * neonCityCurrent(e);
        return ray.light;
    }

    // One wide picture over all screens: the upper ones see the street, one below them the ground.
    neonCityEye neonCityLens(constant World &u) {
        neonCityEye e;
        bool isHigh = u.all.w > u.frame.w * 1.5;
        e.middle = float2(u.all.x + u.all.z * .5, u.all.y + u.all.w * (isHigh ? .565 : .36));
        e.zoom = isHigh ? 1750. : u.frame.w * 1.15;
        e.at = float3(0, 1.62, 0); e.yaw = 0; e.leg = 5; e.length = 1e4; e.turn = 1; e.from = 0;
        e.focus = 9; e.open = .004; e.rush = 0; e.time = u.time.x; e.clock = u.time.z; e.mode = 2;
        return e;
    }
    neonCityEye neonCityWalk(constant World &u) {
        neonCityEye e = neonCityLens(u);
        e.mode = 0;
        float way = u.time.z * 1.15, arc = neonCityBend * M_PI_F * .5, whole = neonCityLeg - 2. * neonCityBend + arc;
        float n = floor(way / whole), s = way - n * whole, line = neonCityLeg - 2. * neonCityBend;
        e.leg = fmod(n, 61.) + 1.;
        e.turn = hash1(e.leg * 1.31) > .5 ? 1. : -1.;
        e.from = hash1((e.leg - 1.) * 1.31) > .5 ? 1. : -1.;
        e.length = neonCityLeg;
        float a = max(s - line, 0.) / neonCityBend;
        e.at.x = e.turn * neonCityBend * (1. - cos(a));
        e.at.z = neonCityBend + min(s, line) + neonCityBend * sin(a);
        // Looks into the next street a little before it turns.
        e.yaw = e.turn * smoothstep(line - 3.5, whole, s) * M_PI_F * .5;
        e.at.y = 1.55 + .25 * sin(u.time.z * .07) + .012 * sin(u.time.z * 5.);
        e.focus = 7. + 5. * sin(u.time.z * .11);
        e.open = .0045;
        return e;
    }
    neonCityEye neonCityStart(constant World &u) {
        neonCityEye e = neonCityLens(u);
        float t = u.time.x, run = max(t - 3.7, 0.);
        e.mode = 1; e.leg = 77.; e.clock = 40. + t;
        e.at.z = t * .5 + 1.25 * run * run * run + 1.5 * run;
        e.at.y = 1.45 + .12 * run;
        float speed = 3.75 * run * run + 2.;
        e.rush = t > 3.7 ? speed * .010 : 0.;
        // It shakes harder and harder.
        float2 shake = float2(noise2(float2(t * 17., 1.)), noise2(float2(t * 19., 7.))) - .5;
        e.middle += shake * 90. * smoothstep(4.2, 6.3, t);
        e.focus = mix(7., 16., smoothstep(1.4, 3., t)); e.open = .004;
        e.zoom *= 1. - .22 * smoothstep(3.7, 6.2, t);
        return e;
    }
    """ + show
}

// MARK: - The places, for the graphics chip

private extension NeonCity {
    static let show = """

    // Water that runs down a pane: `p` in points. Lies over what is there, and shows the lights upside down.
    float4 neonCityPane(float2 p, float time, float amount) {
        float2 lean = float2(0); float body = 0;
        for (int i = 0; i < 2; i++) {
            float2 size = (i == 0 ? float2(118, 520) : float2(71, 380)), g = p / size + i * 5.3;
            float col = floor(g.x), h = hash1(col * .37 + i * 3.1 + 2.);
            g.y += h * 7. + time * (.10 + .22 * h);
            float row = floor(g.y); float2 r = hash22(float2(col + 70. * i, row + 200.));
            if (r.x > amount * (i == 0 ? .75 : .6)) continue;
            float2 f = (float2(fract(g.x), fract(g.y)) - .5) * size;
            // Waits, then slides.
            float beat = fract(time * (.5 + .4 * r.y) + r.x), low = -size.y * .32 * (beat + sin(beat * 6.28) * .14) + size.y * .1;
            float x = (r.y - .5) * size.x * .5 + 3.5 * sin(f.y * .045 + r.x * 40.);
            float big = mix(8., 17., r.y * r.y) * (i == 0 ? 1. : .72);
            float2 d = float2(f.x - x, f.y - low); d.y *= d.y > 0 ? .62 : .95;
            float a = smoothstep(big, big * .55, length(d));
            lean += d / big * a; body = max(body, a);
            // What it leaves behind.
            float up = f.y - low, bead = floor(up / 17.), bh = hash1(bead * .71 + r.x * 9.);
            if (up > big && up < size.y * .5) {
                float2 b = float2(f.x - x - (bh - .5) * 5., (fract(up / 17.) - .5) * 17.); float br = big * .42 * bh * (1. - up / size.y * 1.6);
                float ba = br > .6 ? smoothstep(br, br * .5, length(b)) : 0.;
                lean += b / max(br, 1.) * ba; body = max(body, ba);
                body = max(body, smoothstep(big * .55, big * .1, abs(f.x - x)) * .16 * (1. - up / size.y * 2.));
            }
        }
        if (body < .01) return float4(0);
        float3 below = mix(float3(1, .16, .48), float3(.1, .75, 1), smoothstep(-.6, .6, lean.x + .5 * sin(p.x * .004)));
        float glint = smoothstep(.34, .0, length(lean - float2(-.36, .42))), rim = smoothstep(.55, 1., length(lean));
        float3 light = below * smoothstep(.1, -.8, lean.y) * .62 + glint * .95 + rim * .05;
        return float4(light * body, body * (.10 + .42 * rim));
    }
    // A tube along a line at distance `d`, in points.
    float3 neonCityTube(float d, float wide, float3 color, float on) {
        float x = abs(d) / wide, core = smoothstep(1.1, .8, x);
        return core * (mix(color, float3(1), .72 * smoothstep(1., .1, x)) * 1.9 * on + .05) + color * on * (.34 * exp(-max(x - 1., 0.) * .34) + .05 * exp(-x * .05));
    }
    // Along the edge of a box, in points.
    float neonCityEdge(float2 p, float2 half_) { float2 q = abs(p) - half_; return q.y > q.x ? p.x : p.y + 37.; }
    float neonCityAround(float2 p, float2 half_) { return fract(atan2(p.y / half_.y, p.x / half_.x) / 6.2832 + .75); }

    // The sign for news, in points from its middle.
    float4 neonCityNews(float2 q, float2 half_, float3 a, float3 b, float on, float2 at, texture2d<float> words) {
        float box = toBox(q, half_, 26.);
        float4 c = float4(0, 0, 0, .90 * smoothstep(1., -1., box));
        c.rgb += c.a * float3(.012, .012, .018);
        float grid = smoothstep(1.6, .4, abs(fract(q.x / 46.) - .5) * 46.) * .02 * c.a; c.rgb += grid;
        float gap = 1. - (1. - smoothstep(1.5, 3., abs(fract(neonCityEdge(q, half_ - 20.) / 310. + .2) - .5) * 310.)) * step(box, 0.) * step(-44., box);
        c.rgb += neonCityTube(toBox(q, half_ - 20., 20.), 4., a, on * gap) + neonCityTube(toBox(q, half_ - 34., 12.), 2.4, b, on * .8 * gap) * .7;
        if (box < 0) { float4 w = sheet(words, at); c.rgb = c.rgb * (1. - w.a) + w.rgb * (on * 1.15 + .06); }
        return c;
    }

    fragment float4 neonCityShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], texture2d<float> words [[texture(0)]], texture2d<float> t [[texture(1)]]) {
        float2 p = globalPoint(in, u), here = in.at * u.frame.zw;
        float time = u.time.x;
        int kind = u.kind.x;
        if (kind == cut) return float4(0, 0, 0, smoothstep(0., .26, time));
        if (kind == enter) {
            float4 c = float4(0);
            if (time < 7.) {
                float shut = smoothstep(0., .35, time) * (1. - smoothstep(6.42, 6.95, time));
                neonCityEye e = neonCityStart(u);
                float3 street = float3(0);
                if (shut > .002) street = neonCityStreet(p, e, 24, t) * smoothstep(.2, 1., time);
                // Too much current, and then all of it at once.
                float2 q = (p - e.middle) / e.zoom;
                float blast = exp(-pow((time - 6.38) / (time < 6.38 ? .09 : .15), 2.));
                float rays = noise2(float2(atan2(q.y, q.x) * 14., time * 3.)) * noise2(float2(atan2(q.y, q.x) * 47., 3.));
                float3 hot = mix(float3(1, .25, .55), float3(.3, .8, 1), smoothstep(-1.2, 1.2, q.x + .3 * sin(time * 9.)));
                street = street * (1. + blast * .8) + blast * (hot * .42 + mix(hot, float3(1), .7) * 1.5 * exp(-length(q) * 2.6) + hot * rays * 2.6 / (.35 + length(q)));
                street /= 1. + blast * street * .75;
                c = float4(street * shut, shut);
            }
            if (time > 6.35) {
                float stay = smoothstep(6.4, 6.6, time) * (1. - smoothstep(7.3, 8.15, time));
                c = over(neonCityPane(p, time, 1.) * stay, c);
                float2 edge = min(here, u.frame.zw - here);
                float3 tint = mix(float3(1, .1, .45), float3(.05, .7, 1), in.at.x);
                c.rgb += tint * exp(-min(edge.x, edge.y) / 70.) * .5 * stay * exp(-(time - 6.4) * 1.5);
            }
            return c;
        }
        if (kind == away || kind == wake) {
            neonCityEye e = neonCityWalk(u);
            if (kind == away) return float4(neonCityStreet(p, e, 24, t) * smoothstep(.3, 2.2, time), smoothstep(0., 1.4, time));
            // The eye lets go of the street, and the water takes it down from the glass.
            float line = in.at.y, x = p.x / 1000.;
            float front = 9.;
            for (int i = 0; i < 2; i++) {
                float wide = i == 0 ? .115 : .052, n = floor(x / wide);
                for (int j = -2; j <= 2; j++) {
                    float2 r = hash22(float2(n + j + 300., 5. + i));
                    float dx = x - (n + j + .2 + .6 * r.x) * wide, down = 1.35 + .35 * r.y - (.55 + .5 * r.y) * pow(max(time - .5 - .35 * r.x, 0.), 1.7) * (i == 0 ? .62 : .54);
                    dx += .006 * sin(line * 9. + r.x * 40.);
                    front = min(front, down + dx * dx / (wide * wide) * (i == 0 ? .34 : .20));
                }
            }
            float gone = smoothstep(front - .004, front + .05, line);
            float4 c = float4(0);
            e.open += .05 * smoothstep(0., 1.4, time);
            if (gone < .998) c = float4(neonCityStreet(p + float2(0, 70. * exp(-max(front - line, 0.) * 22.)), e, 20, t) * (1. + .5 * exp(-time * 3.)), 1) * (1. - gone);
            float lip = (exp(-pow((line - front + .001) / .005, 2.)) * .9 + exp(-pow((line - front - .012) / .012, 2.)) * .25) * smoothstep(.5, .8, time);
            c.rgb += lip * mix(float3(1, .2, .5), float3(.2, .8, 1), noise2(float2(x * 3., time))) * .5;
            float stay = gone * (1. - smoothstep(2.9, 3.7, time));
            return over(neonCityPane(p, time, .9) * stay, c);
        }
        float2 q = here - u.frame.zw * float2(.5, .70);
        float unit = min(u.frame.z / 1920., u.frame.w / 1080.);
        // How far along all screens this one is.
        float turn_ = (u.frame.x + u.frame.z * .5 - u.all.x) / u.all.z;
        if (kind == done) {
            float3 green = float3(.16, 1, .46), cyan = float3(.06, .78, 1);
            float leave = 1. - smoothstep(3.1, 3.7, time);
            // One long tube finds its way over all screens, the signs follow it.
            float head = u.all.x - 100. + (u.all.z + 300.) * smoothstep(0., 1.15, time) ;
            float wire = here.y - u.frame.w * .70 - 5. * sin(p.x * .004);
            float lit = smoothstep(head, head - 60., p.x) * (.85 + .15 * sin(time * 60. + p.x * .02));
            float2 half_ = float2(520, 128) * unit;
            float outside = step(half_.x, abs(q.x));
            float gap = smoothstep(2., 6., abs(fract(p.x / 420.) - .5) * 420.);
            float4 c = float4(0);
            float strength = lit * leave * outside * gap * smoothstep(0., .1, time);
            c.rgb += neonCityTube(wire - 13., 3.4, green, 1.) * strength + neonCityTube(wire + 13., 2.4, cyan, .8) * strength * .8;
            c.rgb += green * exp(-pow((p.x - head) / 60., 2.) - wire * wire / 900.) * leave * 1.6 * step(time, 1.25);
            c.a = smoothstep(26., 0., abs(wire)) * .35 * strength;
            float on = neonCityStrike(time - .25 - turn_ * .95, turn_ + .2);
            if (abs(q.x) < half_.x + 260. && abs(q.y) < half_.y + 200.) c = over(neonCityNews(q, half_, green, cyan, on, in.at, words) * leave * smoothstep(.1 + turn_ * .9, .25 + turn_ * .9, time), c);
            // Its light on the lower edge, as on a wet street.
            float wave = noise2(float2(here.x * .009, here.y * .16 + time * 1.7)) * .6 + noise2(float2(here.x * .031, here.y * .43 + time * 2.9)) * .4;
            c.rgb += green * on * leave * .22 * exp(-here.y / (46. * unit)) * smoothstep(.35, .8, wave) * exp(-pow(q.x / (700. * unit), 2.));
            return c;
        }
        if (kind == alert) {
            float3 red = float3(1, .09, .05);
            float leave = 1. - smoothstep(2.7, 3.35, time);
            float buzz = step(.42, hash1(floor(time * 21.) + 3.)) * (.55 + .45 * hash1(floor(time * 47.)));
            float on = time < .12 ? 1.6 : max(buzz * 1.15, .30);
            // One of its two holders breaks.
            float fall = max(time - .42, 0.), tilt = -.115 * (1. - exp(-fall * 5.) * cos(fall * 13.));
            float2 half_ = float2(520, 128) * unit, pin = float2(-half_.x * .86, half_.y);
            float2 r = turn(-tilt) * (q - pin) + pin;
            float4 c = float4(0);
            float hang = min(toLine(q, pin, pin + float2(0, 900)), time < .42 ? toLine(q, float2(-pin.x, pin.y), float2(-pin.x, 900.)) : 99.);
            c.a = smoothstep(2.6, 1.2, hang) * .8;
            if (abs(r.x) < half_.x + 260. && abs(r.y) < half_.y + 220.) c = over(neonCityNews(r, half_, red, float3(1, .35, .06), on, (r + u.frame.zw * float2(.5, .70)) / u.frame.zw, words), c);
            float2 edge = min(here, u.frame.zw - here);
            c.rgb += red * (exp(-edge.x / 60.) + exp(-edge.y / 46.)) * .30 * on;
            return c * leave * smoothstep(0., .05, time);
        }
        if (kind == ping) {
            float2 half_ = u.from.zw, w = p - u.origin.xy, along = u.origin.xy - u.from.xy;
            float4 c = float4(0);
            float far = max(length(along), 1.), fly = smoothstep(0., .16, time);
            float2 way = along / far, off = p - u.from.xy;
            float s = dot(off, way), side = dot(off, float2(-way.y, way.x));
            // The smear that it draws, as lamps from a moving car.
            for (int i = 0; i < 5; i++) {
                float lane = (hash1(i * 1.7 + 1.) - .5) * half_.y * 1.5;
                float3 tint = i % 2 == 0 ? float3(1, .14, .46) : float3(.06, .75, 1);
                c.rgb += tint * exp(-pow((side - lane) / 2.6, 2.)) * smoothstep(far * (fly - .7), far * fly, s) * step(s, far * fly) * exp(-time * 8.) * 1.1;
            }
            float box = toBox(w, half_ + 9., 16.), round_ = abs(neonCityAround(w, half_) - .5) * 2.;
            float drawn = smoothstep(round_ - .02, round_ + .02, 1.3 * smoothstep(.08, .42, time));
            float leave = 1. - smoothstep(.75, 1.3, time), hum = .8 + .2 * step(.3, hash1(floor(time * 30.)));
            float3 a = mix(float3(1, .12, .46), float3(.06, .78, 1), smoothstep(-half_.x, half_.x, w.x));
            if (abs(box) < 160.) c.rgb += neonCityTube(box, 3.2, a, hum) * drawn * leave * (box < -14. ? .45 : 1.);
            return c;
        }
        // Act: a tube around each screen, one after the other.
        float2 half_ = u.frame.zw * .5, m = here - half_;
        float box = toBox(m, half_ - 15., 26.), box2 = toBox(m, half_ - 28., 16.), round_ = neonCityAround(m, half_);
        float leave = 1. - smoothstep(2.2, 2.95, time), at = time - turn_ * .5;
        float drawn = smoothstep(round_ - .01, round_ + .03, 1.15 * smoothstep(.0, .75, at));
        float gap = 1. - (1. - smoothstep(1.5, 3.5, abs(fract(neonCityEdge(m, half_ - 15.) / 470. + .2) - .5) * 470.)) * step(-34., box);
        float3 a = mix(float3(1, .12, .46), float3(.06, .78, 1), smoothstep(.2, .8, fract(round_ + time * .2)));
        float on = (.85 + .15 * step(.4, hash1(floor(time * 26.) + turn_))) * drawn * leave;
        if (box < -260.) return float4(0);
        return float4((neonCityTube(box, 3.6, a, 1.) + neonCityTube(box2, 2., a.brg, .8) * .6) * on * gap, 0);
    }

    fragment float4 neonCityBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        neonCityEye e = neonCityLens(u);
        float time = u.time.z;
        e.at.x = .9 * sin(time * .021); e.at.z = 3. * sin(time * .013); e.yaw = .03 * sin(time * .017);
        e.leg = 12.; e.focus = 1.2; e.open = .017;
        float3 c = neonCityStreet(globalPoint(in, u), e, 6, t);
        c = c / (1. + c * .9);
        float2 v = in.at - .5;
        return float4(c * .56 * (1. - dot(v, v) * .9) + float3(.004, .005, .009), 1);
    }

    // MARK: the live screen
    neonCityEye neonCityWindow(constant World &u) {
        neonCityEye e = neonCityLens(u);
        float time = u.time.z, unit = min(u.frame.z / 1920., u.frame.w / 1080.);
        e.middle = float2(u.frame.x + u.frame.z * .5, u.frame.y + u.frame.w * .37);
        e.zoom = 980. * unit; e.leg = 21.;
        e.at.x = .35 * sin(time * .05); e.at.z = 1.3 * sin(time * .031);
        e.focus = 4.; e.open = .0065;
        return e;
    }
    float3 neonCityState(float state, float seed) {
        if (state == 1) return float3(.14, 1, .44);
        if (state == 2) return float3(1, .10, .06);
        if (state == 3) return float3(1, .50, .10);
        return seed < .4 ? float3(1, .12, .48) : seed < .8 ? float3(.06, .76, 1) : float3(.62, .24, 1);
    }
    // All signs with words on them, seen from the front. `soft` is above 0 in the wet street.
    float4 neonCitySigns(float2 p, float soft, float clear, constant World &u, constant float4 *marks, texture2d<float> words, texture2d<float> long_) {
        float4 all = float4(0);
        float2 size = u.frame.zw;
        float unit = min(size.x / 1920., size.y / 1080.), time = u.time.z, far = 1500. * unit;
        for (int i = 0; i < u.count.y / 2; i++) {
            float4 r = marks[i * 2], m = marks[i * 2 + 1];
            int type = int(m.x);
            float2 q = p - r.xy;
            float side = type == 1 ? (r.x < size.x * .5 ? 1. : -1.) : 0., yaw = side * .24;
            // The signs at the sides are turned towards the middle.
            float sx = q.x / (cos(yaw) - q.x / far * sin(yaw));
            q = float2(sx, q.y * (1. + sx * sin(yaw) / far));
            float2 half_ = r.zw;
            if (abs(q.x) > half_.x + 420. * unit || abs(q.y) > half_.y + 110. * unit) continue;
            float box = toBox(q, half_, type == 1 ? 9. * unit : 5. * unit), px = 1. + soft * 26.;
            float seed = fract(m.w), state = m.y;
            float3 tint = type == 1 ? neonCityState(state, seed) : type == 0 ? float3(1, .12, .48) : type == 2 ? float3(1, .62, .22) : (seed < .5 ? float3(.06, .76, 1) : float3(1, .42, .08));
            // How well it burns.
            float on = 1., frame_ = 1.;
            if (type == 1) {
                if (state == 0) frame_ = .92 + .08 * sin(time * 9. + seed * 60.) * sin(time * 3.1 + seed * 9.);
                if (state == 3) { on = .72; frame_ = .30; }
                if (state == 2) { float bad = step(.45, hash1(floor(time * 12.) + seed * 40.)) * step(.35, noise2(float2(time * 1.1, seed * 70.))); frame_ = .12 + .95 * bad; on = .62 + .25 * bad; }
            }
            if (u.values.x >= 0) { float w = u.values.x - .3 - i * .16; float push = exp(-w * w * 9.); on += push * .9; frame_ += push * 1.2; }
            float4 c = float4(0);
            if (type == 1) {
                // Arms that hold it on the wall, with a brace.
                float out = -side * q.x, y = abs(abs(q.y) - half_.y * .55);
                float arm = smoothstep(3.4 * unit + px, 3.4 * unit - px, y) * step(half_.x - 2., out);
                c = float4(float3(.05, .052, .06) * (1.1 - .3 * y) * arm + tint * frame_ * .05 * arm, arm);
                // Its depth, on the side that shows.
                float edge = side * q.x - half_.x, deep = 15. * unit;
                float flank = smoothstep(px, -px, abs(edge - deep * .5) - deep * .5) * smoothstep(px, -px, abs(q.y) - half_.y + edge * .45);
                c = over(float4((float3(.022, .024, .03) + tint * frame_ * .10 * exp(-edge / deep * 2.)) * flank, flank), c);
            } else if (type != 3) {
                float cable = smoothstep(2.4 + px, 1., abs(abs(q.x) - half_.x * .8)) * step(half_.y - 2., q.y);
                c = float4(float3(.02) * cable, cable * .9);
            }
            float plate = smoothstep(px, -px, box);
            if (plate > .001) {
                float2 at = (r.xy + q) / size;
                float3 face = float3(.010, .011, .016) * (1.2 + .5 * q.y / half_.y);
                // Folds of the metal.
                face *= .85 + .3 * smoothstep(.1, .5, abs(fract(q.x / (34. * unit)) - .5));
                float3 light = float3(0);
                if (type == 3) {
                    // A machine for drinks: each lit can is a part of what is used.
                    float2 k = q / half_;
                    float3 body = mix(float3(.05, .05, .058), tint * .16, .75) * (1.1 - .5 * abs(k.x)) * (.75 + .35 * k.y);
                    face = body;
                    float2 room = float2(.80, .52), g = (float2(k.x, k.y - .12) / room + 1.) * .5;
                    float hole = smoothstep(.0, .02, min(min(g.x, 1. - g.x), min(g.y, 1. - g.y)));
                    if (hole > 0) {
                        float2 cell = g * float2(5, 5), id = floor(cell), f = fract(cell) - float2(.5, .46);
                        float number = id.y * 5. + id.x, lit = smoothstep(number, number + 1., m.y * 25.);
                        float can = smoothstep(.04 + soft * .1, -.04 - soft * .1, toBox(f, float2(.26, .36), .08));
                        float round_ = sqrt(max(1. - pow(f.x / .27, 2.), 0.));
                        float3 paint = mix(tint, neonCityColor(hash2(id + seed * 9.)), .30);
                        float band = mix(.55, 1.15, step(-.08, f.y)) * (.35 + .65 * round_) + .5 * smoothstep(.05, .0, abs(f.x + .13)) * round_;
                        float3 in_ = float3(.016, .02, .026) + smoothstep(.42, .5, f.y) * float3(.55, .7, .72) * lit * .5 + smoothstep(-.42, -.46, f.y) * .05;
                        in_ = mix(in_ + tint * .06 * lit, paint * band * (.05 + .95 * lit), can);
                        light = in_ * hole * on;
                        face *= 1. - hole;
                    }
                    float slot = smoothstep(.02, -.02, toBox(k - float2(0, -.80), float2(.6, .07), .02));
                    face = mix(face, float3(.004), slot);
                    light += tint * smoothstep(.02, .0, abs(abs(k.x) - .95)) * .30 + float3(.8, .95, .9) * smoothstep(.016, .004, length(k * float2(half_.x / half_.y, 1) - float2(.36, -.60))) * .8;
                } else if (type == 2) {
                    float2 cell = float2(27, 42) * unit, room = float2(m.y, m.z) * cell, g = (q + float2(room.x * .5, half_.y - 24. * unit)) / cell;
                    if (g.x > 0 && g.y > 0 && g.x < m.y && g.y < m.z) {
                        float2 id = floor(g), f = fract(g) - .5;
                        // The leaves turn when the words change.
                        float age = m.w - id.x * .035 - (m.z - id.y) * .12, squash = age > 0 && age < .32 ? max(abs(cos(age / .32 * 3.1416)), .06) : 1.;
                        float leaf = smoothstep(.02, -.02, toBox(f, float2(.455, .455), .07));
                        float shade = (.75 + .5 * abs(f.y)) * (f.y > 0 ? 1.15 : .9);
                        face = mix(float3(.004), float3(.032, .032, .036) * shade, leaf);
                        at = (r.xy + q + float2(0, f.y * cell.y * (1. / squash - 1.))) / size;
                        if (abs(f.y / squash) > .5) at = float2(0);
                        face *= smoothstep(.012, .03, abs(f.y));
                        on *= .55 + .45 * smoothstep(.012, .03, abs(f.y));
                    }
                    light += float3(1, .6, .2) * smoothstep(3. * unit, .5, abs(box + 9. * unit)) * .22;
                } else {
                    float2 way_ = half_ - 12. * unit;
                    float d = toBox(q, way_, 8. * unit);
                    float gap = smoothstep(1.4, 2.6, abs(fract(neonCityEdge(q, way_) / (half_.x * 1.3)) - .37) * half_.x * 1.3 / unit), half_lit = state == 3 && type == 1 ? smoothstep(-30., 30., -q.y / unit) * 2.4 + .1 : 1.;
                    float wide = 2.7 * unit * (1. + soft * 3.);
                    light += neonCityTube(d, wide, tint, frame_ * half_lit) * (1. - (1. - gap) * step(abs(d), wide * 1.7)) * .85;
                    // Holders.
                    light *= 1. - .8 * smoothstep(2.4, 1.2, abs(fract(neonCityEdge(q, way_) / (92. * unit)) - .5) * 92.) * step(abs(d), wide * 1.5);
                    if (type == 1 && m.z >= 0) {
                        // The tube that fills.
                        float2 a = float2(-half_.x + 38. * unit, -half_.y + 31. * unit), b = float2(half_.x - 38. * unit, a.y);
                        float along = (q.x - a.x) / (b.x - a.x), d2 = toLine(q, a, b), d3 = toLine(q, a, float2(mix(a.x, b.x, m.z), a.y));
                        float glass = smoothstep(6.5 * unit + px, 6.5 * unit - px, d2), shell = smoothstep(2., .3, abs(d2 - 6. * unit));
                        light += glass * float3(.03, .034, .04) + shell * .07 + float3(.35) * smoothstep(1.6 * unit, .4, length(float2(max(abs(q.x - (a.x + b.x) * .5) - (b.x - a.x) * .5, 0.), q.y - a.y - 3.2 * unit))) * .12;
                        float flow = .88 + .12 * sin(along * 60. - time * 5.) + (state == 0 ? .8 * exp(-pow((along - m.z) * 34., 2.)) * (.75 + .25 * sin(time * 11.)) : 0.);
                        if (m.z > .001) light += (neonCityTube(d3, 4.4 * unit, tint, flow * min(on, 1.4)));
                    }
                    face += tint * frame_ * .030 * exp(min(d, 0.) / (30. * unit));
                }
                float4 w = float4(0);
                if (soft > 0) {
                    float4 s0 = sheet(long_, at), s1 = sheet(words, at);
                    w = mix(s0 * 1.7, s1, clear);
                } else w = sheet(words, at);
                face = face * (1. - .8 * w.a) + light * (1. - w.a * .92) + w.rgb * on * 1.12;
                c = over(float4(face * plate, plate), c);
            }
            // Light on the wet air, and small paper lamps for the sub-agents.
            c.rgb += (1. - plate) * tint * frame_ * on * .085 * exp(-max(box, 0.) / (30. * unit)) * (type == 3 ? .6 : 1.);
            int lamps = type == 1 ? min(int(m.w), 6) : 0;
            for (int j = 0; j < lamps; j++) {
                float big = m.w > 0 ? clamp(marks[u.count.y - 1].x, 6., 17. * unit) : 0.;
                float2 l = q - float2(side * (half_.x - (24. * unit + j * big * 2.5)), -half_.y - big * 1.55);
                l.x += (l.y - big) * .10 * sin(time * 1.1 + j * 1.9 + seed * 9.);
                float ball = length(l * float2(1, .86)) - big, in_ = smoothstep(px, -px, ball);
                float ribs = .82 + .18 * sin(l.y / big * 15.), wire = smoothstep(1.4, .4, abs(l.x)) * step(0., l.y) * step(l.y, big * 1.7);
                float3 paper = mix(float3(1, .20, .05), float3(1, .66, .30), saturate(-ball / big * 1.1)) * ribs * (.95 + .1 * sin(time * 7. + j * 3.));
                float cap = smoothstep(1., 0., abs(abs(l.y) - big * 1.1) - big * .10) * step(abs(l.x), big * .45);
                c = over(float4(paper * in_ * 1.15, in_), c);
                c = over(float4(float3(.03) * max(cap, wire), max(cap, wire)), c);
                c.rgb += float3(1, .25, .05) * .12 * exp(-max(ball, 0.) / (big * .9)) * (1. - in_);
            }
            all = over(c, all);
        }
        return all;
    }

    fragment float4 neonCityPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture2d<float> t [[texture(1)]], texture2d<float> long_ [[texture(2)]]) {
        float2 size = u.frame.zw, p = in.at * size;
        float unit = min(size.x / 1920., size.y / 1080.);
        neonCityEye e = neonCityWindow(u);
        float3 street = neonCityStreet(globalPoint(in, u), e, 15, t);
        street = street / (1. + street * .5) * .62;
        // Darker behind the signs.
        street *= mix(1., .55, smoothstep(.12, .34, abs(in.at.x - .5)));
        // Where the signs' own ground begins.
        float line = 168. * unit;
        float4 signs;
        if (p.y >= line) signs = neonCitySigns(p, 0., 1., u, marks, words, long_);
        else {
            float2 q = (p + u.frame.xy - e.middle) / e.zoom;
            float ground = e.at.y / max(-q.y, .02);
            float2 g = e.at.xz + float2(q.x, 1.) * ground;
            float4 w = neonCityGround(g, ground / e.zoom * 2., e);
            float below = (line - p.y);
            float2 mirror = float2(p.x, line + below * 1.9) + w.xy * float2(260., 520.) * unit * (.25 + below / (120. * unit));
            signs = neonCitySigns(mirror, 1., w.z * .75, u, marks, words, long_);
            signs *= mix(.62, 1.0, w.z) * mix(1., .6, below / line);
            // Signs in the water cover little.
            signs.a *= .55;
        }
        return float4(over(signs, float4(street, 1)).rgb, 1);
    }

    // MARK: rain, drops that burst, sparks, and lights out of focus
    vertex Dust neonCityDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float n = float(iid), time = u.time.z;
        float4 r = float4(hash22(float2(n * .731 + 1., 3.)), hash22(float2(n * .377 + 9., 8.)));
        int kind = u.kind.y == 0 ? u.kind.x : -1;
        float4 none = float4(0);
        if (u.kind.y == 1) {
            // Large soft discs, as a lens makes them.
            float2 size = u.all.zw, at = u.all.xy + float2(r.x * size.x + 40. * sin(time * .02 + n), (.18 + .82 * r.y) * size.y + 14. * sin(time * .031 + n * 2.));
            float big = mix(16., 64., r.z * r.z);
            float3 tint = neonCityColor(r.w * .8);
            float slow = .5 + .5 * sin(time * (.05 + .1 * r.z) + n * 3.);
            return piece(vid, at - u.frame.xy, float2(big), float2(1, 0), float4(tint * .034 * (.25 + slow), 2), u);
        }
        bool rains = kind == away || kind == enter && u.time.x < 6.3 || kind == wake || u.kind.y == 2;
        if (rains) {
            neonCityEye e = u.kind.y == 2 ? neonCityWindow(u) : kind == enter ? neonCityStart(u) : neonCityWalk(u);
            float amount = kind == enter ? smoothstep(2.7, 3.7, u.time.x) * (1. - smoothstep(6.3, 6.5, u.time.x)) : kind == wake ? 1. - smoothstep(.4, .9, u.time.x) : kind == away ? smoothstep(1., 2.4, u.time.x) : 1.;
            if (amount <= 0) return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
            bool isSplash = u.kind.y == 2 || iid >= 6000;
            float3 at, to;
            float bright;
            float deep = 13.;
            float z = 1.1 + deep * fract(r.x - (e.at.z / deep) + 100.);
            z = 1.1 + deep * fract(r.x * 7.13 - e.at.z / deep);
            if (!isSplash) {
                float speed = 8.5 + 2. * r.w, y = 7.5 * fract(r.z - time * speed / 7.5);
                at = float3((r.y * 2. - 1.) * 4.7 + y * .06, y, e.at.z + z);
                to = at + float3(.02, .34, 0);
                bright = 1.;
            } else {
                float beat = time * 3.4 + r.z * 9., f = fract(beat); float2 s = hash22(float2(n, fmod(floor(beat), 4096.)));
                at = float3((s.x * 2. - 1.) * 4.7, 0, e.at.z + 1.1 + (deep - 3.) * s.y * s.y);
                float a = r.w * 6.28;
                at += float3(cos(a) * .07 * f, .13 * f * (1. - f) * 4. * (.4 + r.y), sin(a) * .07 * f);
                to = at + float3(cos(a) * .006, .012 * (1. - 2. * f) + .006, 0);
                bright = 1.5 * (1. - f);
            }
            if (at.z > e.length - neonCityHalf || kind == enter && u.time.x > 3.7 && isSplash) return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
            // The light of the nearest sign.
            float side = at.x < 0 ? -1. : 1., k = round(at.z / neonCityStep);
            neonCitySign s = neonCityPick(k, side, max(at.y, 3.2), e);
            float3 light = neonCityAir(at.z, e.leg) * .22 * neonCityCurrent(e);
            if (s.there) light += s.a * s.on * exp(-max(toBox(at.xy - s.at, s.size, .1), 0.) * (isSplash ? .45 : 1.3)) * (isSplash ? .5 : .8);
            if (kind == enter) to += (e.at - at) * float3(0, 0, -1) * 0. + float3(0, 0, e.rush * 9.);
            float c = cos(e.yaw), sn = sin(e.yaw);
            float3 a = at - e.at, b = to - e.at;
            a = float3(a.x * c - a.z * sn, a.y, a.x * sn + a.z * c); b = float3(b.x * c - b.z * sn, b.y, b.x * sn + b.z * c);
            if (a.z < .7 || b.z < .7) return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
            float2 pa = e.middle + a.xy / a.z * e.zoom - u.frame.xy, pb = e.middle + b.xy / b.z * e.zoom - u.frame.xy;
            float wide = (isSplash ? .0045 : .0028) * e.zoom / a.z, long_ = length(pb - pa) * .5;
            float weak = min(wide / 1.1, 1.); wide = max(wide, 1.1);
            return piece(vid, (pa + pb) * .5, float2(max(long_, wide), wide), pb - pa, float4(light * bright * amount * weak * (isSplash ? 1.1 : .75), 1), u);
        }
        if (kind == enter && iid < 2600 && u.time.x > 6.3) {
            float age = u.time.x - 6.32 - r.x * .16, life = .5 + 1.1 * r.y;
            if (age < 0 || age > life) return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
            float group = floor(n / 44.); float2 g = hash22(float2(group, 77.));
            float2 from = u.all.xy + u.all.zw * float2(g.x, .10 + .88 * g.y), v = (float2(cos(r.w * 6.28), sin(r.w * 6.28)) * (60. + 640. * r.z * r.z) + float2(0, 90.)) * exp(-age * .8);
            float2 at = from + v * age + float2(0, -520.) * age * age, way = v + float2(0, -1040.) * age;
            float left_ = 1. - age / life; float3 tint = g.x < .5 ? float3(1, .35, .25) : float3(1, .62, .25);
            return piece(vid, at - u.frame.xy, float2(clamp(length(way) * .012, 1.5, 11.), 1.5), way, float4(mix(tint, float3(1, .95, .85), left_ * left_) * 2.8 * left_, 1), u);
        }
        if (kind == alert && iid < 420) {
            // Sparks from the broken holder.
            float unit = min(u.frame.z / 1920., u.frame.w / 1080.), burst = floor(r.z * 4.), began = .40 + burst * .47, age = u.time.x - began - r.x * .10, life = .35 + .8 * r.y;
            if (age < 0 || age > life) return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
            float a = r.w * 6.28; float2 v = float2(cos(a), sin(a) * .8 + .35) * mix(90., 520., r.y * r.x + .1) * unit;
            float2 at = u.frame.zw * float2(.5, .70) + float2(448., 118. - 100. * step(.5, burst)) * unit + v * age + float2(0, -620. * unit) * age * age;
            float2 way = v + float2(0, -1240. * unit) * age;
            float left_ = 1. - age / life;
            return piece(vid, at, float2(clamp(length(way) * .014, 1.5, 12.), 1.5), way, float4(mix(float3(1, .3, .05), float3(1, .85, .6), left_) * 2.6 * left_, 1), u);
        }
        if (kind == ping && iid < 260) {
            // Drops that the landing throws up.
            float age = u.time.x - .16 - r.x * .05, life = .3 + .45 * r.y;
            if (age < 0 || age > life) return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
            float x = r.z * 2. - 1.; float2 v = float2(x * 240. + (r.x - .5) * 160., 120. + 330. * r.w * r.y);
            float2 at = u.origin.xy - u.frame.xy + float2(x * u.from.z, -u.from.w - 8.) + v * age + float2(0, -900.) * age * age, way = v + float2(0, -1800.) * age;
            return piece(vid, at, float2(clamp(length(way) * .010, 1.4, 7.), 1.4), way, float4(mix(float3(1, .3, .6), float3(.3, .85, 1), r.z) * 1.1 * (1. - age / life), 1), u);
        }
        return piece(vid, float2(0), float2(0), float2(1, 0), none, u);
    }
    fragment float4 neonCityDustLight(Dust in [[stage_in]]) {
        float r = length(in.at);
        if (in.color.a > 1.5) {
            // A disc with seven soft corners and a rim.
            float a = atan2(in.at.y, in.at.x), corner = cos(fract(a / .8976 + .5) * .8976 - .4488), d = r * mix(1., corner / .95, .6);
            return float4(in.color.rgb * smoothstep(1., .93, d) * (.65 + .55 * smoothstep(.6, .96, d)), 0);
        }
        return float4(in.color.rgb * (exp(-in.at.y * in.at.y * 4.) * smoothstep(1., .2, abs(in.at.x))), 0);
    }
    """
}

// MARK: - Where the signs hang, and what is on them

extension NeonCity {
    /// The live screen: AIs at both sides, the time over the street, appointments under it, two machines on the ground.
    @MainActor struct Plan {
        enum Kind { case clock, ai(Agents.Session), nothing, board, machine(String, Double, Float) }
        private(set) var signs: [(kind: Kind, area: CGRect)] = []
        let unit: CGFloat, content: Board.Content
        private(set) var lamp: CGFloat = 16
        var rows: [String] = []
        static let columns = 20

        init(_ content: Board.Content, _ size: CGSize) {
            self.content = content
            unit = min(size.width / 1920, size.height / 1080)
            let u = unit, middle = size.width / 2, all = Array(content.sessions.prefix(12))
            signs.append((.clock, CGRect(x: middle - 268 * u, y: size.height - 338 * u, width: 536 * u, height: 306 * u)))
            rows = Self.rows(content)
            let high = CGFloat(rows.count) * 42 * u + 48 * u
            signs.append((.board, CGRect(x: middle - 290 * u, y: size.height - 366 * u - high, width: 580 * u, height: high)))
            signs.append((.machine("CPU", content.processor, 0.2), CGRect(x: middle - 290 * u, y: 150 * u, width: 168 * u, height: 270 * u)))
            signs.append((.machine("MEMORY", content.memory, 0.7), CGRect(x: middle + 122 * u, y: 150 * u, width: 168 * u, height: 270 * u)))
            let low = 208 * u, top = size.height - 34 * u, wide = 560 * u
            let each = all.isEmpty ? 1 : (all.count + 1) / 2, step = min((top - low) / CGFloat(max(each, 1)), 282 * u), gap = min(56 * u, step * 0.17), tall = step - gap
            lamp = gap * 0.33
            func place(_ index: Int) -> CGRect {
                let isRight = index % 2 == 1, row = index / 2
                // Not all in one line, as in a real street.
                let shift = all.count > 6 ? 0 : [0, 26, 8, 30, 4, 18][(row * 2 + (isRight ? 1 : 0)) % 6] * u
                let x = isRight ? size.width - 52 * u - wide + shift * 0.6 : 52 * u - shift * 0.6
                return CGRect(x: x, y: top - CGFloat(row) * step - tall - (isRight && all.count <= 6 ? 20 * u : 0), width: wide, height: tall)
            }
            if all.isEmpty { signs.append((.nothing, CGRect(x: 52 * u, y: top - 250 * u, width: wide, height: 226 * u))) }
            for (index, one) in all.enumerated() { signs.append((.ai(one), place(index))) }
        }
        private static var last: (rows: [String], since: Date) = ([], .distantPast)
        static func rows(_ content: Board.Content) -> [String] {
            func fit(_ words: String) -> String { String((words.count > columns ? String(words.prefix(columns - 1)) + "\u{2026}" : words).padding(toLength: columns, withPad: " ", startingAt: 0)) }
            var rows: [String] = []
            for one in content.events.filter({ $0.start > content.now.addingTimeInterval(-300) }).prefix(2) {
                let minutes = Int((one.start.timeIntervalSince(content.now) / 60).rounded()), left = minutes <= 0 ? "NOW" : minutes < 60 ? "IN \(minutes) MIN" : "IN \(minutes / 60) H \(minutes % 60) M"
                let time = Say.time(one.start).uppercased()
                rows.append(fit(time + String(repeating: " ", count: max(1, columns - time.count - left.count)) + left))
                rows.append(fit(one.title.uppercased()))
            }
            if rows.isEmpty { rows = [fit(content.knowsCalendar ? "NO MORE" : "CALENDAR"), fit(content.knowsCalendar ? "APPOINTMENTS" : "NOT CONNECTED")] }
            return rows
        }
        /// Two for each sign: its middle and half its size, and what it is. The last one: how large the paper lamps are.
        var marks: [SIMD4<Float>] {
            if Self.last.rows != rows { Self.last = (rows, content.now) }
            var all: [SIMD4<Float>] = []
            for (kind, area) in signs {
                all.append(SIMD4(Float(area.midX), Float(area.midY), Float(area.width / 2), Float(area.height / 2)))
                switch kind {
                case .clock: all.append(SIMD4(0, 0, -1, 0))
                case .board: all.append(SIMD4(2, Float(Self.columns), Float(rows.count), Float(min(60, Date().timeIntervalSince(Self.last.since)))))
                case .machine(_, let share, let seed): all.append(SIMD4(3, Float(share), 0, seed))
                case .nothing: all.append(SIMD4(1, 3, -1, 0.3))
                case .ai(let one):
                    let state: Float = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2
                    all.append(SIMD4(1, state, Float(one.progress ?? -1), Float(min(one.helpers, 6)) + min(World.seed(one.id), 0.999)))
                }
            }
            return all + [SIMD4(Float(lamp), 0, 0, 0)]
        }
    }
}

private extension NeonCity {
    static func color(_ state: Int, _ seed: Float) -> NSColor {
        switch state {
        case 1: NSColor(srgbRed: 0.14, green: 1, blue: 0.44, alpha: 1)
        case 2: NSColor(srgbRed: 1, green: 0.16, blue: 0.1, alpha: 1)
        case 3: NSColor(srgbRed: 1, green: 0.52, blue: 0.12, alpha: 1)
        default: seed < 0.4 ? NSColor(srgbRed: 1, green: 0.16, blue: 0.5, alpha: 1) : seed < 0.8 ? NSColor(srgbRed: 0.08, green: 0.76, blue: 1, alpha: 1) : NSColor(srgbRed: 0.66, green: 0.32, blue: 1, alpha: 1)
        }
    }
    func write(_ canvas: Canvas, _ real: Board.Content) {
        if canvas.place == .show { return writeNews(canvas) }
        let content = shown ?? real, plan = Plan(content, canvas.size), u = plan.unit, c = canvas.context
        written = canvas.texture
        isBlurOld = true
        /// Letters bent from tubes: colored glass with a pale line in it.
        func tube(_ words: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, _ side: Canvas.Side = .left, wide: CGFloat = .infinity, spread: CGFloat = 0.4) {
            c.setTextDrawingMode(.stroke)
            c.setLineWidth(font.pointSize * 0.085)
            c.setLineJoin(.round)
            canvas.text(words, font, color, x: x, y: y, side, wide: wide, spread: spread)
            c.setTextDrawingMode(.fill)
            canvas.text(words, font, color.blended(withFraction: 0.74, of: .white) ?? color, x: x, y: y, side, wide: wide, spread: spread)
        }
        for (kind, area) in plan.signs {
            switch kind {
            case .clock:
                let pink = NSColor(srgbRed: 1, green: 0.14, blue: 0.5, alpha: 1), blue = NSColor(srgbRed: 0.1, green: 0.78, blue: 1, alpha: 1)
                big(Say.clock(content.now), in: CGRect(x: area.minX + 44 * u, y: area.minY + 96 * u, width: area.width - 88 * u, height: area.height - 138 * u), c, pink, blue, u)
                tube(Say.day(content.now), Canvas.font(30 * u, .medium, design: .rounded), NSColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: 1), x: area.midX, y: area.minY + 42 * u, .center, wide: area.width - 80 * u)
            case .board:
                let font = NSFont.monospacedSystemFont(ofSize: 27 * u, weight: .semibold), left = area.midX - CGFloat(Plan.columns) * 13.5 * u
                for (index, row) in plan.rows.enumerated() {
                    let isTime = index % 2 == 0 && !content.events.isEmpty, y = area.minY + 24 * u + CGFloat(plan.rows.count - 1 - index) * 42 * u + 11.5 * u
                    for (column, one) in row.enumerated() where one != " " {
                        canvas.text(String(one), font, isTime ? NSColor(srgbRed: 1, green: 0.74, blue: 0.32, alpha: 1) : NSColor(white: 0.93, alpha: 1), x: left + (CGFloat(column) + 0.5) * 27 * u, y: y, .center)
                    }
                }
            case .machine(let name, let share, let seed):
                canvas.text(name, Canvas.font(20 * u, .bold, design: .rounded), NSColor(white: 0.95, alpha: 1), x: area.midX, y: area.maxY - 30 * u, .center)
                tube(Say.percent(share), Canvas.font(27 * u, .semibold, design: .rounded), seed < 0.5 ? Self.color(0, 0.5) : Self.color(3, 0), x: area.midX, y: area.minY + 45 * u, .center)
            case .nothing:
                tube("No AIs today", Canvas.font(46 * u, .semibold, design: .rounded), Self.color(3, 0), x: area.midX, y: area.midY + 8 * u, .center)
                canvas.text("Signs light up when Claude Code works.", Canvas.font(22 * u, .medium, design: .rounded), NSColor(white: 0.85, alpha: 1), x: area.midX, y: area.midY - 40 * u, .center, wide: area.width - 70 * u)
            case .ai(let one):
                let state = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2, tint = Self.color(state, World.seed(one.id))
                let x = area.minX + 36 * u, room = area.width - 72 * u, bar: CGFloat = one.progress == nil ? 24 * u : 46 * u
                // Shares the height between three lines.
                let high = area.height - bar - 22 * u, title = min(38 * u, max(25 * u, high * 0.36)), small = min(25 * u, max(18.5 * u, high * 0.215))
                let hasThree = high > title + small * 2.2, lines = title * 0.75 + small * 0.75 * (hasThree ? 2 : 1), gap = max(3 * u, (high - lines) / (hasThree ? 3.4 : 2.4))
                var y = area.maxY - 22 * u - gap * 0.7 - title * 0.75
                var heading = Canvas.font(title, .semibold, design: .rounded)
                // A long title gets smaller before it is cut off.
                let full = (one.title as NSString).size(withAttributes: [.font: heading, .kern: 0.4]).width
                if full > room { heading = Canvas.font(max(25 * u, title * room / full * 0.99), .semibold, design: .rounded) }
                let plain = Canvas.font(small, .semibold, design: .rounded), light = Canvas.font(small, .medium, design: .rounded)
                tube(one.title, heading, tint, x: x, y: y, wide: room)
                y -= gap + small * 0.75
                let project = canvas.text(one.project, plain, NSColor(white: 0.78, alpha: 1), x: x + room, y: y, .right, wide: room * 0.3)
                canvas.text(Say.state(one, at: content.now).replacingOccurrences(of: one.helpers == 1 ? "sub-agent working" : "sub-agents working", with: one.helpers == 1 ? "sub-agent" : "sub-agents"), plain, tint.blended(withFraction: 0.45, of: .white) ?? tint, x: x, y: y, wide: room - project - 20 * u)
                if hasThree {
                    y -= gap + small * 0.75
                    let share = one.progress.map { canvas.text(Say.percent($0), plain, NSColor(white: 0.95, alpha: 1), x: x + room, y: y, .right) } ?? 0
                    if let doing = one.doing { canvas.text(doing, light, NSColor(white: 0.88, alpha: 1), x: x, y: y, wide: room - share - 20 * u) }
                }
            }
        }
    }
    /// Large digits: two tubes around, one inside, and the holders.
    func big(_ words: String, in area: CGRect, _ c: CGContext, _ outer: NSColor, _ inner: NSColor, _ u: CGFloat) {
        func shape(_ weight: NSFont.Weight) -> CGPath {
            let font = Canvas.font(200, weight, design: .rounded), all = CGMutablePath()
            var x = 0.0
            for one in words.utf16 {
                var letter = one, glyph = CGGlyph()
                CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1)
                let wide = one == 58 ? 70.0 : 142.0, own = CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
                if let path = CTFontCreatePathForGlyph(font, glyph, nil) { all.addPath(path, transform: CGAffineTransform(translationX: x + (wide - own) / 2, y: one == 58 ? 16 : 0)) }
                x += wide
            }
            return all
        }
        let heavy = shape(.heavy), thin = shape(.ultraLight), box = heavy.boundingBoxOfPath, scale = min(area.width / box.width, area.height / box.height)
        var move = CGAffineTransform(translationX: area.midX, y: area.midY).scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
        guard let around = heavy.copy(using: &move), let middle = thin.copy(using: &move) else { return }
        c.saveGState()
        c.setLineJoin(.round)
        c.setLineCap(.round)
        func bend(_ path: CGPath, _ color: NSColor, _ wide: CGFloat, dash: [CGFloat] = []) {
            c.addPath(path)
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(wide * u)
            c.setLineDash(phase: 0, lengths: dash.map { $0 * u })
            c.strokePath()
        }
        bend(around, outer, 8.5, dash: [330, 12])
        bend(around, outer.blended(withFraction: 0.8, of: .white)!, 3.6, dash: [330, 12])
        bend(middle, inner, 6.5)
        bend(middle, inner.blended(withFraction: 0.85, of: .white)!, 3.4)
        c.setLineCap(.butt)
        bend(around, NSColor(white: 0.05, alpha: 1), 9.5, dash: [3.5, 88])
        c.restoreGState()
    }
    func writeNews(_ canvas: Canvas) {
        let u = canvas.unit, middle = canvas.size.width / 2, y = canvas.size.height * 0.70, color = Self.color(isBad ? 2 : 1, 0), words = headline.isEmpty ? (isBad ? "An AI needs you" : "An AI has ended its work") : headline
        for (text, size, high, wide) in [(isBad ? "Stopped with an error" : "Done", (isBad ? 66.0 : 88), 4.0, NSFont.Weight.semibold), (words, 38, -68, .medium)] {
            let font = Canvas.font(size * u, wide, design: .rounded)
            canvas.context.setTextDrawingMode(.stroke)
            canvas.context.setLineWidth(size * u * 0.09)
            canvas.text(text, font, color, x: middle, y: y + high * u, .center, wide: 900 * u, spread: 1)
            canvas.context.setTextDrawingMode(.fill)
            canvas.text(text, font, color.blended(withFraction: 0.75, of: .white)!, x: middle, y: y + high * u, .center, wide: 900 * u, spread: 1)
        }
    }
}

// MARK: - Sounds: current, glass and rain

private enum NeonCitySounds {
    /// The hum of old transformers, and how bright it is.
    struct Hum { private var a = Tone.Voice(), b = Tone.Voice(), low = Tone.Filter(); init() {}
        mutating func next(_ pitch: Double, _ bright: Double) -> Double {
            low.next(a.saw(pitch) * 0.6 + b.saw(pitch * 2.003) * 0.4, 160 + 1500 * bright, ring: 0.2)
        }
    }
    /// Rain: a wide hiss, and single drops near by.
    struct Rain { private var noise = Tone.Noise(7), wide = Tone.Filter(), soft = Tone.Filter(), drop = Tone.Voice(), age = 9.0, pitch = 900.0, gain = 0.0; init() {}
        mutating func next(_ near: Double) -> Double {
            let x = noise.next(), hiss = x - wide.next(x, 1900), deep = soft.next(x, 420)
            age += 1 / Tone.rate
            if noise.next() > 1 - 0.0011 * near { (age, pitch, gain) = (0, 700 + 1500 * abs(noise.next()), 0.3 + 0.7 * abs(noise.next())) }
            return hiss * 0.045 + deep * 0.16 + drop.next(pitch * (1 + age * 9)) * Tone.pluck(age, up: 0.001, down: 0.012) * gain * 0.10
        }
    }
    /// One tube that tries, and catches.
    struct Strike { let at: Double, gain: Double, pitch: Double
        private var noise: Tone.Noise, shape = Tone.Filter(), glass = Tone.Voice(), other = Tone.Voice()
        init(at: Double, gain: Double, pitch: Double, seed: UInt64) { (self.at, self.gain, self.pitch) = (at, gain, pitch); noise = Tone.Noise(seed) }
        mutating func next(_ now: Double, tries: Double) -> Double {
            let t = now - at
            guard t >= 0, t < tries + 1.6 else { return 0 }
            let step = Double(Int(t * 24)), odd = sin(step * 127.1 + pitch) * 43758.5
            let on = t < tries ? (odd - odd.rounded(.down) > 0.52 ? 1.0 : 0) : 0, local = t - step / 24, x = noise.next()
            _ = shape.next(x, 2600, ring: 0.5)
            var out = shape.middle * on * exp(-local * 70) * 0.8
            let caught = t - tries
            if caught > 0 { out += (glass.next(pitch) + 0.5 * other.next(pitch * 2.76)) * Tone.pluck(caught, up: 0.002, down: 0.22) * 0.20 + shape.middle * exp(-caught * 60) * 1.1 }
            return out * gain
        }
    }
    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    static func rise(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = clamp((t - a) / (b - a)); return x * x * (3 - 2 * x) }

    static let all: [String: @Sendable () -> [Float]] = [
        "enter": {
            var hum = Hum(), rain = Rain(), noise = Tone.Noise(3), wind = Tone.Filter(), body = Tone.Filter(), sub = Tone.Voice(), up = Tone.Voice(), up2 = Tone.Voice(), rumble = Tone.Filter(), shards = Tone.Filter(), buzz = Hum()
            var strikes = [Strike(at: 0.7, gain: 0.9, pitch: 1320, seed: 11)]
            // As the picture: near ones first, then away down the street.
            for i in 0..<16 { strikes.append(Strike(at: 1.45 + Double(i) * 0.125 + 0.05 * sin(Double(i) * 7.7), gain: 0.62 * pow(0.93, Double(i)), pitch: [988, 1480, 1174, 1760, 1318, 2217][i % 6] * (i % 4 == 3 ? 0.5 : 1), seed: UInt64(20 + i))) }
            return Tone.room(Tone.make(8.0) { t in
                let lit = 0.25 * rise(0.05, 0.5, t) + 0.15 * rise(1.2, 1.6, t) + 0.6 * rise(1.6, 3.8, t), end = 1 - rise(6.36, 6.42, t), over = rise(5.6, 6.35, t)
                var out = hum.next(50, lit * 0.5 + over * 0.5) * lit * 0.30 * end
                for i in strikes.indices { out += strikes[i].next(t, tries: i == 0 ? 0.75 : 0.22) * 0.5 }
                out += rain.next(1) * rise(2.7, 3.7, t) * (1 - 0.55 * rise(6.4, 6.6, t)) * (1 - rise(7.0, 8.0, t)) * 1.5
                // The rush.
                let x = noise.next(), go = clamp((t - 3.7) / 2.65), run = go * go
                _ = wind.next(x, 180 + 3200 * run, ring: 0.45)
                out += wind.middle * run * end * 0.55
                out += (up.next(55 * pow(2, 3.2 * run)) + 0.6 * up2.next(82.5 * pow(2, 3.2 * run))) * run * end * 0.16
                out += buzz.next(100 + 40 * over, 1) * over * end * 0.30 * (sin(t * 190) > 0 ? 1 : 0.45)
                // All of it at once.
                let hit = t - 6.38
                if hit > 0 {
                    out += sub.next(34 + 70 * exp(-hit * 9)) * Tone.pluck(hit, up: 0.003, down: 0.55) * 1.0
                    out += body.next(x, 900 * exp(-hit * 4) + 90) * exp(-hit * 4.5) * 1.5 + rumble.next(x, 70) * exp(-hit * 1.6) * 1.1
                    _ = shards.next(x * (noise.next() > 0.6 ? 1 : 0.1), 5200, ring: 0.8)
                    out += shards.middle * exp(-hit * 3.2) * 0.22
                }
                return out
            }, size: 1.6, wet: 0.30).prefix(Int(8.5 * Tone.rate)).enumerated().map { $1 * min(1, Float(Int(8.5 * Tone.rate) - $0) / 9000) }
        },
        "away": {
            var rain = Rain(), noise = Tone.Noise(5), low = Tone.Filter(), a = Tone.Voice(), b = Tone.Voice(), c = Tone.Voice()
            return Tone.room(Tone.make(5, fade: 1.5) { t in
                let far = t - 1.3, thunder = far > 0 ? low.next(noise.next(), 60 + 50 * exp(-far)) * (exp(-far * 0.9) + 0.6 * exp(-pow((far - 0.9) * 3, 2))) * 1.6 : 0
                let swell = rise(0, 1.6, t) * (1 - rise(3, 5, t))
                return rain.next(0.8) * rise(0, 1.2, t) * 1.2 + thunder + (a.next(55) + 0.7 * b.next(82.4) + 0.35 * c.next(138.6)) * swell * 0.13
            }, size: 1.8, wet: 0.4)
        },
        "wake": {
            var noise = Tone.Noise(9), water = Tone.Filter(), rain = Rain(), a = Tone.Voice(), b = Tone.Voice(), c = Tone.Voice(), first = Strike(at: 0.0, gain: 0.7, pitch: 1480, seed: 5)
            return Tone.room(Tone.make(3.4, fade: 0.8) { t in
                let run = rise(0.4, 1.5, t) * (1 - rise(2.0, 3.2, t))
                _ = water.next(noise.next(), 500 + 1700 * rise(0.5, 2.2, t) + 250 * sin(t * 23), ring: 0.4)
                func note(_ at: Double) -> Double { Tone.pluck(t - at, up: 0.05, down: 0.9) }
                return first.next(t, tries: 0.25) * 0.7 + water.middle * run * 0.34 + rain.next(3) * run * 0.8 + (a.next(110) * note(0.25) + b.next(164.8) * note(0.6) + c.next(277.2) * note(0.95)) * 0.18
            }, size: 1.6, wet: 0.35)
        },
        "done": {
            var hum = Hum(), notes = [Tone.Voice(), Tone.Voice(), Tone.Voice(), Tone.Voice()], strike = Strike(at: 0, gain: 0.8, pitch: 1976, seed: 8)
            return Tone.room(Tone.make(2.6, fade: 0.9) { t in
                var out = strike.next(t, tries: 0.28) * 0.7 + hum.next(100, 0.35) * 0.10 * rise(0.25, 0.4, t) * (1 - rise(1.2, 2.4, t))
                for (i, pitch) in [246.9, 370.0, 493.9, 740.0].enumerated() { out += notes[i].next(pitch) * Tone.pluck(t - 0.28 - Double(i) * 0.09, up: 0.012, down: 0.75) * 0.13 }
                return out
            }, size: 1.5, wet: 0.35)
        },
        "alert": {
            var hum = Hum(), noise = Tone.Noise(4), arc = Tone.Filter(), a = Tone.Voice(), b = Tone.Voice(), metal = Tone.Voice()
            return Tone.room(Tone.make(2.6, fade: 0.7) { t in
                let step = Double(Int(t * 21)), odd = sin(step * 91.7 + 2) * 9151.3, on = t < 0.12 || odd - odd.rounded(.down) > 0.42 ? 1.0 : 0.12
                _ = arc.next(noise.next(), 2300, ring: 0.6)
                let fall = t - 0.42, leave = exp(-t * 1.3)
                var out = hum.next(92, 0.8) * on * leave * 0.42 + arc.middle * on * exp(-(t - step / 21) * 45) * leave * 0.5
                out += (a.next(146.8 - 22 * rise(0.3, 0.9, t)) + 0.8 * b.next(155.6 - 24 * rise(0.3, 0.9, t))) * Tone.pluck(t, up: 0.02, down: 0.8) * 0.17
                if fall > 0 { out += metal.next(311 + 40 * sin(fall * 13) * exp(-fall * 5)) * Tone.pluck(fall, up: 0.002, down: 0.3) * 0.14 }
                return out
            }, size: 1.3, wet: 0.3)
        },
        "ping": {
            var noise = Tone.Noise(6), zip = Tone.Filter(), splash = Tone.Filter(), sub = Tone.Voice(), glass = Tone.Voice()
            return Tone.room(Tone.make(0.7, fade: 0.2) { t in
                let x = noise.next(), land = t - 0.15
                _ = zip.next(x, 600 + 5000 * min(t / 0.16, 1), ring: 0.7)
                var out = zip.middle * exp(-pow((t - 0.10) * 15, 2)) * 0.4
                if land > 0 {
                    _ = splash.next(x, 2400 * exp(-land * 5) + 700, ring: 0.2)
                    out += splash.middle * Tone.pluck(land, up: 0.004, down: 0.09) * 0.7 + sub.next(70 + 60 * exp(-land * 30)) * Tone.pluck(land, up: 0.003, down: 0.12) * 0.55 + glass.next(1480) * Tone.pluck(land - 0.04, up: 0.002, down: 0.14) * 0.09
                }
                return out
            }, size: 0.8, wet: 0.28)
        },
        "on": {
            var strike = Strike(at: 0, gain: 0.8, pitch: 1318, seed: 3), hum = Hum(), a = Tone.Voice()
            return Tone.room(Tone.make(0.9, fade: 0.4) { t in
                strike.next(t, tries: 0.16) * 0.8 + hum.next(100, 0.4) * 0.14 * rise(0.14, 0.2, t) + a.next(329.6) * Tone.pluck(t - 0.16, up: 0.006, down: 0.3) * 0.18
            }, size: 0.8, wet: 0.3)
        },
        "lock": {
            var hum = Hum(), noise = Tone.Noise(2), click = Tone.Filter(), sub = Tone.Voice()
            return Tone.room(Tone.make(1.1, fade: 0.4) { t in
                _ = click.next(noise.next(), 1500, ring: 0.3)
                return hum.next(100 * exp(-t * 2.2), 0.7 * exp(-t * 5)) * exp(-t * 3.2) * 0.55 + click.middle * exp(-t * 60) * 0.9 + sub.next(48) * Tone.pluck(t, up: 0.004, down: 0.16) * 0.6
            }, size: 1.2, wet: 0.35)
        },
        // The signs light up one after the other.
        "signs": {
            var strikes = (0..<5).map { Strike(at: Double($0) * 0.13, gain: 0.55, pitch: [988, 1174, 1480, 1174, 1976][$0], seed: UInt64(40 + $0)) }, hum = Hum()
            return Tone.room(Tone.make(1.7, fade: 0.8) { t in
                var out = hum.next(100, 0.4) * 0.12 * rise(0, 0.5, t)
                for i in strikes.indices { out += strikes[i].next(t, tries: 0.09) * 0.8 }
                return out
            }, size: 1.2, wet: 0.35)
        },
    ]
}
