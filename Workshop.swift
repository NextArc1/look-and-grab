import AppKit

// The other screens in Iron Man mode, all in the style of its board: behind the windows, and over the clouds while nobody is there.

/// One screen in the style of the board. Behind the windows it is solid, and over the clouds they show through.
@MainActor final class WorkPanel: Hud {
    enum Part: Int, CaseIterable { case jobs, network, day, mac, steps, news, flight }
    let part: Part
    private let left: Date, isOver: Bool
    private let body = CALayer()
    private var shown: [String]?, latestShown: [String]?
    private let latest = CALayer()
    /// How the last two minutes went, for all of them: processor, memory, graphics, down, up.
    private static var past: [[Double]] = Array(repeating: [], count: 5)
    static func note(_ content: Board.Content) {
        for (index, value) in [content.processor, content.memory, content.machine.graphics ?? 0, content.machine.down, content.machine.up].enumerated() { past[index] = past[index].suffix(119) + [value] }
    }
    private var lines: [CAShapeLayer] = [], fills: [CAShapeLayer] = [], values: [CATextLayer] = [], cores: [(fill: CALayer, high: CGFloat)] = []
    private var speeds: CATextLayer?, gone: CATextLayer?, clock: CATextLayer?, apps = CALayer(), coreCount = -1
    private var jobs: [String: (arc: CAShapeLayer, share: CATextLayer, state: CATextLayer, doing: CATextLayer)] = [:]
    /// What an AI has to be for it to have finished while the user was gone.
    private let before: Set<String>
    // The day.
    private var hand: CALayer?, gone24: CAShapeLayer?, marks = CALayer(), dayNumber: CATextLayer?, weekday: CATextLayer?, month: CATextLayer?
    private var facts: [CATextLayer] = []
    // The flight.
    private var tapes: [CALayer] = [], heading: CALayer?

    init(_ part: Part, size: CGSize, scale: CGFloat, left: Date = Date(), before: Set<String> = [], over isOver: Bool = false) {
        (self.part, self.left, self.before, self.isOver) = (part, left, before, isOver)
        super.init(size: size, scale: scale)
        if isOver { root.backgroundColor = NSColor(red: 0.004, green: 0.010, blue: 0.020, alpha: part == .flight ? 0.10 : 0.42).cgColor } else {
            root.backgroundColor = NSColor(red: 0.010, green: 0.018, blue: 0.030, alpha: 1).cgColor
            honeycomb()
        }
        body.frame = root.bounds
        root.addSublayer(body)
        corners()
        switch part {
        case .mac: buildMac()
        case .news: buildNews()
        case .network: buildNetwork()
        case .day: buildDay()
        case .flight: buildFlight()
        case .jobs, .steps: break
        }
        sharpen()
    }
    private func title(_ text: String, on parent: CALayer? = nil) {
        write(text, 40, .white, .light, in: box(80, high - 130, 900, 56), on: parent)
        _ = bar(box(80, high - 142, wide - 160, 1.5), Armor.ice.withAlphaComponent(0.4), on: parent)
        _ = bar(box(80, high - 143, 70, 4), Armor.gold, on: parent)
    }
    /// Four corners, and a light that goes from one side to the other.
    private func corners() {
        let path = CGMutablePath(), i = 34 * unit, l = 46 * unit, w = size.width, h = size.height
        for (x, y, dx, dy) in [(i, i, l, l), (w - i, i, -l, l), (i, h - i, l, -l), (w - i, h - i, -l, -l)] {
            path.addLines(between: [CGPoint(x: x + dx, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + dy)])
        }
        shape(root.bounds, Armor.ice.withAlphaComponent(0.55), 2).path = path
        // Behind the windows it is calmer.
        guard isOver else { return }
        let light = CAGradientLayer()
        light.frame = CGRect(x: 0, y: 34 * unit, width: 260 * unit, height: 2 * unit)
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = [Armor.gold.withAlphaComponent(0).cgColor, Armor.gold.cgColor]
        root.addSublayer(light)
        let go = CABasicAnimation(keyPath: "position.x")
        go.fromValue = 0
        go.toValue = w
        go.duration = 7
        go.autoreverses = false
        go.repeatCount = .infinity
        go.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
        light.add(go, forKey: "go")
    }

    func update(_ content: Board.Content) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        switch part {
        case .jobs: showJobs(content)
        case .steps: showSteps(content)
        case .mac: showMac(content)
        case .news: showNews(content)
        case .network: showNetwork(content)
        case .day: showDay(content)
        case .flight: showFlight(content)
        }
    }

    // MARK: Each AI in a ring of its own

    /// The last three things they did, at the bottom.
    private func showLatest(_ content: Board.Content) {
        let all = Array(content.steps.suffix(3).reversed()), ids = all.map { "\($0.date.timeIntervalSince1970)|\($0.text)" }
        guard ids != latestShown else { return }
        latestShown = ids
        latest.sublayers = nil
        if !all.isEmpty { _ = bar(box(80, 196, wide - 160, 1.5), Armor.ice.withAlphaComponent(0.25), on: latest) }
        for (index, one) in all.enumerated() {
            let y = 146 - CGFloat(index) * 40, color = one.state == .stopped ? Armor.red : one.state == .finished ? Armor.ice : Armor.gold, row = CALayer()
            row.frame = box(80, y, wide - 160, 36)
            row.opacity = 1 - 0.25 * Float(index)
            latest.addSublayer(row)
            write(Say.time(one.date), 23, Armor.ice, in: box(0, 2, 120, 32), on: row)
            write(one.project, 23, color, in: box(136, 2, 230, 32), on: row)
            write(one.text, 23, .white, in: box(380, 2, wide - 540, 32), on: row)
        }
    }
    private func showJobs(_ content: Board.Content) {
        if latest.superlayer == nil { root.addSublayer(latest) }
        showLatest(content)
        let working = content.sessions.filter { $0.state == .working }, all = Array((working.isEmpty ? content.sessions : working).prefix(3))
        let ids = all.map { "\($0.id)|\($0.title)|\($0.state)|\($0.isWaiting)" } + ["\(working.count)"]
        if ids != shown {
            shown = ids
            body.sublayers = nil
            jobs = [:]
            title(working.isEmpty ? "All work is done" : working.count == 1 ? "1 AI at work" : "\(working.count) AIs at work", on: body)
            if all.isEmpty { write("No Claude Code sessions today", 30, Armor.ice, in: box(0, high / 2, wide, 44), .center, on: body) }
            // One gets a large ring, three get smaller ones.
            let r: CGFloat = all.count == 1 ? 250 : all.count == 2 ? 220 : 185, step = (wide - 160) / CGFloat(max(all.count, 1))
            for (index, one) in all.enumerated() {
                let x = 80 + step * (CGFloat(index) + 0.5), c = CGPoint(x: x * unit, y: (high * 0.615) * unit), color = Hud.color(one), isOn = one.state == .working && !one.isWaiting
                glow(r * 1.5, color.withAlphaComponent(0.20), at: c, on: body)
                ring(r, 1, color.withAlphaComponent(0.35), at: c, on: body)
                ring(r * 0.955, 8, color.withAlphaComponent(0.5), dashes: [1.0 / 720, 1.0 / 120 - 1.0 / 720], turn: isOn ? 90 : 0, at: c, on: body)
                ring(r * 0.89, 2, Armor.ice.withAlphaComponent(0.8), dashes: [0.21, 0.04, 0.02, 0.0633], turn: isOn ? -22 : 0, at: c, on: body)
                ring(r * 0.83, 5, color, dashes: [0.055, 0.945], turn: isOn ? 6 : 0, at: c, on: body)
                ring(r * 0.77, 1.5, Armor.ice.withAlphaComponent(0.6), dashes: [0.012, 0.008], turn: isOn ? -60 : 0, at: c, on: body)
                // One dot for each of its sub-agents.
                if one.helpers > 0 { ring(r * 1.06, 10, Armor.gold, dashes: [0.008, 1.0 / Double(one.helpers) - 0.008], turn: 30, at: c, on: body) }
                let arc = gauge(r * 0.67, 13, color, at: c, on: body)
                let share = write("", one.progress == nil ? 34 : 76, .white, .ultraLight, in: CGRect(x: c.x - r * 0.6 * unit, y: c.y - (one.progress == nil ? 24 : 46) * unit, width: r * 1.2 * unit, height: 94 * unit), .center, on: body)
                let w = step - 50, top = high * 0.615 - r - 84
                write(one.title, 34, .white, .regular, in: box(x - w / 2, top, w, 46), .center, on: body)
                let state = write("", 24, color, in: box(x - w / 2, top - 38, w, 34), .center, on: body)
                let doing = write("", 25, NSColor.white.withAlphaComponent(0.8), in: box(x - w / 2, top - 80, w, 36), .center, on: body)
                jobs[one.id] = (arc, share, state, doing)
            }
        }
        for one in all {
            guard let job = jobs[one.id] else { continue }
            job.arc.strokeEnd = one.state == .finished ? 1 : one.progress ?? 0
            set(job.share, one.state == .finished ? "Done" : one.state == .stopped ? "Error" : one.progress.map(Say.percent) ?? (one.isWaiting ? "Waiting" : "Working"))
            set(job.state, "\(one.project), \(Board.ago(one, at: content.now))")
            set(job.doing, one.doing ?? "")
        }
    }

    // MARK: What they did, line by line

    private func showSteps(_ content: Board.Content) {
        let many = Int((high - 270) / 50), all = Array(content.steps.suffix(many)), ids = all.map { "\($0.date.timeIntervalSince1970)|\($0.text)" }
        guard ids != shown else { return }
        let isNew = shown != nil && ids.last != shown?.last
        shown = ids
        body.sublayers = nil
        title("What your AIs are doing", on: body)
        if all.isEmpty { write("Quiet for now", 30, Armor.ice, in: box(0, high / 2, wide, 44), .center, on: body) }
        // The latest is at the top.
        for (index, one) in all.reversed().enumerated() {
            let y = high - 206 - CGFloat(index) * 50, fade = max(0.28, 1 - CGFloat(index) * 0.055), color = one.state == .stopped ? Armor.red : one.state == .finished ? Armor.ice : Armor.gold
            let row = CALayer()
            row.frame = box(80, y, wide - 160, 44)
            body.addSublayer(row)
            row.opacity = Float(fade)
            write(Say.time(one.date), 24, Armor.ice, in: box(0, 4, 120, 34), on: row)
            _ = bar(box(136, 8, 4, 28), color, on: row)
            write(one.project, 24, color, in: box(158, 4, 230, 34), on: row)
            write(one.text, 26, .white, in: box(400, 3, wide - 570, 36), on: row)
            if index == 0, isNew {
                let light = bar(box(-12, -2, wide - 136, 46), Armor.ice.withAlphaComponent(0.0), on: row), flash = CABasicAnimation(keyPath: "backgroundColor")
                flash.fromValue = Armor.ice.withAlphaComponent(0.40).cgColor
                flash.toValue = Armor.ice.withAlphaComponent(0).cgColor
                flash.duration = 1.6
                light.add(flash, forKey: "flash")
            }
        }
    }

    // MARK: The Mac

    private func buildMac() {
        title("Systems")
        // Three lines that go on, one below the other.
        for (index, name) in ["Processor", "Memory", "Graphics"].enumerated() {
            let y = high - 376 - CGFloat(index) * 236, frame = box(80, y, wide * 0.5, 166), color = index == 0 ? Armor.gold : Armor.ice
            let grid = CGMutablePath()
            for part in 0...4 { let h = frame.height * CGFloat(part) / 4; grid.move(to: CGPoint(x: 0, y: h)); grid.addLine(to: CGPoint(x: frame.width, y: h)) }
            shape(frame, Armor.ice.withAlphaComponent(0.13), 1).path = grid
            chart(frame, color)
            write(name, 25, Armor.ice, in: box(80, y + 172, 300, 34))
            values.append(write("", 32, .white, .light, in: box(80 + wide * 0.5 - 200, y + 168, 200, 42), .right))
        }
        write("Each core", 25, Armor.ice, in: box(wide * 0.5 + 150, high - 204, 400, 34))
        write("Busiest apps", 25, Armor.ice, in: box(wide * 0.5 + 150, high - 622, 400, 34))
        apps.frame = box(wide * 0.5 + 150, high - 834, wide * 0.5 - 230, 200)
        root.addSublayer(apps)
        speeds = write("", 25, .white, in: box(80, 74, wide - 160, 36))
    }
    private func showMac(_ content: Board.Content) {
        let mac = content.machine
        for (index, value) in [content.processor, content.memory, mac.graphics ?? 0].enumerated() {
            draw(index, Self.past[index])
            set(values[index], index == 2 && mac.graphics == nil ? "\u{2013}" : Say.percent(value))
        }
        if coreCount != mac.cores.count, !mac.cores.isEmpty {
            coreCount = mac.cores.count
            body.sublayers = nil
            // Two rows of tall cells.
            let columns = (coreCount + 1) / 2, x0 = wide * 0.5 + 150, step = (wide * 0.5 - 230) / CGFloat(columns)
            cores = (0..<coreCount).map { index in
                let frame = box(x0 + CGFloat(index % columns) * step, high - 376 - CGFloat(index / columns) * 184, step * 0.78, 160)
                let edge = shape(frame, Armor.ice.withAlphaComponent(0.35), 1.2, on: body)
                edge.path = CGPath(rect: edge.bounds, transform: nil)
                return (bar(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 0), Armor.ice, on: body), frame.height)
            }
        }
        for (one, value) in zip(cores, mac.cores) {
            one.fill.frame.size.height = max(one.high * value, 2 * unit)
            one.fill.backgroundColor = (value > 0.85 ? Armor.gold : Armor.ice).withAlphaComponent(0.65).cgColor
        }
        let names = mac.busiest.map { "\($0.name)\($0.cores)" }
        if names != shown {
            shown = names
            apps.sublayers = nil
            let w = wide * 0.5 - 230, most = max(mac.busiest.first?.cores ?? 1, 1)
            for (index, one) in mac.busiest.prefix(4).enumerated() {
                let y = 150 - CGFloat(index) * 50
                write(one.name, 25, .white, in: box(0, y + 8, w - 150, 34), on: apps)
                write(String(format: "%.1f cores", one.cores), 23, Armor.ice, in: box(w - 160, y + 8, 160, 32), .right, on: apps)
                _ = bar(box(0, y + 2, w, 3), Armor.ice.withAlphaComponent(0.13), on: apps)
                _ = bar(box(0, y + 2, w * min(one.cores / most, 1), 3), Armor.gold, on: apps)
            }
        }
        var facts = ["Network \(Self.speed(mac.down)) in, \(Self.speed(mac.up)) out"]
        if let battery = mac.battery { facts.append("Battery \(Say.percent(battery))") }
        facts += ["\(Self.heat(mac.heat).0)", "Running for \(Self.span(mac.uptime))"]
        speeds.map { set($0, facts.joined(separator: "      ")) }
    }

    private func chart(_ frame: CGRect, _ color: NSColor) {
        fills.append(shape(frame, nil, 0, fill: color.withAlphaComponent(0.10)))
        lines.append(shape(frame, color, 2.4))
    }
    private func draw(_ index: Int, _ values: [Double]) {
        let size = lines[index].bounds.size, line = Self.line(values, most: 120, in: size), fill = line.mutableCopy()!
        lines[index].path = line
        guard values.count > 1 else { return }
        fill.addLine(to: CGPoint(x: size.width, y: 0))
        fill.addLine(to: CGPoint(x: size.width * CGFloat(120 - values.count) / 119, y: 0))
        fill.closeSubpath()
        fills[index].path = fill
    }

    // MARK: What happened since

    private func buildNews() {
        let c = CGPoint(x: wide * 0.29 * unit, y: size.height * 0.53)
        glow(440, Armor.ice.withAlphaComponent(0.20), at: c)
        ring(330, 1, Armor.ice.withAlphaComponent(0.3), at: c)
        ring(314, 9, Armor.ice.withAlphaComponent(0.5), dashes: [1.0 / 900, 1.0 / 180 - 1.0 / 900], turn: 200, at: c)
        ring(294, 2, Armor.ice.withAlphaComponent(0.8), dashes: [0.21, 0.04, 0.02, 0.0633], turn: -60, at: c)
        ring(274, 5, Armor.gold, dashes: [0.055, 0.945], turn: 20, at: c)
        ring(252, 1.5, Armor.ice.withAlphaComponent(0.6), dashes: [0.012, 0.008], turn: -120, at: c)
        write("You have been gone for", 25, Armor.ice, in: CGRect(x: c.x - 230 * unit, y: c.y + 58 * unit, width: 460 * unit, height: 36 * unit), .center)
        gone = write("", 74, .white, .ultraLight, in: CGRect(x: c.x - 240 * unit, y: c.y - 48 * unit, width: 480 * unit, height: 92 * unit), .center)
        clock = write("", 25, Armor.ice, in: CGRect(x: c.x - 230 * unit, y: c.y - 96 * unit, width: 460 * unit, height: 36 * unit), .center)
    }
    private func showNews(_ content: Board.Content) {
        gone.map { set($0, content.now.timeIntervalSince(left) < 60 ? "\(max(0, Int(content.now.timeIntervalSince(left)))) s" : Self.span(content.now.timeIntervalSince(left))) }
        clock.map { set($0, "It is \(Say.time(content.now))" + (content.sky.trouble == nil ? ", \(Sky.degrees(content.sky.now))" : "")) }
        let old = before, new = content.sessions.filter { $0.state != .working && !old.contains($0.id) }
        let done = new.filter { $0.state == .finished }, bad = new.filter { $0.state == .stopped }, on = content.sessions.filter { $0.state == .working }
        let day = (content.day.isEmpty ? content.events : content.day).prefix(3)
        let ids = [done, bad, on].map { $0.map { $0.title + (($0.left).map { Plan.spoken($0) } ?? "") }.joined(separator: "|") } + day.map { $0.title + Self.until($0.start, from: content.now) }
        guard ids != shown else { return }
        shown = ids
        body.sublayers = nil
        let x = wide * 0.56, w = wide - x - 90
        var y = high - 170
        func part(_ title: String, _ color: NSColor, _ rows: [(String, String)], _ none: String?) {
            guard !rows.isEmpty || none != nil else { return }
            write(title, 30, .white, .light, in: box(x, y, w, 42), on: body)
            _ = bar(box(x, y - 8, w, 1.5), color.withAlphaComponent(0.5), on: body)
            _ = bar(box(x, y - 9, 54, 4), color, on: body)
            y -= 50
            if rows.isEmpty, let none { write(none, 23, Armor.ice.withAlphaComponent(0.8), in: box(x, y, w, 32), on: body); y -= 36 }
            for (name, more) in rows.prefix(3) {
                write(name, 25, .white, in: box(x, y, w - 190, 34), on: body)
                write(more, 21, color, in: box(x + w - 186, y + 2, 186, 30), .right, on: body)
                y -= 38
            }
            if rows.count > 3 { write("and \(rows.count - 3) more", 21, Armor.ice, in: box(x, y, w, 30), on: body); y -= 34 }
            y -= 42
        }
        part("Finished since you left", Armor.ice, done.map { ($0.title, $0.project) }, "Nothing yet")
        part("Stopped with an error", Armor.red, bad.map { ($0.title, $0.project) }, nil)
        part("Still working", Armor.gold, on.map { ($0.title, $0.left.map { "ETA " + Plan.spoken($0) } ?? $0.project) }, "Nobody")
        part("Coming up", Armor.ice, day.map { ($0.title, Self.until($0.start, from: content.now)) }, content.knowsCalendar ? "Nothing in the next day and a half" : nil)
    }

    // MARK: The network, around a globe

    private func buildNetwork() {
        title("Network")
        let c = CGPoint(x: wide * 0.31 * unit, y: (high - 142) * 0.5 * unit), r: CGFloat = 270
        glow(480, Armor.ice.withAlphaComponent(0.20), at: c)
        ring(372, 1, Armor.ice.withAlphaComponent(0.3), at: c)
        ring(358, 8, Armor.ice.withAlphaComponent(0.45), dashes: [1.0 / 900, 1.0 / 180 - 1.0 / 900], turn: 240, at: c)
        ring(338, 2, Armor.ice.withAlphaComponent(0.8), dashes: [0.21, 0.04, 0.02, 0.0633], turn: -90, at: c)
        ring(318, 5, Armor.gold.withAlphaComponent(0.85), dashes: [0.055, 0.945], turn: 34, at: c)
        let ball = CALayer(), side = 2 * r * unit + 8, turn = CAKeyframeAnimation(keyPath: "contents")
        ball.frame = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        let frames = Self.globe(side)
        ball.contents = frames.first
        (turn.values, turn.calculationMode, turn.duration, turn.repeatCount, turn.isRemovedOnCompletion) = (frames, .discrete, 1.2, .infinity, false)
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        ball.add(turn, forKey: "turn")
        root.addSublayer(ball)
        // What goes from place to place: a line that stays, and a light that follows it.
        let arcs: [(Double, Double, Double, Double)] = [(2.7, 0.3, 0.5, 1.0), (3.5, 1.9, 0.75, 0.2), (0.6, 5.3, 0.6, 0.9), (4.2, 5.6, 0.8, 0.35), (2.2, 3.9, 0.7, 0.7), (1.2, 4.6, 0.35, 0.6)]
        for (index, (from, to, near, far)) in arcs.enumerated() {
            func at(_ a: Double, _ share: Double) -> CGPoint { CGPoint(x: c.x + cos(a) * r * share * unit, y: c.y + sin(a) * r * share * unit) }
            let path = CGMutablePath(), p = at(from, near), q = at(to, far), middle = CGPoint(x: (p.x + q.x) / 2 - c.x, y: (p.y + q.y) / 2 - c.y), long = max(hypot(middle.x, middle.y), 1)
            let lift = (long + r * 0.62 * unit) / long
            path.move(to: p)
            path.addQuadCurve(to: q, control: CGPoint(x: c.x + middle.x * lift, y: c.y + middle.y * lift))
            shape(.zero, Armor.gold.withAlphaComponent(0.42), 1.5).path = path
            for end in [p, q] { glow(9, Armor.gold, at: end) }
            let light = CALayer(), go = CAKeyframeAnimation(keyPath: "position")
            glow(17, Armor.gold, at: .zero, on: light)
            glow(6, .white, at: .zero, on: light)
            light.position = p
            root.addSublayer(light)
            (go.path, go.calculationMode, go.duration, go.repeatCount, go.isRemovedOnCompletion) = (path, .paced, 3.4 + 0.8 * Double(index), .infinity, false)
            go.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
            light.add(go, forKey: "go")
        }
        // Beside it: down and up.
        let x = wide * 0.58, w = wide - x - 80
        for (index, name) in ["Coming in", "Going out"].enumerated() {
            let y = high - 420 - CGFloat(index) * 280, color = index == 0 ? Armor.ice : Armor.gold
            write(name, 26, color, in: box(x, y + 176, 300, 36))
            values.append(write("", 60, .white, .ultraLight, in: box(x + w - 420, y + 148, 420, 76), .right))
            _ = bar(box(x, y, w, 1.5), color.withAlphaComponent(0.35))
            chart(box(x, y, w, 130), color)
        }
        for (index, name) in ["Battery", "Heat", "Running for"].enumerated() {
            let y = high - 790 - CGFloat(index) * 46
            write(name, 25, Armor.ice, in: box(x, y, 260, 34))
            facts.append(write("", 25, .white, in: box(x + 200, y, w - 200, 34), .right))
        }
    }
    /// A ball of points that turns by one point, over and over. Drawn once: drawing it for each picture would cost far too much.
    private static var balls: [Int: [CGImage]] = [:]
    private static func globe(_ side: CGFloat) -> [CGImage] {
        let pixels = Int(side.rounded(.up))
        if let made = balls[pixels] { return made }
        let r = Double(pixels) / 2 - 4, middle = Double(pixels) / 2, many = 72, lean = 0.36, roll = -0.38
        let made = (0..<24).compactMap { step -> CGImage? in
            guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            for row in -11...11 {
                let high = Double(row) * .pi / 24
                for point in 0..<many {
                    let a = (Double(point) + Double(step) / 24) / Double(many) * 2 * .pi
                    let x = cos(high) * sin(a), y0 = sin(high), z0 = cos(high) * cos(a)
                    let y = y0 * cos(lean) - z0 * sin(lean), z = y0 * sin(lean) + z0 * cos(lean)
                    // The far side is dim.
                    let near = (z + 1) / 2, size = (0.9 + 1.2 * near) * (0.55 + 0.45 * cos(high)) * r / 270
                    context.setFillColor(Armor.ice.withAlphaComponent(z > 0 ? 0.40 + 0.60 * z : 0.05 + 0.20 * near).cgColor)
                    context.fillEllipse(in: CGRect(x: middle + (x * cos(roll) - y * sin(roll)) * r - size, y: middle + (x * sin(roll) + y * cos(roll)) * r - size, width: 2 * size, height: 2 * size))
                }
            }
            return context.makeImage()
        }
        balls[pixels] = made
        return made
    }
    private func showNetwork(_ content: Board.Content) {
        let mac = content.machine
        for (index, value) in [mac.down, mac.up].enumerated() {
            set(values[index], Self.speed(value))
            // The highest of the last two minutes is the top.
            let all = Self.past[3 + index], top = max(all.max() ?? 0, 50_000) * 1.08
            draw(index, all.map { $0 / top })
        }
        set(facts[0], mac.battery.map { Say.percent($0) + (mac.isPlugged ? ", plugged in" : "") } ?? "None")
        set(facts[1], Self.heat(mac.heat).0)
        set(facts[2], Self.span(mac.uptime))
    }

    // MARK: The day as a dial with 24 hours

    private var dial: (c: CGPoint, r: CGFloat) { (CGPoint(x: wide * 0.31 * unit, y: (high - 142) * 0.5 * unit), 300) }
    /// Midnight is at the bottom and noon at the top, as the sun has it.
    private static func angle(_ share: Double) -> CGFloat { -.pi / 2 - CGFloat(share) * 2 * .pi }
    private static func share(_ date: Date) -> Double {
        let all = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (Double(all.hour ?? 0) + Double(all.minute ?? 0) / 60) / 24
    }
    private func buildDay() {
        title("Your day")
        let (c, r) = dial, ice = Armor.ice
        glow(500, ice.withAlphaComponent(0.20), at: c)
        ring(r + 74, 1, ice.withAlphaComponent(0.25), at: c)
        ring(r + 60, 2, ice.withAlphaComponent(0.7), dashes: [0.21, 0.04, 0.02, 0.0633], turn: -120, at: c)
        // A long line for each hour, and three short ones between them.
        let ticks = CGMutablePath()
        for step in 0..<96 {
            let a = Self.angle(Double(step) / 96), from = (r + 24) * unit, to = from + (step % 4 == 0 ? 18 : 8) * unit
            ticks.move(to: CGPoint(x: c.x + cos(a) * from, y: c.y + sin(a) * from))
            ticks.addLine(to: CGPoint(x: c.x + cos(a) * to, y: c.y + sin(a) * to))
        }
        shape(root.bounds, ice.withAlphaComponent(0.55), 1.6).path = ticks
        ring(r, 16, ice.withAlphaComponent(0.14), at: c)
        let round = CGMutablePath(), all = CAShapeLayer()
        round.addArc(center: c, radius: r * unit, startAngle: -.pi / 2, endAngle: -.pi / 2 - 2 * .pi, clockwise: true)
        (all.path, all.fillColor, all.strokeColor, all.lineWidth) = (round, nil, ice.withAlphaComponent(0.75).cgColor, 16 * unit)
        root.addSublayer(all)
        gone24 = all
        ring(r - 24, 1, ice.withAlphaComponent(0.5), at: c)
        for (index, name) in ["Midnight", "6 AM", "Noon", "6 PM"].enumerated() {
            let a = Self.angle(Double(index) / 4), at = CGPoint(x: c.x + cos(a) * (r - 66) * unit, y: c.y + sin(a) * (r - 52) * unit)
            write(name, 21, ice, in: CGRect(x: at.x - 60 * unit, y: at.y - 15 * unit, width: 120 * unit, height: 30 * unit), .center)
        }
        marks.frame = root.bounds
        root.addSublayer(marks)
        let light = CALayer()
        light.position = c
        root.addSublayer(light)
        glow(34, .white.withAlphaComponent(0.9), at: CGPoint(x: r * unit, y: 0), on: light)
        _ = bar(CGRect(x: (r - 22) * unit, y: -2 * unit, width: 44 * unit, height: 4 * unit), .white, on: light)
        hand = light
        weekday = write("", 32, ice, .light, in: CGRect(x: c.x - 160 * unit, y: c.y + 72 * unit, width: 320 * unit, height: 44 * unit), .center)
        dayNumber = write("", 150, .white, .ultraLight, in: CGRect(x: c.x - 160 * unit, y: c.y - 86 * unit, width: 320 * unit, height: 176 * unit), .center)
        month = write("", 32, ice, .light, in: CGRect(x: c.x - 160 * unit, y: c.y - 112 * unit, width: 320 * unit, height: 44 * unit), .center)
    }
    private func showDay(_ content: Board.Content) {
        let now = Self.share(content.now), words = Say.day(content.now).components(separatedBy: ", "), last = (words.last ?? "").split(separator: " ")
        gone24?.strokeEnd = now
        hand?.transform = CATransform3DMakeRotation(Self.angle(now), 0, 0, 1)
        weekday.map { set($0, words.first ?? "") }
        month.map { set($0, last.first.map(String.init) ?? "") }
        dayNumber.map { set($0, last.last.map(String.init) ?? "") }
        let day = Array((content.day.isEmpty ? content.events : content.day).prefix(5)), sky = content.sky
        let ids = day.map { $0.title + Self.until($0.start, from: content.now) } + ["\(content.knowsCalendar)", "\(sky.trouble == nil)", sky.words, Sky.degrees(sky.now), Sky.degrees(sky.high), Sky.degrees(sky.low), "\(sky.wet?.timeIntervalSince1970 ?? 0)", sky.place]
        guard ids != shown else { return }
        shown = ids
        (body.sublayers, marks.sublayers) = (nil, nil)
        let (c, r) = dial
        // Only the next 24 hours fit on the dial.
        for one in day where one.start.timeIntervalSince(content.now) < 86400 {
            let a = Self.angle(Self.share(one.start)), path = CGMutablePath(), mark = CAShapeLayer()
            path.addArc(center: c, radius: r * unit, startAngle: a, endAngle: a - 0.09, clockwise: true)
            (mark.path, mark.fillColor, mark.strokeColor, mark.lineWidth) = (path, nil, Armor.gold.cgColor, 24 * unit)
            marks.addSublayer(mark)
        }
        let x = wide * 0.58, w = wide - x - 80
        var y = high - 226
        write("Coming up", 32, .white, .light, in: box(x, y, w, 44), on: body)
        y -= 20
        if day.isEmpty { write(content.knowsCalendar ? "Nothing in the next day and a half" : "Calendar is not allowed", 26, Armor.ice, in: box(x, y - 44, w, 36), on: body); y -= 60 }
        for (index, one) in day.enumerated() {
            y -= 84
            let color = index == 0 ? Armor.gold : Armor.ice
            _ = bar(box(x, y + 6, 4, 62), color.withAlphaComponent(index == 0 ? 1 : 0.55), on: body)
            write(one.title, 30, .white, in: box(x + 22, y + 34, w - 22, 40), on: body)
            write("\(Say.time(one.start)), \(Self.until(one.start, from: content.now))", 23, color, in: box(x + 22, y + 2, w - 22, 32), on: body)
        }
        guard sky.trouble == nil else { return }
        write(Sky.degrees(sky.now), 96, .white, .ultraLight, in: box(x, 96, 200, 118), on: body)
        write([sky.words, sky.place].filter { !$0.isEmpty }.joined(separator: ", "), 28, .white, in: box(x + 200, 168, w - 200, 38), on: body)
        write("High \(Sky.degrees(sky.high)), low \(Sky.degrees(sky.low))", 23, Armor.ice, in: box(x + 200, 134, w - 200, 32), on: body)
        write(sky.wet.map { "Rain or snow likely from \(Say.time($0))" } ?? "Feels like \(Sky.degrees(sky.feels))", 23, sky.wet == nil ? Armor.ice : Armor.gold, in: box(x + 200, 102, w - 200, 32), on: body)
    }

    // MARK: The flight, with the AIs beside it

    private static let hour: CGFloat = 360
    private func buildFlight() {
        let c = CGPoint(x: size.width / 2, y: size.height * 0.5), ice = Armor.ice
        // The horizon rolls and rises a little.
        let sky = CALayer(), lines = CGMutablePath()
        sky.position = c
        root.addSublayer(sky)
        for step in -3...3 {
            let y = CGFloat(step) * 74 * unit, long: CGFloat = (step == 0 ? 270 : 90) * unit, gap: CGFloat = (step == 0 ? 90 : 48) * unit
            for side in [CGFloat(-1), 1] {
                lines.move(to: CGPoint(x: side * gap, y: y))
                lines.addLine(to: CGPoint(x: side * long, y: y))
                if step != 0 { lines.addLine(to: CGPoint(x: side * long, y: y - CGFloat(step.signum()) * 12 * unit)) }
            }
        }
        shape(.zero, ice.withAlphaComponent(0.65), 1.8, on: sky).path = lines
        for (key, value, seconds) in [("transform.rotation.z", 0.075, 11.0), ("position.y", 26.0 * Double(unit), 7.0)] {
            let move = CABasicAnimation(keyPath: key), middle = key == "position.y" ? Double(c.y) : 0
            (move.fromValue, move.toValue, move.duration) = (middle - value, middle + value, seconds)
            (move.autoreverses, move.repeatCount, move.isRemovedOnCompletion) = (true, .infinity, false)
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            move.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            sky.add(move, forKey: key)
        }
        ring(24, 2.5, Armor.gold, at: c)
        ring(300, 1, ice.withAlphaComponent(0.25), at: c)
        ring(286, 8, ice.withAlphaComponent(0.45), dashes: [1.0 / 720, 1.0 / 120 - 1.0 / 720], turn: 120, at: c)
        ring(312, 2.5, ice.withAlphaComponent(0.8), dashes: [0.16, 0.09, 0.02, 0.0633], turn: -46, at: c)
        ring(326, 5, Armor.gold, dashes: [0.05, 0.45], turn: 18, at: c)
        // Two scales that move past a mark, and the time of day above.
        for (index, name) in ["Processor", "Memory"].enumerated() {
            let side: CGFloat = index == 0 ? -1 : 1, x = wide / 2 + side * 420, mask = CALayer(), tape = CALayer(), path = CGMutablePath()
            mask.frame = box(x - 60, high / 2 - 210, 120, 420)
            mask.masksToBounds = true
            root.addSublayer(mask)
            tape.frame = box(0, 210, 120, 10)
            mask.addSublayer(tape)
            for step in 0...50 {
                let y = CGFloat(step) * 24 * unit, long: CGFloat = (step % 5 == 0 ? 30 : 14) * unit, from: CGFloat = side < 0 ? 120 * unit : 0
                path.move(to: CGPoint(x: from, y: y))
                path.addLine(to: CGPoint(x: from + side * long, y: y))
                if step % 5 == 0 { write("\(step * 2)", 20, ice, in: CGRect(x: side < 0 ? 0 : 40 * unit, y: y - 14 * unit, width: 80 * unit, height: 28 * unit), side < 0 ? .right : .left, on: tape) }
            }
            shape(.zero, ice.withAlphaComponent(0.7), 1.6, on: tape).path = path
            tapes.append(tape)
            _ = bar(box(x - side * 76 - 12, high / 2 - 1.5, 24, 3), Armor.gold)
            write(name, 22, ice, in: box(x - 130, high / 2 + 222, 260, 32), .center)
            values.append(write("", 40, .white, .light, in: box(x - 130, high / 2 - 276, 260, 52), .center))
        }
        let strip = CALayer(), tape = CALayer(), path = CGMutablePath()
        strip.frame = box(wide / 2 - 460, high - 150, 920, 74)
        strip.masksToBounds = true
        root.addSublayer(strip)
        strip.addSublayer(tape)
        for step in -8...(32 * 4) {
            let x = CGFloat(step) * Self.hour / 4 * unit, hour = ((step / 4) % 24 + 24) % 24
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: (step % 4 == 0 ? 24 : 12) * unit))
            if step % 4 == 0 { write(hour == 0 ? "Midnight" : hour == 12 ? "Noon" : "\(hour % 12) \(hour < 12 ? "AM" : "PM")", 21, ice, in: CGRect(x: x - 60 * unit, y: 30 * unit, width: 120 * unit, height: 30 * unit), .center, on: tape) }
        }
        shape(.zero, ice.withAlphaComponent(0.7), 1.6, on: tape).path = path
        heading = tape
        _ = bar(box(wide / 2 - 1.5, high - 162, 3, 40), Armor.gold)
        clock = write("", 40, .white, .light, in: box(wide / 2 - 150, high - 218, 300, 52), .center)
    }
    private func showFlight(_ content: Board.Content) {
        CATransaction.begin()
        CATransaction.setDisableActions(tapes.first?.position.y == nil)
        CATransaction.setAnimationDuration(1)
        for (index, value) in [content.processor, content.memory].enumerated() {
            tapes[index].position.y = (215 - CGFloat(value) * 1200) * unit
            set(values[index], Say.percent(value))
        }
        CATransaction.commit()
        heading?.position.x = (460 - CGFloat(Self.share(content.now)) * 24 * Self.hour) * unit
        clock.map { set($0, Say.time(content.now)) }
        // Those that work fly along.
        let order = content.sessions.filter { $0.state == .working } + content.sessions.filter { $0.state != .working }, all = Array(order.prefix(4))
        let ids = all.map { "\($0.id)|\($0.title)|\($0.state)|\($0.isWaiting)|\($0.helpers)" }
        if ids != shown {
            shown = ids
            body.sublayers = nil
            jobs = [:]
            for (index, one) in all.enumerated() {
                let at = CGPoint(x: wide * (index % 2 == 0 ? 0.135 : 0.865), y: high * (index < 2 ? 0.66 : 0.30)), craft = CALayer(), color = Hud.color(one), isOn = one.state == .working && !one.isWaiting
                craft.position = CGPoint(x: at.x * unit, y: at.y * unit)
                body.addSublayer(craft)
                // The light itself, with what it leaves behind.
                let trail = CAGradientLayer(), way: CGFloat = index % 2 == 0 ? 1 : -1
                trail.frame = CGRect(x: way > 0 ? -150 * unit : 0, y: -1.5 * unit, width: 150 * unit, height: 3 * unit)
                (trail.startPoint, trail.endPoint) = (CGPoint(x: way > 0 ? 1 : 0, y: 0.5), CGPoint(x: way > 0 ? 0 : 1, y: 0.5))
                trail.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
                if isOn { craft.addSublayer(trail) }
                glow(isOn ? 46 : 26, color.withAlphaComponent(0.9), at: .zero, on: craft)
                glow(12, .white, at: .zero, on: craft)
                ring(58, 1.5, color.withAlphaComponent(0.7), dashes: [0.18, 0.07], turn: isOn ? 9 : 0, at: .zero, on: craft)
                for helper in 0..<min(one.helpers, 6) {
                    let a = CGFloat(helper) * 2 * .pi / CGFloat(min(one.helpers, 6)), orbit = CALayer()
                    craft.addSublayer(orbit)
                    glow(13, Armor.gold, at: CGPoint(x: cos(a) * 58 * unit, y: sin(a) * 58 * unit), on: orbit)
                    spin(orbit, 12)
                }
                let path = CGMutablePath(), e = 82 * unit, l = 26 * unit
                for (x, y) in [(-e, -e), (e, -e), (-e, e), (e, e)] { path.addLines(between: [CGPoint(x: x - (x > 0 ? l : -l), y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y - (y > 0 ? l : -l))]) }
                shape(.zero, color, 2.4, on: craft).path = path
                let arc = shape(CGRect.zero, color, 3, on: craft), under = CGMutablePath()
                under.move(to: CGPoint(x: -160 * unit, y: -106 * unit))
                under.addLine(to: CGPoint(x: 160 * unit, y: -106 * unit))
                arc.path = under
                arc.strokeEnd = 0
                write(one.title, 27, .white, in: box(-200, -152, 400, 37), .center, on: craft)
                let state = write("", 21, color, in: box(-200, -182, 400, 30), .center, on: craft), doing = write("", 21, NSColor.white.withAlphaComponent(0.8), in: box(-200, -212, 400, 30), .center, on: craft)
                let share = write("", 21, color, in: box(-200, 92, 400, 30), .center, on: craft)
                jobs[one.id] = (arc, share, state, doing)
                // It drifts, and none drifts like another.
                let drift = CAKeyframeAnimation(keyPath: "position")
                drift.path = CGPath(ellipseIn: CGRect(x: craft.position.x - 22 * unit, y: craft.position.y - 30 * unit, width: 44 * unit, height: 60 * unit), transform: nil)
                (drift.duration, drift.repeatCount, drift.isRemovedOnCompletion, drift.calculationMode) = (13 + 3.1 * Double(index), .infinity, false, .paced)
                drift.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
                craft.add(drift, forKey: "drift")
            }
        }
        for one in all {
            guard let job = jobs[one.id] else { continue }
            job.arc.strokeEnd = one.state == .finished ? 1 : one.progress ?? 0
            set(job.share, one.state == .working ? one.progress.map(Say.percent) ?? "" : "")
            set(job.state, "\(one.project), \(Board.ago(one, at: content.now))")
            set(job.doing, one.doing ?? "")
        }
    }
}

/// Behind the windows, on every screen something else. Behind the board there is the board again, for when it steps aside.
@MainActor final class Walls {
    private var sheets: [(window: Overlay, root: CALayer, update: (Board.Content) -> Void)] = []
    private var screens: [NSScreen] = [], first: NSScreen?, turn = 0
    private(set) var isOn = false
    /// How many of them move now.
    var moving: Int { sheets.filter { $0.root.speed != 0 }.count }
    var isInvisible = false
    var isMoving = true { didSet { if isMoving != oldValue { pace() } } }
    /// Something else covers all of it.
    var isResting = false { didSet { if isResting != oldValue { pace() } } }

    /// Which part each screen gets, without the one that has the board.
    static func part(_ index: Int) -> WorkPanel.Part { [.jobs, .network, .day, .mac, .steps][index % 5] }

    func start(_ screens: [NSScreen], first: NSScreen?, content: Board.Content, after wait: Double = 0) {
        stop()
        isOn = true
        turn += 1
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.turn == mine else { return }
            var next = 0
            for screen in screens {
                let window = Overlay(screen.frame, fontSize: 10), view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)), scale = screen.backingScaleFactor
                window.level = NSWindow.Level(rawValue: Backdrop.level)
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                window.isOpaque = true
                window.backgroundColor = .black
                if self.isInvisible { window.alphaValue = 0 }
                if screen == first {
                    let board = Board(size: screen.frame.size, scale: scale, isBack: true)
                    window.contentView = board.view
                    self.sheets.append((window, board.root, board.update))
                } else {
                    let panel = WorkPanel(Self.part(next), size: screen.frame.size, scale: scale)
                    next += 1
                    view.wantsLayer = true
                    view.layer?.addSublayer(panel.root)
                    window.contentView = view
                    self.sheets.append((window, panel.root, panel.update))
                }
                self.sheets.last?.update(content)
                window.orderFrontRegardless()
            }
            NotificationCenter.default.addObserver(self, selector: #selector(self.pace), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.pace), name: .NSProcessInfoPowerStateDidChange, object: nil)
            self.pace()
        }
    }
    private func isSeen(_ window: NSWindow) -> Bool { !isResting && (isInvisible || window.occlusionState.contains(.visible)) }
    func update(_ content: Board.Content) { for one in sheets where isSeen(one.window) { one.update(content) } }
    /// What nobody sees stands still.
    @objc nonisolated private func pace() {
        DispatchQueue.main.async { MainActor.assumeIsolated {
            for one in self.sheets {
                let moves = self.isMoving && self.isSeen(one.window) && !ProcessInfo.processInfo.isLowPowerModeEnabled, layer = one.root
                if moves, layer.speed == 0 {
                    let stood = layer.timeOffset
                    (layer.speed, layer.timeOffset, layer.beginTime) = (1, 0, 0)
                    layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - stood
                } else if !moves, layer.speed != 0 {
                    let now = layer.convertTime(CACurrentMediaTime(), from: nil)
                    (layer.speed, layer.timeOffset) = (0, now)
                }
            }
        } }
    }
    func stop() {
        turn += 1
        isOn = false
        NotificationCenter.default.removeObserver(self)
        sheets.forEach { $0.window.close() }
        sheets = []
    }
}

/// Puts the work over the clouds and takes it away when somebody is back. One screen keeps the board. The others take turns with the rest.
@MainActor final class AwayWork {
    private struct Sheet { let window: Overlay; let view: NSView; var panel: WorkPanel }
    private var sheets: [Sheet] = [], board: (window: Overlay, board: Board)?
    var isInvisible = false
    /// What the screens show now, without the board.
    var shown: [WorkPanel.Part] { sheets.map(\.panel.part) }
    private var turn = 0, seconds = 0, next = 0, left = Date(), before: Set<String> = []
    /// One screen changes, and then the next.
    static let pause = 14
    static let order: [WorkPanel.Part] = [.flight, .jobs, .network, .news, .steps, .day, .mac]

    /// `first`: the screen that always has the board.
    func start(_ screens: [NSScreen], first: NSScreen?, left: Date, content: Board.Content, after wait: Double) {
        stop(over: 0)
        turn += 1
        let mine = turn
        self.left = left
        before = Set(content.sessions.filter { $0.state != .working }.map(\.id))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.turn == mine else { return }
            (self.seconds, self.next) = (0, 0)
            for screen in screens {
                let window = Overlay(screen.frame, fontSize: 10), scale = screen.backingScaleFactor
                window.alphaValue = 0
                if screen == (first ?? screens.first) {
                    let board = Board(size: screen.frame.size, scale: scale, over: true)
                    window.contentView = board.view
                    self.board = (window, board)
                } else {
                    let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)), panel = self.panel(size: screen.frame.size, scale: scale)
                    view.wantsLayer = true
                    view.layer?.addSublayer(panel.root)
                    window.contentView = view
                    self.sheets.append(Sheet(window: window, view: view, panel: panel))
                }
            }
            self.board?.board.update(content)
            self.sheets.forEach { $0.panel.update(content) }
            // One after the other, as if they were switched on.
            for (index, window) in ([self.board?.window].compactMap { $0 } + self.sheets.map(\.window)).enumerated() {
                window.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 1.0 + 0.35 * Double(index)
                    context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    window.animator().alphaValue = self.isInvisible ? 0 : 1
                }
            }
        }
    }
    private func panel(size: CGSize, scale: CGFloat) -> WorkPanel {
        defer { next += 1 }
        return WorkPanel(Self.order[next % Self.order.count], size: size, scale: scale, left: left, before: before, over: true)
    }
    /// Once a second.
    func update(_ content: Board.Content) {
        guard board != nil || !sheets.isEmpty else { return }
        seconds += 1
        // With as many screens as parts there is nothing to change.
        if seconds % Self.pause == 0, !sheets.isEmpty, sheets.count < Self.order.count { change((seconds / Self.pause - 1) % sheets.count, content) }
        board?.board.update(content)
        sheets.forEach { $0.panel.update(content) }
    }
    private func change(_ index: Int, _ content: Board.Content) {
        let old = sheets[index].panel, new = panel(size: old.size, scale: old.root.contentsScale)
        new.update(content)
        sheets[index].panel = new
        let come = CABasicAnimation(keyPath: "opacity"), grow = CABasicAnimation(keyPath: "transform.scale"), go = CABasicAnimation(keyPath: "opacity")
        (come.fromValue, come.toValue, grow.fromValue, grow.toValue, go.fromValue, go.toValue) = (0, 1, 1.06, 1, 1, 0)
        (come.duration, grow.duration, go.duration) = (1.1, 1.1, 0.7)
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { old.root.removeFromSuperlayer() }
        old.root.opacity = 0
        old.root.add(go, forKey: "go")
        sheets[index].view.layer?.addSublayer(new.root)
        new.root.add(come, forKey: "come")
        new.root.add(grow, forKey: "grow")
        CATransaction.commit()
    }
    func stop(over seconds: Double = 0.35) {
        turn += 1
        let old = sheets.map(\.window) + [board?.window].compactMap { $0 }
        (sheets, board) = ([], nil)
        guard seconds > 0 else { return old.forEach { $0.close() } }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = seconds
            old.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { MainActor.assumeIsolated { old.forEach { $0.close() } } })
    }
}
