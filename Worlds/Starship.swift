import AppKit
import Metal

// The screens are the windows of a ship. One camera sees all of them.

extension World {
    static var starship: World {
        var one = World(key: "starship", color: NSColor(srgbRed: 0.45, green: 0.83, blue: 0.95, alpha: 1), second: NSColor(srgbRed: 1, green: 0.68, blue: 0.34, alpha: 1),
                        board: "Star Map", shader: StarshipShader.shared + StarshipShader.scene + StarshipShader.places)
        one.hello = "All systems ready."
        one.voice = (0.95, 0.5)
        one.enter = 8.6
        one.wake = 3.2
        one.done = 3.6
        one.alert = 3.6
        one.ping = 1.5
        one.act = 3.6
        one.opens = 5.6
        one.backRate = 15
        one.panelRate = 30
        one.glow = ([0.75, 0.42], [0.35, 0.2], [0.55, 0.28])
        one.dust = [.show: 14000]
        one.sounds = StarshipSound.all
        one.marks = { place, content, power, size in place == .panel ? (power as? StarshipPower)?.map(content, size).marks ?? [] : [] }
        one.write = { canvas, content, power in (power as? StarshipPower)?.write(canvas, content) }
        one.power = { StarshipPower($0) }
        return one
    }
}

// MARK: - What it does

/// The star map, the course to the AI that needs somebody first, and the voyage while nobody is there.
@MainActor final class StarshipPower: Power {
    /// How long it stays at one place, and how much of that is over when somebody leaves.
    static let stay = 80.0, early = 25.0
    /// The places after home, so that each looks unlike the one before: a nebula, a black hole, a blue giant, two stars, inside a ring, an ocean, ice, a brown giant, an ember star.
    static let route = [4, 7, 2, 9, 8, 3, 10, 5, 1]
    struct Map {
        struct Label { var id: String; var at: CGPoint; var wide: CGFloat }
        var marks: [SIMD4<Float>] = []
        var labels: [Label] = []
        var suns: [(name: String, at: CGPoint)] = []
    }
    private var skies: StarshipSkies?
    private var content = Board.Content()
    private var target: (id: String, since: Double)?
    private var began: Double?, base = 0, turn = 0
    private var kept: (key: String, map: Map)?

    required init(_ host: Host) {
        super.init(host)
        // Before the start needs it.
        skies = (Painter.shared?.device).flatMap(StarshipSkies.init)
        _ = skies?.sheets(0, kind: 0, seed: 0.37)
    }

    // The voyage.
    private func system(at clock: Double) -> (index: Int, kind: Int, seed: Float, local: Double) {
        guard let began = began ?? (StarshipSkies.isCheck ? 1000 - Self.early : nil) else { return (0, 0, 0.37, 0) }
        let past = max(0, clock - began), index = Int(past / Self.stay)
        return (index, Self.kind(index, base), Self.seed(index, base), past - Double(index) * Self.stay)
    }
    private static func kind(_ index: Int, _ base: Int) -> Int {
        let at = index == 0 ? 0 : (index + base) % (route.count + 1)
        return at == 0 ? 0 : route[at - 1]
    }
    private static func seed(_ index: Int, _ base: Int) -> Float { kind(index, base) == 0 ? 0.37 : World.seed("system 1 \(kind(index, base) - 1)") }

    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        if skies == nil { skies = (Painter.shared?.device).flatMap(StarshipSkies.init) }
        let here = system(at: time), chosen = target.flatMap { goal in content.sessions.first { $0.id == goal.id } }
        let state: Float = chosen.map { $0.isWaiting ? 3 : $0.state == .working ? 0 : $0.state == .finished ? 1 : 2 } ?? 0
        // The jump is the one of the start, at twice the speed. At the first place nothing arrives: 1000 more says so.
        let left = Self.stay - here.local, to = left < 2.6 ? left * 2 : left + 2.6
        let isStill = began == nil && !StarshipSkies.isCheck
        return (SIMD4(Float(here.kind), Float(here.index == 0 ? 1000 + max(0, here.local - Self.early) : here.local), isStill ? 1000 : Float(to), here.seed),
                SIMD4(Float(skies?.shine(0, at: time) ?? 0), Float(skies?.shine(here.index, at: time) ?? 0), chosen.map { World.seed($0.id) } ?? 0.5, state))
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        guard let skies else { return [] }
        let home = skies.sheets(0, kind: 0, seed: 0.37)
        guard place == .show else { return [skies.noise] + home }
        guard began != nil || StarshipSkies.isCheck else { return [skies.noise] + home + home }
        let here = system(at: skies.clock)
        let now = here.index == 0 ? home : skies.sheets(here.index, kind: here.kind, seed: here.seed)
        if here.local > 30, !StarshipSkies.isCheck {
            skies.keep([0, here.index, here.index + 1])
            _ = skies.sheets(here.index + 1, kind: Self.kind(here.index + 1, base), seed: Self.seed(here.index + 1, base))
        }
        return [skies.noise] + home + now
    }
    override func left() {
        turn += 1
        base = Int.random(in: 0...Self.route.count)
        began = CACurrentMediaTime() - Self.early
    }
    override func back() {
        turn += 1
        let mine = turn
        // The way back still shows the voyage.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.began = nil
            self.skies?.keep([0])
        }
    }
    override func update(_ content: Board.Content) {
        self.content = content
        // A course is old news after ten minutes.
        if let target, CACurrentMediaTime() - target.since > 600 { self.target = nil }
    }

    // The course.
    override var commands: [Command] { [Command(title: "Set Course", heard: ["set course", "set a course"]) { [weak self] in self?.setCourse() }] }
    /// Stopped ones first, then who is nearest to done.
    static func first(_ all: [Agents.Session]) -> Agents.Session? {
        func latest(_ some: [Agents.Session]) -> Agents.Session? { some.max { $0.date < $1.date } }
        if let bad = latest(all.filter { $0.state == .stopped }) { return bad }
        let busy = all.filter { $0.state == .working && !$0.isWaiting }
        if let near = busy.filter({ $0.left != nil }).min(by: { $0.left! < $1.left! }) { return near }
        if let near = busy.filter({ $0.progress != nil }).max(by: { $0.progress! < $1.progress! }) { return near }
        return latest(busy) ?? latest(all.filter(\.isWaiting)) ?? latest(all)
    }
    static func sentence(_ one: Agents.Session, at now: Date) -> String {
        let ago = spoken(minutes: now.timeIntervalSince(one.date)).map { "\($0) ago" } ?? "just now"
        if one.isWaiting { return "\(one.title) waits for a command that still runs." }
        switch one.state {
        case .stopped: return "\(one.title) stopped with an error, \(ago)."
        case .finished: return "\(one.title) has arrived, \(ago)."
        case .working:
            if let left = one.left { return "\(one.title) is next, \(Plan.spoken(left).replacingOccurrences(of: " min", with: left < 90 ? " minute" : " minutes")) to arrival." }
            if let part = one.progress { return "\(one.title) is next, \(Int(part * 100)) percent of the way." }
            return "\(one.title) is still under way."
        }
    }
    private func setCourse() {
        guard let one = Self.first(content.sessions) else {
            host.tell("No AI is under way today")
            return host.speak("There is nowhere to go. No A.I. is under way today.")
        }
        target = (one.id, CACurrentMediaTime())
        kept = nil
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.sound("act", volume: 0.6)
        host.tell("Course: \(one.title)")
        host.speak(Self.sentence(one, at: Date()))
    }
    override func stop() { target = nil; began = nil; kept = nil; skies = nil }

    /// For checks: "none", "one", "many", "course", or 1 to 9 for a place of the route.
    override func pretend(_ what: String) {
        content.now = Date()
        if let system = Int(what) { base = system - 1; began = 1000 - Self.stay; return }
        switch what {
        case "none": content.sessions = []; content.events = []
        case "one": content.sessions = Array(content.sessions.prefix(1)); content.events = []
        case "many":
            let titles = ["Fix the login screen on small phones", "Photos for the front page", "Move the database to the new server", "Invoices as PDF files with the new logo", "Faster search", "Translate the help pages", "Tests for the payment page", "Weekly report", "Clean up old files", "A map with all the stores and their opening hours", "Dark mode", "Read the camera twice as fast"]
            content.sessions = titles.enumerated().map { i, title in
                .init(id: "m\(i)", title: title, project: ["shop", "site", "billing", "a project with quite a long name"][i * 5 / 16], state: i % 5 == 3 ? .finished : i % 7 == 4 ? .stopped : .working, date: content.now.addingTimeInterval(Double(-i) * 200), helpers: i % 4 == 1 ? i / 2 + 1 : 0, left: i % 3 == 0 ? Double(i + 1) * 340 : nil, isWaiting: i == 6, progress: i % 2 == 0 ? Double(i) / 13 : nil, doing: i % 3 == 0 ? "Runs the tests for the whole project" : nil)
            }
        case "course": setCourse()
        default: break
        }
        pretended = ["none", "one", "many"].contains(what)
        kept = nil
    }
    /// A check gives its own list, which `pretend` cannot change there.
    private var pretended = false

    // MARK: The map

    /// Where all planets, stars and words are. In units: a screen is 1080 high or 1920 wide, y up.
    func map(_ given: Board.Content, _ size: CGSize) -> Map {
        let content = pretended ? self.content : given
        let all = Array(content.sessions.prefix(12))
        let key = all.map { "\($0.id)\($0.state)\($0.isWaiting)\($0.progress ?? -1)\($0.helpers)\($0.project)" }.joined() + "\(size)" + (target?.id ?? "")
        if let kept, kept.key == key { return kept.map }
        let new = Self.lay(out: all, size, target: target?.id)
        kept = (key, new)
        return new
    }
    static func lay(out sessions: [Agents.Session], _ size: CGSize, target: String?) -> Map {
        var map = Map()
        let unit = min(size.width / 1920, size.height / 1080), W = size.width / unit, H = size.height / unit
        var groups: [(name: String, all: [Agents.Session])] = []
        for one in sessions {
            if let at = groups.firstIndex(where: { $0.name == one.project }) { groups[at].all.append(one) } else { groups.append((one.project, [one])) }
        }
        let all = groups.flatMap(\.all), n = all.count
        guard n > 0 else { map.marks = [SIMD4(0, 0, 0, 0)]; return map }
        let (cols, rows) = n == 1 ? (1, 1) : n == 2 ? (2, 1) : n == 3 ? (3, 1) : n == 4 ? (2, 2) : n <= 6 ? (3, 2) : n <= 8 ? (4, 2) : (4, 3)
        let area = CGRect(x: 60, y: 150, width: W - 120, height: H - 150 - 215)
        let cell = CGSize(width: area.width / CGFloat(cols), height: area.height / CGFloat(rows))
        let radius = min(cell.height * 0.27, cell.width * (cols == 4 ? 0.115 : cols == 3 ? 0.145 : 0.13), 190)
        var taken: [CGRect] = [], places: [CGPoint] = []
        for (i, one) in all.enumerated() {
            let row = i / cols, inRow = min(cols, n - row * cols), col = i - row * cols, seed = CGFloat(World.seed(one.id))
            // Not a table: rows and planets are a little off their places.
            let shift = (CGFloat(cols - inRow) / 2 + (rows > 1 ? (row % 2 == 0 ? 0.0 : 0.05) : 0)) * cell.width
            let lift = (seed - 0.5) * (rows == 1 ? cell.height * 0.28 : max(0, cell.height - radius * 3.1) * 0.8)
            let left = area.minX + CGFloat(col) * cell.width + shift + (cols == 1 ? cell.width * 0.2 : 0)
            let at = CGPoint(x: left + radius * 1.5, y: area.maxY - (CGFloat(row) + 0.5) * cell.height + lift)
            let words = at.x + radius * 1.5 + 16, wide = min(left + cell.width - 16 - (cols == 1 ? cell.width * 0.2 : 0), W - 50) - words
            places.append(at)
            map.labels.append(.init(id: one.id, at: CGPoint(x: words, y: at.y), wide: wide))
            taken.append(CGRect(x: at.x - radius * 1.5, y: at.y - radius * 1.5, width: radius * 3, height: radius * 3))
            taken.append(CGRect(x: words - 6, y: at.y - 62, width: wide + 10, height: 118))
        }
        var suns: [CGPoint] = [], from = 0
        for group in groups {
            let mine = places[from..<from + group.all.count], middle = CGPoint(x: mine.map(\.x).reduce(0, +) / CGFloat(mine.count) + cell.width * 0.22, y: mine.map(\.y).reduce(0, +) / CGFloat(mine.count) + cell.height * (group.all.count == 1 ? 0.35 : 0))
            let words = min(CGFloat(group.name.count) * 12 + 8, 240)
            var best = (score: CGFloat.infinity, at: middle)
            for y in stride(from: 120, through: H - 195, by: 12) {
                for x in stride(from: 110.0, through: W - 130, by: 20) {
                    let core = CGRect(x: x - 24, y: y - 22, width: 48, height: 46), name = CGRect(x: x - words / 2, y: y - 50, width: words, height: 26)
                    let score = hypot((x - middle.x) * 0.8, y - middle.y)
                    if score < best.score, !taken.contains(where: { $0.intersects(core) || $0.intersects(name) }) { best = (score, CGPoint(x: x, y: y)) }
                }
            }
            suns.append(best.at)
            map.suns.append((group.name, best.at))
            taken.append(CGRect(x: best.at.x - max(words / 2, 34), y: best.at.y - 54, width: max(words, 68), height: 88))
            from += group.all.count
        }
        map.marks = [SIMD4(Float(n), Float(suns.count), 0, 0)]
        for (i, one) in all.enumerated() {
            let state: Float = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2, sun = suns[groups.firstIndex { $0.name == one.project }!]
            let big = radius * (one.state == .working ? 1 : 0.86)
            map.marks.append(SIMD4(Float(places[i].x), Float(places[i].y), Float(big), state))
            map.marks.append(SIMD4(Float(one.progress ?? -1), Float(min(one.helpers, 5)), World.seed(one.id), one.id == target ? 1 : 0))
            map.marks.append(SIMD4(Float(sun.x), Float(sun.y), 0, 0))
        }
        for (i, sun) in suns.enumerated() { map.marks.append(SIMD4(Float(sun.x), Float(sun.y), World.seed(groups[i].name), groups[i].all.contains { $0.state == .working } ? 1 : 0.5)) }
        return map
    }

    static func state(_ one: Agents.Session, at now: Date) -> (words: String, color: NSColor) {
        let teal = NSColor(srgbRed: 0.55, green: 0.90, blue: 0.98, alpha: 1), gold = NSColor(srgbRed: 0.98, green: 0.88, blue: 0.66, alpha: 1)
        let red = NSColor(srgbRed: 1, green: 0.56, blue: 0.42, alpha: 1), amber = NSColor(srgbRed: 1, green: 0.78, blue: 0.42, alpha: 1)
        if one.isWaiting { return ("Waits for a command", amber) }
        let ago = Say.state(one, at: now).replacingOccurrences(of: "finished ", with: "").replacingOccurrences(of: "stopped with an error ", with: "")
        switch one.state {
        case .finished: return ("Finished \(ago)", gold)
        case .stopped: return ("Stopped, error \(ago)", red)
        case .working:
            let part = one.progress.map { Say.percent($0) }
            if let left = one.left { return ("Arrival in " + Plan.spoken(left).replacingOccurrences(of: "about ", with: "") + (part.map { "  \u{b7}  \($0)" } ?? ""), teal) }
            return ("Working" + (part.map { "  \u{b7}  \($0)" } ?? ""), teal)
        }
    }
    func write(_ canvas: Canvas, _ given: Board.Content) {

        let content = pretended ? self.content : given
        let map = map(given, canvas.size), unit = canvas.unit, W = canvas.size.width / unit, H = canvas.size.height / unit
        canvas.context.saveGState()
        defer { canvas.context.restoreGState() }
        canvas.context.scaleBy(x: unit, y: unit)
        // The words stand clear of what is behind them.
        canvas.context.setShadow(offset: .zero, blur: 9 * unit * canvas.scale, color: CGColor(gray: 0, alpha: 0.95))
        let white = NSColor(srgbRed: 0.95, green: 0.97, blue: 1, alpha: 1), soft = NSColor(srgbRed: 0.72, green: 0.80, blue: 0.88, alpha: 1)
        let time = Say.time(content.now).split(separator: " ")
        let wide = canvas.text(String(time.first ?? ""), Canvas.font(104, .thin), white, x: 56, y: H - 122)
        if time.count > 1 { canvas.text(String(time[1]), Canvas.font(28, .light), soft, x: 56 + wide + 12, y: H - 122) }
        canvas.text(Say.day(content.now), Canvas.font(27, .regular), soft, x: 62, y: H - 166)
        for (row, one) in content.events.prefix(3).enumerated() {
            let y = H - 74 - CGFloat(row) * 40
            let took = canvas.text(one.title, Canvas.font(25, .medium), row == 0 ? white : soft, x: W - 62, y: y, .right, wide: 430)
            canvas.text(Say.time(one.start), Canvas.font(23, .regular), NSColor(srgbRed: 0.98, green: 0.82, blue: 0.58, alpha: 1), x: W - 62 - took - 18, y: y, .right)
        }
        for (x, name, part) in [(62.0, "Processor", content.processor), (482.0, "Memory", content.memory)] {
            canvas.text(name, Canvas.font(22, .regular), soft, x: x, y: 84)
            canvas.text(Say.percent(part), Canvas.font(24, .semibold), white, x: x + 340, y: 84, .right)
        }
        canvas.text(Say.summary(content).replacingOccurrences(of: "No Claude Code sessions today", with: ""), Canvas.font(22, .regular), soft, x: W - 62, y: 62, .right)
        for label in map.labels {
            guard let one = content.sessions.first(where: { $0.id == label.id }) else { continue }
            let look = Self.state(one, at: content.now), big = map.labels.count == 1 ? 1.5 : map.labels.count <= 3 ? 1.15 : 1.0
            let hasMore = one.state == .working && (one.doing != nil || one.helpers > 0), y = label.at.y + (hasMore ? 12 : -4) * big
            canvas.text(one.title, Canvas.font(27 * big, .semibold), white, x: label.at.x, y: y, wide: label.wide)
            canvas.text(look.words, Canvas.font(21 * big, .medium), look.color, x: label.at.x, y: y - 31 * big, wide: label.wide)
            if hasMore {
                let more = one.helpers > 0 ? "\(one.helpers) sub-agent\(one.helpers == 1 ? "" : "s") working" : one.doing ?? ""
                canvas.text(more, Canvas.font(19 * big, .regular), soft, x: label.at.x, y: y - 59 * big, wide: label.wide)
            }
        }
        for sun in map.suns { canvas.text(sun.name, Canvas.font(20, .medium), NSColor(srgbRed: 0.99, green: 0.86, blue: 0.68, alpha: 1), x: sun.at.x, y: sun.at.y - 44, .center, wide: 230) }
        if map.labels.isEmpty {
            canvas.text("Open space", Canvas.font(58, .light), white, x: W - 62, y: H * 0.72, .right)
            canvas.text("No AI is under way today", Canvas.font(28, .regular), soft, x: W - 62, y: H * 0.72 - 46, .right)
        }
    }
}

// MARK: - Skies

/// Noise in 3D, and nebulae. Both are made once by the graphics chip, and then only looked up.
@MainActor final class StarshipSkies {
    private final class Sheet { let all: [MTLTexture]; var since: Double?; init(_ all: [MTLTexture]) { self.all = all } }
    let noise: MTLTexture
    private let device: MTLDevice, queue: MTLCommandQueue, paint: MTLComputePipelineState, land: MTLComputePipelineState, light: MTLComputePipelineState
    private var made: [Int: Sheet] = [:]
    /// A check draws a single picture, so everything has to be there.
    static let isCheck = CommandLine.arguments.contains("--check-world")
    private var asked = 0.0
    /// The time that the shader was last told.
    var clock: Double { asked }

    init?(_ device: MTLDevice) {
        let form = MTLTextureDescriptor()
        form.textureType = .type3D
        form.pixelFormat = .rgba16Float
        (form.width, form.height, form.depth, form.mipmapLevelCount) = (96, 96, 96, 6)
        form.usage = [.shaderRead, .shaderWrite]
        form.storageMode = .private
        guard let queue = device.makeCommandQueue(), let noise = device.makeTexture(descriptor: form),
              let library = try? device.makeLibrary(source: WorldPainter.tools + StarshipShader.shared + StarshipShader.kernels, options: nil),
              let first = library.makeFunction(name: "starshipNoise").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let second = library.makeFunction(name: "starshipPaint").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let third = library.makeFunction(name: "starshipRaise").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let fourth = library.makeFunction(name: "starshipLight").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else {
            NSLog("The skies cannot be made")
            return nil
        }
        (self.device, self.queue, self.noise, paint, land, light) = (device, queue, noise, second, third, fourth)
        encoder.setComputePipelineState(first)
        encoder.setTexture(noise, index: 0)
        encoder.dispatchThreadgroups(MTLSize(width: 12, height: 12, depth: 12), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 8))
        encoder.endEncoding()
        let copy = buffer.makeBlitCommandEncoder()
        copy?.generateMipmaps(for: noise)
        copy?.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
    }
    /// How much of it is there: it fades in after it was made.
    func shine(_ index: Int, at time: Double) -> Double {
        asked = time
        if Self.isCheck { return 1 }
        return made[index]?.since.map { min(1, max(0, time - $0) / 1.2) } ?? 0
    }
    func keep(_ some: Set<Int>) { for index in made.keys where !some.contains(index) { made[index] = nil } }
    /// The far and the near one. For a flight over land: its light and its height. Until they are ready they are empty, and `shine` is 0.
    func sheets(_ index: Int, kind: Int, seed: Float) -> [MTLTexture] {
        if let one = made[index] { return one.all }
        let isLand = kind == 10
        let all = (isLand ? [(2048, 2048), (4096, 4096)] : [(4096, 1428), (2560, 892)]).compactMap { w, h -> MTLTexture? in
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: h < 4096 ? .rgba16Float : device.supports32BitFloatFiltering ? .r32Float : .r16Float, width: w, height: h, mipmapped: false)
            form.usage = [.shaderRead, .shaderWrite]
            form.storageMode = .private
            return device.makeTexture(descriptor: form)
        }
        guard all.count == 2 else { return [noise, noise] }
        let new = Sheet(all)
        made[index] = new
        // In strips, so that other pictures get their turn between them.
        for layer in 0..<2 {
            // The light needs the height first.
            let texture = all[isLand ? 1 - layer : layer], high = 64
            for top in stride(from: 0, to: texture.height, by: high) {
                guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { continue }
                var info = SIMD4<Float>(Float(kind), seed, Float(layer), Float(top))
                encoder.setComputePipelineState(!isLand ? paint : layer == 0 ? land : light)
                encoder.setTexture(texture, index: 0)
                encoder.setTexture(noise, index: 1)
                if isLand, layer == 1 { encoder.setTexture(all[1], index: 2) }
                encoder.setBytes(&info, length: 16, index: 0)
                encoder.dispatchThreads(MTLSize(width: texture.width, height: min(high, texture.height - top), depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
                encoder.endEncoding()
                let isLast = layer == 1 && top + high >= texture.height
                if isLast, !Self.isCheck {
                    buffer.addCompletedHandler { _ in DispatchQueue.main.async { MainActor.assumeIsolated { new.since = CACurrentMediaTime() } } }
                }
                buffer.commit()
                if isLast, Self.isCheck { buffer.waitUntilCompleted() }
            }
        }
        return all
    }
}

// MARK: - Shaders

enum StarshipShader {
    /// For the skies and for the pictures.
    static let shared = """
    constexpr sampler starshipRep(filter::linear, mip_filter::linear, address::repeat);
    // Tiled noise: soft, soft, ridges, craters.
    float4 starshipN(texture3d<float> t, float3 p, float lod) { return t.sample(starshipRep, p, level(max(lod, 0.))); }
    // The noise repeats. Cut at an odd angle, no two places are the same.
    float3 starshipTilt(float3 p) { return float3(dot(p, float3(.7071, .4823, .5171)), dot(p, float3(-.6409, .7389, .2077)), dot(p, float3(-.2820, -.4803, .8305))); }
    // The color of something that hot, in thousands of degrees.
    float3 starshipHeat(float t) {
        float3 c = mix(float3(1, .36, .10), float3(1, .62, .32), smoothstep(2.6, 4.5, t));
        c = mix(c, float3(1, .90, .82), smoothstep(4.2, 6.5, t));
        c = mix(c, float3(.62, .76, 1), smoothstep(6.3, 10., t));
        return mix(c, float3(.45, .59, 1), smoothstep(10., 22., t));
    }
    // The hot stars in a nebula: x, y, how deep, how strong. The sky is 8.6 by 3 large.
    float4 starshipLamp(int kind, int i, float seed) {
        float2 h = hash22(float2(float(i) * 7.3 + 1.7, seed * 91. + float(kind) * 3.1));
        if (kind == 0) {
            if (i == 0) return float4(1.72, .42, 1.15, 1.25);
            if (i == 1) return float4(1.36, .10, 1.45, .50);
            if (i == 2) return float4(-2.85, .55, 1.5, .55);
            return float4(3.1, -.25, 1.3, .50);
        }
        if (kind == 4) {
            if (i == 0) return float4(-.55, .25, 1.10, 1.7);
            if (i == 1) return float4(-.10, .48, 1.35, .8);
            if (i == 2) return float4(2.3, .05, 1.2, 1.0);
            return float4(-2.9, -.15, 1.4, .8);
        }
        return float4((float(i) - 1.5) * 2.1 + (h.x - .5) * 1.5, (h.y - .5) * 1.3, 1.1 + h.x * .5, (kind == 3 ? .35 : .55) + .4 * h.y);
    }
    // Land is painted once from above, finer where we fly. The river bends, and so do we.
    float starshipWay(float z) { return 1.25 * sin(z * .23) + .7 * sin(z * .11 + 1.); }
    float2 starshipOnMap(float2 g) { float z = max(g.y - 2., 0.); return float2(.5 + g.x / (6.5 + sqrt(42.25 + 3.2 * g.x * g.x)), z / (26. + .58 * z)); }
    float2 starshipOffMap(float2 m) { float s = m.x * 2 - 1; return float2(6.5 * s / (1 - .8 * s * s), 2. + 26. * m.y / (1 - .58 * m.y)); }
    // How large one dot of the map is.
    float2 starshipDot(float2 m) { float s = m.x * 2 - 1, a = 1 - .8 * s * s, b = 1 - .58 * m.y; return float2(6.5 * (2 - a) / (a * a) / 1024., 26. / (b * b) / 2048.); }
    constant float3 starshipLow = float3(-.692, .210, .650);
    
    """

    static let kernels = """
    float3 starshipSlope(float2 p) {
        float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6 - 15) + 10), v = 30 * f * f * (f * (f - 2) + 1);
        // A number without rounding, or neighbours would not agree about their corner and leave a seam.
        i += 71.2998046875; float a = hash2(i), b = hash2(i + float2(1, 0)), c = hash2(i + float2(0, 1)), d = hash2(i + 1), k = a - b - c + d;
        return float3(a + (b - a) * u.x + (c - a) * u.y + k * u.x * u.y, v * (float2(b - a, c - a) + k * u.yx));
    }
    // Hills as water leaves them: rough where it is flat enough, smooth on slopes.
    float starshipHill(float2 p, int many, float gain, float worn) {
        float h = 0, b = 1; float2 d = 0; float2x2 m = float2x2(float2(.8, .6), float2(-.6, .8));
        for (int i = 0; i < many; i++) { float3 n = starshipSlope(p); d += n.yz * b; h += b * n.x / (1 + worn * dot(d, d)); b *= gain; p = m * p * 2.03; }
        return h;
    }
    float starshipCrest(float2 p, float round = .0) { float x = starshipSlope(p).x * 2 - 1, a = 1 - sqrt(x * x + round); return a * a; }
    float starshipHeight(float2 g, float seed) {
        float side = abs(g.x - starshipWay(g.y)); float2 q = g + float2(seed * 40. + 52., seed * 17.);
        float open = smoothstep(1.4, 8., side), tall = min(.55 + .165 * side, 4.4);
        float2 bend = float2(starshipSlope(q * .13).x, starshipSlope(q * .13 + 9.).x) * 2.2;
        float hill = starshipHill(q * .13 + bend * .12, 9, .45, .75), crest = starshipCrest(q * .105 + bend * .10) * .75 + starshipCrest(q * .23 + bend * .2) * .25;
        float h = open * tall * max(hill * .62 + crest * .62 - .34, -.02);
        // The shore: gentle, with bays.
        h += (side - 1.75 + (starshipSlope(q * .42).x - .5) * 2.3 + (starshipSlope(q * 1.3).x - .5) * .5) * .13 * (1 - open * .6);
        // Snow that the wind drew out into long ridges.
        float2 w = turn(.5) * q + bend * .5; float a = starshipCrest(w * float2(.22, 1.25), .004), b2 = starshipCrest(w * float2(.6, 3.4) + a, .02);
        h += (a * .13 + b2 * .035) * smoothstep(.02, .30, h) * smoothstep(3.4, 1., h);
        // Where the snow ends at the lake, old ice breaks off.
        if (h > 0) h += (.07 + .24 * starshipSlope(q * .6).x + .05 * starshipSlope(q * 4.).x) * (1 - exp(-h / .010));
        return h;
    }

    kernel void starshipRaise(texture2d<float, access::write> out [[texture(0)]], constant float4 &info [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        uint2 at = id + uint2(0, uint(info.w)); out.write(float4(starshipHeight(starshipOffMap((float2(at) + .5) / 4096.), info.y)), at);
    }
    // The sun with its long shadows and how open the sky is.
    kernel void starshipLight(texture2d<float, access::write> out [[texture(0)]], texture2d<float> land [[texture(2)]], constant float4 &info [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        uint2 at = id + uint2(0, uint(info.w)); float2 m = (float2(at) + .5) / 2048., g = starshipOffMap(m), o = max(starshipDot(m), .03);
        auto high = [&](float2 k) { return land.sample(smooth, starshipOnMap(k), level(0)).x; };
        float h = max(high(g), 0.); float3 L = starshipLow;
        float3 n = normalize(float3(high(g - float2(o.x, 0)) - high(g + float2(o.x, 0)), 1, high(g - float2(0, o.y)) - high(g + float2(0, o.y))) / float3(2 * o.x, 1, 2 * o.y));
        float sun = 1, k = .05; for (int i = 0; i < 56 && k < 24.; i++) { float3 q = float3(g.x, h + .006, g.y) + L * k; sun = min(sun, .5 + (q.y - max(high(q.xz), 0.)) / k * 22.); k += max(.03, k * .085); }
        float open = 0, jitter = hash2(float2(at)) * 6.28318;
        for (int i = 0; i < 14; i++) {
            float a = (float(i) + .5) / 14. * 6.28318 + jitter * .07; float2 way = float2(cos(a), sin(a)); float top = 0;
            for (int j = 0; j < 7; j++) {
                float d = .05 * pow(1.85, float(j)); float2 q = g + way * d; float z = high(q); top = max(top, (max(z, 0.) - h) / d);
            }
            open += 1 - top / sqrt(1 + top * top);
        }
        out.write(float4(saturate(sun), open / 14., 0, 1 - n.y), at);
    }
    float3 starshipGrad(int3 i, int per, float salt) {
        i = ((i % per) + per) % per;
        float a = hash3(float3(i) + salt), b = hash3(float3(i.yzx) + salt * 1.7 + 11.3);
        float z = a * 2 - 1, s = sqrt(max(0., 1 - z * z));
        return float3(cos(b * 6.28318) * s, sin(b * 6.28318) * s, z);
    }
    float starshipPerlin(float3 p, int per, float salt) {
        p *= float(per);
        int3 i = int3(floor(p)); float3 f = fract(p), w = f * f * f * (f * (f * 6 - 15) + 10);
        float v[8];
        for (int k = 0; k < 8; k++) { int3 o = int3(k & 1, (k >> 1) & 1, k >> 2); v[k] = dot(starshipGrad(i + o, per, salt), f - float3(o)); }
        return mix(mix(mix(v[0], v[1], w.x), mix(v[2], v[3], w.x), w.y), mix(mix(v[4], v[5], w.x), mix(v[6], v[7], w.x), w.y), w.z);
    }
    float starshipCrater(float3 p, int per, float salt) {
        p *= float(per);
        int3 i = int3(floor(p)); float h = 0;
        for (int x = -1; x < 2; x++) for (int y = -1; y < 2; y++) for (int z = -1; z < 2; z++) {
            int3 c = i + int3(x, y, z), m = ((c % per) + per) % per;
            float3 r = float3(hash3(float3(m) + salt), hash3(float3(m) + salt + 5.1), hash3(float3(m) + salt + 9.7));
            float d = length(p - float3(c) - .25 - .5 * r) / (.22 + .45 * r.x * r.x);
            if (d < 1.7) h += (d < 1 ? (d * d - 1) * .8 : 0.) + .45 * exp(-(d - 1) * (d - 1) * 28.);
        }
        return h;
    }
    kernel void starshipNoise(texture3d<float, access::write> out [[texture(0)]], uint3 at [[thread_position_in_grid]]) {
        float3 p = (float3(at) + .5) / 96.;
        float a = 0, b = 0, c = 0, g = .5;
        int per = 4;
        for (int i = 0; i < 4; i++) {
            a += g * starshipPerlin(p, per, 3. + float(i));
            b += g * starshipPerlin(p, per, 23. + float(i));
            float r = 1 - abs(starshipPerlin(p, per, 43. + float(i))) * 1.9;
            c += g * r * r; g *= .5; per *= 2;
        }
        float k = starshipCrater(p, 5, 1.) + .5 * starshipCrater(p, 11, 31.);
        out.write(float4(.5 + a * .95, .5 + b * .95, c, .5 + k * .4), at);
    }

    float starshipGas(texture3d<float> t, float3 p, int kind, float seed, bool fine) {
        float3 q = starshipTilt(p) * .33 + float3(seed * 3.7, seed * 1.3, seed * 2.1);
        float4 w = starshipN(t, q * .55, 0) - .5;
        float4 a = starshipN(t, q + w.xyx * .42, 0);
        float where = starshipN(t, q * .27 + .31, 1.).g;
        float d = a.r * 1.25 + (where - .5) * 1.9 + (a.b - .55) * .42;
        if (fine) { float4 b = starshipN(t, q * 3.3 + w.yxy * .8 + a.r * .22, 0); d += (b.r - .5) * .50 + (b.b - .55) * .24; }
        // More of it around the hot stars, which came out of it.
        d = .68 + (d - .68) * 1.25;
        float2 c0 = p.xy - starshipLamp(kind, 0, seed).xy, c1 = p.xy - starshipLamp(kind, 3, seed).xy;
        d += (kind == 0 ? .20 : .14) * (exp(-dot(c0, c0) * .55) + .6 * exp(-dot(c1, c1) * .9));
        float thr = kind == 4 ? .645 : kind == 0 ? .625 : kind == 5 ? .70 : kind == 3 ? .84 : kind == 9 ? .68 : kind == 7 || kind == 8 ? .73 : .78;
        return min(max(0., d - thr), .55);
    }
    // Marches through the clouds once. Far: rgb is light, a is how much of the stars behind is seen. Near: rgb light, a how much it covers.
    kernel void starshipPaint(texture2d<float, access::write> out [[texture(0)]], texture3d<float> t [[texture(1)]], constant float4 &info [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        uint2 at = id + uint2(0, uint(info.w));
        int kind = int(info.x + .5); float seed = info.y; bool isNear = info.z > .5;
        float2 size = float2(out.get_width(), out.get_height());
        float2 p = (float2(at) + .5) / size - .5; p.y = -p.y; p *= float2(8.6, 3.0);
        // Rose from hydrogen, teal from oxygen, blue from dust that only reflects.
        float3 low = float3(.60, .075, .10), mid = float3(.98, .30, .24), hot = float3(.13, .74, .80), dust = float3(.14, .28, .70);
        if (kind == 1) { low = float3(.40, .07, .03); mid = float3(.85, .24, .09); hot = float3(1., .55, .26); dust = float3(.38, .13, .07); }
        if (kind == 2) { low = float3(.05, .12, .34); mid = float3(.12, .32, .70); hot = float3(.40, .74, .95); dust = float3(.13, .25, .62); }
        if (kind == 3) { low = float3(.08, .17, .24); mid = float3(.14, .46, .46); hot = float3(.55, .82, .72); dust = float3(.20, .22, .46); }
        if (kind == 7) { low = float3(.07, .05, .20); mid = float3(.14, .17, .50); hot = float3(.45, .55, .95); dust = float3(.10, .14, .42); }
        if (kind == 8) { low = float3(.03, .16, .13); mid = float3(.08, .40, .30); hot = float3(.45, .88, .62); dust = float3(.07, .25, .24); }
        if (kind == 9) { low = float3(.24, .05, .40); mid = float3(.58, .15, .68); hot = float3(.92, .52, .88); dust = float3(.20, .12, .52); }
        if (kind == 10) { low = float3(.25, .07, .22); mid = float3(.62, .24, .42); hot = float3(.95, .65, .70); dust = float3(.16, .20, .50); }
        if (kind == 5) { low = float3(.36, .10, .26); mid = float3(.86, .44, .16); hot = float3(1., .80, .46); dust = float3(.32, .15, .42); }
        int steps = isNear ? 30 : 60;
        float from = isNear ? .10 : .75, to = isNear ? .75 : 2.3, dz = (to - from) / float(steps);
        float jitter = hash2(float2(at) + seed * 7.);
        float3 light = 0; float through = 1;
        for (int i = 0; i < steps && through > .02; i++) {
            float z = from + (float(i) + jitter) * dz;
            float3 q = float3(p * (.75 + z * .25), z);
            float d = starshipGas(t, q, kind, seed, true);
            float open = 0; float3 lit = 0; float ion = 0;
            for (int k = 0; k < 4; k++) {
                float4 lamp = starshipLamp(kind, k, seed);
                float3 to3 = lamp.xyz - q; float r2 = dot(to3, to3), r = sqrt(r2);
                open = max(open, smoothstep(.46 * lamp.w, .10, r + (starshipN(t, q * .9, 0).g - .5) * .5));
                float power = lamp.w * (kind == 0 ? .26 : .13) / (r2 + .05);
                if (power > .02 && d > 0) {
                    float block = 0;
                    for (int s = 1; s <= 4; s++) block += starshipGas(t, q + to3 / r * float(s) * .055 * (1. + float(s) * .5), kind, seed, s < 2);
                    float seen = .12 + .88 * exp(-block * 1.5);
                    ion += power * seen;
                    lit += dust * power * seen * (.3 + .7 * exp(-r * 1.2));
                }
            }
            d *= 1 - open * .72;
            if (d <= 0) continue;
            float3 gas = mix(low, mid, smoothstep(.05, .55, ion)); gas = mix(gas, hot, smoothstep(.40, 1.5, ion));
            float3 glow = gas * (ion * 1.35 + .004) + lit * .5;
            float a = 1 - exp(-d * dz * (isNear ? 21. : 11.));
            // Dense parts take light away more than they give it.
            light += through * a * glow * mix(1.5, .30, smoothstep(.10, .55, d));
            through *= 1 - a;
        }
        if (isNear) light *= .75;
        else for (int k = 0; k < 4; k++) {
            float4 lamp = starshipLamp(kind, k, seed); float r = length((p * (.75 + lamp.z * .25)) - lamp.xy);
            light += mix(hot, float3(.7, .82, 1), .5) * lamp.w * (.010 / (r * r + .02)) * .55;
        }
        out.write(float4(light, isNear ? 1 - through : through), at);
    }
    """

    static let scene = """
    // Light to what a screen shows. What is very bright stays above 1, for the glow.
    float3 starshipFilm(float3 c) {
        c = max(c, 0.); c = c * c / (c + .012);
        float l = max(c.r, max(c.g, c.b)), grey = dot(c, float3(.3, .59, .11));
        c = max(mix(float3(grey), c, 1.28), 0.);
        float3 x = pow(1 - exp(-c * 1.45), float3(1 / 2.1));
        return x + max(c - 1.6, 0.) / (1 + l * .35) * .35;
    }
    // Everything is measured in p: 1 is as high as a screen, a little less when there is only one. The middle of all screens is 0.
    float starshipK(constant World &u) { return 1080. * clamp(u.all.z / 3888., .5, 2.); }
    float2 starshipP(float2 g, constant World &u) { return (g - u.all.xy - u.all.zw * .5) / starshipK(u); }
    // A camera like a cylinder: things at the far ends keep their shape.
    float3 starshipRay(float2 p) { float a = p.x / 2.6; return normalize(float3(sin(a), p.y / 2.6, cos(a))); }
    float3 starshipSpot(float2 p, float far) { return starshipRay(p) * far; }

    struct starshipBall { float3 c; float r; int kind; float seed; float3 axis; float2 ring; float3 air; float spin; };
    struct starshipPlace { int n; starshipBall b[4]; float3 L; float3 sun; float4 disc; float belt; };
    // kind: 0 warm gas, 1 blue gas, 2 oceans, 3 rock, 4 molten, 5 ice. The farthest first.
    starshipBall starshipMake(float2 p, float far, float size, int kind, float seed, float3 axis, float2 ring, float spin) {
        starshipBall b; b.c = starshipSpot(p, far); b.r = size / 2.6 * far; b.kind = kind; b.seed = seed; b.axis = normalize(axis); b.ring = ring; b.spin = spin;
        b.air = kind == 0 ? float3(1., .78, .52) * .55 : kind == 1 ? float3(.30, .62, 1.) * .9 : kind == 2 ? float3(.24, .52, 1.) * 1.25 : kind == 4 ? float3(1., .34, .12) * .5 : kind == 5 ? float3(.45, .70, 1.) * .35 : float3(0);
        return b;
    }
    starshipPlace starshipSystem(int kind, float seed, float turnNow) {
        starshipPlace s; s.disc = float4(0); s.belt = 0; s.sun = float3(1., .95, .88) * 2.5; s.n = 0;
        float flip = kind > 0 && hash1(seed * 17. + 3.) > .5 ? -1. : 1.;
        float2 f = float2(flip, 1); float3 f3 = float3(flip, 1, 1);
        float h = hash1(seed * 31.);
        if (kind == 0) {
            s.L = normalize(float3(.84, .34, -.20));
            s.b[0] = starshipMake(float2(2.62, .46), 30, .13, 2, .23, float3(.2, 1, .1), 0, turnNow * 3.);
            s.b[1] = starshipMake(float2(-1.02, .33), 14, .74, 0, .37, float3(.30, .90, -.34), float2(1.30, 2.30), turnNow * 6.);
            s.b[2] = starshipMake(float2(.93, -.30), 9, .105, 3, .61, float3(-.2, 1, 0), 0, turnNow * 2.);
            s.b[3] = starshipMake(float2(-.12, .10), 8.5, .032, 5, .77, float3(.1, 1, 0), 0, turnNow * 4.);
            s.n = 4;
        } else if (kind == 1) {
            float2 at = float2(1.75, .34) * f; s.disc = float4(at, .30, 3.1); s.sun = starshipHeat(3.4) * 3.2;
            s.L = normalize(starshipSpot(at, 60) - starshipSpot(float2(-.8, 0) * f, 16));
            s.b[0] = starshipMake(float2(.85, -.55) * f, 26, .055, 3, h, float3(0, 1, 0), 0, turnNow * 2.);
            s.b[1] = starshipMake(float2(-.85, .02) * f, 14, .80, 4, seed, float3(.25, 1, -.1) * f3, 0, turnNow * 4.);
            s.b[2] = starshipMake(float2(-2.35, .55) * f, 9, .10, 3, h + .3, float3(0, 1, .2), 0, turnNow * 2.);
            s.n = 3; s.belt = .25;
        } else if (kind == 2) {
            s.L = normalize(float3(-.80, .30, .42) * f3); s.sun = float3(.85, .93, 1.) * 3.4;
            s.b[0] = starshipMake(float2(-2.2, .50) * f, 26, .085, 5, h, float3(0, 1, 0), 0, turnNow * 2.);
            s.b[1] = starshipMake(float2(.75, .16) * f, 15, .64, 1, seed, float3(.86, .36, -.36) * f3, float2(1.55, 2.25), turnNow * 6.);
            s.b[2] = starshipMake(float2(-.75, -.22) * f, 9, .06, 3, h + .2, float3(0, 1, 0), 0, turnNow * 2.);
            s.n = 3; s.belt = 1;
        } else if (kind == 3) {
            s.L = normalize(float3(.62, .46, .30) * f3); s.sun = float3(1., .93, .84) * 3.0;
            s.b[0] = starshipMake(float2(1.9, .62) * f, 34, .12, 3, h, float3(0, 1, 0), 0, turnNow * 2.);
            s.b[1] = starshipMake(float2(-.35, -2.6) * f, 42, 2.02, 2, seed, float3(.95, .28, .30) * f3, 0, turnNow * 1.5);
            s.b[2] = starshipMake(float2(-2.0, .48) * f, 10, .05, 5, h + .5, float3(0, 1, 0), 0, turnNow * 2.);
            s.n = 3;
        } else if (kind == 4) {
            s.L = normalize(float3(-.50, .35, .20) * float3(1)); s.sun = float3(.72, .86, 1.) * 2.6;
            s.b[0] = starshipMake(float2(1.25, .44), 24, .25, 0, seed, float3(-.35, .9, -.25), float2(1.35, 2.0), turnNow * 6.);
            s.b[1] = starshipMake(float2(-1.95, -.42), 11, .17, 5, h, float3(.2, 1, 0), 0, turnNow * 3.);
            s.n = 2; s.belt = .45;
        } else if (kind == 10) {
            s.L = normalize(float3(-.30, .28, -.92)); s.sun = float3(1., .78, .60) * 3.0;
            s.b[0] = starshipMake(float2(-1.12, .43), 30, .17, 0, .71, float3(.42, .85, -.22), float2(1.35, 2.2), turnNow * 6.);
            s.b[1] = starshipMake(float2(1.50, .45), 26, .03, 5, .3, float3(0, 1, 0), 0, turnNow * 2.); s.n = 2;
        } else if (kind == 8) {
            s.L = normalize(float3(.72, .42, -.30)); s.sun = float3(.86, 1., .90) * 2.9;
            s.b[0] = starshipMake(float2(-1.95, .62), 60, 1.15, 1, .93, float3(.10, 1, -.05), 0, turnNow * 6.);
            s.b[1] = starshipMake(float2(1.55, .74), 40, .07, 5, .3, float3(0, 1, 0), 0, turnNow * 2.); s.n = 2;
        } else if (kind == 7 || kind == 9) {
            s.L = float3(0, 0, -1);
        } else {
            float2 at = float2(-1.45, .52) * f; s.disc = float4(at, .085, 5.4); s.sun = float3(1., .84, .62) * 3.0;
            s.L = normalize(starshipSpot(at, 60) - starshipSpot(float2(1.2, .1) * f, 17));
            s.b[0] = starshipMake(float2(-2.7, -.2) * f, 30, .10, 1, h, float3(.3, 1, 0), 0, turnNow * 4.);
            s.b[1] = starshipMake(float2(1.25, .08) * f, 14, .88, 0, seed, float3(-.22, .95, -.22) * f3, float2(1.4, 1.85), turnNow * 6.);
            s.b[2] = starshipMake(float2(.05, .02) * f, 10, .075, 4, h, float3(0, 1, 0), 0, turnNow * 2.);
            s.n = 3; s.belt = .7;
        }
        return s;
    }

    // How high the ground is.
    float starshipGround(texture3d<float> t, float3 q, float s, int kind, float lod) {
        float4 a = starshipN(t, q * .42 + s * 5.3, lod - 1.2);
        float4 b = starshipN(t, q * 1.45 + s * 3.1 + a.g * .25, lod + .5);
        float4 c = starshipN(t, q * 5.2 + s, lod + 2.4);
        if (kind == 3) return a.r * .8 + b.r * .22 + (b.a - .5) * .62 + (c.a - .5) * .20 + c.r * .10 + (a.a - .5) * .5;
        if (kind == 4) return a.r * .55 + b.b * .42 + c.b * .13;
        if (kind == 5) return a.r * .3 + smoothstep(.62, .95, b.b) * -.30 + c.r * .10 + (b.a - .5) * .15;
        return a.r * .72 + b.r * .22 + c.r * .11;
    }
    // The light that leaves a planet. n: where, V: to the eye, L: to its star. foot: how much of it a pixel covers. life: lights at night, burn: molten cracks.
    float3 starshipSkin(texture3d<float> t, float3 n, float3 V, float3 L, float3 sun, float3 axis, float spin, int kind, float seed, float3 air, float foot, float life, float burn, float time, float shade) {
        float3 ax = normalize(cross(axis, float3(.31, .12, .94))), az = cross(ax, axis);
        float2x2 m = turn(spin);
        float3 q = float3(dot(n, ax), dot(n, axis), dot(n, az)), l = float3(dot(L, ax), dot(L, axis), dot(L, az));
        q.xz = m * q.xz; l.xz = m * l.xz;
        float lod = log2(max(96. * foot, 1e-4)), mu = dot(n, L), nv = saturate(dot(n, V));
        float3 tang = l - q * mu; tang /= max(length(tang), .05);
        float3 ground = 0, glow = 0; float spec = 0, relief = 0, clouds = 0;
        if (kind <= 1) {
            // Bands that shear, with storms that turn in them.
            float swirl = 0; float3 w3 = q;
            for (int i = 0; i < 3; i++) {
                float a = seed * 40. + float(i) * 2.4, y = -.36 + .33 * float(i) + .1 * sin(a * 3.);
                float3 c = float3(cos(a) * sqrt(1 - y * y), y, sin(a) * sqrt(1 - y * y));
                float3 e = q - c; float d = length(e * float3(1, 1.9, 1)) / (i == 0 ? .25 : .13), g = exp(-d * d);
                float k = g * 5.5; e -= dot(e, c) * c; w3 += (cross(c, e) * sin(k) + e * (cos(k) - 1)) * smoothstep(1.9, .4, d); swirl = max(swirl, g);
            }
            float4 a = starshipN(t, w3 * .52 + seed * 3.7, lod - .9);
            float4 b = starshipN(t, float3(w3.x, w3.y * 5.5, w3.z) * .7 + a.xyx * float3(.25, .5, .25) + seed, lod + .5);
            float4 c = starshipN(t, float3(w3.x, w3.y * 4.5, w3.z) * 2.3 + b.xyx * float3(.34, .7, .34), lod + 1.9);
            float y = w3.y + (a.r - .5) * .07 + (b.r - .5) * .065 + (c.r - .5) * .022;
            float4 r1 = starshipN(t, float3(.13, y * .95 + .3, seed * 2.), lod - .2), r2 = starshipN(t, float3(.71, y * 3.1, seed * 3.), lod + 1.6);
            float4 e4 = starshipN(t, starshipTilt(float3(w3.x, w3.y * 3.5, w3.z)) * 5.6 + c.xyx * .5, lod + 3.2);
            float bands = saturate((r1.r - .5) * 3.6 + .5 + (r2.r - .5) * .5), fine = r2.g;
            float3 one, two, three, pole;
            if (kind == 0) { one = float3(.58, .36, .19); two = float3(.90, .74, .52); three = float3(.95, .89, .76); pole = float3(.40, .37, .36); }
            else { one = float3(.03, .13, .36); two = float3(.09, .34, .58); three = float3(.52, .76, .84); pole = float3(.05, .20, .40); }
            float tint = hash1(seed * 53.);
            if (kind == 0) { one = mix(one, float3(.42, .17, .13), tint * .8); two = mix(two, float3(.80, .56, .44), tint * .6); }
            else { one = mix(one, float3(.10, .10, .34), tint); two = mix(two, float3(.16, .46, .52), tint); }
            ground = mix(one, two, smoothstep(.12, .62, bands + (fine - .5) * .55));
            ground = mix(ground, three, smoothstep(.55, 1.05, bands + (fine - .5) * .8 + (c.b - .55) * .30));
            float4 e5 = starshipN(t, starshipTilt(float3(w3.x, w3.y * 2.6, w3.z)) * 19. + e4.xyx * .6, lod + 4.6);
            ground *= .66 + .60 * smoothstep(.30, .72, b.g * .42 + c.r * .30 + e4.r * .16 + e5.r * .12);
            ground = ground * mix(float3(1), ground / max(max(ground.r, ground.g), ground.b), .22);
            ground = mix(ground, pole, smoothstep(.62, .97, abs(q.y)) * .75);
            ground = mix(ground, three * (.75 + .5 * c.r), swirl * swirl * .5);
            relief = (c.r - starshipN(t, float3(w3.x, w3.y * 4.5, w3.z) * 2.3 + b.xyx * float3(.34, .7, .34) + tang * .02, lod + 1.9).r) * 1.3;
            // Lightning in the night, far down in the clouds.
            float beat = floor(time * 1.7), pick = hash1(beat * .37 + seed * 9.);
            float3 where = normalize(float3(hash1(beat + .1) - .5, (hash1(beat + .2) - .5) * .9, hash1(beat + .3) - .5));
            float near2 = exp(-dot(q - where, q - where) * 90.);
            glow += float3(.55, .68, 1.) * near2 * step(.45, pick) * exp(-fract(time * 1.7) * 7.) * (.6 + .4 * sin(time * 90.)) * smoothstep(.02, -.15, mu) * (.3 + 1.6 * c.b * c.b) * 1.6;
        } else {
            float h = starshipGround(t, q, seed, kind, lod), h2 = starshipGround(t, q + tang * max(.010, foot * 1.2), seed, kind, lod);
            relief = (h - h2);
            float4 d = starshipN(t, q * 2.3 + seed * 7., lod + 1.2);
            if (kind == 2) {
                float land = smoothstep(.535, .550, h), high = smoothstep(.55, .72, h), cold = smoothstep(.70, .86, abs(q.y) + (d.r - .5) * .35);
                float3 soil = mix(float3(.045, .095, .035), float3(.27, .19, .10), smoothstep(.40, .62, d.g + high * .15 - abs(q.y) * .22 + .08));
                soil = mix(soil, float3(.34, .30, .27), high * .7);
                float3 water = mix(float3(.004, .018, .055), float3(.012, .085, .125), smoothstep(.47, .54, h));
                ground = mix(mix(water, soil, land), float3(.72, .78, .84), cold);
                spec = (1 - land) * (1 - cold); relief *= land * 4.2;
                float3 e = q; float sw = starshipN(t, q * .5 + seed, lod - 1.).g; e.xz = turn((sw - .5) * 2.6 * q.y) * e.xz;
                float4 k = starshipN(t, e * .85 + seed * 2.7 + time * .0006, lod - .2), k2 = starshipN(t, e * 3.1 + k.xyx * .45, lod + 1.7);
                float4 k3 = starshipN(t, starshipTilt(e) * 11. + k2.xyx * .35, lod + 3.5), k4 = starshipN(t, starshipTilt(e) * 47. + k3.xyx * .5, lod + 5.5);
                float over2 = k.r * .62 + k2.r * .40 + (k.b - .55) * .22 + (k3.r - .5) * .34 + (k3.b - .55) * .12 + (k4.r - .5) * .16 + (sw - .5) * .5;
                clouds = smoothstep(.555, .80, over2);
                relief += (over2 - starshipN(t, e * 3.1 + k.xyx * .45 + tang * .025, lod + 1.7).r * .40 - over2 + k2.r * .40) * clouds * 3.;
                ground = mix(ground, float3(.80, .84, .88), clouds * .93); spec *= 1 - clouds;
            } else if (kind == 3) {
                ground = mix(float3(.115, .105, .10), float3(.34, .31, .275), smoothstep(.35, .72, h * .8 + (d.g - .5) * .5)); relief *= 5.;
                ground = mix(ground, float3(.24, .15, .10), smoothstep(.45, .7, d.r) * hash1(seed * 7.));
            } else if (kind == 4) {
                ground = mix(float3(.022, .019, .020), float3(.085, .065, .055), smoothstep(.4, .75, h)); relief *= 3.6; burn = max(burn, .8);
            } else {
                float3 tone = mix(float3(.60, .70, .78), float3(.76, .70, .62), hash1(seed * 11.));
                ground = tone * (.62 + .5 * d.r); ground = mix(ground, float3(.34, .20, .13), smoothstep(.70, .98, d.b) * .55); relief *= 3.;
            }
        }
        if (burn > 0) {
            // Cracks that are hot far down, and hotter where many meet.
            float4 c1 = starshipN(t, q * .62 + seed * 4.1, lod - .7), c2 = starshipN(t, q * 1.9 + c1.xyx * .35 + seed, lod + .9), c3 = starshipN(t, q * 6.5 + c2.xyx * .3, lod + 2.7);
            float deep = smoothstep(.70, .93, c1.b) * .85 + smoothstep(.72, .93, c2.b) * .55 + smoothstep(.74, .95, c3.b) * .25 * smoothstep(.45, .7, c1.r);
            deep *= smoothstep(.36, .60, c1.g + (c2.r - .5) * .4) * burn;
            float4 c4 = starshipN(t, starshipTilt(q) * 15. + c3.xyx * .3, lod + 3.9);
            float sea = smoothstep(.56, .74, c1.g + (c2.g - .5) * .45 + (c3.r - .5) * .22) * burn;
            // A skin of cooling plates on the seas, with fire between them.
            float plates = smoothstep(.60, .95, c3.b * .7 + c4.b * .3);
            float hot = saturate(deep * (.55 + .7 * c4.b) + sea * (.05 + .75 * plates + .35 * smoothstep(.6, .9, c2.b))) * (.85 + .15 * sin(time * .7 + c2.r * 20.));
            ground *= 1 - .75 * burn * smoothstep(.2, .7, c1.g);
            glow += (float3(1.9, .30, .035) * hot + float3(1.6, 1.0, .35) * pow(hot, 5.) * 1.4);
        }
        float day = smoothstep(-.10, .22, mu) * max(mu + .10 * step(.01, air.b), 0.) / 1.05;
        day *= clamp(1 + relief * smoothstep(1., .3, mu) * 2.4, .15, 2.2);
        // Low light goes a long way through the air, and loses its blue.
        float hasAir = step(.01, air.r + air.b);
        float3 low = exp(-float3(.03, .08, .17) * hasAir / (max(mu, 0.) + .09));
        float3 c = ground * sun * low * day * shade * .38;
        if (spec > 0) { float3 hv = normalize(L + V); c += sun * low * (pow(saturate(dot(n, hv)), 90.) * .40 + pow(saturate(dot(n, hv)), 14.) * .07) * spec * shade * smoothstep(0., .1, mu); }
        float rim = 1 - nv;
        c += air * sun * low * (.018 + .42 * pow(rim, 3.6)) * smoothstep(-.22, .35, mu) * mix(shade, 1., .3) * .55;
        c *= mix(1., .55, pow(rim, 4.) * (1 - hasAir));
        if (life > 0) {
            float4 e = starshipN(t, q * 1.3 + seed * 1.9, lod + .4), f = starshipN(t, q * 6.1 + seed, lod + 2.6), g = starshipN(t, q * 17. + e.xyx * .1, lod + 4.1);
            float town = smoothstep(.50, .68, e.r + (f.g - .5) * .35);
            float net = smoothstep(.62, .92, f.b) * .75 + smoothstep(.56, .9, g.b) * .8 + smoothstep(.6, .72, g.r) * .8;
            glow += float3(1., .60, .24) * town * net * life * smoothstep(.10, -.12, mu) * (1 - clouds * .7) * 1.7 * (.6 + .4 * nv);
        }
        return c + glow;
    }
    // The fine bands of a ring, from its inner edge 0 to its outer edge 1: how dense, and its tone.
    float2 starshipBand(texture3d<float> t, float x, float foot, float seed) {
        if (x < 0 || x > 1) return 0;
        float lod = log2(max(96. * foot, 1e-4));
        float4 a = starshipN(t, float3(x * .55 + seed, .37, .11), lod - .8), b = starshipN(t, float3(x * 2.9, .77, seed), lod + 1.6), c = starshipN(t, float3(x * 13., .21, seed * 2.), lod + 3.7);
        float4 g = starshipN(t, float3(x * 47., .63, seed * 3.), lod + 5.5);
        float d = smoothstep(.16, .72, a.r + (b.r - .5) * .85 + (c.r - .5) * .55 + (g.r - .5) * .42 + .08);
        d *= smoothstep(0., .10, x) * smoothstep(1., .965, x);
        d *= 1 - .96 * smoothstep(.030, .016, abs(x - .665)) - .8 * smoothstep(.008, .003, abs(x - .905));
        d *= mix(.38, 1., smoothstep(.20, .26, x + (a.g - .5) * .05));
        return float2(saturate(d) * .96, saturate(.5 + (a.g - .5) * 1.6 + (b.g - .5) * .9 + (g.g - .5) * .7));
    }
    // One planet with its air and ring over what is behind it.
    float3 starshipOver(float3 back, texture3d<float> t, starshipBall b, float3 ro, float3 rd, float px, float3 L, float3 sun, float time) {
        float3 oc = b.c - ro; float tc = dot(oc, rd), b2 = dot(oc, oc) - tc * tc, far = b.r * max(b.ring.y, 1.22);
        if (tc < 0 || b2 > far * far) return back;
        float d = sqrt(max(b2, 0.)), foot = tc * px, edge = saturate((b.r - d) / foot + .5);
        float3 ring = 0; float cover = 0, tr = -1;
        if (b.ring.y > 0) {
            float down = dot(rd, b.axis); tr = dot(oc, b.axis) / (abs(down) < 1e-4 ? 1e-4 : down);
            float3 h = (rd * tr - oc) / b.r; float wide = b.ring.y - b.ring.x;
            float slant = mix(1., 1 / max(abs(down), .08), saturate(abs(dot(normalize(h), normalize(rd - b.axis * down + 1e-5)))));
            float2 k = starshipBand(t, (length(h) - b.ring.x) / wide, foot / b.r / wide * slant, b.seed);
            if (k.x > 0 && tr > 0) {
                float along = dot(h, L), side = sqrt(max(dot(h, h) - along * along, 0.));
                float lit = along < 0 ? smoothstep(.985, 1.02 + .03 * abs(along), side) : 1.;
                bool same = dot(b.axis, L) * -down > 0;
                float toward = pow(saturate(dot(rd, L)), 5.);
                float bright = (same ? .52 + .35 * k.x : 1.05 * (1 - k.x) + .10) + toward * 2.6 * (1.1 - k.x);
                float3 tone = b.kind == 1 ? mix(float3(.30, .36, .44), float3(.62, .70, .78), k.y) : mix(float3(.50, .39, .28), float3(.86, .79, .68), k.y);
                cover = k.x * saturate(.45 + .55 / max(abs(down) * 2.2, .5));
                ring = tone * sun * bright * .19 * (lit * .985 + .015);
            }
        }
        float3 c = back;
        if (cover > 0 && tr > tc) c = mix(c, ring, cover);
        float3 near3 = normalize(rd * tc - oc);
        if (edge < 1 && b.air.r + b.air.b > .01) {
            float h = max(d - b.r, 0.) / b.r, face = smoothstep(-.40, .45, dot(near3, L)), against = 1 + 5. * pow(saturate(dot(rd, L)), 6.);
            float thin = exp(-h / .0065) * .55 + exp(-h / .024) * .13;
            c += mix(b.air, b.air * float3(1.2, .72, .45), smoothstep(.35, -.2, dot(near3, L)) * .6) * sun * thin * face * against * .42;
        }
        if (edge > 0) {
            float ts = tc - sqrt(max(b.r * b.r - b2, 0.)); float3 s = (rd * ts - oc) / b.r, n = normalize(s);
            float shade = 1;
            if (b.ring.y > 0) {
                float up = dot(L, b.axis), go = -dot(n, b.axis) / (abs(up) < 1e-4 ? 1e-4 : up);
                if (go > 0) shade = 1 - .90 * starshipBand(t, (length(n + L * go) - b.ring.x) / (b.ring.y - b.ring.x), .004, b.seed).x;
            }
            float3 skin = starshipSkin(t, n, -rd, L, sun, b.axis, b.spin, b.kind, b.seed, b.air, foot / b.r, 0., 0., time, shade);
            if (b.ring.y > 0) skin += float3(.9, .8, .65) * .010 * smoothstep(.2, -.5, dot(n, L)) * pow(abs(n.y), 1.5) * starshipN(t, n * .8, 2).r;
            c = mix(c, skin, edge);
        }
        if (cover > 0 && tr <= tc) c = mix(c, ring, cover);
        return c;
    }
    // Sharp stars, most of them faint. px: the size of a pixel in p.
    float3 starshipStars(float2 p, float px, float many) {
        float3 c = 0;
        for (int i = 0; i < 3; i++) {
            float size = i == 0 ? .021 : i == 1 ? .052 : .16;
            float2 g = p / size + float(i) * 17.3, id = floor(g); float2 h = hash22(id + float(i) * 57.), at = (fract(g) - .2 - .6 * h) * size;
            float k = hash2(id + 91.7 + float(i) * 13.);
            if (k > many) continue;
            float m = hash2(id + 11.3), light = (.16 + 3.2 * pow(m, 8.)) * (i == 0 ? .55 : i == 1 ? 1. : 2.4), wide = px * (.62 + .5 * light * .4);
            float heat = hash2(id + 33.1);
            c += starshipHeat(2.9 + 9. * heat * heat + 12. * pow(heat, 12.)) * light * exp(-dot(at, at) / (wide * wide));
        }
        return c;
    }
    // Colors by the angle from the way we go, when nearly as fast as light.
    float3 starshipBow(float r) {
        float3 c = mix(float3(.80, .74, 1.35), float3(.24, .42, 1.5), smoothstep(.02, .32, r));
        c = mix(c, float3(.42, 1.0, 1.25), smoothstep(.30, .85, r));
        c = mix(c, float3(1.25, .82, .34), smoothstep(.8, 1.7, r));
        return mix(c, float3(.95, .16, .05), smoothstep(1.6, 3.3, r));
    }
    struct starshipJump { float spool, since, tunnel, flash, after; };
    // `to`: seconds until we arrive, `after`: since then.
    starshipJump starshipWhen(float to, float after) {
        starshipJump j;
        j.spool = to < 5.2 ? saturate((5.2 - to) / 3.) : 0.;
        j.since = to < 2.2 ? 2.2 - to : -1.;
        j.tunnel = j.since >= 0 ? smoothstep(0., .22, j.since) : after < 1 ? exp(-after * 7.) : 0.;
        j.flash = (j.since >= 0 ? .75 * exp(-j.since * 9.) : 0.) + (after < 3 ? .75 * exp(-after * 13.) : 0.) + smoothstep(.16, 0., to) * .75;
        j.after = after;
        return j;
    }
    // Hot gas that is torn past us, marched through a bent tube.
    float3 starshipTube(texture3d<float> t, float2 d, float time, float2 pixel) {
        float3 c = 0; float r0 = length(d), jitter = hash2(pixel);
        for (int i = 0; i < 22; i++) {
            float z = .20 * pow(1.23, float(i) + jitter);
            float2 q = d * z / 1.05 - float2(sin(z * .5 + time * 2.1) - sin(time * 2.1), cos(z * .43 + time * 1.7) - cos(time * 1.7)) * .045 * z;
            float r = length(q), shell = exp(-pow((r - 1.02) / .26, 2.)) + .6 * exp(-pow((r - .52) / .15, 2.));
            if (shell < .01) continue;
            float2 a = q / r; float go = z * .16 + time * 1.9;
            float4 n = starshipN(t, float3(a * .42, go * .16), 0), m = starshipN(t, float3(a * 1.55 + n.r * .2, go * .22), .5);
            float4 k = starshipN(t, float3(a * 4.3 + m.r * .3, go * .3), 1.);
            float strands = pow(smoothstep(.45, .95, m.b * .5 + n.b * .35 + (k.b - .5) * .55), 2.6), veil = smoothstep(.45, .8, n.r);
            c += (strands * 3.4 + veil * .07) * shell * (.14 + .014 * float(i)) * mix(starshipBow(r0), starshipBow(r0 + .7), n.g);
        }
        return c + starshipBow(r0 * .6) * (.36 / (1 + r0 * r0 * 40.) + .022 * exp(-r0 * 1.1));
    }
    // A comet that crosses now and then: its dust bends, its gas points away from the star.
    float3 starshipComet(texture3d<float> t, float2 p, float time, float seed, float3 L) {
        float turnNow = floor(time / 144.), x = fract(time / 144.) * 144. - 88.;
        if (x < 0 || x > 40) return 0;
        float2 h = hash22(float2(turnNow, seed * 71.));
        float2 at = mix(float2(-3.6, .75 - h.x * .5), float2(3.6, -.35 + h.y * 1.0), x / 40.); if (h.x > .5) at.x = -at.x;
        float2 away = normalize(-L.xy + float2(.001)), e = p - at; float along = dot(e, away), side = dot(e, float2(-away.y, away.x));
        float fade = smoothstep(0., 5., x) * smoothstep(40., 34., x);
        float3 c = float3(.8, .95, 1.) * (.00010 / (dot(e, e) + .00004) + .10 * exp(-length(e) * 22.));
        if (along > 0) {
            float n = starshipN(t, float3(along * .5 - time * .02, side * 5., .3), 0).r;
            c += float3(.22, .50, 1.) * exp(-pow(side / (.006 + along * .035), 2.)) * exp(-along * 2.6) * (.3 + n) * .55;
            float bend = side - along * along * .42; c += float3(1., .78, .52) * exp(-pow(bend / (.008 + along * .13), 2.)) * exp(-along * 3.4) * (.5 + .5 * n) * .32;
        }
        return c * fade;
    }
    // All of space for one pixel. ro: where the ship is.
    float3 starshipSpace(float2 p, float px, texture3d<float> t, texture2d<float> far, texture2d<float> near, int kind, float seed, float3 ro, float time, float z, float2 V, float spool, float shine, bool isRich) {
        float2 d = p - V; float r = length(d), pull = 1 + 2.6 * pow(spool, 3.);
        float2 s = V + d * pull;
        float ahead = max(ro.z, -14.);
        float2 sf = s * (1 - ahead * .010) + ro.xy * .05, sn = s * (1 - ahead * .030) + ro.xy * .12;
        float4 a = far.sample(smooth, float2(sf.x / 8.6 + .5, .5 - sf.y / 3.0)), b = near.sample(smooth, float2(sn.x / 8.6 + .5, .5 - sn.y / 3.0));
        // Finer than the sheet is.
        float3 tilt = starshipTilt(float3(sf, seed));
        float fine = .5 + (starshipN(t, tilt * 2.3, log2(96. * 2.3 * px * pull)).r - .5) * .8 + (isRich ? (starshipN(t, tilt * 7.1, log2(96. * 7.1 * px * pull)).r - .5) * .7 : 0.);
        a.rgb *= .5 + fine; a = mix(float4(0, 0, 0, 1), a, shine); b = b * shine;
        float3 c = starshipStars(sf, px * pull, .8) * a.a + a.rgb;
        if (shine > 0) for (int i = 0; i < 4; i++) {
            float4 lamp = starshipLamp(kind, i, seed); float2 e = sf - lamp.xy / (.75 + lamp.z * .25); float l = dot(e, e);
            c += float3(.70, .84, 1.) * lamp.w * shine * (exp(-l / (px * px * 9.)) * 7. + .000016 / (l + .00002));
        }
        c = c * (1 - b.a * .92) + b.rgb;
        if (spool > 0) { float3 bow = starshipBow(r * 1.2); c *= mix(float3(1), bow * (1.7 / (1 + r * r * .7 * spool)), spool * .9); }
        return c;
    }
    float3 starshipWorlds(float3 c, float2 p, float px, texture3d<float> t, starshipPlace s, float3 ro, float time) {
        float3 rd = starshipRay(p);
        if (s.disc.z > 0) {
            float3 at = starshipSpot(s.disc.xy, 60) - ro; float d = length(normalize(at) - rd) * 2.6, r = s.disc.z, x = d / r; float3 heat = starshipHeat(s.disc.w);
            float2 e = (p - s.disc.xy);
            float ray = starshipN(t, float3(normalize(e + 1e-5) * .35, time * .002), 0).b;
            c += heat * heat * (.40 * exp(-max(x - 1, 0.) * 5.) * (.3 + ray * 1.4) + .10 / (1 + x * x * 1.2)) * (r > .2 ? .6 : 1.3);
            if (x < 1.02) {
                float mu = sqrt(max(1 - x * x, 0.)); float3 n = float3(e / r, mu);
                float4 g = starshipN(t, n * 2.4 + float3(0, 0, time * .0012), 0), k = starshipN(t, n * .55 + 3., 0);
                float3 face = heat * heat * (1.05 + 1.5 * (g.r - .5) + 1.0 * (starshipN(t, starshipTilt(n) * 8. + k.xyx, 0).b - .55)) * mix(float3(.50, .30, .18), float3(1), pow(mu, .55)) * (1 - .72 * smoothstep(.61, .74, k.r));
                c = mix(c, face, smoothstep(1.02, .99, x));
            }
            // A second, small and white one goes around.
            if (r < .2) { float2 o = e - float2(.27, -.10); float l = dot(o, o); c += float3(.75, .86, 1.) * (5. * exp(-l / .00022) + .0016 / (l + .0009)); }
        }
        for (int i = 0; i < s.n; i++) c = starshipOver(c, t, s.b[i], ro, rd, px / 2.6, s.L, s.sun, time);
        return c;
    }
    // Where the ship is in its own sky. Everything here comes around within two hours.
    float3 starshipDrift(float z) { float a = z * 6.28318 / 7200.; return float3(.75 * sin(a * 6.), .22 * sin(a * 8. + 1.), .6 * sin(a * 4.)); }
    // The first moments after a jump: far away, too close, and back.
    float3 starshipFall(float after, float2 V) { return after > 6 ? float3(0) : starshipRay(V) * (-260. * exp(-after * 6.5) + 1.5 * exp(-after * 2.1) * sin(after * 5.2) * smoothstep(0., .5, after)); }
    float3 starshipCalm(float3 c) { float l = dot(c, float3(.3, .59, .11)); return mix(float3(l), c, .82) * .31; }

    """

    static let places = """
    fragment float4 starshipBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture3d<float> t [[texture(0)]], texture2d<float> far [[texture(1)]], texture2d<float> near [[texture(2)]]) {
        float2 p = starshipP(globalPoint(in, u), u); float px = 1 / starshipK(u);
        float3 ro = starshipDrift(u.time.z), c = starshipSpace(p, px, t, far, near, 0, .37, ro, u.time.z, u.time.z, 0, 0, u.more.x, false);
        c = starshipWorlds(c, p, px, t, starshipSystem(0, .37, u.time.z * 6.28318 / 7200.), ro, 1000.);
        return float4(starshipCalm(starshipFilm(c)), 1);
    }

    // A planet by itself, without depth. d: from its middle, in its radius. Covers with alpha.
    float4 starshipGlobe(float2 d, float px, texture3d<float> t, float3 L, float seed, float life, float burn, float ringed, float time) {
        float r = length(d);
        if (r > (ringed > 0 ? 1.75 : 1.4)) return 0;
        float pick = fract(seed * 13.7); int kind = pick < .22 ? 0 : pick < .42 ? 1 : pick < .72 ? 2 : pick < .86 ? 3 : 5;
        float3 air = kind == 0 ? float3(1., .78, .52) * .55 : kind == 1 ? float3(.30, .62, 1.) * .9 : kind == 2 ? float3(.24, .52, 1.) * 1.25 : float3(.40, .62, .9) * .4;
        if (burn > 0) air = float3(1., .30, .10) * .7;
        float3 axis = normalize(float3(.42 * (fract(seed * 5.1) - .5) + .18, .93, -.30)), sun = float3(1., .95, .88) * 3.6;
        float4 c = 0;
        // The ring: where the line of sight meets its plane.
        float4 ring = 0; float h = 0;
        if (ringed > 0) {
            h = -(d.x * axis.x + d.y * axis.y) / axis.z; float3 q = float3(d, h); float l = length(q);
            float2 k = starshipBand(t, (l - 1.24) / .48, px / .48 * 4., seed);
            float along = dot(q, L), side = sqrt(max(l * l - along * along, 0.)), lit = along < 0 ? smoothstep(.97, 1.03, side) : 1.;
            float ang = atan2(q.z, q.x) / 6.28318 + .5, on = smoothstep(ringed + .02, ringed - .02, ang);
            ring = float4(mix(float3(.80, .60, .34), float3(1., .90, .70), k.y) * .72 * (lit * .94 + .06) * (.35 + .65 * on), 1) * k.x * (.25 + .75 * on);
        }
        if (h > 0) c = ring;
        float edge = saturate((1 - r) / px + .5);
        float2 way = d / max(r, 1e-4); float face = smoothstep(-.5, .5, dot(way, L.xy)), out = max(r - 1, 0.);
        c.rgb += air * sun * face * (exp(-out / .03) * .30 + exp(-out / .10) * .05) * (1 - edge) * smoothstep(1.4, 1.1, r);
        if (edge > 0) {
            float3 n = float3(d, -sqrt(max(1 - r * r, 0.))); n = normalize(n);
            float shade = 1;
            if (ringed > 0) { float up = dot(L, axis), go = -dot(n, axis) / (abs(up) < 1e-3 ? 1e-3 : up); if (go > 0) shade = 1 - .8 * starshipBand(t, (length(n + L * go) - 1.24) / .48, .02, seed).x; }
            float3 s = starshipSkin(t, n, float3(0, 0, -1), L, sun, axis, time * (.02 + .02 * fract(seed * 3.)) + seed * 6., kind, seed, air, px / max(-n.z, .2) * .75, life, burn, time, shade);
            c = float4(s, 1) * edge + c * (1 - edge);
        }
        if (h <= 0) c = ring + c * (1 - ring.a);
        return c;
    }
    float3 starshipTone(float state) { return state < .5 ? float3(.42, .84, .98) : state < 1.5 ? float3(1., .84, .56) : state < 2.5 ? float3(1., .30, .12) : float3(1., .66, .26); }

    fragment float4 starshipPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture3d<float> t [[texture(1)]], texture2d<float> far [[texture(2)]], texture2d<float> near [[texture(3)]]) {
        float unit = min(u.frame.z / 1920., u.frame.w / 1080.), px = 1 / (unit * u.time.w), time = u.time.z;
        float2 P = in.at * u.frame.zw / unit, size = u.frame.zw / unit; int n = int(marks[0].x), suns = int(marks[0].y);
        float2 p = (P - size * .5) / 1080.; float k = px / 1080.;
        float3 ro = starshipDrift(time), c;
        if (n == 0) {
            // Nobody works: only the view.
            float2 q = p * 2. + float2(-.35, 0); c = starshipSpace(q, k * 2., t, far, near, 0, .37, ro, time, time, 0, 0, u.more.x, false);
            c = starshipWorlds(c, q, k * 2., t, starshipSystem(0, .37, time * 6.28318 / 7200.), ro, time) * .8;
        } else {
            c = starshipSpace(p * 1.5 + float2(2.15, .12), k * 1.5, t, far, near, 0, .37, ro, time, time, 0, 0, u.more.x, false);
            c = c * .30;
        }
        c = starshipFilm(c);
        for (int i = 0; i < suns; i++) {
            float4 s = marks[1 + n * 3 + i]; float2 e = P - s.xy; float r = length(e);
            if (r > 420) continue;
            float3 heat = starshipHeat(3.6 + 6. * s.z); float ray = starshipN(t, float3(e / max(r, .01) * .3, s.z + time * .003), 0).b;
            c += heat * s.w * (1.9 * smoothstep(9., 5.5, r) + .50 * exp(-r / 9.) * (.4 + ray) + .13 * exp(-r / 42.) * (.4 + ray) + .035 * exp(-r / 130.)) * smoothstep(420., 300., r);
        }
        for (int i = 0; i < n; i++) {
            float4 a = marks[1 + i * 3], b = marks[2 + i * 3]; float2 s = marks[3 + i * 3].xy;
            float2 e = P - a.xy; float R = a.z, r = length(e), state = a.w, seed = b.z; float3 tone = starshipTone(state);
            // Its way around the star. Bright near the planet.
            float2 flat = float2(1, 1 / .34), q = (P - s) * flat, qc = (a.xy - s) * flat; float l = length(q), big = length(qc);
            float off = abs(l - big) * l / max(length(q * flat), 1.), ang = acos(clamp(dot(q, qc) / max(l * big, 1.), -1., 1.));
            c += tone * (smoothstep(1.3, .2, off / max(px, .8)) * .30 + exp(-off / 5.) * .035) * exp(-ang * (n > 6 ? 2.0 : 1.15)) * smoothstep(R * 1.02, R * 1.35, r);
            if (r > R * 2.) continue;
            float3 L = normalize(float3((s - a.xy) / max(length(s - a.xy), 1.), -.42));
            // Moons behind and in front.
            float4 moonsFront = 0, moonsBack = 0; int many = int(b.y);
            for (int m = 0; m < many; m++) {
                float v = time * 6.28318 * (6. + float(m) * 2.) / 720. + float(m) * 6.28318 / float(many) + seed * 6., o = R * (1.24 + .045 * float(m)), mr = R * (.085 + .025 * fract(seed * 7. + float(m) * .37));
                float2 at = float2(cos(v), sin(v) * .36) * o; at = turn(.35 * (fract(seed * 3.) - .5)) * at; float2 f = (e - at) / mr; float fr = length(f);
                if (fr > 3) continue;
                float3 mn = float3(f, -sqrt(max(1 - fr * fr, 0.))); float cover = saturate((1 - fr) * mr / px + .5);
                float dark = starshipN(t, mn * .8 + float(m) * .3, 1.).r;
                float3 mc = float3(.78, .84, .92) * pow(saturate(dot(mn, L)), .6) * (.55 + .8 * dark) + .035; float4 one = float4(mc, 1) * cover; one.rgb += tone * exp(-max(fr - 1, 0.) * 2.6) * .10;
                if (sin(v) > 0) moonsBack = one + moonsBack * (1 - one.a); else moonsFront = one + moonsFront * (1 - one.a);
            }
            c = moonsBack.rgb + c * (1 - moonsBack.a);
            float life = state < .5 ? 1. : state > 2.5 ? .55 : 0., burn = state > 1.5 && state < 2.5 ? 1. : 0.;
            float4 g = starshipGlobe(e / R, px / R, t, L, seed, life, burn, state > .5 && state < 1.5 ? 1.1 : 0., time);
            float alpha = g.a; c = starshipFilm(g.rgb) + c * (1 - alpha);
            if (burn > 0) {
                // It smokes and glows around.
                float sm = starshipN(t, float3(e / R * .42 - float2(0, time * .008), seed), 0).r;
                c += float3(1., .24, .06) * exp(-max(r / R - 1, 0.) * 4.2) * (1 - alpha) * (.16 + .5 * smoothstep(.45, .8, sm));
            }
            c = moonsFront.rgb + c * (1 - moonsFront.a);
            // The ship on its way: how far it is, is how far it went around.
            if (state < .5 || state > 2.5) {
                float way = R * 1.42, line = abs(r - way), turnNow = fract((.625 - atan2(e.y, e.x) / 6.28318)), part = b.x < 0 ? fract(time / 40. + seed) : saturate(b.x) * .985;
                float dots = smoothstep(.32, .16, abs(fract(turnNow * 72.) - .5)); 
                c += tone * smoothstep(px * 1.3, .1, line) * dots * .20 * (b.x < 0 ? .7 : 1.);
                float back = part - turnNow; bool on = b.x < 0 ? (fract(back) < .16) : (back > 0); float tail = b.x < 0 ? fract(back) / .16 : back / max(part, .02);
                if (on) { float w = mix(1.7, .7, tail); c += tone * (smoothstep(w + px, w - px * .3, line) * mix(1.25, .42, sqrt(tail)) + exp(-line / 5.) * .16 * (1 - tail)); }
                float v = (.625 - part) * 6.28318; float2 at = float2(cos(v), sin(v)) * way, go = float2(sin(v), -cos(v)), f = e - at; float2 o = float2(dot(f, go), dot(f, float2(-go.y, go.x)));
                float hull = max(abs(o.y) - max(0., (9. - o.x) * .27), abs(o.x) - 9.); c = mix(c, float3(.92, .97, 1.) * (o.y > 0 ? 1.05 : .55), smoothstep(px, -px * .4, hull));
                c += (float3(.6, .85, 1.) * 1.8 * exp(-(pow(o.x + 11., 2.) + o.y * o.y * 3.) / 14.) + tone * .20 * exp(-length(f) / 9.));
            }
            if (b.w > .5) {
                // The course goes there.
                float w = R * 1.72, z = fract(atan2(e.y, e.x) / 6.28318 * 4. + .5) - .5; c += float3(1., .95, .85) * smoothstep(px * 1.6, .2, abs(r - w)) * smoothstep(.13, .10, abs(z)) * .9;
            }
        }
        // Two pipes at the bottom in which light flows: as full as the processor and the memory.
        for (int i = 0; i < 2; i++) {
            float2 at = float2(i == 0 ? 62. : 482., 62.), e = P - at; float full = i == 0 ? u.look.y : u.look.z, wide = 340.;
            if (e.x < -20 || e.x > wide + 20 || abs(e.y) > 40) continue;
            float tube = toBox(e - float2(wide * .5, 0), float2(wide * .5, 6.5), 6.5), y = e.y / 6.5, end = full * wide;
            float4 f = starshipN(t, float3(e.x / 260. - time * (i == 0 ? .05 + .20 * full : .012), e.y / 90., .3 + float(i) * .3), 0);
            float3 hot = i == 0 ? mix(float3(.25, .75, 1.), float3(1., .45, .16), smoothstep(.55, .95, full)) : float3(.55, .52, 1.);
            float inside = smoothstep(px * .7, -px * .7, tube), on = smoothstep(end + 3, end - 3, e.x);
            c = mix(c, float3(.035, .05, .07) + .06 * pow(saturate(y), 3.), inside * .85);
            c += hot * inside * on * (.22 + 1.0 * pow(saturate(f.b), 3.) * exp(-y * y * 1.6) + .5 * exp(-y * y * 7.));
            c += hot * exp(-abs(e.x - end) / 5. - e.y * e.y / 40.) * .9 * step(.01, full);
            c += float3(.6, .75, .9) * smoothstep(px, 0., abs(tube)) * .22 + hot * exp(-max(tube, 0.) / 9.) * on * .07 * (1 - inside);
        }
        float2 v = in.at - .5; c *= 1 - dot(v, v) * .5;
        float4 w = sheet(words, in.at);


        return float4(w.rgb * 1.02 + c * (1 - w.a), 1);
    }

    // How long we are at this place. The first one has no arrival, and says so with 1000 more.
    float starshipX(constant World &u) { return u.values.y >= 1000. ? u.values.y - 1000. : u.values.y; }
    float starshipSince(constant World &u) { return u.values.y >= 1000. ? 100. : u.values.y; }
    // Where a ray goes to on the painted sky.
    float2 starshipFlat(float3 d) { float2 p = float2(atan2(d.x, d.z), d.y / max(length(d.xz), .08)) * 2.6; p.x = 3.9 - abs(3.9 - abs(p.x)) ; p.y = clamp(p.y, -1.4, 1.4); return d.x < 0 ? p * float2(-1, 1) : p; }

    // A low flight over land.
    // The map, without the corners that its dots would leave.
    float4 starshipSoft(texture2d<float> map, float2 m) {
        float size = float(map.get_width()); float2 p = m * size - .5, i = floor(p), f = p - i, a = (1 - f) * (1 - f) * (1 - f) / 6, b = (4 - 6 * f * f + 3 * f * f * f) / 6, d = f * f * f / 6, c = 1 - a - b - d, k = a + b, l = c + d;
        float2 q = (i - .5 + b / k) / size, r = (i + 1.5 + d / l) / size;
        return (map.sample(smooth, q, level(0)) * k.x + map.sample(smooth, float2(r.x, q.y), level(0)) * l.x) * k.y + (map.sample(smooth, float2(q.x, r.y), level(0)) * k.x + map.sample(smooth, r, level(0)) * l.x) * l.y;
    }
    float starshipTall(texture2d<float> land, float2 g) { return starshipSoft(land, starshipOnMap(g)).x; }
    // Curtains of light: soft below, and fading a long way up.
    float3 starshipCurtain(texture3d<float> t, float3 rd, float time) {
        float a = atan2(rd.x, rd.z), up = rd.y; float3 c = 0;
        for (int i = 0; i < 2; i++) {
            float k = float(i); float4 w = starshipN(t, float3(a * .22 + k * .4, time * .0011, .2 + k * .3), 0), s = starshipN(t, float3(a * 1.5 + w.r * .5, time * .0024, .6 + k * .2), 0);
            float foot = .030 + .030 * k + (w.r - .5) * .16, e = up - foot, ray = .35 + .9 * smoothstep(.30, .75, s.r), here = smoothstep(.40, .66, w.g);
            float body = e < 0 ? exp(-e * e / .00012) : exp(-e / (.022 + .040 * ray));
            c += mix(float3(.10, .85, .48), float3(.38, .18, .72), smoothstep(.0, .075, e)) * body * ray * here * (k > 0 ? .5 : 1.);
        }
        return c * .20 * smoothstep(-.005, .03, up);
    }
    float3 starshipHaze(float3 rd, float3 L) {
        float up = max(rd.y, 0.), sun = pow(saturate(dot(normalize(float3(rd.x, 0, rd.z)), normalize(float3(L.x, 0, L.z)))), 7.);
        return mix(float3(.006, .014, .034), float3(.085, .110, .165), exp(-up * 13.)) + float3(.75, .36, .20) * sun * exp(-up * 15.) * .40;
    }
    float3 starshipFlight(float2 p, float px, texture3d<float> t, texture2d<float> light, texture2d<float> land, float3 sky, float x, float after, float time, starshipPlace s) {
        float3 rd = starshipRay(p - float2(0, .24)), ro; ro.z = x * .17 + 3.; ro.x = starshipWay(ro.z); ro.y = 2.7 + 5. * exp(-min(after, 90.) * 1.5) + .10 * sin(x * .13);
        float3 L = starshipLow, haze = starshipHaze(rd, L); float top = 9., far = 56., foot1 = px / 2.6;
        float d = .2, was = 0; bool hit = false;
        if (rd.y > 0) far = min(far, max((top - ro.y) / rd.y, 0.));
        for (int i = 0; i < 230 && d < far; i++) {
            float3 q = ro + rd * d; float e = q.y - max(starshipTall(land, q.xz), 0.);
            if (e < 0) { hit = true; break; }
            was = d; d += max(e * .5, .003 + d * .0016);
        }
        if (hit) for (int i = 0; i < 9; i++) { float m = (was + d) * .5; float3 q = ro + rd * m; if (q.y < max(starshipTall(land, q.xz), 0.)) d = m; else was = m; }
        else if (d < far) hit = true;
        else if (rd.y < -.004 && -ro.y / rd.y < 56.) { hit = true; d = -ro.y / rd.y; }
        float3 c;
        if (!hit) {
            float up = max(rd.y, 0.), thin = 1 - .75 * exp(-up * 14.);
            c = sky * thin + haze;
            c += starshipCurtain(t, rd, time);
            return c;
        }
        float3 q = ro + rd * d; float h = starshipTall(land, q.xz); float2 m = starshipOnMap(q.xz); bool flat = h <= .0004 && rd.y < 0.;
        if (flat) { d = -ro.y / rd.y; q = ro + rd * d; m = starshipOnMap(q.xz); h = starshipTall(land, q.xz); }
        float foot = d * foot1, lod = log2(max(96. * foot, 1e-4)), close = smoothstep(9., 1.5, d); float2 o = max(starshipDot(m) * .6, foot);
        float4 lit = starshipSoft(light, m);
        float2 rise = float2(starshipTall(land, q.xz + float2(o.x, 0)) - starshipTall(land, q.xz - float2(o.x, 0)), starshipTall(land, q.xz + float2(0, o.y)) - starshipTall(land, q.xz - float2(0, o.y))) / (2 * o);
        // Grain of the snow, only near by.
        float2 w = turn(.5) * q.xz; float a = starshipN(t, float3(w.x * .8, w.y * 4.2, .3), lod + 2.).r, b = starshipN(t, float3(w.x * .8, w.y * 4.2 + .02, .3), lod + 2.).r;
        float2 v = q.xz * 1.9; float r0 = starshipN(t, float3(v, .8), lod + 1.6).b, r1 = starshipN(t, float3(v + float2(.015, 0), .8), lod + 1.6).b, r2 = starshipN(t, float3(v + float2(0, .015), .8), lod + 1.6).b;
        float3 n = normalize(float3(-rise.x, 1, -rise.y) + float3(r0 - r1, 0, r0 - r2) * 3.2 * close + float3(0, 0, (a - b) * .7 * close));
        float4 g1 = starshipN(t, float3(q.xz * .55, q.y * .55), lod - .8), g2 = starshipN(t, float3(q.xz * 2.1, q.y * 7.), lod + 2.8);
        float steep = smoothstep(.20, .34, max(lit.a, 1 - 1 / sqrt(1 + dot(rise, rise))) + (g1.r - .5) * .12), sun = saturate(dot(n, L)) * lit.r;
        float3 shade = float3(.050, .092, .170) * lit.g, warm = s.sun * sun;
        float3 snow = float3(.80, .85, .92) * (warm * .34 + shade * 1.1);
        // Old ice on the steep faces: dark, deep, and smooth enough to shine.
        float3 r = reflect(rd, n); float fres = .05 + .60 * pow(1 - saturate(dot(n, -rd)), 4.);
        float3 deep = float3(.045, .165, .285) * (.45 + 1.1 * g2.r) * (warm * .24 + shade * 2.0) + starshipHaze(float3(r.x, abs(r.y), r.z), L) * fres * lit.g + s.sun * pow(saturate(dot(r, L)), 60.) * lit.r * .06;
        c = mix(snow, deep, steep);
        if (flat) {
            // A frozen lake: clear, with old cracks in it, and the lights of the sky on top.
            float2 g = q.xz; float4 w4 = starshipN(t, float3(g * .35, .3), lod - 1.5), k = starshipN(t, float3(g * .8 + w4.xy * .25, .1), lod - .3), k2 = starshipN(t, float3(g * 2.7 + w4.yx * .3, .6), lod + 1.4);
            float crack = pow(smoothstep(.60, .88, k.b), 3.) + .6 * pow(smoothstep(.64, .90, k2.b), 3.) * close;
            float3 nn = normalize(float3((k2.r - .5) * .035, 1, (k2.g - .5) * .035)), rr = reflect(rd, nn); rr.y = abs(rr.y) + .004; rr = normalize(rr);
            // What stands on the shore is seen in it.
            float3 mirror = starshipHaze(rr, L) + starshipCurtain(t, rr, time) * 1.3; float z = .1, over = 0;
            for (int i = 0; i < 18; i++) { float3 v = q + rr * z; float e = starshipTall(land, v.xz) - v.y; over = max(over, smoothstep(0., .10 + z * .02, e)); z *= 1.32; }
            mirror = mix(mirror, float3(.045, .070, .115), over * .85);
            float fr = .05 + .90 * pow(1 - saturate(-rd.y), 5.);
            c = float3(.004, .022, .042) * (.5 + w4.r) + float3(.16, .32, .42) * crack * (.30 + .35 * lit.r) + mirror * fr + s.sun * pow(saturate(dot(rr, L)), 160.) * .4 * lit.r;
            // Drifted snow lies on it.
            float drift = smoothstep(.55, .66, w4.g * .62 + k.r * .28 + a * .16); c = mix(c, float3(.80, .85, .92) * (s.sun * saturate(L.y) * lit.r * .34 + float3(.050, .092, .170) * lit.g * 1.1), drift * .8);
        }
        float air = 1 - exp(-d * .029 * exp(-max(q.y, 0.) * .30)); air = max(air, smoothstep(40., 55., d));
        return mix(c, haze, air);
    }

    // Light around a black hole. Lengths in its own radius. The path of each ray is followed, so the far side of the disc shows above and below.
    float3 starshipHole(float2 p, float px, texture3d<float> t, texture2d<float> far, texture2d<float> near, float seed, float x, float after, float time, float2 V, float spool, float shine) {
        float2 C = float2(-.42, .245); float3 look = starshipRay(p - C);
        float D = 31. - x * .11 + 300. * exp(-min(after, 90.) * 5.), up = .085 + .0030 * x, az = x * .010, roll = -.20;
        float3 at = D * float3(sin(az) * cos(up), sin(up), -cos(az) * cos(up)), F = -at / D, R = normalize(cross(float3(0, 1, 0), F)), U = cross(F, R);
        float3 R2 = R * cos(roll) + U * sin(roll), U2 = U * cos(roll) - R * sin(roll), v = normalize(look.x * R2 + look.y * U2 + look.z * F), q = at, c = 0;
        float through = 1, h2 = dot(cross(q, v), cross(q, v)); bool gone = false; float jit = .92 + .16 * hash2(p * 811.);
        // The empty way up to it at once.
        float skip = max(0., dot(-q, v) - 13.); q += v * skip;
        for (int i = 0; i < 72; i++) {
            float r = length(q); if (r < 1.02) { gone = true; break; } if (r > 15. && dot(q, v) > 0) break;
            float dt = clamp(r * .12, .03, 1.6) * jit; v += -1.5 * h2 * q / pow(r, 5.) * dt; float3 to = q + v * dt;
            if (q.y * to.y < 0 && through > .02) {
                float3 e = mix(q, to, q.y / (q.y - to.y)); float rr = length(e.xz);
                if (rr > 2.5 && rr < 11.) {
                    float spin = 1.5 / pow(rr, 1.5), a0 = atan2(e.z, e.x), sum = 0, sum2 = 0;
                    // Inner parts overtake outer ones: two turning pictures that take turns.
                    for (int k = 0; k < 2; k++) {
                        float f = fract(time / 26. + float(k) * .5), a = a0 - spin * (f - .5) * 26. - time * .10, w = 1 - abs(f * 2 - 1); float2 dir = float2(cos(a), sin(a));
                        float4 m = starshipN(t, float3(dir * .42, rr * .16 + float(k) * .4), 0), m2 = starshipN(t, float3(dir * .60 + m.xy * .10, rr * .62), .5), m3 = starshipN(t, float3(dir * .85, rr * 1.7 + m.r * .5), 1.);
                        sum += w * (m.r * .50 + m2.b * .42 + (m3.r - .5) * .34 + (m2.r - .5) * .35); sum2 += w * m3.b;
                    }
                    float dense = smoothstep(.16, .80, sum) * smoothstep(2.5, 3.1, rr) * smoothstep(11., 6., rr);
                    float speed = sqrt(.5 / (rr - 1)); float3 go = float3(-e.z, 0, e.x) / rr; float g = sqrt(1 - 1 / rr) * sqrt(1 - speed * speed) / (1 + speed * dot(go, normalize(v)));
                    float hot = 9.0 * pow(3. / rr, .85) * g; float3 col = starshipHeat(clamp(hot, 1.6, 14.));
                    if (hot < 2.6) col *= mix(float3(1., .45, .2), float3(1), smoothstep(1.4, 2.6, hot));
                    c += through * col * dense * pow(g, 3.) * 3.1 * pow(3. / rr, 1.75) * (.45 + 1.1 * sum2 * sum2); through *= 1 - dense * .82;
                }
            }
            q = to;
        }
        if (!gone) {
            float3 w = normalize(v), k = float3(dot(w, R2), dot(w, U2), dot(w, F)); float2 s = starshipFlat(k) + C;
            c += through * starshipSpace(s, px, t, far, near, 7, seed, float3(x * .02 - .8, 0, 0), time, time, V, spool, shine, false);
        }
        return c;
    }

    // Two stars so close that they share their outer gas, and lose some of it.
    float3 starshipTwins(float3 sky, float2 p, float px, texture3d<float> t, float x, float after, float time) {
        float2 C = float2(.88, .25); float3 rd = starshipRay(p - C); float tilt = -.40 - .0022 * x, roll = .24;
        float3 ro = float3(1.2 - x * .03, 0, -27. + x * .06 - 300. * exp(-min(after, 90.) * 5.));
        rd.xy = turn(roll) * rd.xy; ro.xy = turn(roll) * ro.xy; rd.yz = turn(tilt) * rd.yz; ro.yz = turn(tilt) * ro.yz;
        float w = x * .022 - .95; float2 dir = float2(cos(w), sin(w)); float3 A = float3(-dir.x, 0, -dir.y) * 1.75, B = float3(dir.x, 0, dir.y) * 3.05;
        float3 c = sky; float best = 1e9;
        float ta = dot(A - ro, rd), tb = dot(B - ro, rd), da = length(ro + rd * ta - A), db = length(ro + rd * tb - B), d = max(min(ta, tb) - 4.5, 0.), field = 0; bool hit = false; float3 q = 0;
        if (min(da, db) < 4.6) for (int i = 0; i < 40; i++) {
            q = ro + rd * d; field = 2.05 / length(q - A) + 1.12 / length(q - B); float e = 3.17 / field - 3.17 / 1.16;
            if (e < .006) { hit = true; break; } d += e * .8; if (d > max(ta, tb) + 3.) break;
        }
        float3 warm = starshipHeat(3.7), cold = starshipHeat(13.); warm *= warm; cold *= cold;
        c += warm * (.34 * exp(-max(da - 2.6, 0.) * .85) + .055 * exp(-da * .22)) + cold * (.24 * exp(-max(db - 1.2, 0.) * 1.5) + .045 * exp(-db * .26));
        if (hit) {
            best = d; float3 ga = q - A, gb = q - B, n = normalize(ga * 2.05 / pow(length(ga), 3.) + gb * 1.12 / pow(length(gb), 3.)); float mu = saturate(dot(n, -rd));
            float share = smoothstep(.35, .72, 1.12 / length(gb) / field + (starshipN(t, q * .11 + time * .001, 0).r - .5) * .35);
            float3 local = float3(dot(q.xz, dir), q.y, dot(q.xz, float2(-dir.y, dir.x)));
            float4 k = starshipN(t, starshipTilt(local) * .16 + time * .0009, 0), g = starshipN(t, starshipTilt(local) * .62 + k.xyx * .3 + time * .002, 0), g2 = starshipN(t, local * 2.1 + g.xyx * .2, 1.);
            float grain = .62 + .55 * (g.b - .3) + .5 * (g2.b - .55) + .9 * (k.r - .5); float spot = smoothstep(.60, .74, k.g) * (1 - share);
            float3 heat = mix(warm * 1.05, cold * 1.25, share); c = heat * grain * mix(mix(float3(.42, .22, .12), float3(.5, .55, .75), share), float3(1), pow(mu, .6)) * (1 - .68 * spot);
        }
        // What they lose winds outward in their plane.
        float ts = -ro.y / (abs(rd.y) < 1e-4 ? 1e-4 : rd.y);
        if (ts > 0 && ts < best) {
            float3 e = ro + rd * ts; float r = length(e.xz);
            if (r > 2.5 && r < 26.) {
                float a = atan2(e.z, e.x) - w; float2 u2 = float2(cos(a + 2.1 * log(r)), sin(a + 2.1 * log(r)));
                float4 n = starshipN(t, float3(u2 * .55, r * .05), 0), m = starshipN(t, float3(u2 * 1.3 + n.xy * .2, r * .22), 0), k = starshipN(t, float3(e.xz * .16 + n.xy * .3, .4), 0);
                float arm = pow(.5 + .5 * cos(a + 2.1 * log(r) + (n.r - .5) * 2.4), 3.) + .45 * pow(.5 - .5 * cos(a + 2.1 * log(r) + (n.g - .5) * 2.4), 5.);
                float gas = arm * smoothstep(.40, .95, m.b * .6 + k.b * .45) * smoothstep(3.2, 5.5, r) * smoothstep(26., 9., r) / (1 + r * .06);
                c = c * (1 - gas * .45) + gas * mix(float3(1.3, .42, .20), float3(.52, .22, 1.05), smoothstep(4., 14., r)) * .62;
            }
        }
        return c;
    }

    // Inside the ring of a giant: rocks and ice, as far as one can see.
    float starshipRock(texture3d<float> t, float3 q, float seed) { return length(q * float3(1., 1.2 + seed * .5, 1.1)) - (.60 + .80 * (starshipN(t, q * .17 + seed * 3., 0).r - .35) + .20 * (starshipN(t, q * .42 + seed, 0).a - .5) + .05 * (starshipN(t, q * 1.3 + seed, 0).b - .55)); }
    float3 starshipSwarm(float3 sky, float2 p, float px, texture3d<float> t, float x, float after, float time, starshipPlace s) {
        float3 rd = starshipRay(p - float2(0, .30)), ro = float3(2.2 + x * .035, .42 + .10 * sin(x * .05), x * .20 - 30. * exp(-min(after, 90.) * 3.)), c = sky; float best = 1e9;
        rd.x += rd.x == 0 ? 1e-5 : 0; rd.z += rd.z == 0 ? 1e-5 : 0;
        // All the rest of the ring, too far to see one by one.
        float ts = rd.y < -1e-4 ? (-.25 - ro.y) / rd.y : -1;
        if (ts > 0) {
            float2 g = ro.xz + rd.xz * ts; float away2 = length(g - float2(-260., 330.)), foot = ts * px / 2.6 / max(-rd.y, .02);
            float4 a = starshipN(t, float3(away2 * .0045, .3, .6), log2(max(96. * .0045 * foot, 1e-3))), b = starshipN(t, float3(away2 * .031, .7, .2), log2(max(96. * .031 * foot, 1e-3))), k = starshipN(t, float3(g * .35, .4), log2(max(96. * .35 * ts * px, 1e-3)));
            float dense = saturate(.30 + 1.9 * (a.r - .42) + 1.3 * (b.r - .5)); c = mix(c, float3(.42, .47, .43) * s.sun * (.16 + .16 * dense) * (.55 + .9 * k.b * k.b), dense * smoothstep(-1., 14., ts) * .92);
        }
        for (int layer = 0; layer < 2; layer++) {
            float S = layer == 0 ? 2.1 : .62, thick = layer == 0 ? 1.25 : 1.35, reach = layer == 0 ? 50. : 13., lim = S * .46;
            float y0 = -thick - lim, y1 = thick + lim, a = (y0 - ro.y) / rd.y, b = (y1 - ro.y) / rd.y, from = max(min(a, b), 0.), to = min(min(max(a, b), reach), best);
            if (from >= to) continue;
            float2 o = ro.xz + rd.xz * from, cell = floor(o / S), step2 = sign(rd.xz), inv = 1 / abs(rd.xz), next = (step2 * (cell - o / S) + .5 + .5 * step2 * 1.) * S * inv;
            next = (select(o / S - cell, cell + 1 - o / S, rd.xz > 0)) * S * inv + from;
            float now = from;
            for (int i = 0; i < 44 && now < to; i++) {
                float2 id = cell + float(layer) * 311.; float h1 = hash2(id + 3.7), h2x = hash2(id + 19.1), h3x = hash2(id + 41.3), h4 = hash2(id + 67.9);
                float R = lim * (.20 + .80 * pow(h1, 2.6)), room = S * .5 - R; float3 m = float3((cell.x + .5) * S + (h2x * 2 - 1) * room, (h3x * 2 - 1) * thick * (1 - .5 * h1), (cell.y + .5) * S + (h4 * 2 - 1) * room);
                float3 oc = m - ro; float tc = dot(oc, rd), b2 = dot(oc, oc) - tc * tc;
                bool isFree = abs(m.x - ro.x) > R + (layer == 0 ? .75 : .25) || layer == 1 && m.y < 0;
                if ((layer == 1 || h2x < .80) && isFree && tc > 0 && b2 < R * R * .86) {
                    float2x2 m1 = turn(h3x * 6.28 + time * (.03 + .10 * h4)), m2 = turn(h4 * 6.28 + time * .03); float hw = sqrt(R * R - b2), z = max(tc - hw, .02), end = tc + hw; bool hit = false; float3 q;
                    for (int k = 0; k < 11; k++) { q = (ro + rd * z - m) / R; q.xz = m1 * q.xz; q.xy = m2 * q.xy; float e = starshipRock(t, q, h1); if (e < .02) { hit = true; break; } z += e * R * .72; if (z > end) break; }
                    if (hit && z < best) {
                        best = z; float2 e = float2(max(.02, z * px / R), 0); float f0 = starshipRock(t, q, h1); float3 n = normalize(float3(starshipRock(t, q + e.xyy, h1), starshipRock(t, q + e.yxy, h1), starshipRock(t, q + e.yyx, h1)) - f0);
                        float3 L = s.L, U = float3(0, 1, 0); L.xz = m1 * L.xz; L.xy = m2 * L.xy; U.xz = m1 * U.xz; U.xy = m2 * U.xy;
                        float4 g = starshipN(t, q * .9 + h1, 0), g2 = starshipN(t, q * 3.1 + h2x, log2(max(96. * 3.1 * z * px / R / 2.6, 1e-3)));
                        float3 tone = mix(float3(.30, .27, .24), float3(.62, .72, .74), smoothstep(.35, .62, g.r + (h2x - .5) * .4)) * (.55 + .8 * g2.b * g2.b + .2 * g2.a);
                        // Lit by the star, from below by the ring, and by the giant.
                        float3 rock = tone * s.sun * (saturate(dot(n, L)) * .46 + .040 * saturate(.5 - .5 * dot(n, U)) + .012);
                        rock += float3(.35, .75, .62) * tone * .05 * saturate(.5 + .5 * dot(n, U));
                        c = mix(rock, c, smoothstep(reach * .55, reach, z));
                        break;
                    }
                }
                if (next.x < next.y) { now = next.x; next.x += S * inv.x; cell.x += step2.x; } else { now = next.y; next.y += S * inv.y; cell.y += step2.y; }
            }
        }
        return c;
    }

    // The voyage, with the jumps in it.
    float3 starshipVoyage(Corner in, constant World &u, texture3d<float> t, texture2d<float> far, texture2d<float> near, int kind, float seed, starshipJump j, float2 V, float3 ro, float shine, float z, float move) {
        float2 g = globalPoint(in, u), p = starshipP(g, u); float px = 1 / starshipK(u), time = u.time.x;
        // The whole ship shakes, before and after.
        float shake = pow(j.spool, 3.) * (j.since < 0 ? .0028 : .010 * exp(-j.since * 1.2) + .003) + (j.after < 3 ? .022 * exp(-j.after * 3.2) : 0.);
        if (shake > 0) p += (float2(noise2(float2(time * 23., 1.7)), noise2(float2(time * 19., 8.3))) - .5) * 2. * shake;
        float2 d = p - V; float r = length(d); float3 c = 0;
        float front = j.since >= 0 ? j.since * 9. : 1e3;
        bool isSpace = j.since < 0 || r > front - .4;
        if (isSpace || j.after < 4) {
            float x = starshipX(u);
            if (kind == 7) c = starshipHole(p, px, t, far, near, seed, x, j.after, z, V, j.spool, shine);
            else c = starshipSpace(p, px, t, far, near, kind, seed, kind > 5 ? float3(x * .02 - .8, 0, 0) : ro, time, z, V, j.spool, kind == 10 ? 0. : shine, true);
            if (kind == 4) {
                // The young stars that the cloud made, close together.
                c *= .56; float2 a = p - float2(-.52, .27) + ro.xy * .03, b = p - float2(.42, -.14) + ro.xy * .03;
                float many = exp(-dot(a, a) * 9.) + .7 * exp(-dot(b, b) * 16.);
                c += (starshipStars(p * 1.6 + ro.xy * .05, px * 2.4, 1.) * 2.6 + starshipStars(p * 1.1 + ro.xy * .024 + 5., px * 2.6, 1.) * 3.4) * float3(.55, .78, 1.3) * many;
            }
            if (kind < 6 && move > 1.5 && j.since < 0) c += starshipComet(t, p, z, seed, starshipSystem(kind, seed, 0).L) * (1 - j.spool);
            starshipPlace s = starshipSystem(kind, seed, z * 6.28318 / 7200.);
            if (kind != 7 && kind != 9) c = starshipWorlds(c, p, px, t, s, kind > 5 ? float3((x - 40.) * .03, 0, 0) : ro, time);
            if (kind == 10) c = starshipFlight(p, px, t, far, near, c, x, j.after, z, s);
            if (kind == 8) c = starshipSwarm(c, p, px, t, x, j.after, z, s);
            if (kind == 9) c = starshipTwins(c, p, px, t, x, j.after, z);
            if (j.spool > 0) c *= 1 + pow(j.spool, 4.) * 1.5 / (1 + r * r * 3.);
        }
        if (j.tunnel > .003) {
            float3 tube = starshipTube(t, d, time, in.position.xy + fract(time) * 31.);
            c = j.since >= 0 ? mix(c, tube, smoothstep(front, front - .5, r)) : c + tube * j.tunnel;
        }
        if (j.since >= 0 && j.since < 1.2) {
            // The front that tears over all screens.
            float a = atan2(d.y, d.x), torn = starshipN(t, float3(cos(a) * .6, sin(a) * .6, j.since * .4), 0).b, e = r - front - (torn - .55) * .5;
            float strand = starshipN(t, float3(cos(a) * 2.6, sin(a) * 2.6, r * .10), 0).b;
            c += (starshipBow(r * .8) * (exp(-abs(e) * 13.) * .62 + (e < 0 ? exp(e * 1.6) * .55 * strand * strand : 0.)) + float3(1.1) * exp(-e * e * 2600.)) * (.3 + torn);
        }
        if (j.flash > .003) {
            // Rays, not a white sheet.
            float a = atan2(d.y, d.x); float ray = starshipN(t, float3(cos(a) * 1.9, sin(a) * 1.9, r * .05 + time * .1), 0).b, ray2 = starshipN(t, float3(cos(a) * 5.3, sin(a) * 5.3, r * .08), 0).b;
            float k = smoothstep(.42, .95, ray * .6 + ray2 * .45), w = saturate(j.flash * 1.6);
            c = mix(c, c / (1 + max(c.r, max(c.g, c.b)) * 1.8), w);
            k = mix(.45, k, smoothstep(.02, .42, r));
            c += starshipBow(r * .8) * j.flash * (.05 + .62 * k) * (.16 + .85 / (1 + r * r * 3.));
        }
        return c;
    }
    // At home it leaves from where the background is. Elsewhere it flies by.
    float3 starshipAwayAt(constant World &u) {
        float x = starshipX(u), w = x - 5. * (1 - exp(-x / 5.)); int kind = int(u.values.x + .5);
        if (kind == 0) return starshipDrift(u.time.z) + float3(-.046, .010, .034) * w;
        if (kind == 3) return float3(.055 * x - 5., .3 * sin(x * .025 - 1.), x * .06 - 2.4);
        float side = kind == 2 || kind == 5 ? -1. : 1.;
        return float3(side * .046 * (x - 40.), .40 * sin(x * .025 - 1.), x * .040 - 1.8);
    }

    fragment float4 starshipShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], texture3d<float> t [[texture(0)]], texture2d<float> far [[texture(1)]], texture2d<float> near [[texture(2)]], texture2d<float> far2 [[texture(3)]], texture2d<float> near2 [[texture(4)]]) {
        float2 g = globalPoint(in, u), V = starshipP(u.origin.xy, u), p = starshipP(g, u), d = p - V; float time = u.time.x, r = length(d), px = 1 / starshipK(u);
        int kind = u.kind.x;
        float vig = 1;
        if (kind == enter) {
            const float stop = 5.2; float to = stop - time, after = time - stop;
            starshipJump j = starshipWhen(max(to, 0.) + (to < 0 ? 100. : 0.), after < 0 ? 100. : after);
            bool there = after >= 0;
            float3 ro = starshipDrift(u.time.z) + (there ? starshipFall(after, V) : float3(0, 0, -200));
            float3 c;
            if (there) c = starshipVoyage(in, u, t, far, near, 0, .37, j, V, ro, u.more.x, u.time.z, 1.);
            else {
                // Somewhere between the stars, with nothing near.
                c = starshipVoyage(in, u, t, far, near, 0, .37, j, V, float3(0, 0, 0) + float3(0, 0, -1e4), 0., u.time.z, 1.);
                float2 pulled = V + d * (1 + 2.6 * pow(j.spool, 3.)); float gas = starshipN(t, starshipTilt(float3(pulled * .16, .2)), 0).r * (.35 + starshipN(t, starshipTilt(float3(pulled * .9, .6)), 0).b * .4);
                if (j.since < 0) c += (float3(.05, .09, .20) + .10 * starshipBow(r) * j.spool) * smoothstep(.22, .55, gas) * (.22 + 1.3 * j.spool);
                // The engines light up what is ahead.
                float beat = .8 + .2 * sin(time * (18. + 30. * j.spool));
                if (j.since < 0) c += starshipBow(r) * pow(j.spool, 3.) * beat * (.10 / (.03 + r * r) * .17 + .10 * exp(-r * .9));
            }
            float3 film = starshipFilm(c) * vig;
            // It darkens into the background, which is the same place.
            film = mix(film, starshipCalm(starshipFilm(c)), smoothstep(1.5, 2.7, after));
            float open = smoothstep(0., .9, time * 1.15 - r * .10 - (starshipN(t, float3(p * .5, .1), 0).r - .5) * .35), cover = open;
            if (there) cover = 1 - smoothstep(0., 1., (after - 2.15) * 1.25 - r * .09);
            float spark = !there && time < 1.4 ? exp(-pow((r - time * 5.) * 5., 2.)) * exp(-time * 2.6) * .55 : 0.;
            return float4(film * cover + float3(.45, .75, 1.) * spark, cover);
        }
        if (kind == away || kind == wake || kind == cut) {
            float2 W = kind == wake ? V : float2(0);
            if (kind == cut) { float a = smoothstep(0., .24, time); float e = abs(d.y); return float4(float3(.6, .85, 1.) * exp(-e * 60. * (1 + time * 6.)) * exp(-time * 13.) * smoothstep(3., 0., abs(d.x)) * .9, a); }
            starshipJump j = starshipWhen(u.values.z, starshipSince(u));
            int sys = int(u.values.x + .5); float seed = u.values.w;
            float3 ro = starshipAwayAt(u) + starshipFall(starshipSince(u), W);
            float3 c = starshipVoyage(in, u, t, far2, near2, sys, seed, j, W, ro, u.more.y, u.time.z, 2.);

            float3 film = starshipFilm(c) * vig;
            if (kind == away) { float a = smoothstep(0., 1., time / 2.2 * 1.35 - .35 * (1 - smoothstep(0., 3., r))); return float4(film * a, a); }
            // The view opens from where somebody looks.
            float reach = u.origin.z * px, go = pow(saturate(time / 2.3), 1.7) * (reach + .8), torn = (starshipN(t, float3(p * .55, time * .05), 0).r - .5) * .7, e = r + torn - go;
            float a = smoothstep(-.02, .035, e); float3 edge = starshipBow(.4 + r * .5) * (exp(-abs(e) * 70.) * .8 + (e > 0 ? exp(-e * 7.) * .28 : 0.)) * smoothstep(0., .15, time) * smoothstep(2.9, 1.9, time);
            return float4(film * a + edge, a);
        }
        if (kind == ping) {
            float2 A = u.from.xy, B = u.origin.xy, w = B - A; float l = max(length(w), 1.); float2 dir = w / l, e = g - A; float along = dot(e, dir), side = dot(e, float2(-dir.y, dir.x));
            float head = l * (1 - exp(-time * 11.)), gone = l * (1 - exp(-max(time - .12, 0.) * 5.)), x = along / l, wide = 5. + 26. * (1 - exp(-max(head - along, 0.) / l * 2.)) + time * 16.;
            float n = starshipN(t, float3(along / 900. - time * 1.4, side / 60., .4), 0).b; float3 c = 0;
            if (along > 0 && along < head) c += starshipBow(2.6 - 2.3 * x) * (exp(-side * side / (wide * wide)) * .30 * n * n * 2. + exp(-abs(side) / 1.6) * .8) * smoothstep(gone - 60., gone + 260., along);
            c += float3(.8, .95, 1.) * exp(-dot(g - A - dir * head, g - A - dir * head) / 500.) * smoothstep(.42, .25, time) * 1.6;
            // Where it lands, light runs along its frame from the side it came from.
            float since = time - .2;
            if (since > 0) {
                float2 q = g - B; float f = toBox(q, u.from.zw, 12.), a = dot(q, dir) / (u.from.z + 60.) * .5 + .5, run = since * 3.2 - a, fade = exp(-since * 3.);
                c += starshipBow(.25 + a * 1.2) * (exp(-abs(f) / 1.5) * 1.1 + exp(-abs(f) / 14.) * .28) * smoothstep(0., .15, run) * fade;
                if (f > 0) c += starshipBow(.4 + a) * exp(-f / (20. + 160. * since)) * .16 * exp(-since * 4.) * n;
            }
            return float4(c * smoothstep(u.time.y, u.time.y - .3, time), 0);
        }
        // News: a planet comes, a little above the middle, and leaves again.
        float T = u.time.y, R = 150., seed = kind == act ? u.more.z : kind == done ? .52 : .0577, state = kind == act ? u.more.w : kind == done ? 1. : 2.;
        float2 at = u.origin.xy + float2(0, 190), e = g - at; float come = 1 - exp(-time * 6.) * cos(time * 7.), leave = smoothstep(T - .7, T, time);
        float arrive = kind == act ? .75 : 0., x = max(time - arrive, 0.); if (kind == act) come = x > 0 ? 1 - exp(-x * 7.) * cos(x * 8.) : 0.;
        R *= max(come, .001) * (1 + leave * leave * .5); float q = length(e) / R; float3 tone = starshipTone(state); float4 c = 0;
        float here = (1 - leave) * smoothstep(0., .12, x);
        if (q < 4.5) {
            float dark = exp(-q * q * .20) * .55 * here; c = float4(0, 0, 0, dark);
            float4 b = starshipGlobe(e / R, 1 / R, t, normalize(float3(.72, .42, -.45)), seed, state < .5 || state > 2.5 ? 1. : 0., state > 1.5 && state < 2.5 ? 1. : 0., state > .5 && state < 1.5 ? smoothstep(.3, 1.3, time) * 1.1 : 0., time);
            b = float4(starshipFilm(b.rgb), b.a) * here; c = over(b, c);
            float sm = starshipN(t, float3(e / R * .30 - float2(0, time * .03), .2), 0).b;
            c.rgb += tone * here * (1 - b.a) * exp(-max(q - 1, 0.) * 2.1) * (state > 1.5 && state < 2.5 ? .20 + .9 * sm * sm : .10 + .12 * sm);
        }
        float s = max(time - (kind == act ? .75 : .10), 0.); float2 eg = g - at; float far1 = length(eg), front = s * (kind == alert ? 2300. : 1700.), n = starshipN(t, float3(eg / max(far1, 1.) * .5, s * .15), 0).b;
        if (s > 0) { float o = far1 - front - (n - .55) * 160.; c.rgb += tone * (exp(-abs(o) / 4.) * .30 + (o < 0 ? exp(o / 420.) * .24 * (.2 + n * n) : 0.)) * exp(-s * 1.15) * (.25 + n); }
        if (kind == act) {
            // A short jump: only light, so that the windows stay seen.
            float w = smoothstep(0., .5, time) * smoothstep(1.05, .7, time); c.a = max(c.a, w * .55);
            float2 dv = (g - at) * px; c.rgb += min(starshipTube(t, dv, time * .7, in.position.xy), 1.6) * w * .42 + starshipBow(length(dv)) * exp(-pow((time - .78) * 9., 2.)) * (.10 + .5 / (1 + dot(dv, dv) * 14.));
        }
        if (kind == alert) {
            // The edges of each screen burn twice.
            float2 b = min(in.at, 1 - in.at) * u.frame.zw; float edge = min(b.x, b.y), beat = (exp(-pow((time - .35) * 5., 2.)) + .75 * exp(-pow((time - 1.15) * 4.5, 2.))), sm = starshipN(t, float3(g / 1500., time * .06), 0).r;
            c.rgb += float3(1., .17, .05) * beat * (exp(-edge / (45. + 110. * sm)) * .62 + exp(-edge / 3.) * .5);
        }
        return c;
    }

    // Pieces: stars that stretch, rocks of a belt, and sparks. color.a: 1 a streak, 2 and more a rock.
    vertex Dust starshipDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float id = float(iid); int kind = u.kind.x; float time = u.time.x, K = starshipK(u); if (kind == away || kind == wake) id += floor(u.values.w * 97.) * 3.;
        Dust none = piece(vid, 0, 0, 0, 0, u);
        if (u.kind.y != 0) return none;
        float2 mid = u.all.xy + u.all.zw * .5, a = hash22(float2(id * .37, 3.1)), b = hash22(float2(id * .73, 9.7));
        bool isJump = kind == enter || kind == away;
        if (isJump) {
            float to = kind == enter ? 5.2 - time : u.values.z, after = kind == enter ? time - 5.2 : starshipSince(u); if (kind == enter && to < 0) to = 100; if (after < 0) after = 100;
            if (to < 5.2 || after < 1.6) {
                float2 V = kind == enter ? starshipP(u.origin.xy, u) : float2(0);
                float x = to < 5.2 ? 5.2 - to : 5.2 + after, s = saturate(x / 3.), run, len;
                if (x < 3) { run = .10 * s * s * s; len = .0015 + .16 * pow(s, 7.); }
                else if (x < 5.2) { run = .10 + (x - 3.) * 1.7; len = .16 + .30 * smoothstep(0., .5, x - 3.); }
                else { run = .10 + 3.74 + .16 * (1 - exp(-(x - 5.2) * 6.)); len = .46 * exp(-(x - 5.2) * 8.) + .001; }
                float z = fract(a.x * 1.7 + b.y - run) * 1.0 + .02; float2 way = (float2(a.x, a.y) - .5) * float2(9., 5.) * .42;
                float2 p1 = V + way / z, p2 = V + way / (z + len);
                // They tremble before they go.
                if (x < 3) p1 += (float2(hash1(id * .013 + floor(time * 40.) * .7), hash1(id * .017 + floor(time * 40.) * .9)) - .5) * .008 * pow(s, 2.2);
                float2 g1 = p1 * K + mid - u.frame.xy, g2 = p2 * K + mid - u.frame.xy, m = (g1 + g2) * .5; float l = length(g1 - g2);
                if (any(max(g1, g2) < -20) || any(min(g1, g2) > u.frame.zw + 20)) return none;
                float size = mix(.75, 1.9, pow(b.x, 6.)) * mix(1., 1.9, saturate(.12 / z)), light = (.25 + 1.5 * pow(b.x, 5.)) * smoothstep(1.02, .8, z) * smoothstep(.02, .06, z);
                float r = length(p1 - V); float3 heat = starshipHeat(3. + 14. * b.y * b.y), col = mix(heat, starshipBow(r) * 1.1, smoothstep(.2, .9, s));
                light *= x < 3 ? smoothstep(0., .8, x) * (.55 + s) : x < 5.2 ? 1.1 : 1.5 * exp(-(x - 5.2) * 3.2);
                light /= 1 + l / 500.;
                return piece(vid, m, float2(l * .5 + size, size), g1 - g2 + float2(1e-3, 0), float4(col * light, 1), u);
            }
        }
        if (kind == away || kind == wake) {
            int sys = int(u.values.x + .5); float seed = u.values.w, belt = starshipSystem(sys, seed, 0).belt, x = starshipX(u);
            // Rocks and ice that we slowly pass.
            if (float(iid) > 2600. * max(belt, .15)) return none;
            bool isMote = float(iid) > 2600. * belt;
            float z = fract(a.x * 3.1 + b.x - x * .0040) * .97 + .03; float2 q = (float2(b.y, a.y) - .5) * float2(9.5, 1.5) + float2(0, -.12 + .25 * (b.y - .5));
            float3 ro = starshipAwayAt(u); float2 p = q * .62 / z - ro.xy * .10 / z, g = p * K + mid - u.frame.xy;
            float pick = hash1(id * .0131), size = (isMote ? .0007 : .0012 + .013 * pow(pick, 9.)) / z * K, fade = smoothstep(1., .75, z) * smoothstep(.03, .09, z);
            fade *= smoothstep(5.2, 7., u.values.z) * smoothstep(1.6, 3.5, starshipSince(u));
            if (any(g < -size * 1.5) || any(g > u.frame.zw + size * 1.5)) return none;
            if (isMote || size < 1.4) return piece(vid, g, float2(max(size, .9)), float2(1, 0), float4(starshipSystem(sys, seed, 0).sun * .16 * fade * min(size * size, 1.), 1), u);
            return piece(vid, g, float2(size * 1.35), float2(1, 0), float4(fade, x * (.05 + .12 * a.y) * (a.x > .5 ? 1. : -1.) + id, z, 2. + a.y), u);
        }
        if (id >= 900) return none;
        float T = u.time.y; float2 o = u.origin.xy - u.frame.xy;
        if (kind == ping) {
            float s = time - .16 - .1 * a.x; if (s < 0 || id > 420) return none;
            float2 side = a.y < .5 ? float2(a.x * 2 - 1, b.x < .5 ? 1. : -1.) : float2(b.x < .5 ? 1. : -1., a.x * 2 - 1), dir = normalize(side + (b - .5));
            float2 at = o + side * u.from.zw + dir * (40. + 230. * b.y) * (1 - exp(-s * 4.)); float light = exp(-s * (3. + 3. * b.x)) * .9;
            return piece(vid, at, float2(1.2 + 16. * exp(-s * 7.), 1.1), dir, float4(starshipBow(b.y * 1.6) * light, 1), u);
        }
        if (kind == done || kind == alert || (kind == act && time > .75)) {
            float s = kind == act ? time - .75 : time - .1; if (s < 0) return none;
            float2 dir = float2(cos(a.x * 6.28318), sin(a.x * 6.28318)); float far = (120. + 1500. * b.x * b.x) * (1 - exp(-s * (1.4 + b.y)));
            float2 at = o + float2(0, 190) + dir * (far + 90.); float state = kind == act ? u.more.w : kind == done ? 1. : 2.;
            float light = exp(-s * (1. + 1.4 * a.y)) * (kind == alert ? 1.1 : .8) * (.7 + .3 * sin(s * 20. + id));
            return piece(vid, at, float2(1.2 + 26. * exp(-s * 5.), 1.2), dir, float4(starshipTone(state) * light, 1), u);
        }
        return none;
    }
    fragment float4 starshipDustLight(Dust in [[stage_in]], constant World &u [[buffer(0)]], texture3d<float> t [[texture(0)]]) {
        if (in.color.a < 1.5) { float w = in.at.y, l = in.at.x; return float4(in.color.rgb * exp(-w * w * 3.) * smoothstep(1., .55, abs(w)) * smoothstep(1., .75, l) * mix(.18, 1., smoothstep(-1., .7, l)), 0); }
        // A rock: feel for its surface along the line of sight.
        float2 d = in.at * 1.35; float seed = in.color.a - 2, r2 = dot(d, d); if (r2 > 1.7) discard_fragment();
        starshipPlace s = starshipSystem(int(u.values.x + .5), u.values.w, 0);
        float2x2 m = turn(in.color.g), m2 = turn(seed * 6. + in.color.g * .37); float3 q; bool hit = false; float z = -1.3, h = 0;
        for (int i = 0; i < 14; i++) {
            q = float3(d, z); q.xz = m * q.xz; q.xy = m2 * q.xy;
            float l = length(q * float3(1., 1.25 + seed * .5, 1.1)); h = .62 + .75 * (starshipN(t, q * .20 + seed * 3., 1.).r - .35) + .16 * (starshipN(t, q * .55 + seed, 1.).a - .5);
            float e = l - h; if (e < .012) { hit = true; break; } z += e * .62; if (z > 1.2) break;
        }
        if (!hit) discard_fragment();
        float3 L = s.L; L.xz = m * L.xz; L.xy = m2 * L.xy;
        float3 q2 = q + L * .07; float a = length(q * float3(1., 1.25 + seed * .5, 1.1)) - h, b = length(q2 * float3(1., 1.25 + seed * .5, 1.1)) - (.62 + .75 * (starshipN(t, q2 * .20 + seed * 3., 1.).r - .35) + .16 * (starshipN(t, q2 * .55 + seed, 1.).a - .5));
        float light = saturate((b - a) / .07); float4 n = starshipN(t, q * 1.3 + seed, 0);
        float3 tone = mix(float3(.30, .26, .22), float3(.50, .54, .60), step(1.5, u.values.x) * step(u.values.x, 2.5)) * (.45 + 1.1 * n.r * n.r * 2.);
        return float4(starshipFilm(tone * s.sun * light * light * .5) * in.color.r, 0);
    }
    """
}

// MARK: - Sounds

enum StarshipSound {
    static let all: [String: @Sendable () -> [Float]] = [
        "enter": { enter() }, "wake": { wake() }, "away": { away() }, "done": { done() }, "alert": { alert() }, "ping": { ping() }, "on": { on() }, "lock": { lock() }, "act": { act() },
    ]
    private static func rise(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    private static func level(_ all: [Float], _ peak: Float) -> [Float] {
        let most = all.reduce(Float(0.0001)) { max($0, abs($1)) }
        return all.map { $0 * peak / most }
    }
    /// Many slightly different voices of one chord, soft at the start.
    private static func chord(_ notes: [Double], _ length: Double, up: Double, down: Double) -> [Float] {
        var parts: [(turn: Double, gain: Double, at: Double)] = []
        for (i, f) in notes.enumerated() {
            let less = 1 + Double(i) * 0.35
            for (k, gain) in [(1.0, 1.0), (1.0031, 0.7), (0.9966, 0.7), (2.002, 0.22)] { parts.append((2 * Double.pi * f * k, gain / less, f * k)) }
        }
        return Tone.make(length, fade: 0.4) { t in
            let shape = min(1, t / up) * exp(-max(0, t - up) / down) * 0.16
            var sum = 0.0
            for one in parts { sum += one.gain * sin(one.turn * t + one.at) }
            return shape * sum
        }
    }
    private static func mix(_ parts: [([Float], at: Double, Float)], _ length: Double) -> [Float] {
        var all = [Float](repeating: 0, count: Int(length * Tone.rate))
        for (samples, at, gain) in parts {
            let from = Int(at * Tone.rate)
            for i in samples.indices where from + i < all.count { all[from + i] += samples[i] * gain }
        }
        return all
    }
    /// A blow so low that it is felt.
    private static func blow(_ from: Double, _ to: Double, _ length: Double) -> [Float] {
        var low = Tone.Voice(), noise = Tone.Noise(5), soft = Tone.Filter()
        return Tone.make(length) { t in
            let f = to + (from - to) * exp(-t * 9)
            return 1.5 * low.next(f) * Tone.pluck(t, up: 0.004, down: length * 0.3) + 1.2 * soft.next(noise.next(), 300 + 3800 * exp(-t * 11)) * Tone.pluck(t, up: 0.002, down: 0.16)
        }
    }
    private static func air(_ length: Double, seed: UInt64, ring: Double = 0.5, _ shape: @escaping (Double) -> (Double, Double)) -> [Float] {
        var noise = Tone.Noise(seed), one = Tone.Filter(), two = Tone.Filter()
        return Tone.make(length) { t in
            let (pitch, loud) = shape(t)
            return loud * two.next(one.next(noise.next(), pitch, ring: ring), pitch * 1.6)
        }
    }
    static func enter() -> [Float] {
        var a = Tone.Voice(), b = Tone.Voice(), c = Tone.Voice(), d = Tone.Voice(), soft = Tone.Filter(), low = Tone.Voice()
        // Engines: they climb, beat against each other, and hold their breath just before the jump.
        let engines = Tone.make(3.0, fade: 0.05) { t in
            let x = t / 3, f = 34 + 92 * x * x * x, loud = (0.10 + 0.9 * x * x) * (1 - rise(2.82, 2.93, t))
            let raw = 0.4 * a.saw(f) + 0.4 * b.saw(f * 1.012) + 0.3 * c.saw(f * 1.5) + 0.15 * d.saw(f * 6.02) * x
            return loud * (1.1 * soft.next(raw, 110 + 2600 * x * x * x, ring: 0.45) * (0.8 + 0.2 * Tone.sine(7 + 16 * x, t)) + 0.6 * low.next(f * 0.5))
        }
        let suck = air(0.55, seed: 11, ring: 0.7) { t in (300 + 4200 * t * t * 3.3, 0.8 * t * t * 3.3 * (1 - rise(0.44, 0.52, t))) }
        let roar = air(2.45, seed: 21, ring: 0.6) { t in (420 + 900 * exp(-t * 3) + 260 * Tone.sine(0.9, t) + 700 * rise(1.6, 2.2, t), 1.1 * min(1, t / 0.05) * (0.8 + 0.2 * Tone.sine(11, t)) * (1 - rise(2.16, 2.24, t))) }
        var e = Tone.Voice(), g = Tone.Voice()
        let hum = Tone.make(2.3, fade: 0.06) { t in (0.45 * e.next(55 + 3 * Tone.sine(5, t)) + 0.2 * g.next(110.7 + 40 * t * t)) * min(1, t / 0.05) }
        let vast = chord([73.42, 110, 146.83, 220, 329.63, 440], 4.2, up: 0.5, down: 1.7)
        let dry = mix([(engines, 0, 0.55), (suck, 2.42, 0.35), (blow(120, 27, 1.9), 3.0, 0.75), (roar, 3.0, 0.62), (hum, 3.0, 0.5), (blow(88, 31, 2.4), 5.2, 0.95), (vast, 5.24, 0.75)], 8.4)
        return level(Tone.room(dry, size: 2.6, wet: 0.34), 0.86)
    }
    static func wake() -> [Float] {
        let up = air(1.6, seed: 31, ring: 0.55) { t in (300 + 2200 * t, 0.7 * rise(0, 0.5, t) * (1 - rise(0.7, 1.5, t))) }
        return level(Tone.room(mix([(up, 0, 0.6), (chord([146.83, 220, 293.66, 440], 2.4, up: 0.35, down: 0.8), 0.1, 0.8)], 2.6), size: 2.0, wet: 0.35), 0.6)
    }
    static func away() -> [Float] {
        let down = air(3.2, seed: 41, ring: 0.4) { t in (900 * exp(-t * 0.9) + 90, 0.7 * rise(0, 0.6, t) * (1 - rise(1.4, 3.1, t))) }
        return level(Tone.room(mix([(down, 0, 0.6), (chord([55, 73.42, 110, 164.81], 4, up: 1.1, down: 1.2), 0, 0.9)], 4), size: 3, wet: 0.4), 0.55)
    }
    static func done() -> [Float] {
        let bells = [(293.66, 0.0), (440.0, 0.14), (587.33, 0.28), (880.0, 0.46)].map { f, at in
            (Tone.make(1.8) { t in 0.5 * Tone.pluck(t, up: 0.006, down: 0.55) * (Tone.sine(f, t) + 0.35 * Tone.sine(f * 2.003, t) * exp(-t * 4) + 0.12 * Tone.sine(f * 5.4, t) * exp(-t * 14)) }, at: at, Float(0.6)) }
        return level(Tone.room(mix(bells + [(chord([146.83, 220], 2.2, up: 0.2, down: 0.8), 0, 0.5)], 2.6), size: 2.2, wet: 0.35), 0.55)
    }
    static func alert() -> [Float] {
        var a = Tone.Voice(), b = Tone.Voice(), soft = Tone.Filter()
        let growl = Tone.make(2.2) { t in
            let beat = exp(-fract(t / 0.8) * 3.2) * (t < 1.6 ? 1 : 0)
            return soft.next(0.6 * a.saw(77.8 - 5 * fract(t / 0.8)) + 0.6 * b.saw(82.4 - 5 * fract(t / 0.8)), 250 + 900 * beat, ring: 0.35) * beat * min(1, fract(t / 0.8) * 60)
        }
        return level(Tone.room(mix([(growl, 0, 0.8), (blow(95, 36, 1.4), 0, 0.8)], 2.3), size: 1.6, wet: 0.3), 0.7)
    }
    private static func fract(_ x: Double) -> Double { x - x.rounded(.down) }
    static func ping() -> [Float] {
        let by = air(0.5, seed: 51, ring: 0.6) { t in (2600 * exp(-t * 6) + 250, 0.9 * min(1, t / 0.015) * exp(-t * 8)) }
        return level(Tone.room(mix([(by, 0, 0.8), (blow(130, 48, 0.6), 0.17, 0.6)], 0.9), size: 0.9, wet: 0.25), 0.6)
    }
    static func on() -> [Float] {
        level(Tone.room(mix([(blow(160, 60, 0.4), 0, 0.35), (chord([220, 329.63, 440], 0.8, up: 0.05, down: 0.25), 0.02, 0.8)], 0.9), size: 1, wet: 0.3), 0.5)
    }
    static func lock() -> [Float] {
        let down = air(0.5, seed: 61, ring: 0.5) { t in (2400 * exp(-t * 9) + 80, min(1, t / 0.01) * exp(-t * 6)) }
        return level(Tone.room(mix([(down, 0, 0.6), (blow(100, 30, 1.1), 0.12, 0.8)], 1.3), size: 1.4, wet: 0.25), 0.65)
    }
    static func act() -> [Float] {
        let go = air(1.1, seed: 71, ring: 0.65) { t in (300 + 3000 * rise(0, 0.7, t), 0.9 * min(1, t / 0.08) * (0.3 + 0.7 * rise(0, 0.6, t)) * (1 - rise(0.72, 0.8, t))) }
        return level(Tone.room(mix([(go, 0, 0.6), (blow(110, 34, 1.3), 0.76, 0.9), (chord([146.83, 220, 329.63], 2, up: 0.2, down: 0.7), 0.8, 0.6)], 2.7), size: 1.9, wet: 0.32), 0.7)
    }
}
