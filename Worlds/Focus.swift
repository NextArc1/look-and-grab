import AppKit

// Focus: one light over black water. It darkens every screen except the one that is looked at.

extension World {
    static var focus: World {
        World(key: "focus", color: NSColor(srgbRed: 0.72, green: 0.86, blue: 1, alpha: 1), second: NSColor(srgbRed: 1, green: 0.76, blue: 0.48, alpha: 1),
              hello: "Everything else can wait.", voice: (0.92, 0.44), board: "Quiet Lights", shader: focusShader,
              enter: 8.8, wake: 3.4, done: 4.2, alert: 4.0, ping: 1.5, act: 2.4, opens: 3.2,
              backRate: 15, panelRate: 24,
              glow: (show: [0.8, 0.55], back: [0.25, 0.25], panel: [0.55, 0.4]),
              dust: [.show: 20000],
              sounds: FocusSound.all,
              marks: { place, content, power, size in place == .panel ? FocusBoard.marks(content, size) : [] },
              write: FocusBoard.write,
              power: { FocusPower($0) })
    }
}

/// Keeps the light on one screen, and counts how long somebody stays there.
@MainActor final class FocusPower: Power {
    private static let dark = 0.78, deepest = 0.9, board = 0.45
    /// Until the others are at their darkest.
    private static let sinks = 1500.0
    /// A shorter look is only a glance.
    private static let glance = 0.4
    /// Shorter stays do not count as focus time.
    private static let counts = 60.0
    private static let saves = !CommandLine.arguments.contains { $0.hasPrefix("--check") }

    private var isRunning = false, isAway = false, isPaused = false
    private var held: Int?
    private var bright: Int?
    private var next: Int?, turn = 0
    private var shown: [Double] = [], shownAt = 0.0, frames: [CGRect] = []
    private var last = 0.0, saved = 0.0, day = 0
    /// Seconds.
    private(set) var stretch = 0.0, today = 0.0, longest = 0.0
    private var beam: Double?, drawn = 0.0
    /// The story of the walk-away scene: when it began, and how many there were. Each begins with another gate.
    private var began: Double?, isNew = false, visits = 0

    override func start() {
        load()
        (isRunning, isAway, last) = (true, false, CACurrentMediaTime())
        bright = host.looked
        light()
    }
    override func stop() {
        turn += 1
        isRunning = false
        shown = []
        host.shade([], over: 0.3)
        save()
    }
    override func left() {
        turn += 1
        (isAway, next, shown, stretch) = (true, nil, [], 0)
        isNew = true
        host.shade([], over: 0.3)
        save()
    }
    override func back() {
        (isAway, last, stretch) = (false, CACurrentMediaTime(), 0)
        if let looked = host.looked { bright = looked }
        light()
    }

    override func look(at screen: Int?) {
        turn += 1
        next = nil
        guard isRunning, !isAway, let screen, screen != bright else { return }
        next = screen
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.glance) { [weak self] in
            guard let self, self.turn == mine, self.isRunning, !self.isAway else { return }
            self.next = nil
            // Nobody seen right now is no reason to go back.
            guard self.host.looked == nil || self.host.looked == screen else { return }
            self.settle(on: screen)
        }
    }
    private func settle(on screen: Int) {
        (bright, stretch) = (screen, 0)
        light()
    }

    override func update(_ content: Board.Content) {
        let now = CACurrentMediaTime(), passed = min(max(now - last, 0), 3)
        last = now
        guard isRunning, !isAway else { return }
        if day != Self.number(of: content.now) { (day, today, longest, stretch) = (Self.number(of: content.now), 0, 0, 0) }
        if let looked = host.looked, looked != bright, next == nil { look(at: looked) }
        if bright != nil {
            let before = stretch
            stretch += passed
            // The first minute counts too, once it is over.
            if stretch >= Self.counts { today += before < Self.counts ? stretch : passed }
            longest = max(longest, stretch)
        }
        if now - saved > 20 { save() }
        light()
    }

    private var wanted: [Double] {
        let screens = host.screens
        if let one = held, !screens.indices.contains(one) { held = nil }
        guard !isPaused, let on = held ?? bright, screens.indices.contains(on) else { return [] }
        let dark = Self.dark + (Self.deepest - Self.dark) * min(stretch / Self.sinks, 1)
        return screens.enumerated().map { $0 == on ? 0 : $1 == host.boardScreen ? Self.board : dark }
    }
    /// Light comes at once and goes slowly.
    private func light() {
        guard isRunning, !isAway else { return }
        let new = wanted, now = CACurrentMediaTime(), places = host.screens.map(\.frame)
        // New screens begin bright, so those are told again.
        if places != frames { (frames, shown) = (places, []) }
        let old = shown.count == places.count ? shown : places.map { _ in 0 }, full = new.isEmpty ? places.map { _ in 0 } : new
        let change = zip(old, full).map { abs($0 - $1) }.max() ?? 0
        guard change >= 0.01 || (now - shownAt > 30 && !new.isEmpty) else { return }
        (shown, shownAt) = (full, now)
        let first = zip(old, full).map { min($0, $1) }
        guard first != old else { return host.shade(new, over: change > 0.1 ? 0.8 : 2) }
        host.shade(first, over: 0.15)
        guard first != full else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { [weak self] in
            guard let self, self.isRunning, !self.isAway, self.shown == full else { return }
            self.host.shade(full, over: 0.8)
        }
    }

    override func news(_ sessions: [Agents.Session]) -> Bool {
        func projects(_ state: Agents.State) -> [String] { sessions.filter { $0.state == state }.map(\.project) }
        let stopped = projects(.stopped)
        // It comes from the live screen, where more can be read.
        let from = host.boardScreen.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        host.effect(stopped.isEmpty ? .done : .alert, at: from, from: nil, size: .zero)
        host.sound(stopped.isEmpty ? "done" : "alert", volume: 0.2)
        if let words = Agents.sentence(.init(finished: projects(.finished), stopped: stopped)) { host.tell(words.replacingOccurrences(of: "A.I.", with: "AI")) }
        return true
    }

    override var commands: [Command] {
        [Command(title: "Lights on: do not darken", heard: ["Lights on"], isOn: isPaused) { [weak self] in self?.pause(self?.isPaused == false) },
         Command(title: "Lights off: darken the others", heard: ["Lights off"], isOn: !isPaused) { [weak self] in self?.pause(false) },
         Command(title: "Hold this screen", heard: ["Hold this screen"], isOn: held != nil) { [weak self] in self?.hold() }]
    }
    private func pause(_ isOn: Bool) {
        isPaused = isOn
        host.tell(isOn ? "All screens stay bright" : "Only your screen is bright")
        light()
        host.refresh()
    }
    private func hold() {
        if held != nil {
            held = nil
            if let looked = host.looked, looked != bright { settle(on: looked) }
            host.tell("The light follows you again")
        } else if let screen = host.looked ?? bright, host.screens.indices.contains(screen) {
            held = screen
            host.effect(.act, at: CGPoint(x: host.screens[screen].frame.midX, y: host.screens[screen].frame.midY), from: nil, size: .zero)
            host.sound("on", volume: 0.4)
            host.tell("This screen stays bright")
        }
        light()
        host.refresh()
    }

    // Where the line of light stands (in points among all screens), how full the current hour of focus is, how much of four hours is done today, held.
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        let all = host.screens.map(\.frame), whole = all.dropFirst().reduce(all.first ?? .zero) { $0.union($1) }
        let on = held ?? bright ?? host.looked
        var goal = on.flatMap { all.indices.contains($0) ? Double(all[$0].midX) : nil } ?? Double(whole.midX)
        // Alone, it goes to the lowest screen: there is the most water.
        if isAway { goal = Double(all.min { $0.minY < $1.minY }?.midX ?? whole.midX) }
        if isNew { (isNew, began, visits) = (false, time, visits + (began == nil ? 0 : 1)) }
        let passed = min(max(time - drawn, 0), 0.5), slow = isAway ? 0.5 : 5
        drawn = max(drawn, time)
        let at = beam.map { $0 + (goal - $0) * (1 - exp(-passed / slow)) } ?? goal
        beam = at
        return (SIMD4(Float(at), Float(min(stretch / 3600, 1)), Float(min(today / 14400, 1)), held == nil ? 0 : 1),
                began.map { SIMD4(Float(max(0, time - $0)), Float(visits % 15), 1, 0) } ?? SIMD4())
    }

    private static func number(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }
    private func load() {
        day = Self.number(of: Date())
        guard Self.saves, UserDefaults.standard.integer(forKey: "focusDay") == day else { return }
        today = UserDefaults.standard.double(forKey: "focusSeconds")
        longest = UserDefaults.standard.double(forKey: "focusLongest")
    }
    private func save() {
        saved = CACurrentMediaTime()
        guard Self.saves, day != 0 else { return }
        UserDefaults.standard.set(day, forKey: "focusDay")
        UserDefaults.standard.set(today.rounded(), forKey: "focusSeconds")
        UserDefaults.standard.set(longest.rounded(), forKey: "focusLongest")
    }

    /// For the pictures: "none", "one" and "many" are made by the board.
    override func pretend(_ what: String) {
        switch what {
        case "none", "one", "many": FocusBoard.pretended = what
        case "new": (stretch, today, longest) = (12, 0, 12)
        case "hold": held = 0
        default: (stretch, today, longest) = (1480, 8040, 3130)
        }
    }
}

/// The words of the live screen, and where its lights hang.
@MainActor enum FocusBoard {
    static var pretended = ""
    static let most = 12

    /// Only a check changes something here.
    private static func sessions(_ content: Board.Content) -> [Agents.Session] {
        switch pretended {
        case "none": return []
        case "one": return Array(content.sessions.prefix(1))
        case "many":
            return (0..<14).compactMap { n in
                content.sessions.isEmpty ? nil : content.sessions[n % content.sessions.count]
            }
        default: return content.sessions
        }
    }
    /// From the lower left: the lights, and how wide the words next to them may be.
    static func places(_ count: Int, _ size: CGSize) -> [(at: CGPoint, wide: CGFloat)] {
        let u = min(size.width / 1920, size.height / 1080), many = min(count, most)
        guard many > 0 else { return [] }
        let columns = many <= 4 ? many : many <= 6 ? 3 : 4, rows = (many + columns - 1) / columns
        let left = columns == 1 ? size.width * 0.385 - 40 * u : columns == 2 ? 290 * u : 96 * u, cell = (size.width - left - 56 * u) / CGFloat(columns)
        let top = size.height * (rows == 2 ? 0.875 : 0.915), low = size.height * (rows == 2 ? 0.555 : 0.505)
        return (0..<many).map { n in
            let column = n % columns, row = n / columns
            // Like lamps on threads: none as high as the next, and the lower ones hang in front.
            let swing = [0.35, -0.7, 0.75, -0.25][column % 4]
            let step = rows == 1 ? 0 : (top - low) / CGFloat(rows - 1)
            let y = rows == 1 ? size.height * 0.70 + swing * 110 * u : top - step * CGFloat(row) + swing * (rows == 2 ? 46 : 16) * u
            return (CGPoint(x: left + cell * CGFloat(column) + CGFloat(rows - 1 - row) * 13 * u, y: y - (rows == 2 ? 10 * u : 0)), min(cell - 62 * u, 620 * u))
        }
    }
    /// Two for each light: where it is, its state and how far it got; its own number, sub-agents, how wide its words are, and minutes since its last word.
    static func marks(_ content: Board.Content, _ size: CGSize) -> [SIMD4<Float>] {
        let all = sessions(content)
        return zip(all, places(all.count, size)).flatMap { one, place -> [SIMD4<Float>] in
            let state: Float = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2
            return [SIMD4(Float(place.at.x), Float(place.at.y), state, Float(one.progress ?? -1)),
                    SIMD4(World.seed(one.id), Float(one.helpers), Float(place.wide), Float(max(0, content.now.timeIntervalSince(one.date) / 60)))]
        }
    }
    /// "2 h 14 min"
    static func long(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func write(_ canvas: Canvas, _ content: Board.Content, _ power: Power) {
        let u = canvas.unit, w = canvas.size.width, all = sessions(content), power = power as? FocusPower
        let white = NSColor(srgbRed: 0.93, green: 0.96, blue: 1, alpha: 1), soft = NSColor(srgbRed: 0.68, green: 0.75, blue: 0.85, alpha: 1)
        let ice = NSColor(srgbRed: 0.70, green: 0.87, blue: 1, alpha: 1), gold = NSColor(srgbRed: 1, green: 0.79, blue: 0.52, alpha: 1), red = NSColor(srgbRed: 1, green: 0.52, blue: 0.40, alpha: 1)
        for (one, place) in zip(all, places(all.count, canvas.size)) {
            let x = place.at.x + 40 * u, y = place.at.y
            let tone = one.isWaiting ? gold : one.state == .working ? ice : one.state == .finished ? white : red
            canvas.text(one.title, Canvas.font(28 * u, .medium), white, x: x, y: y - 9 * u, wide: place.wide)
            canvas.text(Say.state(one, at: content.now), Canvas.font(20.5 * u, .regular), tone, x: x, y: y - 42 * u, wide: place.wide)
            canvas.text(one.project + (one.doing.map { "  \u{00B7}  " + $0 } ?? ""), Canvas.font(19 * u, .regular), soft, x: x, y: y - 71 * u, wide: place.wide)
        }
        if all.isEmpty { canvas.text("No AIs at work", Canvas.font(34 * u, .light), soft, x: w / 2, y: canvas.size.height * 0.60, .center, spread: 1 * u) }
        if all.count > most { canvas.text("and \(all.count - most) more", Canvas.font(20 * u), soft, x: w - 70 * u, y: 316 * u, .right) }

        let left = 96 * u, middle = w * 0.385, right = w * 0.70
        canvas.text(Say.clock(content.now), Canvas.font(138 * u, .thin), white, x: left - 8 * u, y: 150 * u, spread: -2 * u)
        canvas.text(Say.day(content.now), Canvas.font(27 * u, .regular), white, x: left, y: 98 * u, wide: middle - left - 30 * u)
        canvas.text("Processor \(Say.percent(content.processor))    Memory \(Say.percent(content.memory))", Canvas.font(20 * u), soft, x: left, y: 58 * u)

        canvas.text("Focus today", Canvas.font(22 * u, .medium), gold, x: middle, y: 262 * u)
        canvas.text(long(power?.today ?? 0), Canvas.font(80 * u, .thin), white, x: middle - 4 * u, y: 170 * u, wide: right - middle - 40 * u, spread: -1 * u)
        canvas.text("Longest stretch \(long(power?.longest ?? 0))", Canvas.font(24 * u), white, x: middle, y: 98 * u, wide: right - middle - 40 * u)
        canvas.text("On this screen now \(long(power?.stretch ?? 0))", Canvas.font(20 * u), soft, x: middle, y: 58 * u, wide: right - middle - 40 * u)

        canvas.text("Next", Canvas.font(22 * u, .medium), gold, x: right, y: 262 * u)
        if content.events.isEmpty {
            canvas.text(content.knowsCalendar ? "Nothing else today" : "No calendar", Canvas.font(26 * u), soft, x: right, y: 212 * u)
        }
        for (n, event) in content.events.prefix(3).enumerated() {
            let y = (212 - CGFloat(n) * 67) * u
            canvas.text(event.title, Canvas.font(26 * u, .medium), white, x: right, y: y, wide: w - right - 80 * u)
            canvas.text(Say.time(event.start), Canvas.font(20 * u), soft, x: right, y: y - 28 * u)
        }
    }
}

private enum FocusSound {
    static let all: [String: @Sendable () -> [Float]] = ["enter": enter, "wake": wake, "away": away, "done": done, "alert": alert, "ping": ping, "on": on, "lock": lock]

    /// A drop in water: the air in it sings higher and higher as it gets smaller.
    private struct Drop {
        var voice = Tone.Voice(), low = Tone.Voice()
        let pitch: Double, down: Double
        init(_ pitch: Double, down: Double) { (self.pitch, self.down) = (pitch, down) }
        mutating func next(_ t: Double) -> Double {
            guard t >= 0, t < down * 9 else { return 0 }
            let rise = 1 + 0.55 * (1 - exp(-t / 0.05))
            return voice.next(pitch * rise) * Tone.pluck(t, up: 0.003, down: down) + 0.3 * low.next(pitch * 0.5) * Tone.pluck(t, up: 0.01, down: down * 2)
        }
    }
    /// Slow open tones, a little out of tune with each other.
    private struct Pad {
        var voices: [Tone.Voice], pitches: [Double]
        init(_ pitches: [Double]) { self.pitches = pitches.flatMap { [$0, $0 * 1.0035] }; voices = self.pitches.map { _ in Tone.Voice() } }
        mutating func next() -> Double {
            var sum = 0.0
            for i in voices.indices { sum += voices[i].next(pitches[i]) / (1 + Double(i / 2) * 0.5) }
            return sum / Double(voices.count) * 1.6
        }
    }

    /// Cuts it off after some seconds, without a click.
    private static func ending(_ all: [Float], _ seconds: Double) -> [Float] {
        let count = min(all.count, Int(seconds * Tone.rate)), fade = Int(Tone.rate)
        return (0..<count).map { all[$0] * min(1, Float(count - $0) / Float(fade)) }
    }
    @Sendable static func enter() -> [Float] {
        let end = 3.9, lands = 5.6
        var hiss = Tone.Noise(3), ticks = Tone.Noise(5), a = Tone.Filter(), b = Tone.Filter(), low = Tone.Filter()
        var rises = (0..<5).map { _ in Tone.Voice() }, buzz = [Tone.Voice(), Tone.Voice(), Tone.Voice()], deep = Tone.Voice()
        var tick = 0.0, ring = 0.0, pitch = 900.0, beep = Tone.Voice(), high = Tone.Voice()
        var first = Tone.make(end, fade: 0.004) { t in
            let grow = pow(t / end, 1.7), pull = max(0, (t - 2.4) / 1.5), n = hiss.next()
            // More and more small pieces that touch each other.
            if ticks.next() > 1 - 0.0008 * (0.8 + 4 * grow) { tick = 1; pitch = 1500 + 3600 * abs(ticks.next()) }
            tick *= 0.9985
            // Glass: tones that do not belong together.
            ring = (beep.next(pitch) + 0.6 * high.next(pitch * 1.587)) * tick * 0.6
            let crack = n * (Tone.pluck(t, up: 0.001, down: 0.05) + 0.5 * Tone.pluck(t - 0.09, up: 0.001, down: 0.03) + 0.6 * Tone.pluck(t - 0.31, up: 0.001, down: 0.07))
            _ = a.next(n, 300 + 2600 * grow + 3500 * pull * pull, ring: 0.55)
            let body = low.next(n, 90 + 200 * grow)
            _ = b.next(n, 500 * pow(12, pull), ring: 0.85)
            var up = 0.0
            for i in rises.indices { up += rises[i].next(55 * pow(2, Double(i) + t * 0.28 + pull * pull * 1.6)) * exp(-pow(Double(i) - 2 + t * 0.2, 2) * 0.4) }
            let crowd = buzz[0].saw(61.7) + buzz[1].saw(92.9) + buzz[2].saw(65.1 + 20 * grow)
            return crack * 0.55 + ring * 0.20 + a.middle * 0.30 * grow + body * 1.1 * grow + b.middle * 0.7 * pull * pull + up * 0.20 * grow + crowd * 0.025 * grow + deep.next(38 + 30 * pull) * 0.5 * grow
        }
        first = Array(Tone.room(first, size: 0.9, wet: 0.22).prefix(Int(end * Tone.rate)))
        // It stops within a few thousandths of a second, and then there is nothing at all.
        for i in 0..<160 { first[first.count - 1 - i] *= Float(i) / 160 }
        var drop = Drop(610, down: 0.10), second = Drop(1010, down: 0.05), floor = Tone.Voice(), pad = Pad([82.4, 123.5, 185, 247, 370]), water = Tone.Noise(9), wash = Tone.Filter()
        let after = Tone.make(3.0, fade: 1.2) { t in
            let wave = max(0, 1 - abs(t - 0.95) / 0.95)
            return drop.next(t) * 0.55 + second.next(t - 0.13) * 0.16 + floor.next(34 + 26 * exp(-t * 7)) * 0.9 * Tone.pluck(t, up: 0.008, down: 0.75)
                + pad.next() * 0.42 * min(t / 0.7, 1) * exp(-max(0, t - 0.8) / 1.1) + wash.next(water.next(), 200 + 900 * wave) * 0.35 * wave * wave
        }
        return first + [Float](repeating: 0, count: Int((lands - end) * Tone.rate)) + ending(Tone.room(after, size: 2.6, wet: 0.42), 3.6)
    }
    @Sendable static func wake() -> [Float] {
        var pad = Pad([123.5, 185, 247, 370]), drop = Drop(700, down: 0.08), deep = Tone.Voice(), noise = Tone.Noise(4), wash = Tone.Filter()
        return Tone.room(Tone.make(2.6, fade: 1) { t in
            let wave = max(0, 1 - abs(t - 0.8) / 0.8)
            return drop.next(t) * 0.35 + pad.next() * 0.45 * min(t / 0.5, 1) * exp(-max(0, t - 0.6) / 0.8) + deep.next(41) * 0.5 * Tone.pluck(t, up: 0.02, down: 0.6) + wash.next(noise.next(), 250 + 800 * wave) * 0.28 * wave
        }, size: 2.2, wet: 0.4)
    }
    @Sendable static func away() -> [Float] {
        var pad = Pad([61.7, 92.5, 123.5, 277]), drop = Drop(520, down: 0.13), deep = Tone.Voice()
        return Tone.room(Tone.make(5, fade: 2) { t in
            pad.next() * 0.5 * min(t / 1.6, 1) * exp(-max(0, t - 2) / 1.4) + drop.next(t - 2.6) * 0.34 + deep.next(36) * 0.45 * Tone.pluck(t - 2.6, up: 0.01, down: 0.8)
        }, size: 3, wet: 0.45)
    }
    @Sendable static func done() -> [Float] {
        var a = Drop(760, down: 0.09), pad = Pad([247, 370, 494])
        return Tone.room(Tone.make(1.8, fade: 0.8) { t in a.next(t) * 0.45 + pad.next() * 0.24 * min(t / 0.25, 1) * exp(-t / 0.7) }, size: 2, wet: 0.4)
    }
    @Sendable static func alert() -> [Float] {
        var a = Tone.Voice(), b = Tone.Voice(), c = Tone.Voice()
        return Tone.room(Tone.make(2.4, fade: 0.6) { t in
            let second = t - 0.62, beat = Tone.pluck(t, up: 0.012, down: 0.32) + Tone.pluck(second, up: 0.012, down: 0.5)
            // Two notes that rub against each other, falling.
            return beat * (a.next(174.6 - 9 * t) * 0.42 + b.next(185 - 14 * t) * 0.34 + c.next(48) * 0.6)
        }, size: 1.8, wet: 0.35)
    }
    @Sendable static func ping() -> [Float] {
        var drop = Drop(640, down: 0.07), deep = Tone.Voice(), noise = Tone.Noise(8), air = Tone.Filter()
        return Tone.room(Tone.make(0.7, fade: 0.2) { t in
            drop.next(t - 0.02) * 0.5 + deep.next(52 + 40 * exp(-t * 20)) * 0.6 * Tone.pluck(t, down: 0.16) + air.next(noise.next(), 700) * 0.3 * Tone.pluck(t, up: 0.01, down: 0.07)
        }, size: 1.2, wet: 0.3)
    }
    @Sendable static func on() -> [Float] {
        var a = Drop(560, down: 0.08), b = Drop(840, down: 0.1), pad = Pad([185, 277])
        return Tone.room(Tone.make(0.8, fade: 0.3) { t in a.next(t) * 0.35 + b.next(t - 0.14) * 0.35 + pad.next() * 0.2 * min(t / 0.1, 1) * exp(-t / 0.3) }, size: 1.4, wet: 0.35)
    }
    @Sendable static func lock() -> [Float] {
        var deep = Tone.Voice(), noise = Tone.Noise(6), air = Tone.Filter(), pad = Pad([92.5, 138.6])
        return Tone.room(Tone.make(1.0, fade: 0.4) { t in
            let shut = min(t / 0.28, 1)
            return air.next(noise.next(), 1800 * (1 - shut) + 90) * 0.7 * shut * exp(-max(0, t - 0.28) * 14) + deep.next(46) * 0.85 * Tone.pluck(t - 0.26, up: 0.01, down: 0.2) + pad.next() * 0.2 * exp(-t / 0.35)
        }, size: 1.5, wet: 0.3)
    }
}

private let focusShader = """
// Lengths below are in 1080 points, x from the middle of all screens, y from the horizon.
constant float focusFoot = .165;   // how far under the horizon the light stands on the water
constant float focusFar = 1.5;

float focusSq(float x) { return x * x; }
float3 focusSq(float3 x) { return x * x; }
float focusHorizon(constant World &u) { return u.all.y + u.all.w * (u.all.w > u.frame.w * 1.5 ? .69 : .43); }
float3 focusTint(float t) {
    float3 all[5] = { float3(.66, .83, 1.), float3(1., .79, .54), float3(1., .60, .60), float3(.69, .62, 1.), float3(.48, .93, .90) };
    float k = fract(t / 3600.) * 5.; int i = int(k);
    return mix(all[i], all[(i + 1) % 5], smoothstep(.55, 1., fract(k)));
}
// Everything about the light in one moment.
struct FocusAir { float3 tint; float x, wide, core, haze, t, bead, dawn, reach, end; };

FocusAir focusAir(constant World &u, float t) {
    FocusAir a;
    a.tint = focusTint(t);
    a.x = (u.values.x - (u.all.x + u.all.z * .5)) / 1080.;
    // From a hair to a curtain and back, in nine minutes.
    float open = .5 - .5 * cos(t * .0116);
    a.wide = .0026 + .056 * pow(open, 3.);
    a.core = 1. / (1. + a.wide * 9.);
    a.haze = 1; a.t = t; a.end = 0; a.dawn = 0; a.reach = 0;
    // The drop on its way: how high over the water, or -1.
    float fall = fract(t / 27.) * 27. - 25.6;
    a.bead = fall > 0 ? 1.7 * (1 - (fall / 1.4) * (fall / 1.4)) : -1.;
    return a;
}
// A line that shines into haze gets weaker as 1 / distance.
float focusField(float dx) { return .027 / (dx + .055) + .085 * exp(-dx * .62) + .030; }

// The line itself: what is seen `h` over the water, `dx` beside it. A hot core, threads and mist inside, and no edge anywhere.
float3 focusBeam(float dx, float h, FocusAir a, float px, int fine) {
    if (h < a.end) return float3(0);
    float w = max(a.wide, px), open = smoothstep(.004, .035, a.wide);
    float slow = noise2(float2(dx * 9. + a.t * .03, h * 1.7 + a.t * .05)), quick = noise2(float2(dx * 38. - a.t * .06, h * 6.5 + a.t * .13));
    float smoke = .35 + 1.25 * slow * (.45 + 1.1 * quick);
    if (fine > 0) {
        float2 m = float2(dx * 15., h * 3.1 + a.t * .085);
        float mist = fbm2(m + float2(slow, quick) * 1.7);
        smoke = mix(smoke, .10 + 3.0 * mist * mist, open);
    }
    // The core wanders a little inside the wide light.
    float lean = open * w * ((slow - .5) * .9 + (noise2(float2(a.t * .04, h * .7)) - .5) * .8), d = abs(dx - lean), wide = abs(dx + lean * .4) / (w * (.80 + .55 * slow));
    float veil = exp(-wide * wide * .9) * .62 + exp(-wide * 1.15) * .20;
    float hot = exp(-d * d / (px * px * 2.4 + w * w * .012));
    float threads = 0;
    if (fine > 0) {
        float n = noise2(float2(dx / w * 2.6 + slow * 1.6 + 7., h * .55 - a.t * .035)), k = noise2(float2(dx / w * 6.5 - quick * 1.1, h * .9 + a.t * .05));
        threads = (pow(1 - abs(2 * n - 1), 10.) * .55 + pow(1 - abs(2 * k - 1), 12.) * .30) * exp(-wide * wide * .8) * open;
    }
    float3 c = a.tint * (veil * mix(1., .52, open) * smoke) + mix(a.tint, float3(1), .5) * (hot * mix(1.55, .80, open) * (.55 + .6 * smoke) + threads * (.25 + .7 * smoke));
    c += a.tint * (.011 / (d + .006 + w * .6)) * smoke * .50;
    if (a.bead > -.5) {
        float s = h - a.bead;
        c += mix(a.tint, float3(1), .7) * exp(-d * d / (px * px * 7.)) * (exp(-s * s * 26000.) * 9. + step(0., s) * exp(-s * 9.) * 1.4);
        c += a.tint * .05 * exp(-length(float2(dx, s)) * 16.);
    }
    return c * smoothstep(a.end, a.end + .02, h + .02);
}
float focusRidge(float x, float n) {
    return noise2(float2(x * 1.1 + n * 31., n)) * .62 + noise2(float2(x * 3.7 + n * 17., n + 3.)) * .25 + noise2(float2(x * 12. + n * 7., n + 5.)) * .085 + noise2(float2(x * 47., n)) * .022;
}
// The air over the water. `q.y` up from the horizon.
float3 focusSky(float2 q, FocusAir a, int fine, float blur) {
    float dx = abs(q.x - a.x), up = max(q.y, 0.);
    float2 m = float2(q.x * .75 + a.t * .0085, up * 1.9 - a.t * .0031);
    float fog;
    if (fine > 0) {
        // Smoke that curls: noise bent by noise, two times.
        float2 bend = float2(fbm2(m * 1.5 + 9.), fbm2(m * 1.5 + float2(31., a.t * .006)));
        fog = fbm2(m * 1.9 + bend * 1.9);
        float2 curl = float2(q.x - a.x, up) * 5.5 + bend * 3.2 - float2(0, a.t * .055);
        fog += (fbm2(curl) - .48) * .75 * exp(-dx * 3.);
        fog = max(fog, 0.);
    } else fog = noise2(m * 1.6 + noise2(m * 1.7 + 9.) * .9) * .62 + .16;
    fog = .16 + 3.4 * fog * fog;
    float low = .42 + .58 * exp(-up * 2.1), field = (.027 / (dx + .055 + a.wide * 2.2) + .085 * exp(-dx * .62) + .030) * a.haze;
    float3 far = mix(a.tint, float3(.30, .47, .82), smoothstep(.0, 1.9, dx) * .8);
    float3 c = far * field * fog * low * 1.10;
    c += float3(.030, .050, .092) * exp(-up * 1.4) * (.55 + .45 * fog);
    // Dawn: thin and white at the horizon, then gold, rose, and the blue of the shadow of the Earth.
    if (a.dawn > 0) {
        float in_ = smoothstep(a.reach + .5, a.reach - .9, dx), y = up;
        float3 d = float3(1., .93, .80) * exp(-y * 95.) * 1.3 + float3(1., .52, .20) * exp(-y * 15.) * .62 + float3(.86, .26, .30) * exp(-y * 6.) * .30 + float3(.16, .20, .48) * exp(-y * 2.2) * .28;
        // Behind the line it steps back, or both would burn out to one white patch.
        c += d * a.dawn * in_ * (.72 + .25 * min(fog, 1.6)) * mix(.30, 1., smoothstep(.0, .42, dx));
    }
    if (up < .19) {
        int many = fine > 0 ? 4 : 2;
        for (int i = 0; i < many; i++) {
            float n = float(i) / float(many - 1), h = mix(.060, .008, n) + mix(.095, .030, n) * focusRidge(q.x * mix(1., 1.9, n) + 40., n * 3. + 1.);
            float in_ = smoothstep(h + .0009 + blur, h - .0009 - blur, up);
            // Further away there is more haze in between, and it lies lowest.
            float3 haze = far * (field * .30 + .022) * mix(1., .30, n) * (.35 + .65 * exp(-up * 26.)) * (.6 + .4 * fog);
            c = mix(c, c * mix(.40, .06, n) + haze, in_);
        }
    }
    return c;
}
// Slopes of the rings of one drop. Short waves run ahead, the middle is calm again, and the short ones die first.
float2 focusRings(float2 at, float2 from, float age, float foot) {
    float2 d = at - from; float r = length(d) + 1e-4, v = r / (age * .47 + .02);
    if (v > 1.15 || age <= 0) return float2(0);
    float k = 135. * v * v + 5.;
    float life = smoothstep(.10, .30, v) * smoothstep(1.15, .85, v) * exp(-k * k * .000085 * age) * exp(-age * .20) * exp(-k * k * foot * foot * .35);
    return d / r * (cos(r * (45. * v * v + 5.) - age * 2.) * life * .34 / (.35 + sqrt(r)));
}
float2 focusStray(float n, float lane, constant World &u) {
    float2 h = hash22(float2(n + 3., lane * 7. + 1.));
    float low = (focusHorizon(u) - u.all.y) / 1080.;
    float e = mix(.13, low * .92, h.y * h.y);
    return float2((h.x - .5) * u.all.z / 1080. / e, focusFar / e);
}
// All of it: `p` in lengths of 1080 points. `fine` 0 is for behind windows.
float3 focusScene(float2 p, FocusAir a, constant World &u, int fine, float px) {
    float dx = p.x - a.x;
    float3 c;
    if (p.y >= 0) {
        c = focusSky(p, a, fine, 0.);
    } else {
        float e = max(-p.y, .0012), t = 1. / e;
        float2 at = float2(p.x * t, focusFar * t);
        float foot = t * t * focusFar * px, side = t * px;
        // A little wind, in patches, and mirror-smooth in between. `s`: slopes of what can be seen, `rough`: what is too small.
        float2 s = float2(0);
        float calm = .18 + 1.25 * smoothstep(.30, .80, noise2(at * float2(.16, .30) + a.t * .017)), rough = .10;
        for (int i = 0; i < (fine > 0 ? 4 : 2); i++) {
            float f = i == 0 ? 2.3 : i == 1 ? 7.5 : i == 2 ? 21. : 55.;
            float2 w = at * float2(f * .42, f) + float2(a.t * .10, -a.t * .30) * (1. + float(i) * 1.3) + float(i) * 13.;
            float g = exp(-f * f * foot * foot * 1.2), high = (i == 0 ? .022 : i == 1 ? .034 : i == 2 ? .052 : .046) * calm;
            s += (float2(noise2(w), noise2(w + 71.)) - .5) * high * g;
            rough += (1 - g) * high * 6.;
        }
        // The drop that runs down the light.
        float2 stands = float2(a.x, focusFar) / focusFoot;
        s += focusRings(at, stands, fract(a.t / 27.) * 27., foot) * 1.35;
        for (int i = 0; i < (fine > 0 ? 4 : 1); i++) {
            float every = 13. + float(i) * 5.7, k = a.t / every + float(i) * .37;
            float age = fract(k) * every;
            s += focusRings(at, focusStray(fmod(floor(k), 997.), float(i), u), age, foot);
        }
        float steep = length(s), slant = e / sqrt(e * e + focusFar * focusFar * .45 + p.x * p.x * .1);
        float mirror = .30 + .70 * pow(1 - saturate(slant), 3.6);
        // Far away a pixel holds many waves: what they mirror melts into upright, soft light.
        float still = smoothstep(.05, .42, e), lift = s.y * 2.2 * still, blur = .010 + .030 * smoothstep(0., .22, e);
        float2 q = float2(p.x + s.x * (1.1 + e) * still, sqrt(focusSq(e + lift) + .00006));
        c = focusSky(q, a, 0, blur) * mirror;
        // Rings catch light from the line, also far from it.
        float turn_ = s.x * 4.2, gl = exp(-focusSq((abs(dx) - abs(turn_)) / .06)) * smoothstep(.012, .10, steep) * step(dx * s.x, 0.);
        c += mix(a.tint, float3(1), .3) * gl * .16 * a.haze;
        c += a.tint * focusField(abs(dx)) * a.haze * (smoothstep(.02, .22, abs(s.y)) * .55 + max(s.y, 0.) * 1.6) * (.35 + .65 * mirror);
        FocusAir b = a; b.wide = a.wide + px * .5 + .0030 * rough;
        // The line breaks into short bright pieces. Several looks at once make them soft.
        float3 line = float3(0);
        int looks = fine > 0 ? 9 : 2;
        float soft = px * 1.5 + (fine > 0 ? .0042 : .011) * smoothstep(.15, .9, e);
        for (int i = 0; i < looks; i++) {
            float2 w = at * float2(9., 34.) + float2(a.t * .35, -a.t * .9) + float(i) * 37.;
            float more = (noise2(w) - .5) * (.055 * rough + .030 * calm * smoothstep(.2, .8, e)) * (fine > 0 ? 1. : .5);
            line += focusBeam(dx + (s.x + more) * (1.5 + e * .5), e + s.y * 1.5 - focusFoot, b, soft, 0);
        }
        c += line / float(looks) * (fine > 0 ? 1. : .6) * (mirror * .95 + .10) * smoothstep(focusFoot - .004, focusFoot + .004, e);
        // Where it stands, the water is lit.
        float2 pool = float2(dx, (e - focusFoot) * 5.5);
        c += a.tint * (.0045 / (dot(pool, pool) + .0035)) * .20 * (1 + steep * 12.) * step(a.end, .01);
    }
    if (p.y > -focusFoot) c += focusBeam(dx, p.y + focusFoot, a, px, fine);
    // Mist on the water, in front of the horizon: three sheets, the nearest drifts fastest.
    for (int i = 0; i < (fine > 0 ? 3 : 1); i++) {
        float n = float(i), y = p.y + .012 + .055 * n, near = exp(-y * y * (y > 0 ? 210. : 90.) / (1. + n * 1.4));
        if (near < .01) continue;
        float2 m = float2(p.x * (1.7 - .35 * n) - a.t * (.007 + .008 * n) + n * 17., p.y * (11. - 2. * n) + a.t * .008);
        float bank = fine > 0 ? fbm2(m + noise2(m * 2.3 - a.t * .02) * .8) : noise2(m) * .6 + .15;
        bank = smoothstep(.30, .85, bank) * near;
        float3 lit = mix(a.tint, float3(.42, .60, .92), smoothstep(0., 1.9, abs(dx)) * .7) * (focusField(abs(dx)) * a.haze * .95 + .012) + float3(.9, .5, .3) * a.dawn * .22 * smoothstep(a.reach + .5, a.reach - .9, abs(dx));
        c = mix(c, lit, bank * .62);
    }
    return c;
}
// ---- While nobody is there: a story of eight minutes ---------------------------
// A line of light. It opens into a gate, and another day shines through. Rays walk over the water. Small lights rise and
// become a large animal. The sky answers. The gate closes, and it begins again with another gate, color and animal.
constant float focusLong = 480.;
constant float focusStand = 1.5 / focusFoot;   // how far away the gate stands; the eye is 1 above the water
struct FocusTale { float3 tint, warm; float x, t, s, open, sweep, sky, slit, end, haze, bead; float2 size; float4 aim; int form, n; };

float3 focusHue(int n) {
    float3 all[5] = { float3(1., .76, .47), float3(.45, .88, .96), float3(1., .55, .50), float3(.70, .64, 1.), float3(.60, .94, .72) };
    return all[n % 5];
}
FocusTale focusTale(constant World &u) {
    FocusTale a; a.t = u.time.z;
    float story = u.more.z > 0 ? u.more.x : fmod(a.t + 440., 7200.);
    a.n = int(floor(story / focusLong)) + int(u.more.y); a.s = fmod(story, focusLong);
    if (u.more.z <= 0) a.n -= 3;
    a.n = max(a.n, 0); a.form = a.n % 3;
    float s = a.s;
    a.tint = mix(focusHue(a.n), focusHue(a.n + 1), smoothstep(452., 478., s));
    a.warm = mix(a.tint, float3(1., .80, .56), .45);
    a.x = (u.values.x - (u.all.x + u.all.z * .5)) / 1080.;
    a.open = smoothstep(11., 82., s) * (1 - smoothstep(396., 456., s));
    a.sweep = smoothstep(108., 134., s) * (1 - smoothstep(206., 234., s));
    a.sky = smoothstep(338., 380., s) * (1 - smoothstep(452., 478., s));
    a.slit = 1 - smoothstep(.0, .22, a.open);
    a.size = float2(.003 + (a.form == 2 ? .29 : .225) * a.open, .60 + .8 * a.slit * a.slit);
    // Where the rays point, seen from above: 0 is toward the eye.
    float w = a.t * .052;
    a.aim = float4(1.02 + .42 * sin(w), 1.30 + .30 * sin(w * .73 + 2.), -1.05 + .42 * sin(w * .87 + 4.), -1.34 + .26 * sin(w * .61 + 1.));
    a.end = -.01; a.haze = 1;
    float fall = fract((s + 13.) / 40.) * 40. - 38.6;
    a.bead = fall > 0 && a.slit > .5 ? 1.7 * (1 - (fall / 1.4) * (fall / 1.4)) : -1.;
    return a;
}
// Where the gate is open. `q.y` over the water. Below 0 is inside.
float focusGate(float2 q, FocusTale a) {
    float W = a.size.x, H = a.size.y, x = abs(q.x);
    if (a.form == 0) { float c = H - W; return q.y < c ? x - W : length(float2(x, q.y - c)) - W; }
    if (a.form == 1) { float c = H - 1.483 * W; return q.y < c ? x - W : length(float2(x + .6 * W, q.y - c)) - 1.6 * W; }
    float R = .30; float2 e = float2(x / W, (q.y - R * .94) / R);
    return (length(e) - 1) * min(W, R);
}
// How much light a place beside the gate gets.
float focusGlow(float dx, FocusTale a) { return (.030 / (dx + .07 + a.size.x * .8) + .12 * exp(-dx * .50) + .050) * (.55 + .75 * a.open) * a.haze; }

// The day behind the gate: sun, high clouds, mountains, a sea.
float3 focusBeyond(float2 p, FocusTale a, bool fine) {
    float dx = p.x - a.x; float2 sun = float2(-.05 + .10 * smoothstep(60., 420., a.s), .045 + .12 * smoothstep(60., 300., a.s));
    float up = abs(p.y);
    float3 low = mix(a.tint, float3(1., .90, .74), .55), high = a.tint * a.tint * .30 + float3(.05, .11, .24);
    float3 c = mix(low * .78, high, smoothstep(-.02, .46, up));
    float2 d = float2(dx, up) - sun; float r = length(d);
    c += low * (.0035 / (r * r + .0035)) * .70 + low * .11 / (r * 5. + .45);
    if (!fine) return c * (p.y < 0 ? .75 : 1.);
    if (p.y >= 0) {
        float2 m = float2(dx * 3.1 + a.t * .010, up * 8.5 - a.t * .004);
        float cloud = fbm2(m + noise2(m * 1.3 + 4.) * .9), edge = fbm2(m + float2(-d.x, -d.y) * 1.1 / (r + .2) + noise2(m * 1.3 + 4.) * .9);
        float body = smoothstep(.40, .68, cloud), lit = saturate(.45 + (cloud - edge) * 3.4);
        c = mix(c, mix(high * .75 + a.tint * .06, low * 1.12, lit * (.35 + .65 * exp(-r * 2.4))), body * .86);
        for (int i = 0; i < 2; i++) {
            float n = float(i), h = .080 - .042 * n + (.085 - .03 * n) * focusRidge(dx * (3.4 + 2. * n) + 70. + n * 9., 11. + n);
            c = mix(c, mix(high, low, .52 - .34 * n) * (.52 - .22 * n) + low * .16 * exp(-abs(up - h) * 60.), smoothstep(h + .0012, h - .0012, up));
        }
    } else {
        float e = up + .004, z = 1. / e; float2 at = float2(dx * z, z);
        float w = noise2(at * float2(2.6, 9.) + float2(0, a.t * .5)) * .6 + noise2(at * float2(7., 26.) + float2(a.t * .3, a.t * .9)) * .4;
        float way = exp(-focusSq((dx - sun.x) / (.030 + up * .55)));
        c = mix(high * .55, low * .55, exp(-up * 13.)) * (.65 + .7 * w) + low * way * smoothstep(.46, .74, w) * 1.5;
    }
    return c;
}
// The gate itself: old stone, lit from inside.
float4 focusStone(float2 q, float d, FocusTale a, float px) {
    float wide = .062, seen = smoothstep(.10, .55, a.open);
    if (d > wide + .02 || d < -.002 || q.y < -.004) return float4(0);
    float c = a.size.y - (a.form == 1 ? 1.483 : 1.) * a.size.x, along = q.y;
    if (a.form == 2) along = atan2(q.x, q.y - .28) * .31;
    else if (q.y > c) along = c + atan2(abs(q.x), q.y - c + 1e-4) * -.24 + .24 * 1.5708;
    float side = 0, row;
    if (a.form == 2) row = along / .058 + .5;
    else { row = (c + .37699 - along) / .058 + .5; if (row > 1) side = q.x < 0 ? 40. : 0.; }
    float line = floor(row), f = fract(row);
    float shift = hash1(line + 3.), joint = min(f, 1 - f) * .058, half_ = abs(d - wide * (.38 + .24 * shift));
    float gap = min(joint, half_), rough = noise2(q * 120.) * .55 + noise2(q * 370.) * .45;
    float edge = wide + (noise2(float2(along * 26., side)) - .5) * .014;
    float cover = smoothstep(px, -px, d - edge) * smoothstep(-px, px, d);
    float tone = .55 + .45 * hash1(line * 1.7 + step(wide * .5, d) * 9. + side);
    // A carved band runs along the inner side.
    float carve = smoothstep(.0035, .0015, abs(d - .015 - .004 * sin(along * 210.)));
    float light = .95 * exp(-d / .011) + .20 * exp(-d / .045) + .045;
    float3 col = mix(a.tint, a.warm, .5) * light * tone * (.45 + 1.0 * rough) * smoothstep(.0004, .0030, gap + rough * .001);
    col += a.tint * carve * .30 * exp(-d / .03) * (.6 + .4 * sin(a.t * .7 - along * 9.));
    col += float3(.030, .046, .075) * (.4 + rough) * (.4 + .6 * smoothstep(0., edge, d));
    // Wet and green where it meets the water.
    col *= mix(float3(.35, .50, .42), float3(1), smoothstep(.0, .05, q.y + rough * .02));
    return float4(col * seen, cover * seen);
}
// Noise from slopes: it has no squares in it, also from near.
float focusGrain(float2 p) {
    float2 i = floor(p), f = p - i, w = f * f * f * (f * (f * 6 - 15) + 10);
    float a = dot(hash22(i) * 2 - 1, f), b = dot(hash22(i + float2(1, 0)) * 2 - 1, f - float2(1, 0)), c = dot(hash22(i + float2(0, 1)) * 2 - 1, f - float2(0, 1)), d = dot(hash22(i + 1) * 2 - 1, f - 1);
    return saturate(.5 + .85 * mix(mix(a, b, w.x), mix(c, d, w.x), w.y));
}
float focusPeak(float x, float n) {
    float r = 0, a = .52, f = 1.15;
    for (int i = 0; i < 5; i++) { r += a * (1 - abs(2 * noise2(float2(x * f + n * 31., n + float(i) * 3.)) - 1)); a *= .46; f *= 2.27; }
    return r;
}
// Firs on the shore, `up` over the ground: how much of this point they cover.
float focusWoods(float x, float up, float size, float px) {
    float in_ = 0;
    for (int k = 0; k < 2; k++) {
        float w = k == 0 ? .027 : .017, q = x / w + float(k) * 7.3, id = floor(q);
        for (int i = -1; i < 2; i++) {
            float n = id + float(i), r = hash1(n + float(k) * 51.), tall = size * (.40 + .60 * r) * (k == 0 ? 1. : .72), v = up / tall;
            if (v > 1) continue;
            float d = abs(q - n - .3 - .4 * hash1(n + 9.)) * w, tier = v * (7. + 4. * r) + r, f = 1 - fract(tier);
            // Each row of branches hangs down and is widest at its lower end.
            float half_ = tall * (.050 + .225 * pow(1 - v, .85) * (.42 + .58 * f) * (.75 + .5 * hash1(floor(tier) + n * 3.)));
            half_ = min(half_, tall * (1 - v) * .5 + .0004);
            in_ = max(in_, smoothstep(half_ + px, half_ - px, d));
        }
    }
    return in_;
}
// The night, from the mountains up. `blur` 0 is the real one, more is what water shows of it.
float3 focusNight(float2 q, FocusTale a, constant World &u, bool fine, float blur) {
    float dx = q.x - a.x, far = abs(dx), up = max(q.y, 0.), shine = focusGlow(far, a);
    float2 m = float2(q.x * .62 + a.t * .0075, up * 1.8 - a.t * .0028);
    float fog;
    if (fine) { float b = fbm2(m * 1.5 + 9.); fog = fbm2(m * 1.9 + b * 1.7); } else fog = noise2(m * 1.6 + noise2(m * 1.7 + 9.) * .9) * .62 + .16;
    float cloud = smoothstep(.34, .78, fog); fog = .16 + 3.2 * fog * fog;
    float low = exp(-up * 3.2);
    float3 blue = mix(float3(.017, .031, .074), float3(.085, .140, .235), low);
    float3 c = blue * (.70 + .42 * fog) + mix(a.tint, float3(.32, .48, .85), smoothstep(.3, 2.6, far) * .65) * shine * fog * (.34 + .66 * exp(-up * 1.9)) * .85;
    if (fine) {
        // Stars, and the band of the Milky Way behind the clouds.
        float2 s = turn(.42) * q; float band = exp(-focusSq((s.y - .12 - .10 * noise2(float2(s.x * 1.6, 4.))) / .17)), grain = noise2(s * 7.) * .6 + noise2(s * 19. + 3.) * .4, clear = (1 - cloud * .92) * smoothstep(.06, .30, up);
        c += float3(.20, .21, .29) * band * smoothstep(.30, .85, grain) * clear * (.65 + .35 * a.slit);
        for (int i = 0; i < 2; i++) {
            float2 g = q * (i == 0 ? 36. : 90.) + float(i) * 17., id = floor(g), r = hash22(id); float2 e = g - id - .15 - .7 * r;
            float b = hash2(id + 5.); if (b < (i == 0 ? .72 : .60 - .3 * band)) continue;
            float size = 36. * (i == 0 ? 1. : 2.5) / 1080., shine_ = exp(-dot(e, e) / (size * size * (i == 0 ? 1.7 : .8)));
            c += mix(float3(.70, .82, 1.), float3(1., .84, .66), step(.8, r.x)) * shine_ * (i == 0 ? pow((b - .72) / .28, 3.) * 1.6 + .20 : .26) * (.72 + .28 * sin(a.t * (1. + 3. * r.y) + r.x * 40.)) * clear;
        }
    }
    // Light that comes through the gate hangs in the air as rays.
    if (a.open > .02 && far < 2.6) {
        float2 d = float2(dx, up - .13); float r = length(d) + 1e-3; float2 way = d / r;
        float ray = noise2(way * 6. + a.t * .035) * .6 + noise2(way * 17. - a.t * .05) * .4; ray = ray * ray * ray * 3.;
        c += a.warm * ray * a.open * (.35 + .5 * fog) * .115 / (r * 1.3 + .22) * smoothstep(2.6, .8, r);
    }
    int kind = a.n % 3;
    if (a.sky > .004 && kind != 1) {
        // Northern light: curtains that hang in folds.
        float3 sum = float3(0);
        for (int i = 0; i < (fine ? 3 : 2); i++) {
            float n = float(i), x = q.x * (.42 + .13 * n) + n * 3.7, fold = noise2(float2(x * 1.3 - a.t * .012, a.t * .020 + n * 5.)), y = .07 + .085 * n + .46 * (fold - .30) + .11 * (focusGrain(float2(q.x * 1.9 + n * 7., a.t * .03)) - .5) + .035 * (focusGrain(float2(q.x * 6.5 - a.t * .04, n)) - .5);
            float v = up - y, bend = x * 9. + fold * 14. + v * .8;
            float line = noise2(float2(bend * 2.1, a.t * .09 + n)) * .55 + noise2(float2(bend * 8.5, a.t * .16)) * .45;
            float body = smoothstep(-.012 - blur, .030 + blur, v) * exp(-max(v, 0.) * (3.6 + 2.6 * line)), part = smoothstep(.22, .70, noise2(float2(x * .9 + a.t * .015, 9. + n)));
            float3 col = mix(float3(.16, .92, .52), float3(.52, .26, .92), smoothstep(.04, .34, v)); col = mix(col, a.tint, .15) + float3(.7, .16, .34) * exp(-abs(v) * 60.) * .5;
            sum += col * body * (.25 + 1.5 * line * line) * part;
        }
        c += sum * a.sky * .56 * (1 - .45 * cloud);
    } else if (a.sky > .004) {
        // Or a morning along the whole horizon.
        float reach = smoothstep(338., 400., a.s) * 5., in_ = smoothstep(reach, reach - 1.6, far);
        float3 d = float3(1., .86, .62) * exp(-up * 26.) * .62 + float3(1., .46, .24) * exp(-up * 8.) * .44 + float3(.70, .26, .40) * exp(-up * 3.6) * .30 + float3(.16, .20, .48) * exp(-up * 1.5) * .22;
        c += d * a.sky * in_ * (.45 + .30 * min(fog, 2.2)) * mix(.45, 1., smoothstep(.0, .5, far));
    }
    // Two ranges of mountains, high at the sides, and woods on the shore.
    if (up < .60) {
        float side = dx > 0 ? -1. : 1., aside = smoothstep(.15, 2.1, far), px = 1. / 1080. + blur;
        for (int i = 0; i < 2; i++) {
            float n = float(i), x = q.x * (.95 + .8 * n) + 40. + n * 13., tall = i == 0 ? .13 + .36 * aside : .05 + .17 * aside;
            if (up > tall * 1.12 + blur) continue;
            float p0 = focusPeak(x, 2. + n), h = tall * p0 * p0 * 1.18;
            float in_ = smoothstep(h + px, h - px, up); if (in_ <= 0) continue;
            float3 col;
            float haze = (i == 0 ? .52 : .30) + .40 * exp(-up * 24.);
            if (fine) {
                float down = (h - up) / tall;
                // The ridges wind on their way down.
                float wind = x + (focusGrain(float2(x * 7., down * 5. + n)) - .5) * .16 * down + (focusGrain(float2(x * 26., down * 9.)) - .5) * .025 * down;
                float slope = clamp((focusPeak(wind + .010, 2. + n) - focusPeak(wind - .010, 2. + n)) * 24., -1.3, 1.3);
                float2 r = float2(mix(x, wind, .4) - 40., up * .8) + n * 5.;
                // Gullies, from large to small, sharp at their edges.
                float rib = 1 - abs(2 * focusGrain(float2(r.x * 24., r.y * 12.)) - 1), crack = (1 - abs(2 * focusGrain(turn(.6) * r * 47.) - 1)) * .5 + (1 - abs(2 * focusGrain(turn(-.5) * r * 104.) - 1)) * .30 + focusGrain(turn(1.1) * r * 215.) * .20;
                rib = rib * 1.1 - .28; crack = crack * 1.3 - .40;
                float lit = saturate(.42 + slope * side * .40 + (rib - .5) * .75 + (crack - .5) * 1.1), snow = smoothstep(.62, .40, down + (rib - .5) * .5 + (crack - .5) * .9 + n * .26) * smoothstep(.10, .20, tall);
                float3 rock = mix(float3(.055, .066, .090), float3(.44, .52, .66), snow);
                col = rock * (float3(.36, .49, .78) * (.18 + 1.05 * lit * lit) + a.tint * shine * lit * 2.6);
                if (a.sky > 0) col += rock * a.sky * (kind == 1 ? float3(.85, .42, .28) : float3(.10, .50, .34)) * (.20 + .55 * lit);
            } else col = mix(float3(.012, .018, .032), a.tint * shine * .30, .4);
            c = mix(c, mix(col, c * .80 + blue * .28, haze * (.55 + .30 * n * 0.)), in_);
        }
        float ground = .006 + .012 * noise2(float2(q.x * 2.3, 3.)), size = (.030 + .060 * aside) * smoothstep(.02, .55, noise2(float2(q.x * 1.7 + 5., 8.)) * (.35 + aside));
        if (up < ground + size + blur) {
            float h = ground + size * .5, in_ = smoothstep(ground + px, ground - px, up);
            if (size > .014 && up >= ground - px) in_ = max(in_, focusWoods(q.x, max(up - ground, 0.), size, fine ? .0006 : .0012 + blur * .5) * (fine ? 1. : smoothstep(size + blur, size - blur, up - ground)));
            float3 col = float3(.0065, .0105, .016) + a.tint * shine * (.05 + .22 * smoothstep(h * .55, h * 1.4, up)) * .55 + blue * .10 * smoothstep(0., .1, h - up);
            c = mix(c, mix(col, blue * .7 + a.tint * shine * .22, .30 * exp(-up * 40.) + .06), in_);
        }
    }
    return c;
}
// Rays that turn slowly, as from a lighthouse. Exact: where the look crosses the plane of each ray.
float focusRays(float2 p, FocusTale a, float wide) {
    if (a.sweep <= .003) return 0;
    float sum = 0, k = (p.x - a.x) / 1.5;
    for (int i = 0; i < 4; i++) {
        float f = a.aim[i], s = k * focusStand / (sin(f) + k * cos(f)), z = focusStand - s * cos(f);
        if (s <= 0 || z < .35) continue;
        // Each at its own height: some climb over the mountains, some stay on the water.
        float climb = i == 0 ? .115 + .050 * sin(a.t * .061) : i == 1 ? .035 : i == 2 ? .150 + .055 * sin(a.t * .049 + 2.) : .050;
        float y = 1 + p.y * z / 1.5, r = (.12 + .040 * s) * wide, v = (y - .62 - s * climb) / r;
        sum += exp(-v * v * 1.4) * (i % 2 == 0 ? 1. : .6) / (1 + s * .045) * smoothstep(0., .8, s) * smoothstep(.35, 1.6, z) * (1 + .7 * exp(-v * v * 9.));
    }
    return sum * a.sweep;
}
// The same rays where they lie on the water: xz seen from above.
float focusPools(float2 at, FocusTale a) {
    if (a.sweep <= .003) return 0;
    float2 d = float2(at.x, focusStand - at.y); float s = length(d), f = atan2(d.x, d.y), sum = 0;
    for (int i = 0; i < 4; i++) sum += exp(-focusSq((f - a.aim[i]) / .085)) * (i % 2 == 0 ? 1. : .6);
    return sum * a.sweep / (1 + s * .06);
}
float focusWind(float x, float t) { return sin(t * .55 + x * 2.6) * .6 + sin(t * 1.27 + x * 7.1) * .25; }
// Reeds that stand at `foot`, up to `tall`. x: cover, y: how close to a blade's edge, z: a head.
float3 focusReeds(float2 p, float foot, float tall, float cell, float seed, float thick, float t) {
    float v = (p.y - foot) / tall; if (v < 0 || v > 1.05) return float3(0);
    float3 best = float3(0); float id = floor(p.x / cell);
    for (int i = -3; i < 4; i++) {
        float n = id + float(i); float2 h = hash22(float2(n, seed));
        float x0 = (n + h.x) * cell, group = smoothstep(.22, .62, noise2(float2(x0 * 3.1, seed * 3.))), high = (.35 + .65 * h.y) * group;
        float w = v / max(high, .02); if (w > 1) continue;
        float lean = ((fract(h.x * 17.3) - .5) * 4.2 + focusWind(x0, t) * .55) * cell, d = p.x - x0 - lean * w * w;
        float whole = high * tall, top = 1 - .035 / whole, long_ = .036 / whole; bool head = fract(h.y * 23.7) > .68 && whole > .20;
        float r = head ? thick * (abs(w - top + long_) < long_ ? 1.75 * pow(saturate(1 - pow(abs(w - top + long_) / long_, 4.)), .5) + .3 : .34) : thick * (1.15 - w) * (.7 + .8 * h.x);
        float in_ = smoothstep(r + .0009, r - .0004, abs(d));
        if (in_ > best.x) best = float3(in_, saturate(.5 + .5 * d / max(r, 1e-4)), head && w > top - 2 * long_ && w < top ? 1. : 0.);
    }
    return best;
}
// Stones in the water: x beside the light, how low, half width, height.
constant float4 focusRocks[11] = { float4(-.66, .93, .23, .15), float4(-.40, 1.08, .085, .050), float4(-.27, .52, .070, .032), float4(-1.55, .315, .20, .085), float4(-1.27, .345, .07, .030), float4(-2.62, .29, .30, .150),
    float4(-3.45, .33, .24, .115), float4(-2.18, .335, .09, .036), float4(1.62, .30, .24, .110), float4(1.98, .335, .10, .040), float4(2.74, .315, .22, .095) };

float3 focusAwayScene(float2 p, FocusTale a, constant World &u) {
    float px = 1. / 1080., dx = p.x - a.x, far = abs(dx); float3 c;
    float rays = focusRays(p, a, 1.);
    if (p.y >= 0) c = focusNight(p, a, u, true, 0.);
    else {
        float e = max(-p.y, .0012), z = 1. / e; float2 at = float2(dx * z, focusFar * z);
        float foot = z * z * focusFar * px; float2 s = float2(0);
        float calm = .22 + 1.15 * smoothstep(.30, .80, noise2(at * float2(.16, .30) + a.t * .017)), rough = .10, fine = 0;
        for (int i = 0; i < 4; i++) {
            float f = i == 0 ? 2.3 : i == 1 ? 7.5 : i == 2 ? 21. : 55.;
            float2 w = at * float2(f * .42, f) + float2(a.t * .10, -a.t * .30) * (1. + float(i) * 1.3) + float(i) * 13.;
            float g = exp(-f * f * foot * foot * 1.2), high = (i == 0 ? .022 : i == 1 ? .034 : i == 2 ? .052 : .046) * calm;
            s += (float2(noise2(w), noise2(w + 71.)) - .5) * high * g;
            rough += (1 - g) * high * 6.;
        }
        for (int i = 0; i < 3; i++) {
            float every = 13. + float(i) * 5.7, k = a.t / every + float(i) * .37, age = fract(k) * every;
            s += focusRings(at + float2(a.x * z, 0), focusStray(fmod(floor(k), 997.), float(i), u), age, foot) * .55;
        }
        s += focusRings(at, float2(0, focusStand), fract((a.s + 13.) / 40.) * 40., foot) * 1.35 * a.slit;
        // The small waves: fifteen trains, each from a slightly other side, and what a pixel cannot show any more is `lost`.
        float2 tilt = float2(0); float lost = .002, warp = focusGrain(at * .9 + a.t * .05) * 3. + focusGrain(at * float2(2.1, 3.3) - a.t * .07) * 2.8 + focusGrain(at * float2(6., 9.) + a.t * .1) * 1.1;
        for (int i = 0; i < 15; i++) {
            float n = float(i), k = 4.6 * pow(1.36, n), f = (hash1(n * 1.3 + 2.) - .5) * 2.7; float2 way = float2(sin(f), cos(f));
            float high = .118 * pow(.975, n), g = exp(-k * k * foot * foot * .10);
            tilt += way * cos(dot(at, way) * k + a.t * sqrt(k) * 1.15 + warp * (1. + n * .62) + n * 2.4) * high * g; lost += high * high * (1 - g * g) * .5;
        }
        tilt *= .45 + .75 * calm; tilt += s * 1.5;
        // How much light a place gets from the gate: only where a wave leans just so.
        float lobe = .006 + lost * 2., under_ = max(e - focusFoot, 0.);
        float fine_ = exp(-focusSq(tilt.x + dx * .34) / (lobe * 2.6) - focusSq(tilt.y - .10 - under_ * .20) / lobe) * min(1., .016 / lobe + .12);
        fine = fine_;
        float slant = e / sqrt(e * e + focusFar * focusFar * .45), mirror = .34 + .66 * pow(1 - saturate(slant), 3.2);
        float still = smoothstep(.05, .42, e), blur = .006 + .030 * smoothstep(0., .25, e);
        c = focusNight(float2(p.x + s.x * (1.1 + e) * still, sqrt(focusSq(e + s.y * 2.2 * still) + .00006)), a, u, false, blur) * mirror;
        // What the gate throws on the water: its picture, broken by the waves, and behind it a wide path of glitter.
        float under = e - focusFoot;
        if (under > -.004) {
            float3 sum = float3(0); float stone = 0, soft = .004 + .030 * smoothstep(0., .7, under);
            for (int i = 0; i < 6; i++) {
                float more = (noise2(at * float2(9., 34.) + float2(a.t * .35, -a.t * .9) + float(i) * 37.) - .5) * (.055 * rough + .032 * calm * smoothstep(.2, .8, e));
                float2 q = float2(dx + (s.x + more) * (1.5 + e * .5), under * 1.02 + s.y * 1.6 + more * .5);
                float d = focusGate(q, a), in_ = smoothstep(soft, -soft, d + soft * .2 * a.open);
                float3 day = focusBeyond(float2(a.x + q.x, q.y - focusFoot), a, false);
                stone += smoothstep(-soft, soft, d) * smoothstep(.062 + soft, .062 - soft, d);
                sum += day * in_ * mix(1., .55, a.open) + a.warm * exp(-max(d, 0.) / .02) * (1 - in_) * .16 * a.open;
                sum += a.tint * (exp(-focusSq(q.x / (px * 2.6 + .0035 * rough))) * 1.1 + .006 / (abs(q.x) + .008)) * a.slit;
            }
            c *= 1 - stone / 6. * .72 * smoothstep(.1, .5, a.open);
            c += sum / 6. * (mirror * .85 + .12) * smoothstep(-.004, .004, under);
            float s_ = focusStand - focusFar * z, half_ = a.size.x * focusStand / 1.5 + .16 * s_ + .1, way = exp(-focusSq(at.x / half_) * 1.6) * a.open;
            float glint = fine * 2.3;
            c += a.warm * way * (.030 + .80 * glint * (.45 + .55 * smoothstep(1.5, .3, e))) * mix(.35, 1., smoothstep(.0, .22, under)) * smoothstep(0., .05, under) * (.5 + .5 * mirror);
        }
        float pool = focusPools(at, a);
        c += mix(a.warm, float3(.85, .92, 1.), .35) * pool * (.08 + 1.9 * exp(-focusSq(tilt.y - .12) / lobe) * min(1., .016 / lobe + .12));
        c += a.tint * focusGlow(far, a) * (exp(-focusSq(tilt.y - .16) / lobe) * .40 * min(1., .016 / lobe + .12) + max(s.y, 0.) * 2.) * (.35 + .65 * mirror);
        // The night itself glitters a little too, everywhere.
        c += float3(.26, .38, .62) * exp(-focusSq(tilt.y - .20) / lobe) * min(1., .016 / lobe + .12) * (.16 + .30 * mirror);
    }
    // Mist, in two sheets, before the horizon.
    float air = focusGlow(far, a);
    for (int i = 0; i < 2; i++) {
        float n = float(i), y = p.y + .010 + .085 * n, near = exp(-y * y * (y > 0 ? 190. : 80.) / (1. + n * 1.4)); if (near < .012) continue;
        float2 m = float2(p.x * (1.6 - .35 * n) - a.t * (.007 + .008 * n) + n * 17., p.y * (11. - 2. * n) + a.t * .008);
        float bank = smoothstep(.30, .85, fbm2(m + noise2(m * 2.3 - a.t * .02) * .8)) * near;
        float3 lit = mix(a.tint, float3(.42, .60, .92), smoothstep(0., 2.2, far) * .6) * (air * .95 + .030) + a.warm * rays * .20;
        c = mix(c, lit, bank * .66);
    }
    // The gate, or before it opens and after it closed, the line.
    float2 q = float2(dx, p.y + focusFoot);
    if (q.y > -.004 && far < .60) {
        float d = focusGate(q, a), shown = smoothstep(.015, .16, a.open);
        if (shown > 0) {
            float4 stone = focusStone(q, d, a, px); c = c * (1 - stone.a) + stone.rgb * stone.a;
            float in_ = smoothstep(px, -px, d) * smoothstep(-.001, .001, q.y);
            if (in_ > 0) {
                // The thickness of the wall is seen on the inside.
                float deep = .016 * a.open, wall = smoothstep(-deep - px, -deep + px, d), grain = noise2(q * 40.) * .6 + noise2(q * 170.) * .4;
                float3 day = focusBeyond(p, a, true), jamb = a.warm * (.45 + .75 * grain) * mix(1., .55, saturate(-d / deep));
                c = mix(c, mix(day, jamb, wall), in_ * shown);
            }
            // Light creeps around the edge.
            c += a.warm * (exp(-abs(d) / .0022) * .55 + exp(-max(d, 0.) / .035) * .13 * step(0., d)) * shown * (.75 + .25 * noise2(float2(q.y * 9. - a.t * .3, a.t * .2)));
        }
        if (a.slit > 0) {
            FocusAir b; b.tint = a.tint; b.x = a.x; b.wide = .0030 + .008 * a.open; b.core = 1; b.haze = 1; b.t = a.t; b.bead = a.bead; b.dawn = 0; b.reach = 0; b.end = a.end;
            c += focusBeam(dx, q.y, b, px, 1) * a.slit;
        }
        // Steps of stone in front of it.
        float2 r = float2(far, q.y); float wide = (.30 + .02 * step(q.y, .010)) * smoothstep(.10, .5, a.open);
    }
    // Mist drifts through the light at its foot.
    float curl = noise2(float2(p.x * 5. - a.t * .05, p.y * 16. + a.t * .03)) * .6 + noise2(float2(p.x * 13. + a.t * .04, p.y * 37.)) * .4;
    c += a.warm * exp(-focusSq((p.y + focusFoot - .015) / .045)) * exp(-far * 2.2) * curl * curl * .55 * (.35 + .65 * a.open);
    c += mix(a.warm, float3(.90, .95, 1.), .30) * rays * (.15 + .20 * curl * curl + .30 * focusSq(focusGrain(turn(.2) * float2(p.x * 1.7 - a.t * .05, p.y * 4.))));

    // Things that stand near, dark against the light and lit at their edges.
    float spot = focusRays(float2(p.x, min(p.y, -.10)), a, 3.4), field = focusGlow(far, a);
    for (int i = 0; i < 11 && p.y < .02; i++) {
        float4 r = focusRocks[i]; float2 v = float2(dx - r.x, p.y + r.y) / r.zw;
        if (abs(v.x) > 1.25 || v.y > 1.2 || v.y < -1.1) continue;
        bool wet = v.y < 0; float2 w = v; if (wet) { w.y = -v.y * 1.12; w.x += (noise2(float2(p.x * 30., p.y * 190. + a.t * 1.3)) - .5) * .16 * smoothstep(0., .4, w.y); }
        float n = float(i) * 7.7, lump = focusGrain(w * 1.7 + n) * .55 + focusGrain(turn(.7) * w * 4.1 + n) * .27 + focusGrain(turn(1.4) * w * 11. + n) * .12;
        float2 l = float2(w.x, w.y / (.62 + .55 * focusGrain(float2(w.x * 1.9 + n, n)))); float R = length(l) + (lump - .46) * .62, in_ = smoothstep(1.0 + .012, 1.0 - .012, R);
        if (in_ <= 0) continue;
        float k = focusGrain(w * 6. + n + float2(.13, 0)) - focusGrain(w * 6. + n), j = focusGrain(w * 6. + n + float2(0, .13)) - focusGrain(w * 6. + n), g = focusGrain(turn(.9) * w * 15. + n) * .55 + focusGrain(turn(2.) * w * 37. + n) * .45;
        float3 m = normalize(float3(l.x + k * 2.6, l.y + j * 2.6, sqrt(max(1 - R * R, .02)) * .8)), lamp = normalize(float3(-r.x, .22, -.42));
        float back = pow(saturate(dot(m, lamp) + .12), 1.4), gloss = pow(saturate(dot(normalize(m), normalize(lamp + float3(0, 0, 1.)))), 18.);
        float3 col = float3(.060, .080, .118) * (.35 + .75 * saturate(m.y)) * (.45 + g) + a.warm * (field + spot * .42) * (back * back * (.30 + 1.1 * g) * (.4 + 1.2 * focusGrain(w * 5. + n + 8.)) * 1.5 + gloss * g * 1.1);
        col += float3(.02, .035, .022) * smoothstep(.55, .75, focusGrain(w * 5. + n + 3.)) * saturate(m.y) * (1. + field * 5.);
        if (wet) { col *= .42; in_ *= smoothstep(1., .25, w.y); }
        c = mix(c, col, in_ * (wet ? .85 : 1.));
        c += a.warm * exp(-abs(v.y * r.w + (focusGrain(float2(p.x * 34., a.t * .5)) - .5) * .012) / .0016) * field * .6 * smoothstep(.5, .8, focusGrain(float2(p.x * 21., a.t * .4 + 5.))) * in_;
    }
    // A jetty that leads to the gate.
    if (dx > .02 && dx < 1.5 && p.y < -.20) {
        float left = .62, right = 1.02, top = .15, begin = 1.02, end_ = 5.9;
        float z = 1.5 * (1 - top) / -p.y, X = dx * z / 1.5; bool hit = false; float3 col = float3(0); float cover = 0;
        if (z > begin && z < end_ && X > left && X < right) {
            float plank = z / .105, n = floor(plank), f = fract(plank), fw = .105 / max(z * z / (1.5 * (1 - top)) * px, 1e-5);
            float gap = smoothstep(0., .07 + 1. / fw, min(f, 1 - f)), grain = noise2(float2(X * 14. + n * 3., z * 95.)) * .6 + noise2(float2(X * 46., z * 260. + n)) * .4;
            float wetness = smoothstep(.45, .75, noise2(float2(X * 5. + n, z * 2.3))), worn = .55 + .45 * hash1(n + 2.);
            float3 wood = float3(.105, .088, .074) * worn * (.45 + grain);
            float path = exp(-focusSq((X - .55) / 1.6));
            col = wood * (float3(.26, .34, .55) * .55 + a.warm * (field * 5.5 + spot * 2. + a.open * path * .85)) + a.warm * wetness * grain * (.05 + .30 * a.open) * path;
            col *= gap * .92 + .08; col *= .55 + .45 * smoothstep(0., .03, min(X - left, right - X)); cover = 1; hit = true;
        }
        for (int i = 0; i < 2; i++) {
            float X0 = i == 0 ? left : right, zs = 1.5 * X0 / dx, y = 1 + p.y * zs / 1.5; if (hit && i == 1) { /* far side: only posts above the deck */ }
            if (zs < begin || zs > end_) continue;
            float real = abs(y), step_ = .78, f = (zs - begin) / step_, near = abs(fract(f + .5) - .5) * step_, wob = y < 0 ? (noise2(float2(p.x * 20., p.y * 120. + a.t * 1.2)) - .5) * .05 : 0.;
            float high = .33 + .05 * hash1(floor(f + .5) + float(i) * 5.), post = smoothstep(.052, .046, near + wob) * step(real, high), beam = step(real, top) * step(top - .055, real);
            if (i == 1 && hit && y < top) continue;
            if (i == 0 && !(post > 0 || beam > 0)) continue;
            if (i == 1 && post <= 0) continue;
            float round_ = saturate(1 - near / .05), g = noise2(float2(near * 160. + f * 30., real * 26.)) * .6 + .4;
            float3 one = float3(.050, .046, .046) * g * (.35 + .5 * round_) + a.warm * (field * .55 + spot * .3 + .10 * a.open) * g * pow(1 - round_, 2.) * .9 + a.warm * smoothstep(.012, .0, high - real) * .12 * post * (.4 + a.open);
            float amount = max(post, beam); if (y < 0) { one *= .40; amount *= .80 * smoothstep(.36, .10, real); }
            col = mix(col, one, amount); cover = max(cover, amount);
        }
        c = mix(c, col, cover);
    }
    // Reeds: in front on the outer screens, and at the sides of the lowest one.
    float outer = max(smoothstep(-.62, -.95, dx), smoothstep(1.02, 1.35, dx));
    float3 warm = mix(a.warm, float3(.55, .72, 1.), smoothstep(.6, 3., far) * .45);
    for (int i = 0; i < 2; i++) {
        float3 r = float3(0); float n = float(i);
        if (p.y > -.42 && p.y < .16 && outer > 0) r = focusReeds(p, -.47 + .03 * n, (.40 + .16 * n) * outer, .013 + .011 * n, 3. + n, .0026 + .0026 * n, a.t);
        else if (p.y < -.62 && far > .36) r = focusReeds(p, -1.46, (.44 + .30 * n) * smoothstep(.36, .72, far), .014 + .013 * n, 13. + n, .0030 + .0032 * n, a.t);
        if (r.x <= 0) continue;
        float to = dx > 0 ? 1 - r.y : r.y, rim = pow(to, 3.);
        float3 col = float3(.013, .021, .026) + float3(.030, .050, .072) * r.y + warm * (field * 1.15 + spot * .8 + .025) * (rim * .9 + .10) * (r.z > 0 ? float3(.75, .55, .42) : float3(.80, .92, .55));
        c = mix(c, col, r.x * (.92 - .25 * (1 - n)));
    }
    return c;
}
float2 focusAt(float2 g, constant World &u) { return (g - float2(u.all.x + u.all.z * .5, focusHorizon(u))) / 1080.; }

// The place as it is while nobody is there. `since`: seconds since it began to wake up.
float3 focusAway(float2 g, constant World &u, float since) {
    FocusTale a = focusTale(u);
    // The light comes down until it stands on the water.
    float down = saturate((since - .7) / 1.9);
    a.end = down >= 1 ? -.01 : 2.4 * (1 - down * down);
    a.haze = mix(.35, 1., smoothstep(.8, 4., since));
    // The clock starts again every two hours, unseen.
    return focusAwayScene(focusAt(g, u), a, u) * smoothstep(0., 3., a.t) * smoothstep(7200., 7197., a.t);
}

// The wave seen from above that runs over the screens. `d`: how far ahead of its crest.
// Gives its slope: short waves in front, one large crest, long ones behind.
float focusSwell(float d, float w) {
    float s = -d / w * exp(-d * d / (w * w)) * 2.45;
    if (d > 0) s += sin(d / w * (4.4 + d / w * 2.2)) * exp(-d / w * .62) * smoothstep(0., w * .7, d) * .50;
    else s += sin(d / w * 2.6) * exp(d / w * .34) * smoothstep(0., -w * 1.1, d) * .29;
    return s;
}
// Light on such a slope: silver, soft where it lies flat to the lamp and with hard lines beside it.
// Each color bends a little differently.
float3 focusGloss(float s, float2 g, float3 tint, float t) {
    float2 way = g / max(length(g), 1.);
    // The lamps are not the same on all sides.
    float side = noise2(way * 1.9 + float2(t * .22, 3.)), more = .35 + 2.6 * side * side;
    float ride = (noise2(g * .013 + t * .8) - .5) * .13 + (noise2(g * .045 - t) - .5) * .018;
    float3 n = s * (.88 + .24 * noise2(way * 5. - t * .2)) + ride * smoothstep(.02, .3, abs(s)) + float3(-.011, 0, .011);
    float3 body = exp(-focusSq((n - .72) / .19)) * .62 + exp(-focusSq((n + .62) / .20)) * .20;
    float3 lines = exp(-focusSq((n - .37) / .040)) * .95 + exp(-focusSq((n + .27) / .028)) * .75 + exp(-focusSq((n - .12) / .016)) * .22;
    return mix(tint, float3(1), .45) * (body * (.35 + more * .75) + lines * more) + tint * s * s * .035;
}
float focusEdges(float2 g, constant World &u, constant float4 *windows, float wide) {
    float e = 0;
    for (int i = 0; i < u.count.x; i++) {
        float d = abs(toBox(g - windows[i].xy, windows[i].zw, 12.));
        e = max(e, exp(-d / 1.3) + .22 * exp(-d / wide));
    }
    return e;
}

// ---- The world in pieces -----------------------------------------------------
// One piece of dark glass, or of a torn page. Everything on the screen in points.
struct FocusBit { float2 at; float4 inv; float3 n; float2 back, v; float k, soft, seed, page, q, on; };
constant float focusEnd = 3.87;

// Where a piece is. They burst in past the viewer, hang and drift, and then fall on bent ways into the point, which lies deep in the picture.
// xy: where, z: how large (far away is small), w: how far it has fallen.
float4 focusFly(float4 h, float4 m, float t, constant World &u) {
    float2 o = u.origin.xy, d = u.all.xy + u.all.zw * .5 + (h.xy - .5) * (u.all.zw * 1.12 + 500.) - o;
    float near = mix(.30, 2.7, pow(h.z, 2.1)), late = exp(-max(t - .1 - 1.5 * m.x, 0.) * 2.4), r = length(d);
    d += (m.zw - .5) * 210. * near * t;
    d *= 1 + 1.5 * late;
    float from = 1.95 + .55 * m.y + .65 * saturate(r / u.origin.z), q = saturate((t - from) / (focusEnd - from)), f = q * q * q * (1.5 - .5 * q);
    d = turn((q * q * .9 + q * q * q * q * 2.4) * (.5 + 330. / (r + 280.)) + .05 * t) * d * (1 - f);
    return float4(o + d, mix(near * (1 + 2.2 * late), .10, f), q);
}
FocusBit focusBit(float4 h, float4 m, float4 fly, float t, float size, constant World &u) {
    FocusBit b;
    float4 old = focusFly(h, m, t - .016, u);
    b.at = fly.xy; b.k = fly.z; b.q = fly.w; b.v = (fly.xy - old.xy) * .62; b.v *= min(1., 240. / max(length(b.v), 1.)); b.seed = h.w * 91. + m.w * 17.;
    b.page = m.z > .72 ? 1. : 0.;
    b.on = smoothstep(.08 + 1.5 * m.x, .3 + 1.5 * m.x, t);
    // It tumbles, faster while it falls.
    float a = m.w * 6.28 + t * mix(.35, 1.5, m.y) + b.q * b.q * 5., c = h.w * 6.28 + t * mix(-.9, .9, m.x) - b.q * b.q * 3.;
    float3x3 r = float3x3(float3(cos(a), 0, -sin(a)), float3(0, 1, 0), float3(sin(a), 0, cos(a)));
    float3x3 s = float3x3(float3(1, 0, 0), float3(0, cos(c), sin(c)), float3(0, -sin(c), cos(c)));
    float3x3 all = s * r;
    float2 long_ = b.page > .5 ? float2(.80, 1.) : float2(.55 + .5 * h.y, 1.15);
    float scale = size * b.k;
    float2 x = turn(h.x * 6.28) * all[0].xy * scale * long_.x, y = turn(h.x * 6.28) * all[1].xy * scale * long_.y;
    b.n = float3(turn(h.x * 6.28) * all[2].xy, all[2].z);
    // What falls gets longer toward the point.
    float2 in_ = normalize(u.origin.xy - b.at + .01); float pull = 1 + 2.6 * b.q * b.q * b.q;
    x += in_ * dot(x, in_) * (pull - 1); y += in_ * dot(y, in_) * (pull - 1);
    // Seen from the side it keeps a little width, and its length stays what it is.
    float gz = x.x * x.y + y.x * y.y, gd = x.x * x.x + y.x * y.x - x.y * x.y - y.y * y.y, turned = .5 * atan2(2 * gz, gd), det = x.x * y.y - x.y * y.x;
    float2 e1 = float2(cos(turned), sin(turned)), e2 = float2(-e1.y, e1.x), v1 = float2(dot(e1, x), dot(e1, y));
    float s1 = max(length(v1), 1e-3), s2 = max(abs(det) / s1, scale * .045), sign_ = det < 0 ? -1. : 1.; v1 /= s1;
    float2 v2 = float2(-v1.y, v1.x) * sign_;
    x = e1 * s1 * v1.x + e2 * s2 * v2.x; y = e1 * s1 * v1.y + e2 * s2 * v2.y; det = s1 * s2 * sign_;
    b.inv = float4(y.y, -y.x, -x.y, x.x) / det;
    b.back = b.n.xy * scale * (b.page > .5 ? .02 : .17) * (b.n.z > 0 ? 1. : -1.);
    if (b.n.z > 0) b.n = -b.n;
    // Sharp at one distance only.
    b.soft = .5 + 9. * smoothstep(1.25, 3.6, b.k) * b.k * .8 + 1.6 * smoothstep(.55, .25, b.k);
    return b;
}
// How far a piece can be seen from its middle, that way: with its broken corners, its thickness, its blur and its glow.
float focusReach(FocusBit b, float2 way) {
    float d = b.inv.x * b.inv.w - b.inv.y * b.inv.z;
    float2 x = float2(b.inv.w, -b.inv.z) / d, y = float2(-b.inv.y, b.inv.x) / d;
    return (b.page > .5 ? 1.5 : 2.35) * length(float2(dot(x, way), dot(y, way))) + abs(dot(b.back, way)) + .5 * abs(dot(b.v, way)) + 5. * (.55 + .8 * b.soft) + 2.;
}
// Its sides, once for a pixel: which way each looks, how far out it is, in points, and how fast it moves that way.
struct FocusSides { float3 s[5]; float v[5]; int many; };
FocusSides focusSides(FocusBit b) {
    FocusSides o; o.many = b.page > .5 ? 4 : 5;
    for (int i = 0; i < 5; i++) {
        float n = float(i), a = (n + (b.page > .5 ? 0. : (hash1(b.seed + n) - .5) * .85)) * 6.2832 / float(o.many);
        float2 m = float2(cos(a), sin(a)), g = float2(m.x * b.inv.x + m.y * b.inv.z, m.x * b.inv.y + m.y * b.inv.w);
        float l = 1 / max(length(g), 1e-5);
        o.s[i] = float3(g, b.page > .5 ? .8 : .42 + .5 * hash1(b.seed * 1.7 + n * 3.)) * l;
        o.v[i] = dot(b.v, o.s[i].xy);
    }
    return o;
}
// How long of the time the shutter is open the piece, larger by `grow`, lies over this point. Its way is cut at each side, so the streak is exact and has no steps.
float focusCover(float2 p, thread const FocusSides &o, float2 torn, float grow, float soft) {
    float from = -.5, to = .5, edge = 1;
    for (int i = 0; i < o.many; i++) {
        float e = dot(p, o.s[i].xy) - o.s[i].z - grow + (i == 0 ? torn.x : i == 3 ? torn.y : 0.), v = o.v[i], fast = abs(v);
        // A side that hardly moves is only soft.
        float moves = saturate(fast / soft - 1.);
        if (moves > 0) { float at = (e - soft * (1 - moves)) / v; if (v > 0) from = max(from, at); else to = min(to, at); }
        edge *= smoothstep(soft, -soft, e - .5 * fast * moves);
    }
    return max(to - from, 0.) * edge;
}
// What dark glass mirrors: a cold window, a long cold strip, and one warm lamp, far away.
float3 focusStudio(float3 r) {
    float cold = smoothstep(.30, .0, abs(r.x + .45 + r.y * .3)) * smoothstep(-.35, .55, r.y), strip = exp(-focusSq((r.y - .25 * r.x + .32) / .055));
    return float3(.66, .80, 1.) * (cold * 1.25 + strip * 1.5 + .10) + 1.7 * float3(1., .66, .36) * exp(-dot(r.xy - float2(.62, .28), r.xy - float2(.62, .28)) * 26.) * .75;
}
float focusSeen(float waves) { return smoothstep(1., .3, waves); }
// `heat`: how strong the point shines. Light and cover.
float4 focusMatter(float2 p, FocusBit b, float heat, constant World &u) {
    float face = 0, wall = 0, rim = 0, deep = 0;
    FocusSides o = focusSides(b);
    // How much of its pattern one pixel sees: more than one wave of it is only an even tone.
    float2 l = float2(dot(b.inv.xy, p), dot(b.inv.zw, p)), torn = 0, see = abs(float2(dot(b.inv.xy, b.v), dot(b.inv.zw, b.v))) + float2(length(b.inv.xy), length(b.inv.zw)) * (.7 + b.soft);
    float most = max(see.x, see.y);
    // A page is torn on two sides.
    if (b.page > .5) torn = float2((noise2(float2(l.y * 5. + b.seed, b.seed)) - .5) * .36 * focusSeen(see.y * 5.) + (noise2(float2(l.y * 23., b.seed)) - .5) * .06 * focusSeen(see.y * 23.), (noise2(float2(l.x * 4. - b.seed, 7.)) - .5) * .42 * focusSeen(see.x * 4.) + (noise2(float2(l.x * 19., b.seed + 4.)) - .5) * .06 * focusSeen(see.x * 19.)) * float2(o.s[0].z, o.s[3].z) * 1.2;
    float w = .55 + .8 * b.soft; float2 q = p - b.back;
    face = focusCover(p, o, torn, 0., b.soft); rim = max(focusCover(p, o, torn, w, w) - focusCover(p, o, torn, -w, w), 0.);
    wall = focusCover(q, o, torn, 0., b.soft) * (1 - face);
    if (face > 0 && b.page < .5) deep = max(focusCover(q, o, torn, w, w) - focusCover(q, o, torn, -w, w), 0.) * face;
    if (face + wall + rim < .004) return float4(0);
    float2 to = u.origin.xy - b.at;
    // Not quite flat, so that light slides over it.
    float3 n = normalize(b.n + float3(noise2(l * 1.6 + b.seed) - .5, noise2(l * 1.6 - b.seed) - .5, 0) * (b.page > .5 ? .75 : .42) * focusSeen(most * 1.1));
    float3 r = float3(0, 0, 1) - 2 * n.z * n, light = normalize(float3(to / 900., .55));
    float away_ = 1. / (1. + length(to) / 1100.), bright = heat * away_, thin = pow(1 - saturate(-n.z), 3.);
    float3 white = float3(.80, .90, 1.), c;
    float hit = max(dot(r, light), 0.), edge = .5 + .5 * dot(normalize(b.n.xy + .001), normalize(to + .01));
    float cover;
    if (b.page > .5) {
        // Paper: light from the point shines through, and words are printed on it.
        float row = l.y * 21., line = floor(row), words = mix(.72, step(.28, noise2(float2(l.x * 17. + line * 7., line + b.seed))), focusSeen(see.x * 17.));
        float ink = smoothstep(.30, .42, fract(row)) * smoothstep(.78, .66, fract(row)) * words * step(l.x, .1 + .55 * hash1(line + b.seed));
        ink = mix(.30 * smoothstep(.65, .1, l.x), ink, focusSeen(see.y * 21.));
        ink *= smoothstep(.63 + see.x * .5, .61 - see.x * .5, abs(l.x)) * smoothstep(.83 + see.y * .5, .81 - see.y * .5, abs(l.y));
        float lit = .13 + .42 * max(-n.z * .5 + n.y * .5, 0.) + bright * (.30 + .85 * abs(dot(n, light)));
        c = mix(float3(.70, .80, .95), float3(1., .86, .70), .25 + .35 * edge) * lit * (1 - .58 * ink) * (.97 + .3 * (noise2(l * 9. + b.seed) - .5) * focusSeen(most * 9.));
        cover = .94;
    } else {
        c = focusStudio(r) * (.30 + .70 * thin) + white * (pow(hit, 40.) * 2.2 + pow(hit, 5.) * .22) * bright;
        // The point seen through it, bent, and the far edges behind the glass.
        c += white * pow(max(dot(normalize(float3(n.xy * .8, 1.)), light), 0.), 9.) * bright * .42 + white * deep * (.10 + .5 * bright);
        c += float3(.030, .050, .085) * (.4 + noise2(l * 2.3 + b.seed + 5.));
        cover = .72 + .2 * thin;
    }
    float glow = (.30 + 1.6 * bright * edge * edge + 1.3 * pow(saturate(b.n.y * .6 + .5), 3.)) / (1. + b.soft * .35);
    float3 cut_ = mix(white, float3(1., .80, .58), .55 * smoothstep(.5, 1., hash1(b.seed)));
    float along = .60 + (noise2(l * 3.1 + b.seed) - .5) * .75 * focusSeen(most * 3.1) + (noise2(l * float2(17., 13.) + b.seed) - .5) * .45 * focusSeen(most * 17.); along *= along;
    glow = 1.25 * (1 - exp(-glow * .85));
    float3 sum = c * face + cut_ * (wall * glow * (.10 + 1.5 * along) + rim * glow * (b.page > .5 ? .30 : .85));
    // Far away it lies in haze.
    float far = smoothstep(.75, .22, b.k) * .55;
    float all = saturate(face * cover + wall * .8);
    sum = mix(sum, float3(.10, .15, .24) * (.35 + bright) * all, far);
    return float4(min(sum, 2.2), all) * b.on * smoothstep(1., .93, b.q);
}
// Haze that the point lights, with rays between the shadows of what falls.
float3 focusVoid(float2 g, float t, float heat, constant World &u) {
    float2 d = g - u.origin.xy; float r = length(d) / 1080., a = atan2(d.y, d.x);
    float2 q = turn(heat * 1.2 / (r + .5)) * d / 1080.;
    float fog = fbm2(q * 1.3 + float2(t * .16, -t * .1) + noise2(q * 2.1 - t * .2) * .8);
    // Two turns of the noise meet, so that no seam shows.
    float2 way = float2(cos(a), sin(a));
    float rays = noise2(way * 7. + t * .5) * .6 + noise2(way * 23. - t * .9) * .4; rays = rays * rays * rays * 3.;
    float3 cold = float3(.34, .50, .82);
    float3 c = cold * fog * fog * (.16 + .30 * heat / (r + .55));
    c += mix(cold, float3(1), .4) * heat * rays * (.35 + fog) * .30 / (r * 1.6 + .25);
    c += float3(.9, .56, .30) * heat * fog * fog * .10 / (r * r + .5);
    return c;
}
// The picture breaks into straight-edged pieces, smaller and longer near the point. xy: the middle of this piece, z: how far to its nearest edge.
float4 focusCracks(float2 p) {
    float2 id = floor(p), f = p - id, best = 0, who = 0; float one = 9;
    for (int y = -1; y < 2; y++) for (int x = -1; x < 2; x++) {
        float2 c = float2(x, y), e = c + hash22(id + c + 31.) - f; float d = dot(e, e);
        if (d < one) { one = d; best = e; who = id + c; }
    }
    float edge = 9;
    for (int y = -2; y < 3; y++) for (int x = -2; x < 3; x++) {
        float2 c = who - id + float2(x, y), e = c + hash22(id + c + 31.) - f, way = e - best;
        if (dot(way, way) > 1e-4) edge = min(edge, dot(.5 * (best + e), normalize(way)));
    }
    return float4(best, edge, hash2(who + 3.));
}
float2 focusPane(float2 d) { return turn(.5) * d * float2(1. / 330., 1. / 190.) + 17.; }

constant float focusSnap = 3.9, focusLets = 4.8, focusLands = 5.6;

float4 focusEnter(float2 g, constant World &u, constant float4 *windows) {
    float t = u.time.x; float2 o = u.origin.xy, d = g - o; float r = length(d), reach = u.origin.z;
    if (t < focusSnap) {
        float pull = smoothstep(2.0, focusSnap, t), heat = pull * pull * 1.15 + .20 * smoothstep(.5, 1.8, t);
        float shake = (hash1(floor(t * 30.)) - .5) * 9. * smoothstep(.2, 2.4, t) * smoothstep(3.8, 3.2, t);
        float2 v = g + float2(shake, -shake * .7);
        float4 all = float4(0, 0, 0, 1);
        if (t < 1.5) {
            // Cracks run out from the point, and then piece after piece comes loose and drops into the dark.
            float2 at = focusPane(v - u.origin.xy); float4 k = focusCracks(at);
            float other = fract(k.w * 57.3), run = t * 4800. - r * .66 - 90. * other, begun = smoothstep(0., 140., run);
            float falls = max(t - .22 - .72 * k.w - r / u.origin.z * .18, 0.), gone = smoothstep(0., .05, falls);
            float wide = k.z * 235., hair = exp(-wide / .55) + .22 * exp(-abs(wide - 3.4) / .7) + .07 * exp(-wide / 9.);
            float3 ice = float3(.72, .86, 1.);
            float side = .25 + .75 * pow(noise2(normalize(k.xy + 1e-4) * 2.5 + k.w * 20.), 2.) * 2.;
            float3 c = ice * begun * hair * side * (1 - gone);
            // A flat gleam in each, as the piece tips.
            float tip = smoothstep(.0, .22, t - .1 - .72 * k.w - r / u.origin.z * .18);
            c += ice * tip * (1 - gone) * (.03 + .30 * exp(-focusSq((dot(k.xy, normalize(hash22(float2(k.w * 91., 5.)) - .5)) + .75 - tip * 1.4) * 5.)));
            c += ice * exp(-r / 130.) * exp(-t * 9.) * 1.6;
            // The loose piece, smaller and smaller, is seen in its hole.
            if (falls > 0 && falls < .9) {
                float small = 1. / (1. + falls * falls * 7. + falls * .5);
                float2 mid = at + k.xy, slip = float2(other - .5, -.6) * falls * falls * .5, q = mid + turn((other - .5) * falls * 2.2) * (at - mid - slip) / small;
                float4 l = focusCracks(q);
                float mine = step(.999, 1 - abs(l.w - k.w)), rim = l.z * 235. * small;
                float gleam = exp(-focusSq((dot(l.xy, normalize(hash22(float2(k.w * 91., 5.)) - .5)) + .3 - falls * 2.) * 3.5));
                c += ice * mine * gone * smoothstep(.9, .2, falls) * (exp(-rim / .8) * .9 + .25 * exp(-abs(rim - 5. * small) / .8) + gleam * .38 + .045);
            }
            all = float4(c, max(gone, begun * exp(-wide / 2.) * .6));
        }
        float dark = all.a;
        all.rgb += focusVoid(g, t, heat, u) * smoothstep(.3, 1.6, t) * dark;
        // Large pieces, from far to near.
        for (int i = 0; i < 44; i++) {
            float n = float(i) + 1., z = n / 44.;
            float4 h = float4(hash22(float2(n * 7.3, 2.1)), z, hash1(n * 3.7)), m = float4(hash22(float2(n * 5.1, 8.3)), hash22(float2(n * 9.7, 4.9)));
            float4 fly = focusFly(h, m, t, u);
            float size = 150. + 130. * h.w, far = size * fly.z * 2.4 * (1 + 2.6 * fly.w * fly.w * fly.w) + 400.;
            float2 e = v - fly.xy;
            if (dot(e, e) > far * far || fly.w >= 1) continue;
            FocusBit b = focusBit(h, m, fly, t, size, u);
            float speed = length(b.v); float2 way = speed > .5 ? b.v / speed : float2(1, 0), side = float2(-way.y, way.x);
            if (abs(dot(e, way)) > focusReach(b, way) || abs(dot(e, side)) > focusReach(b, side)) continue;
            float4 one = focusMatter(e, b, heat, u);
            all = float4(one.rgb + all.rgb * (1 - one.a), max(all.a, one.a));
        }
        // The point that takes it all.
        float rr = r / 1080.;
        all.rgb += float3(.82, .91, 1.) * pull * pull * (.00075 / (rr * rr + .00035) + .020 / (rr + .06));
        all.rgb += float3(.8, .9, 1.) * pow(pull, 4.) * exp(-abs(d.y) / 2.5) * exp(-abs(d.x) / 420.) * .8;
        // It shrinks to nothing in the last moment.
        float shut = smoothstep(focusSnap, focusSnap - .09, t);
        all.rgb *= mix(exp(-r / 60.), 1., shut) * smoothstep(focusSnap, focusSnap - .03, t);
        return float4(all.rgb, max(all.a, smoothstep(1.2, 1.5, t)));
    }
    if (t < focusLands) {
        float f = (t - focusLets) / (focusLands - focusLets);
        if (f <= 0) return float4(0, 0, 0, 1);
        float top = max(u.all.y + u.all.w - o.y, 700.), h = top * (1 - f * f), x = abs(d.x), up = abs(d.y);
        // Above, the drop and the way it came. Below, its image in the black water, coming up.
        float side = d.y >= 0 ? 1. : .34, s = up - h;
        float body = 5. * (1 - .5 * f);
        float2 e = float2(x / body, s / (body * (1. + 5. * f)));
        float3 c = float3(1.) * exp(-dot(e, e)) * 5.;
        c += float3(.70, .86, 1.) * step(0., s) * exp(-s / (90. + 520. * f)) * (exp(-x * x / 3.) * 1.4 + exp(-x / 22.) * .10);
        c += float3(.5, .72, 1.) * (13. / (length(float2(x, s)) + 26.)) * .34 + float3(.30, .46, .75) * exp(-length(float2(x, s)) / 700.) * .05;
        // Close to the water it lights it.
        float2 w = float2(d.x, d.y * 3.4);
        c += float3(.45, .68, 1.) * exp(-length(w) / (40. + h * .5)) * .30 * f * f * smoothstep(0., -60., d.y);
        return float4(c * side, 1);
    }
    float a = t - focusLands, whole = 2.55, q = saturate(a / whole);
    // Seen from the side at first, and then from above.
    float tip = mix(.26, 1., smoothstep(0., .85, a));
    float2 v = float2(d.x, d.y / tip);
    float rr = length(v), R = reach * 1.22 * (1 - pow(1 - q, 1.55)), w = 24. + 66. * smoothstep(0., 1.1, a);
    float ragged = (noise2(v / max(rr, 1.) * 1.6 + a * .3) - .5) * 60. * smoothstep(0., .9, a) * smoothstep(100., 2200., rr);
    float ahead = rr - R + ragged, s = focusSwell(ahead, w);
    float gone = smoothstep(2.6, 1.7, a), far = 1. / (1. + rr / 2600.);
    float3 ice = float3(.62, .83, 1.);
    float3 c = focusGloss(s, v, ice, a) * gone * (.60 + .75 * far);
    c += ice * exp(-abs(ahead) / (w * 3.)) * .07 * gone;
    // The flash runs over the dark water long before the wave, and finds every small ripple in it.
    float2 lies = float2(d.x * .0034, d.y * .0082);
    float2 bent = float2(fbm2(lies * 1.3 + a * .5), fbm2(turn(1.1) * lies * 1.3 + 30. - a * .4)) * 3.2;
    float net = 1 - abs(2 * noise2(turn(.4) * lies * 2.1 + bent) - 1), web = 1 - abs(2 * noise2(turn(-.7) * lies * 3.7 - bent + 9.) - 1);
    float glint = pow(net, 9.) * .55 + pow(web, 14.) * .35 + pow(net * web, 7.) * 2.2;
    glint *= smoothstep(.25, .8, noise2(lies * .8 + 50. + a * .3));
    float flash = exp(-a * 1.9) * smoothstep(0., .05, a) + .16 * smoothstep(.1, .5, a) * smoothstep(1.7, .7, a);
    c += ice * flash * (.10 * exp(-rr / 1900.) + glint * (.10 + .75 * exp(-rr / 1500.))) * smoothstep(-w, w * 2., ahead);
    // The splash.
    float near = length(float2(d.x, d.y * 1.6));
    c += float3(.8, .92, 1.) * exp(-near / (60. + 1500. * a)) * exp(-a * 5.5) * 3.;
    float column = exp(-abs(d.x) / (1.6 + 26. * a)) * step(0., d.y) * exp(-d.y / (420. * a + 30.)) * exp(-a * 5.) * 1.6;
    c += ice * column;
    c += ice * focusEdges(g, u, windows, 26.) * exp(-abs(ahead + w * 1.3) / (w * 1.6)) * .8 * gone;
    float black = smoothstep(-w * 4.4, -w * .5, ahead) * (1 - smoothstep(2.3, 2.6, a));
    return float4(c, black);
}

fragment float4 focusShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]]) {
    float2 g = globalPoint(in, u), o = u.origin.xy, d = g - o;
    float t = u.time.x, reach = u.origin.z, r = length(d);
    int kind = u.kind.x;
    if (kind == enter) return focusEnter(g, u, windows);
    if (kind == away) {
        float black = smoothstep(0., 2.1, t);
        return float4(focusAway(g, u, t) * smoothstep(.2, 2.4, t), black);
    }
    if (kind == wake) {
        float q = saturate(t / 2.7), R = reach * 1.25 * (1 - pow(1 - q, 1.7)) * smoothstep(0., .16, t), w = 20. + 62. * smoothstep(0., .9, t);
        float ahead = r - R + (noise2(d / max(r, 1.) * 2.5 + t * .4) - .5) * 26.;
        float black = smoothstep(-w * 4.4, -w * .4, ahead) * (1 - smoothstep(2.5, 2.8, t)), gone = smoothstep(2.9, 1.9, t);
        float s = focusSwell(ahead, w);
        float3 c = float3(0), tint = focusTale(u).tint;
        // The water in front of the wave bends what it mirrors.
        if (black > 0) c = focusAway(g + (r > 1 ? d / r : 0.) * s * 34., u, 100.) * black * (1 + smoothstep(w * 5., 0., ahead) * .8);
        c += focusGloss(s, d, tint, t) * gone * (.4 + .7 / (1 + r / 2600.));
        c += tint * exp(-r / (60. + 900. * t)) * exp(-t * 6.) * 1.2;
        c += tint * focusEdges(g, u, windows, 24.) * exp(-abs(ahead + w) / (w * 1.5)) * .6 * gone;
        return float4(c, black);
    }
    if (kind == done) {
        float q = saturate(t / 3.9), R = reach * 1.15 * (1 - pow(1 - q, 1.5)), w = 58.;
        float ahead = r - R + (noise2(d / max(r, 1.) * 2. + t * .3) - .5) * 30.;
        float gone = smoothstep(3.9, 2.4, t) * smoothstep(0., .25, t), s = focusSwell(ahead, w) * .82;
        float3 tint = mix(float3(.62, .83, 1.), float3(1., .86, .66), .25);
        float3 c = focusGloss(s, d, tint, t) * .42 * gone + tint * exp(-abs(ahead) / 190.) * .045 * gone;
        c += tint * focusEdges(g, u, windows, 18.) * exp(-abs(ahead + 60.) / 120.) * .55 * gone;
        c += tint * exp(-r / (40. + 420. * t)) * exp(-t * 4.) * .55;
        return float4(c, exp(-focusSq((ahead + w * .7) / (w * 1.6))) * .16 * gone);
    }
    if (kind == alert) {
        // Red, broken, and it stops halfway and falls back.
        float3 red = float3(1., .27, .13), c = float3(0);
        float dark = 0;
        for (int i = 0; i < 2; i++) {
            float a = t - float(i) * .62; if (a < 0) continue;
            float q = saturate(a / 3.), R = reach * .85 * (1 - pow(1 - q, 2.4)), w = 50.;
            float torn = (fbm2(d / max(r, 1.) * 5. + float(i) * 9.) - .5) * 420. * smoothstep(0., .7, a) + (noise2(g * .02) - .5) * 60.;
            float ahead = r - R + torn, gone = smoothstep(2.9, .9, a) * smoothstep(0., .1, a);
            c += focusGloss(focusSwell(ahead, w), d, red, t) * float3(1., .55, .42) * .55 * gone + red * exp(-abs(ahead) / 150.) * .13 * gone;
            c += red * focusEdges(g, u, windows, 20.) * exp(-abs(ahead + 50.) / 170.) * .8 * gone;
            dark += exp(-focusSq(ahead / 220.)) * .22 * gone;
        }
        float2 e = min(g - u.frame.xy, u.frame.xy + u.frame.zw - g);
        float rim = exp(-min(e.x, e.y) / 48.), beat = exp(-focusSq((t - .32) / .26)) + .8 * exp(-focusSq((t - .98) / .34)) + .25 * smoothstep(1., 1.5, t) * smoothstep(3.7, 2., t);
        c += red * rim * beat * .36 * (.7 + .6 * noise2(g * .006 + t * .5));
        c += red * exp(-r / 260.) * beat * .30;
        return float4(c, saturate(dark + rim * beat * .2));
    }
    if (kind == ping) {
        // The window pushes the water away from its edges. Its light comes along the way it flew.
        float2 half_ = max(u.from.zw, 60.), from = u.from.xy;
        float a = t - .16, box = toBox(d, half_, 14.);
        float3 ice = float3(.62, .83, 1.), c = float3(0);
        float2 way = o - from; float far = length(way);
        if (far > 1) {
            float along = dot(g - from, way) / (far * far), side = abs(dot(g - from, float2(-way.y, way.x)) / far);
            float head = smoothstep(0., .24, t), tail = smoothstep(.02, .5, t);
            float on = smoothstep(tail - .02, tail + .3, along) * step(along, head) * step(0., along);
            c += ice * on * (exp(-side / 1.6) * .9 + exp(-side / 26.) * .16) * step(0., box);
        }
        if (a > 0) {
            float R = 330. * (1 - exp(-a * 2.6)), w = 26., ahead = box - R, gone = smoothstep(1.3, .25, a);
            if (box > -40.) c += focusGloss(focusSwell(ahead, w) * .95, d, ice, t) * .75 * gone * smoothstep(-4., 6., box);
            c += ice * (exp(-abs(box) / 1.6) * 1.2 + exp(-abs(box) / 22.) * .30) * exp(-a * 3.4) * smoothstep(0., .04, a);
        }
        return float4(c * smoothstep(1.48, 1.2, t), 0);
    }
    if (kind == cut) {
        // An eye that closes.
        float q = smoothstep(0., .26, t), R = reach * (1 - q) * (1 - q), black = max(smoothstep(R - 260. * (1 - q) - 1., R + 1., r), step(.27, t));
        float3 c = float3(.62, .83, 1.) * exp(-abs(r - R) / 18.) * .5 * (1 - q) * smoothstep(0., .05, t);
        return float4(c, max(black, smoothstep(.12, .27, t)));
    }
    // act: this screen is held. The light comes down on it and stays at its edges for a moment.
    float2 l = o - u.frame.xy;
    if (l.x < 0 || l.y < 0 || l.x > u.frame.z || l.y > u.frame.w) return float4(0);
    float2 e = min(g - u.frame.xy, u.frame.xy + u.frame.zw - g);
    float y = 1 - in.at.y, front = smoothstep(0., .9, t) * 1.5, fade = smoothstep(2.3, 1.1, t);
    float lit = smoothstep(front, front - .45, y), crest = exp(-focusSq((y - front + .1) / .035));
    float m = min(e.x, e.y);
    float3 ice = float3(.62, .83, 1.);
    float3 c = ice * lit * fade * (exp(-m / 2.2) * 1.0 + exp(-m / 46.) * .34);
    c += ice * crest * .16 * fade * (.5 + .5 * noise2(g * float2(.012, .05)));
    float beam = abs(g.x - o.x); c += ice * exp(-beam / 300.) * (1 - y) * lit * fade * .10;
    return float4(c, 0);
}

// ---- Pieces of light ---------------------------------------------------------
// The large animals of the story, made of lights. Each light has its own place on the skin. xy: where, z: how bright.
float3 focusBeast(float2 b, float2 e, float2 g, FocusTale a, float side, float before = 0.) {
    float t = a.t + before, s = a.s + before, light = 1; int kind = a.n % 3;
    // Every third light belongs to the young one, that swims beside.
    bool small = g.y < .20; float size = small ? .42 : 1., late = small ? 5. : 0., w = t * (small ? 1.05 : .62) + late;
    float3 p; float q = e.x;
    if (kind == 0) {
        // A whale. x along its body, nose at +.5.
        if (q < .80) {
            float v = b.x * b.x * .35 + b.x * .65, r = .150 * sqrt(saturate(v * 4.6 + .02)) * pow(1 - v, .92) + .010, o = b.y * 6.2832;
            // Long folds under the throat.
            bool fold = sin(o) < -.25 && v < .48; if (fold) o = floor(o * 6.) / 6.;
            p = float3(.5 - v, sin(o) * r * (sin(o) < 0 ? .95 : .80), cos(o) * r);
            light = fold ? 1.15 : .40 + .75 * pow(1 - abs(cos(o)), 1.) * step(0., sin(o)) + .3 * pow(abs(sin(o)), 6.);
            if (v < .13 && fold) p.y *= .8;
        } else if (q < .885) {
            float v = b.y * 2 - 1, l = abs(v); p = float3(-.47 - .125 * pow(l, 1.4) + b.x * .115 * (1 - l) - .02 * cos(l * 3.), .012, v * .215); light = .62;
            if (e.y < .35) { p.x = -.47 - .125 * pow(l, 1.4) - .02 * cos(l * 3.); light = 1.1; }
        } else if (q < .988) {
            float v = b.x, d = e.y < .5 ? 1. : -1.; p = float3(.235 - .19 * v + (b.y - .5) * .095 * (1 - v * v * .85), -.085 - (.085 + .05 * sin(w * .9)) * v, d * (.10 + .13 * v)); light = .45 + .7 * step(.42, abs(b.y - .5));
        } else { p = float3(mix(-.13 - .085 * b.x, -.212, b.y), .040 - .10 * (b.x - .3) * .085 + .036 * b.y, 0); light = .55; }
        float back = saturate(.35 - p.x); p.y += .11 * back * back * sin(w - back * 2.4) + .012 * sin(w + 1.); p.x += .01 * cos(w);
    } else if (kind == 1) {
        // A crane with wide wings.
        float beat = sin(w * 1.5);
        if (q < .74) {
            float v = e.y * 2 - 1, l = abs(v), chord = .155 * (1 - .62 * l * l) , row = b.x;
            // Feathers: the outer ones stand apart.
            float f = floor(l * 26.) / 26.; if (row > .45) { l = mix(l, f, smoothstep(.2, .5, l)); chord *= .85 + .35 * fract(f * 13.) * .5 + .15; }
            p = float3(.05 + .05 * sin(l * 3.1) - .10 * l * l - row * chord, .02 + (.24 * beat * l - .10 * sin(w * 1.5 - 1.1) * l * l) + .05 * l, (v < 0 ? -l : l) * .62);
            light = .34 + .40 * step(row, .08) + .40 * smoothstep(.86, 1., row);
        } else if (q < .87) { float v = b.x, r = .038 * sqrt(sin(3.1416 * pow(v, .8)) + .02), o = b.y * 6.28; p = float3(.17 - .36 * v, sin(o) * r - .012 * beat, cos(o) * r); light = .9; }
        else if (q < .95) { float v = b.x; p = float3(.16 + .25 * v + .03 * step(.93, v) * e.y * 2., .035 * sin(v * 3.1) + (.020 - .013 * v) * (b.y - .5) - .012 * beat, 0); light = .50 + .5 * step(.9, v); }
        else { float v = b.x; p = float3(-.19 - .24 * v, -.03 * v * v + (b.y - .5) * (.012 + .030 * v) - .012 * beat, (e.y - .5) * .05); light = .42; }
    } else {
        // A ray. Its wings roll like slow waves.
        if (q < .86) {
            float v = b.y * 2 - 1, l = abs(v), front = .22 - .30 * pow(l, 1.35), rear = -.20 + .10 * l * l + .02 * cos(l * 9.); float r = b.x;
            if (e.y < .30) r = floor(r * 7.) / 7.;
            p = float3(mix(front, rear * (1 - l) + front * l - .015, r), .045 * (1 - l) * (1 - l) * sin(r * 3.14) + .17 * l * l * sin(w * 1.05 - l * 1.7), v * .52);
            light = .42 + 1.1 * step(r, .03) + .5 * smoothstep(.75, 1., l) + (e.y < .30 ? .35 : 0.);
        } else if (q < .95) { float v = b.x; p = float3(-.20 - .50 * v, .03 * sin(w * .9 - v * 4.) * v, .03 * sin(w * .6 - v * 3.) * v); light = 1.2 - .6 * v; }
        else { float d = b.y < .5 ? 1. : -1.; p = float3(.21 + .075 * b.x, -.015 * b.x, d * (.062 - .015 * b.x)); light = 1.3; }
    }
    // Slowly along all screens, turned a little toward the eye.
    float go = (s - 236.) / 124., yaw = (kind == 0 ? .42 : .60) + .30 * sin(t * .07 + late), roll = .10 * sin(t * .11) + (kind == 0 ? .10 : .42);
    p.yz = turn(roll) * p.yz; p.xz = turn(yaw) * p.xz;
    float deep = 1. / (1. + p.z * .35), length_ = (kind == 0 ? 2.05 : kind == 1 ? 1.45 : 1.60) * size;
    float2 c = float2(mix(-side * .72, side * .66, go), .33 + .055 * sin(s * .083) + .03 * sin(s * .19));
    if (small) c += float2(-.62 + .16 * sin(s * .06), -.16 + .07 * sin(s * .13));
    float tilt = .10 * cos(s * .083);
    return float3(c + turn(tilt) * p.xy * deep * length_, light * (.72 + .5 * (deep - 1.) * 3. + .2));
}

struct FocusPiece { float4 position [[position]]; float2 at; float4 color [[flat]]; float4 inv [[flat]]; float4 n [[flat]]; float4 more [[flat]]; float4 way [[flat]]; };
FocusPiece focusSpot(Dust d) {
    FocusPiece p; p.position = d.position; p.at = d.at; p.color = d.color; p.inv = 0; p.n = 0; p.more = 0; p.way = 0; return p;
}
vertex FocusPiece focusDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    float n = float(iid), t = u.time.x;
    float4 none = float4(0), h = float4(hash22(float2(n * .37, 1.3)), hash22(float2(n * .37, 7.1))), k = float4(hash22(float2(n * .41, 13.7)), hash22(float2(n * .41, 19.9)));
    int kind = u.kind.x;
    if (kind == enter && t < focusSnap) {
        float pull = smoothstep(2.0, focusSnap, t), heat = pull * pull * 1.15 + .20 * smoothstep(.5, 1.8, t);
        float4 fly = focusFly(h, k, t, u);
        if (iid >= 14000 || fly.w >= 1 || t < .08 + 1.5 * k.x || (iid % 3 != 0 && fly.w > .72 + .2 * h.w)) return focusSpot(piece(vid, 0, 0, 0, none, u));
        float size = 9. + 40. * h.w * h.w * h.w;
        FocusBit b = focusBit(h, k, fly, t, size, u);
        // Small pieces of the same matter. When they are very fast, only a line is left of them.
        if (iid < 2600 && (iid < 160 || length(b.v) < 24.)) {
            float2 c = float2((vid == 1 || vid == 2 || vid == 4) ? 1. : -1., (vid == 2 || vid == 4 || vid == 5) ? 1. : -1.);
            float speed = length(b.v);
            float2 way = speed > .5 ? b.v / speed : float2(1, 0), side = float2(-way.y, way.x);
            float2 e = way * c.x * focusReach(b, way) + side * c.y * focusReach(b, side);
            FocusPiece p; p.position = float4((b.at + e - u.frame.xy) / u.frame.zw * 2 - 1, 0, 1); p.at = e;
            p.color = float4(b.at, heat, b.on); p.inv = b.inv; p.n = float4(b.n, b.soft); p.more = float4(b.back, b.seed, b.k); p.way = float4(b.v, b.page, b.q);
            return p;
        }
        // Splinters and dust: a point of light, or a line while it is fast.
        float4 old = focusFly(h, k, t - .012, u); float2 v = fly.xy - old.xy; float speed = length(v), away_ = 1. / (1. + length(u.origin.xy - fly.xy) / 900.);
        float blur = 5. * smoothstep(1.4, 3., fly.z), thick = (.55 + .9 * h.w * h.w) * (.6 + .5 * fly.z) + blur;
        float spin = pow(.5 + .5 * sin(t * (4. + 9. * k.y) + h.w * 60.), 6.);
        float3 c = mix(float3(.66, .82, 1.), float3(1., .74, .46), step(.86, k.w)) * (.10 + .9 * spin + heat * away_ * 1.6) * smoothstep(0., .3, t - .08 - 1.5 * k.x);
        c *= min(1.3, 5. / (3. + speed * .10)) / (1. + blur * 1.3) * mix(1., .16, pull * pull * exp(-length(u.origin.xy - fly.xy) / 420.));
        // Never thinner than a pixel, or the line falls apart into dots.
        float full = max(thick, 1.7); c *= thick / full; thick = full;
        return focusSpot(piece(vid, (fly.xy + old.xy) * .5 - u.frame.xy, float2(clamp(speed * .8, thick * 1.2, 230.), thick), v, float4(c, 1), u));
    }
    if (kind == enter && t > focusLands && iid < 2600) {
        // Beads thrown up by the drop, back down, and out.
        float a = t - focusLands - k.w * .05, life = .45 + 1.15 * h.w;
        if (a < 0 || a > life) return focusSpot(piece(vid, 0, 0, 0, none, u));
        float dir = h.x * 6.2832, out = (90. + 620. * h.y * h.y) * (1 + .5 * k.x), up = 260. + 760. * k.y * k.y * (1.1 - h.y);
        float2 at = float2(cos(dir) * out * a, sin(dir) * out * a * mix(.26, .8, saturate(a)) + up * a - 620. * a * a);
        float2 v = float2(cos(dir) * out, up - 1240. * a);
        float s = 1. + 2.4 * k.z * k.z;
        return focusSpot(piece(vid, u.origin.xy + at - u.frame.xy, float2(s + length(v) * .009, s), v, float4(float3(.72, .88, 1.) * 1.7 * (1 - a / life) * (.4 + h.z), 1), u));
    }
    if (kind == away || kind == wake) {
        float fade = kind == away ? smoothstep(1.5, 5., t) : smoothstep(.5, .1, t);
        if (fade <= 0) return focusSpot(piece(vid, 0, 0, 0, none, u));
        FocusTale a = focusTale(u); float s = a.t, side = u.all.z / 2160.; float2 zero = float2(u.all.x + u.all.z * .5, focusHorizon(u)) - u.frame.xy;
        if (iid < 1100) {
            // Motes near the light, seen only where it reaches them.
            float x = (h.x - .5) * (.05 + h.y * 1.3) + .03 * sin(s * .05 * (1 + k.x) + k.y * 30.), y = fract(h.z + s * (.0012 + .0035 * k.z) * (k.x < .5 ? 1. : -1.)) * 1.2 - focusFoot + .01;
            float twinkle = .35 + .65 * pow(.5 + .5 * sin(s * (.4 + k.w) + k.x * 50.), 3.);
            float l = (.014 / (abs(x) + .016) * a.slit + a.open * .55 * exp(-abs(x) * 2.6)) * twinkle * smoothstep(1.1, .8, y) * smoothstep(-focusFoot, -focusFoot + .08, y);
            return focusSpot(piece(vid, zero + float2(a.x + x, y) * 1080., float2(.8 + 1.5 * h.w * h.w), float2(1, 0), float4(mix(a.tint, float3(1), .4) * l * fade * 1.1, 1), u));
        }
        if (iid < 1500) {
            // Fireflies over the reeds, on every screen.
            bool lap = iid < 1230; float x = lap ? a.x + (h.x < .5 ? -1. : 1.) * (.42 + .42 * h.y) : (h.x * 2 - 1) * side, y = lap ? -1.36 + .60 * h.z : -.34 + .30 * h.z * h.z;
            if (!lap && abs(x - a.x) < .9) return focusSpot(piece(vid, 0, 0, 0, none, u));
            float2 e = float2(sin(s * (.13 + .2 * k.x) + k.y * 40.) + .4 * sin(s * .57 + k.z * 30.), cos(s * (.17 + .15 * k.z) + k.w * 40.)) * .055;
            float on = pow(saturate(sin(s * (.5 + .7 * k.x) + k.y * 60.)), 3.);
            return focusSpot(piece(vid, zero + (float2(x, y) + e) * 1080., float2(3.2 + 2.6 * k.z), float2(1, 0), float4(float3(.86, 1., .46) * on * fade * .85, 1), u));
        }
        if (iid < 1530) {
            // Falling stars, while the sky answers.
            float every = 7. + 9. * h.x, q = s / every + h.y, age = fract(q) * every, life = .9 + .8 * h.z; float2 r = hash22(float2(floor(q), n));
            if (age > life || a.n % 3 == 1 || a.sky < .3) return focusSpot(piece(vid, 0, 0, 0, none, u));
            float2 way = normalize(float2(-1., -.34 - .2 * h.w)), at = float2((r.x * 2.4 - 1.) * side, .40 + .30 * r.y) + way * age * .62;
            return focusSpot(piece(vid, zero + at * 1080., float2(90. * sin(3.14 * age / life) + 2., 1.5), way, float4(float3(.85, .94, 1.) * sin(3.14 * age / life) * 1.6 * a.sky * fade, 1), u));
        }
        // Thousands of lights leave the water, and find each other.
        if (a.s < 176 || a.s > 392) return focusSpot(piece(vid, 0, 0, 0, none, u));
        bool image = iid % 5 == 0; float m = image ? n + 1 : n;
        float2 b = hash22(float2(m * .37, 3.3)), e = hash22(float2(m * .41, 5.9)), g = hash22(float2(m * .29, 8.7));
        float born = 177. + 34. * g.x, age = a.s - born; if (age < 0) return focusSpot(piece(vid, 0, 0, 0, none, u));
        float gather = smoothstep(222. + 16. * g.y, 252. + 18. * g.y, a.s), leave = smoothstep(338. + 26. * g.x, 362. + 26. * g.x, a.s);
        float low = -.03 - .36 * e.x * e.x; float2 start = float2((b.x * 2 - 1) * side * 1.02, low + (1 - exp(-age * .045)) * (.25 + .62 * g.y));
        start += float2(sin(age * .31 + g.x * 40.) + .5 * sin(age * .73 + g.y * 30.), .4 * cos(age * .41 + b.y * 30.)) * .035 * min(age * .1, 1.);
        float3 at = focusBeast(b, e, g, a, side), was = focusBeast(b, e, g, a, side, -.12);
        float2 p = mix(start, at.xy, gather) + turn(g.x * 6.28 + a.s * .15) * float2(.20 * gather * (1 - gather), 0);
        p += leave * float2(sin(a.s * .2 + g.y * 20.) * .10 + (g.x - .5) * 1.1, .18 + .55 * g.y);
        float beat = .62 + .38 * sin(s * (1.1 + 2.4 * g.y) + g.x * 50.), power = mix(.55, at.z, gather) * beat * (1 - leave * leave) * smoothstep(0., 3., age);
        float2 v = (at.xy - was.xy) * gather;
        float3 col = mix(mix(a.tint, float3(1), .25), float3(.50, .80, 1.), .55 * step(.55, e.y)) * power * 1.9;
        float2 half_ = float2(1.9 + 1.7 * g.x * g.x + length(v) * 20., 1.9 + 1.7 * g.x * g.x);
        if (image) {
            if (p.y < .0) return focusSpot(piece(vid, 0, 0, 0, none, u));
            p.y = -p.y * .82 - .03; p.x += .006 * sin(p.y * 90. - s * 1.9); if (p.y < -.37) col *= .6;
            col *= .60; half_ = float2(4. + 9. * e.y, 1.2); v = float2(0, 1);
        }
        return focusSpot(piece(vid, zero + p * 1080., half_, length(v) > 1e-6 ? v : float2(1, 0), float4(col * fade, 1), u));
    }
    return focusSpot(piece(vid, 0, 0, 0, none, u));
}
fragment float4 focusDustLight(FocusPiece in [[stage_in]], constant World &u [[buffer(0)]]) {
    if (in.n.z == 0) {
        float r = length(in.at);
        return float4(in.color.rgb * (exp(-r * r * 5.) * smoothstep(1., .8, r)), 0);
    }
    FocusBit b; b.at = in.color.xy; b.on = in.color.w; b.inv = in.inv; b.n = in.n.xyz; b.soft = in.n.w; b.back = in.more.xy; b.seed = in.more.z; b.k = in.more.w; b.v = in.way.xy; b.page = in.way.z; b.q = in.way.w;
    float near = length(u.origin.xy - in.color.xy);
    return float4(focusMatter(in.at, b, in.color.z, u).rgb * mix(1., .22, in.way.w * exp(-near / 420.)), 0);
}

// ---- Behind the windows -----------------------------------------------------
fragment float4 focusBack(Corner in [[stage_in]], constant World &u [[buffer(0)]]) {
    float2 g = globalPoint(in, u);
    FocusAir a = focusAir(u, u.time.z);
    a.end = -.01; a.wide = .0022; a.core = 1; a.haze = 1; a.bead = -1;
    float3 c = focusScene(focusAt(g, u), a, u, 0, 1. / 1080.);
    // Asleep: a third of the light, and never brighter than words need.
    c *= .80; c = c / (1 + c * 2.6);
    return float4(c * smoothstep(0., 1.5, u.time.x + .4), 1);
}

// ---- The live screen --------------------------------------------------------
fragment float4 focusPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]]) {
    float2 size = u.frame.zw, at = in.at * size; float k = min(size.x / 1920., size.y / 1080.), t = u.time.z, px = 1. / u.time.w;
    float line = size.y * .335, y = (at.y - line) / size.y, x = (at.x - size.x * .5) / size.y;
    float3 ice = float3(.62, .82, 1.), gold = float3(1., .74, .44), c = float3(0);
    float2 s = float2(0);
    bool wet = y < 0;
    float e = max(-y, .0015), deep = 1. / e;
    float2 lies = float2(x * deep, 1.4 * deep);
    if (wet) {
        float foot = deep * deep * 1.4 / size.y;
        for (int i = 0; i < 2; i++) {
            float f = i == 0 ? 2.1 : 8.; float2 w = lies * f + float2(t * .10, -t * .17) * (1 + float(i));
            float n = noise2(w); s += float2(noise2(w + float2(.35, 0)) - n, noise2(w + float2(0, .35)) - n) * exp(-f * f * foot * foot * 1.5) * (i == 0 ? .07 : .05);
        }
    }
    float2 q = float2(x + s.x, wet ? e + s.y * 2. : y);
    float fog = fbm2(float2(q.x * 1.2 + t * .008, q.y * 2.6 - t * .004) + noise2(q * 2. + 5.) * .6);
    fog = .3 + 2.2 * fog * fog;
    // The light on the horizon grows with today's focus time.
    float share = u.values.z, reach = .16 + size.x / size.y * .5 * share, in_ = smoothstep(reach + .22, reach - .12, abs(q.x));
    float glow = .35 + .65 * share;
    float3 dawn = float3(1., .90, .76) * exp(-q.y * 210.) * .85 + gold * exp(-q.y * 26.) * .26 + float3(.80, .34, .30) * exp(-q.y * 9.) * .10;
    c += dawn * in_ * glow * (wet ? .50 : 1.);
    c += float3(.032, .052, .092) * fog * (.35 + .65 * exp(-q.y * 2.6)) * (wet ? .55 : 1.);
    float ridge = .012 + .040 * focusRidge(q.x * 1.3 + 9., 2.);
    c *= mix(1., .38, smoothstep(ridge + .001, ridge - .001, q.y) * smoothstep(.0, .006, q.y));
    int many = u.count.y / 2;
    for (int i = 0; i < many; i++) {
        float4 m = marks[i * 2], b = marks[i * 2 + 1];
        float state = m.z, own = b.x * 40.;
        float3 tint = state < .5 ? ice : state < 1.5 ? float3(.95, .96, 1.) : state < 2.5 ? float3(1., .30, .16) : gold;
        // Working lights breathe, finished ones rest, stopped ones are embers, waiting ones are half asleep.
        float power = state < .5 ? .85 + .30 * sin(t * 1.1 + own) : state < 1.5 ? .72 : state < 2.5 ? .55 + .25 * noise2(float2(t * 3., own)) + .2 * sin(t * 2.2) : .34 + .26 * sin(t * .8 + own);
        float sway = sin(t * .23 + own) * 2.2 * k;
        if (!wet) {
            float2 d = at - m.xy; d.x -= sway;
            float r = length(d) / k;
            // A small glass drop with the light inside.
            float2 g = d / k; g.y *= g.y > 0 ? .62 : 1.; float shape = length(g);
            float body = smoothstep(8.6, 7.2, shape), inside = exp(-dot(g + float2(0, 1.5), g + float2(0, 1.5)) / 9.);
            c = mix(c, tint * .16, body);
            c += tint * body * pow(saturate(shape / 8.), 3.) * .55 * power + mix(tint, float3(1), .75) * inside * 2.4 * power;
            c += tint * power * (2.6 / (r + 7.) * exp(-r / 120.) * .55 + fog * .040 * exp(-r / 210.));
            // Its thread. For work, light runs down on it.
            if (d.y > 8. * k) {
                float dx = abs(at.x - m.x - sway * exp(-d.y / 260.)), up = d.y / k;
                float run = state < .5 ? exp(-focusSq((fract(up / 900. + t * (.07 + .03 * b.x) + own) - .5) * 16.)) : 0.;
                c += tint * smoothstep(1.1, .2, dx * u.time.w) * (.10 + .55 * run + .35 * exp(-up / 40.)) * power;
            }
            // How far it is.
            if (m.w >= 0) {
                float2 z = at - float2(m.x + 40. * k, m.y - 92. * k); float wide = min(b.z, 330. * k), full = wide * m.w;
                if (abs(z.y) < 30. * k && z.x > -30. * k && z.x < wide + 30. * k) {
                    float on = step(0., z.x) * step(z.x, wide);
                    c += tint * on * smoothstep(1.3 * k, .4 * k, abs(z.y)) * (z.x < full ? .95 : .13);
                    c += tint * exp(-length(float2(max(z.x - full, 0.) + max(-z.x, 0.), z.y)) / (4.5 * k)) * .16 * step(z.x, full + 20. * k);
                    c += mix(tint, float3(1), .6) * exp(-dot(z - float2(full, 0), z - float2(full, 0)) / (7. * k * k)) * 1.4;
                }
            }
        } else {
            // Its image: long and thin, and broken by the water.
            float hang = (m.y - line) / size.y, dx = (at.x - m.x) / size.y + s.x * 1.4, dy = e + s.y * 2.6 - hang * .62;
            float w = .0022 + e * .012;
            c += tint * power * (exp(-dx * dx / (w * w)) * exp(-dy * dy * 26.) * .26 + .0016 / (abs(dx) + .012) * exp(-dy * dy * 9.) * .22);
        }
    }
    // Mist where air and water meet.
    float near = exp(-y * y * (y > 0 ? 700. : 260.));
    float bank = smoothstep(.3, .9, fbm2(float2(x * 2. - t * .012, y * 12. + t * .008))) * near;
    c = mix(c, float3(.075, .105, .16) + gold * .16 * in_ * glow, bank * .7);
    // The words stand in this light. What is behind them steps back.
    float4 w = sheet(words, in.at);
    float2 o = float2(3.5 * k) / size;
    float around = max(max(sheet(words, in.at + o).a, sheet(words, in.at - o).a), max(sheet(words, in.at + float2(o.x, -o.y)).a, sheet(words, in.at + float2(-o.x, o.y)).a));
    c *= 1 - .55 * around;
    c = c * (1 - w.a) + w.rgb * .93;
    return float4(c, 1);
}
"""
