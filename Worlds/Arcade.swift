import AppKit
import MetalKit

// A hall of old game machines at night, and the world behind their glass. Finished AI work scores points.

extension World {
    static var arcade: World {
        World(key: "arcade", color: NSColor(red: 0.12, green: 0.82, blue: 1, alpha: 1), second: NSColor(red: 1, green: 0.24, blue: 0.55, alpha: 1),
              hello: "Player one, ready.", voice: (1.05, 0.5), board: "Level Map",
              shader: ArcadeParts.sky + ArcadeParts.ships + ArcadeParts.shows + ArcadeParts.places,
              enter: 9.8, wake: 2.8, done: 3.4, alert: 3.4, ping: 1.5, act: 9, opens: 7.9, backRate: 20, panelRate: 30,
              glow: ([0.75, 0.42], [0.30, 0.22], [0.42, 0.20]),
              dust: [.show: 16000],
              sounds: ArcadeSound.all,
              marks: { place, content, power, size in
                  guard place == .panel else { return World.marks(content) }
                  let shown = (power as? ArcadePower)?.shown(content) ?? content, lanes = ArcadeBoard.lanes(min(shown.sessions.count, 12), size), marks = World.marks(shown)
                  return lanes.enumerated().flatMap { index, lane -> [SIMD4<Float>] in
                      var second = marks[index * 2 + 1]
                      second.w = lanes.count > 6 ? 1 : 0
                      return [marks[index * 2], second, SIMD4(Float(lane.minX), Float(lane.minY), Float(lane.width), Float(lane.height))]
                  }
              },
              write: { canvas, content, power in
                  guard let power = power as? ArcadePower else { return }
                  if canvas.place == .panel { ArcadeBoard.write(canvas, power.shown(content), power) } else if power.showsTable { ArcadeBoard.table(canvas, power) }
              },
              writes: [.panel, .show],
              power: { ArcadePower($0) })
    }
}

/// Points for finished work. Only numbers are kept.
@MainActor final class ArcadePower: Power {
    private struct Work { var since: Date; var helpers = 0 }
    struct Best { let day: Int; let points: Int }
    private(set) var days: [Int: Int] = [:]
    private(set) var total = 0, count = 0, combo = 0
    private(set) var showsTable = false
    /// When each session's last end was counted, by a hash of its id.
    private var counted: [String: Double] = [:]
    private var works: [String: Work] = [:]
    private var lastEnd: Date?, leftAt: Date?, came = false
    private var walk: Double?, asked: Date?
    private var isNew = false, isPretending = false, fakes: [Agents.Session]?
    private var fixed: [MTLTexture] = [], signs: MTLTexture?, lines: [String] = []
    private static let place = "arcadeScores"

    required init(_ host: Host) {
        super.init(host)
        load()
        say("READY!")
    }

    // MARK: Keeping

    private func load() {
        guard let old = UserDefaults.standard.dictionary(forKey: Self.place) else { return }
        for (day, points) in old["days"] as? [String: Int] ?? [:] { if let day = Int(day) { days[day] = points } }
        total = old["total"] as? Int ?? 0
        count = old["count"] as? Int ?? 0
        combo = old["combo"] as? Int ?? 0
        lastEnd = (old["last"] as? Double).map(Date.init(timeIntervalSince1970:))
        counted = old["counted"] as? [String: Double] ?? [:]
    }
    private func save() {
        guard !isPretending else { return }
        // The best ones and the last week are enough.
        let week = Self.number(Date().addingTimeInterval(-7 * 86400)), best = Set(self.best.map(\.day))
        days = days.filter { $0.key >= week || best.contains($0.key) }
        counted = counted.filter { $0.value > Date().timeIntervalSince1970 - 4 * 86400 }
        var all: [String: Any] = ["days": Dictionary(uniqueKeysWithValues: days.map { (String($0.key), $0.value) }), "total": total, "count": count, "combo": combo, "counted": counted]
        all["last"] = lastEnd?.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: Self.place)
    }
    /// 20261224
    static func number(_ date: Date) -> Int { let c = Calendar.current.dateComponents([.year, .month, .day], from: date); return c.year! * 10000 + c.month! * 100 + c.day! }
    static func date(_ number: Int) -> Date { Calendar.current.date(from: DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100, hour: 12)) ?? Date() }
    private static let dayForm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f }()
    private static let shortForm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MMM d"; return f }()
    static func long(_ day: Int) -> String { day == number(Date()) ? "Today" : dayForm.string(from: date(day)) }
    static func short(_ day: Int) -> String { day == number(Date()) ? "today" : shortForm.string(from: date(day)) }
    /// The same after a restart, and it does not tell the id.
    private static func hash(_ text: String) -> String { String(text.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }, radix: 36) }

    // MARK: Points

    var today: Int { days[Self.number(Date())] ?? 0 }
    var best: [Best] { days.filter { $0.value > 0 }.map { Best(day: $0.key, points: $0.value) }.sorted { ($0.points, $0.day) > ($1.points, $1.day) }.prefix(5).map { $0 } }
    var high: Best? { best.first }
    /// Each level takes 500 points more than the one before.
    var level: Int { Int((sqrt(1 + Double(total) / 62.5) - 1) / 2) + 1 }
    /// How far it is to the next level, from 0 to 1.
    var climb: Double { let from = 250.0 * Double(level * (level - 1)); return min(1, max(0, (Double(total) - from) / (500 * Double(level)))) }
    var isInCombo: Bool { combo > 1 && lastEnd.map { Date().timeIntervalSince($0) < 900 } == true }

    /// 100 for the work, 10 for each minute up to 2 hours, 50 for each sub-agent up to 10.
    static func points(minutes: Double, helpers: Int) -> Int { 100 + 10 * Int(min(max(minutes, 0), 120)) + 50 * min(max(helpers, 0), 10) }

    /// Nil: this end was counted before.
    private func score(_ one: Agents.Session) -> Int? {
        let key = Self.hash(one.id), end = one.date.timeIntervalSince1970
        if let old = counted[key], end <= old + 1 { return nil }
        counted[key] = end
        let work = works.removeValue(forKey: one.id)
        // Within 15 minutes of the one before, each counts more, up to five times.
        combo = lastEnd.map { abs(one.date.timeIntervalSince($0)) < 900 } == true ? min(combo + 1, 5) : 1
        lastEnd = max(one.date, lastEnd ?? .distantPast)
        let won = Self.points(minutes: work.map { one.date.timeIntervalSince($0.since) / 60 } ?? 0, helpers: max(work?.helpers ?? 0, one.helpers)) * combo
        days[Self.number(Date()), default: 0] += won
        total += won
        count += 1
        return won
    }
    /// Counts them all. Tells the points, and whether today is the best day now and was not before.
    private func scoreAll(_ all: [Agents.Session]) -> (won: Int, isNew: Bool) {
        let before = high, day = Self.number(Date())
        let won = all.filter { $0.state == .finished && !$0.isWaiting }.sorted { $0.date < $1.date }.compactMap(score).reduce(0, +)
        if won > 0 { save() }
        return (won, won > 0 && before != nil && before?.day != day && today > before!.points)
    }

    override func update(_ content: Board.Content) {
        if came, let left = leftAt {
            // What finished while nobody was there counts too, without a show.
            (came, leftAt) = (false, nil)
            let (won, isNew) = scoreAll(content.sessions.filter { $0.date > left && works[$0.id] != nil })
            if won > 0 { host.tell("+\(Self.form(won)) points while you were away" + (isNew ? ", a new high score" : "")) }
        }
        for one in content.sessions {
            if one.state == .working {
                var work = works[one.id] ?? Work(since: content.now)
                work.helpers = max(work.helpers, one.helpers)
                works[one.id] = work
            } else if one.state == .stopped { works[one.id] = nil }
        }
        let ids = Set(content.sessions.map(\.id))
        works = works.filter { ids.contains($0.key) }
    }
    override func news(_ sessions: [Agents.Session]) -> Bool {
        let done = sessions.filter { $0.state == .finished }, hasStopped = sessions.contains { $0.state == .stopped }
        let (won, isNew) = scoreAll(done)
        self.isNew = isNew
        if hasStopped {
            // It costs the combo, not points. The app tells which one it was.
            combo = 0
            save()
            say(won > 0 ? "+\(Self.form(won))" : "STAGE CLEAR")
            return false
        }
        guard won > 0 else { say("STAGE CLEAR"); return false }
        say("+\(Self.form(won))")
        host.effect(.done, at: nil, from: nil, size: .zero)
        host.sound(isNew ? "high" : "done", volume: 0.6)
        let who = done.count == 1 ? "\"\(done[0].title)\" is finished" : "\(done.count) AIs are finished"
        host.tell("\(who): +\(Self.form(won)) points" + (combo > 1 ? ", combo x\(combo)" : "") + (isNew ? ". New high score!" : ""))
        if isNew { host.speak("New high score: \(today) points.") }
        return true
    }
    private static let numbers: NumberFormatter = { let f = NumberFormatter(); f.numberStyle = .decimal; f.groupingSeparator = ","; return f }()
    static func form(_ number: Int) -> String { numbers.string(from: number as NSNumber) ?? "\(number)" }

    // MARK: Coming and going

    override func left() { walk = CACurrentMediaTime(); leftAt = Date(); came = false }
    override func back() { came = leftAt != nil }
    override func stop() { save() }

    // MARK: Commands

    private var isSure: Bool { asked.map { Date().timeIntervalSince($0) < 5 } ?? false }
    override var commands: [Command] {
        [Command(title: "Show My Score", heard: ["show my score", "show my scores", "show the high score", "show the high scores"]) { [weak self] in self?.showScore() },
         Command(title: isSure ? "Really Reset?" : "Reset Scores") { [weak self] in self?.reset() }]
    }
    private func showScore() {
        showsTable = true
        host.effect(.act, at: nil, from: nil, size: .zero)
        showsTable = false
        host.sound("table", volume: 0.6)
        let now = today
        if let high {
            host.speak(high.day == Self.number(Date()) ? "You have \(now) points today, and that is your best day." : "You have \(now) points today, and your best day was \(Self.long(high.day)), with \(high.points).")
        } else { host.speak("You have no points yet. Finished AI work scores.") }
    }
    private func reset() {
        guard isSure else {
            asked = Date()
            host.tell("Choose \"Really Reset?\" within 5 seconds to delete all scores")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in self?.host.refresh() }
            return host.refresh()
        }
        // What was counted stays known, so that it does not score again.
        (asked, days, total, count, combo, lastEnd, isNew) = (nil, [:], 0, 0, 0, nil, false)
        save()
        say("READY!")
        host.tell("All scores are deleted")
        host.refresh()
    }

    // MARK: For the shader

    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        (SIMD4(Float(today), Float(high?.points ?? 0), Float(combo), walk.map { Float((time - $0).truncatingRemainder(dividingBy: 7200)) } ?? -1), SIMD4(Float(level), isNew ? 1 : 0, 0, 0))
    }
    /// The lines that are made of voxels.
    private func say(_ points: String) {
        let second = combo > 1 ? "COMBO X\(combo)" : "LEVEL \(level)"
        let new = [points, second, "PLAYER 1", high == nil ? "STAGE 1" : "HI-SCORE", high.map { Self.form($0.points) } ?? "READY!", "NEW HI-SCORE", "GAME OVER", "CONTINUE?", "STAGE CLEAR", "1"]
        if new != lines { (lines, signs) = (new, nil) }
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        if fixed.isEmpty { fixed = [ArcadeModels.land(device), ArcadeModels.voxels(device)].compactMap { $0 } }
        if signs == nil { signs = ArcadeModels.signs(lines, device) }
        return fixed + [signs].compactMap { $0 }
    }

    // MARK: For checks

    func shown(_ content: Board.Content) -> Board.Content {
        guard let fakes else { return content }
        var new = content
        new.sessions = fakes
        if fakes.isEmpty { new.events = [] }
        return new
    }
    override func pretend(_ what: String) {
        isPretending = true
        showsTable = true
        let now = Date(), day = { (back: Double) in Self.number(now.addingTimeInterval(-back * 86400)) }
        days = [day(0): 4350, day(2): 12480, day(3): 9720, day(6): 8150, day(9): 6900, day(12): 3100]
        (total, count, combo, lastEnd) = (61200, 214, 3, now)
        switch what {
        case "none": fakes = []
        case "one": fakes = [.init(id: "x", title: "Fix the login screen", project: "shop", state: .working, date: now, left: 1300, progress: 0.35, doing: "Edits LoginView.swift")]
        case "twelve", "many":
            let titles = ["Fix the login screen", "Move the whole database to the new server in the cellar", "Faster search", "Photos for the front page"]
            let many = what == "many" ? 15 : 12
            fakes = (0..<many).map { (i: Int) -> Agents.Session in
                let state: Agents.State = i % 5 == 3 ? .finished : i % 7 == 6 ? .stopped : .working
                let helpers = i % 4 == 1 ? 9 : i % 4 == 0 ? 2 : 0, left: Double? = i % 2 == 0 ? 600 : nil, progress: Double? = i % 3 == 0 ? nil : Double(i) / 12
                return Agents.Session(id: "n\(i)", title: titles[i % 4], project: ["shop", "billing", "site"][i % 3], state: state, date: now.addingTimeInterval(-Double(i) * 200),
                                      helpers: helpers, left: left, isWaiting: i == 4, progress: progress, doing: i % 2 == 0 ? "Runs the tests for the third time today" : nil)
            }
        case "new": isNew = true; days[day(0)] = 13130
        case "empty": (days, total, count, combo, lastEnd) = ([:], 0, 0, 0, nil)
        case "rules": rules()
        default: break
        }
        say(what == "empty" ? "+100" : "+1,250")
    }
    /// Plays through a day of work, with this app's numbers left alone.
    private func rules() {
        (days, total, count, combo, lastEnd, counted, works) = ([Self.number(Date().addingTimeInterval(-86400)): 500], 0, 0, 0, nil, [:], [:])
        let now = Date()
        func one(_ id: String, _ state: Agents.State, _ at: Double, helpers: Int = 0) -> Agents.Session { .init(id: id, title: id, project: "p", state: state, date: now.addingTimeInterval(at), helpers: helpers) }
        var content = Board.Content(now: now.addingTimeInterval(-1800))
        content.sessions = [one("a", .working, -1800, helpers: 2), one("b", .working, -1800)]
        update(content)
        precondition(news([one("a", .finished, -600)]) && today == 100 + 200 + 100, "20 minutes and two sub-agents")
        precondition(!news([one("a", .finished, -600)]) && today == 400 && count == 1, "never twice")
        precondition(news([one("b", .finished, 0)]) && today == 400 + 2 * 400 && combo == 2 && isNew, "a combo and a new high score")
        precondition(!news([one("c", .stopped, 0)]) && today == 1200 && combo == 0, "costs only the combo")
        left()
        content.now = now
        content.sessions = [one("d", .working, 0)]
        update(content)
        back()
        content.sessions = [one("d", .finished, 60)]
        update(content)
        precondition(today == 1310 && count == 3, "while away: \(today)")
        update(content)
        precondition(today == 1310)
        precondition(commands[1].title == "Reset Scores")
        reset()
        precondition(commands[1].title == "Really Reset?" && today == 1310)
        reset()
        precondition(today == 0 && total == 0 && high == nil && level == 1)
        total = 499; precondition(level == 1); total = 500; precondition(level == 2); total = 1500; precondition(level == 3)
        print("  the rules are right")
    }
}

/// The words of the live screen and of the table.
@MainActor enum ArcadeBoard {
    static let cyan = NSColor(red: 0.36, green: 0.90, blue: 1, alpha: 1), pink = NSColor(red: 1, green: 0.42, blue: 0.66, alpha: 1), gold = NSColor(red: 1, green: 0.78, blue: 0.32, alpha: 1)
    static let red = NSColor(red: 1, green: 0.38, blue: 0.36, alpha: 1), violet = NSColor(red: 0.78, green: 0.64, blue: 1, alpha: 1), white = NSColor(white: 0.97, alpha: 1), soft = NSColor(red: 0.80, green: 0.80, blue: 0.92, alpha: 1)

    /// Where each AI's lane is. More than six stand in two columns.
    static func lanes(_ many: Int, _ size: CGSize) -> [CGRect] {
        guard many > 0 else { return [] }
        let unit = min(size.width / 1920, size.height / 1080), columns = many > 6 ? 2 : 1, rows = columns == 2 ? (many + 1) / 2 : many
        let left = 64 * unit, gap = 14 * unit, top = size.height - 192 * unit, foot = 196 * unit
        let high = min((top - foot - gap * CGFloat(rows - 1)) / CGFloat(rows), 124 * unit), wide = (size.width - 2 * left - (columns == 2 ? 24 * unit : 0)) / CGFloat(columns)
        // Few lanes stand in the middle.
        let start = top - max(0, (top - foot - CGFloat(rows) * high - CGFloat(rows - 1) * gap) * 0.45)
        return (0..<many).map { i in CGRect(x: left + CGFloat(i / rows) * (wide + 24 * unit), y: start - CGFloat(i % rows + 1) * high - CGFloat(i % rows) * gap, width: wide, height: high) }
    }

    /// Letters of big pixels. `y` is where they stand. Returns how wide it became.
    @discardableResult
    static func pixels(_ words: String, _ canvas: Canvas, dot: CGFloat, _ color: NSColor, x: CGFloat, y: CGFloat, _ side: Canvas.Side = .left) -> CGFloat {
        let cells = ArcadeModels.letters(words), wide = CGFloat(cells.long) * dot, x0 = side == .left ? x : side == .right ? x - wide : x - wide / 2, c = canvas.context
        let light = color.blended(withFraction: 0.55, of: .white) ?? color, dark = color.blended(withFraction: 0.28, of: .black) ?? color, gap = max(0.8, dot * 0.12)
        for row in 0..<7 {
            c.setFillColor((row > 4 ? light : row < 2 ? dark : color).cgColor)
            c.fill(cells.on.filter { $0.1 == row }.map { CGRect(x: x0 + CGFloat($0.0) * dot, y: y + CGFloat($0.1) * dot, width: dot - gap, height: dot - gap) })
        }
        return wide
    }
    private static func bar(_ canvas: Canvas, _ share: Double, _ color: NSColor, x: CGFloat, y: CGFloat, wide: CGFloat, high: CGFloat, blocks: Int) {
        let step = wide / CGFloat(blocks), full = Int((share * Double(blocks)).rounded()), c = canvas.context
        for i in 0..<blocks {
            let one = CGRect(x: x + CGFloat(i) * step, y: y, width: step - 3 * canvas.unit, height: high)
            let hue = i < full ? color : NSColor(red: 0.16, green: 0.13, blue: 0.27, alpha: 1)
            c.setFillColor((hue.blended(withFraction: i < full ? 0.25 : 0, of: .black) ?? hue).cgColor)
            c.fill(one)
            c.setFillColor((hue.blended(withFraction: i < full ? 0.35 : 0.08, of: .white) ?? hue).cgColor)
            c.fill(CGRect(x: one.minX, y: one.maxY - high * 0.38, width: one.width, height: high * 0.38))
        }
    }

    static func write(_ canvas: Canvas, _ content: Board.Content, _ power: ArcadePower) {
        let u = canvas.unit, w = canvas.size.width, h = canvas.size.height, left = 64 * u, right = w - 64 * u
        func font(_ points: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { Canvas.font(points * u, weight, design: .rounded) }
        // Score, clock, high score.
        canvas.text("Score today", font(22, .semibold), pink, x: left, y: h - 66 * u)
        let end = pixels(ArcadePower.form(power.today), canvas, dot: 7.4 * u, white, x: left, y: h - 134 * u)
        canvas.text("Level \(power.level)", font(22, .semibold), cyan, x: left, y: h - 172 * u)
        bar(canvas, power.climb, cyan, x: left + 112 * u, y: h - 172 * u, wide: 190 * u, high: 15 * u, blocks: 14)
        if power.isInCombo { pixels("X\(power.combo)", canvas, dot: 5 * u, gold, x: left + max(end + 26 * u, 330 * u), y: h - 134 * u) }
        pixels(Say.clock(content.now), canvas, dot: 12.5 * u, gold, x: w / 2, y: h - 134 * u, .center)
        canvas.text(Say.day(content.now), font(24), white, x: w / 2, y: h - 172 * u, .center)
        canvas.text("High score" + (power.high.map { ", " + ArcadePower.short($0.day) } ?? ""), font(22, .semibold), pink, x: right, y: h - 66 * u, .right)
        pixels(ArcadePower.form(power.high?.points ?? 0), canvas, dot: 7.4 * u, white, x: right, y: h - 134 * u, .right)
        canvas.text(power.count == 1 ? "1 stage cleared" : "\(ArcadePower.form(power.count)) stages cleared", font(22), soft, x: right, y: h - 172 * u, .right)

        // The AIs.
        let sessions = content.sessions, rects = lanes(min(sessions.count, 12), canvas.size), isTight = rects.count > 6
        for (one, lane) in zip(sessions, rects) {
            let x = lane.minX + 24 * u, wide = lane.width * (isTight ? 0.47 : 0.43) - 74 * u, middle = lane.midY
            let color = one.isWaiting ? violet : one.state == .working ? cyan : one.state == .finished ? gold : red
            let state = one.isWaiting ? "Insert coin: waiting for a command" : one.state == .working ? Say.state(one, at: content.now) : one.state == .finished ? "Stage clear, " + Say.state(one, at: content.now) : "Game over, continue? " + Say.state(one, at: content.now).replacingOccurrences(of: "stopped with an error", with: "Error")
            canvas.text(one.title, font(isTight ? 25 : 28, .semibold), white, x: x, y: middle + 20 * u, wide: wide)
            let short = isTight ? state.replacingOccurrences(of: " working, ETA about", with: ", ETA").replacingOccurrences(of: "working, ETA about", with: "ETA").replacingOccurrences(of: "Insert coin: waiting for a command", with: "Insert coin: it waits") : state
            canvas.text(short.prefix(1).uppercased() + short.dropFirst(), font(20, .semibold), color, x: x, y: middle - 10 * u, wide: wide)
            canvas.text(one.project + (one.state == .working ? one.doing.map { "  \u{00b7}  " + $0 } ?? "" : ""), font(19), soft, x: x, y: middle - 38 * u, wide: wide)
            // At the end of the lane where the ship is not.
            if let progress = one.progress, one.state != .finished {
                if progress > (isTight ? 0.62 : 0.4) { canvas.text(Say.percent(progress), font(21, .bold), color, x: lane.minX + lane.width * (isTight ? 0.47 : 0.43) + 2 * u, y: lane.maxY - 32 * u) }
                else { canvas.text(Say.percent(progress), font(21, .bold), color, x: lane.maxX - 100 * u, y: lane.maxY - 32 * u, .right) }
            }
        }
        if sessions.isEmpty {
            pixels("INSERT COIN", canvas, dot: 9 * u, gold, x: w / 2, y: 330 * u, .center)
            canvas.text("No AI has played today. Finished work scores points.", font(26), white, x: w / 2, y: 280 * u, .center)
        }

        // Energy, and what comes next.
        for (index, (name, share)) in [("Processor", content.processor), ("Memory", content.memory)].enumerated() {
            let y = (118 - 52 * CGFloat(index)) * u, color = share > 0.85 ? red : index == 0 ? cyan : pink
            canvas.text(name, font(22, .semibold), white, x: left, y: y)
            bar(canvas, share, color, x: left + 130 * u, y: y - 3 * u, wide: 420 * u, high: 24 * u, blocks: 24)
            canvas.text(Say.percent(share), font(22, .semibold), white, x: left + 566 * u, y: y)
        }
        if sessions.count > 12 { canvas.text("and \(sessions.count - 12) more", font(22, .semibold), cyan, x: w / 2 - 100 * u, y: 118 * u, .center) }
        canvas.text("Next stage", font(22, .semibold), pink, x: right - 790 * u, y: 118 * u)
        let events = content.events.prefix(2)
        if events.isEmpty { canvas.text(content.knowsCalendar ? "No more appointments today" : "No calendar", font(24), white, x: right - 640 * u, y: 118 * u) }
        for (index, one) in events.enumerated() {
            let y = (118 - 44 * CGFloat(index)) * u
            canvas.text(Say.time(one.start), font(24, .bold), gold, x: right - 520 * u, y: y, .right)
            canvas.text(one.title, font(24, .medium), white, x: right - 500 * u, y: y, wide: 500 * u)
        }
    }

    static func table(_ canvas: Canvas, _ power: ArcadePower) {
        let w = canvas.size.width, h = canvas.size.height, u = canvas.unit, best = power.best
        let left = w * 0.19, right = w * 0.81
        pixels("HI-SCORES", canvas, dot: 13 * u, gold, x: w / 2, y: h * 0.795, .center)
        canvas.text("The five best days", Canvas.font(28 * u, .semibold, design: .rounded), cyan, x: w / 2, y: h * 0.735, .center)
        for row in 0..<5 {
            // Rows as the shader moves them: the first from 0.70 down, each 0.098 high.
            let y = h * (0.70 - 0.098 * CGFloat(row) - 0.074), one = row < best.count ? best[row] : nil, isToday = one?.day == ArcadePower.number(Date())
            let color = one == nil ? NSColor(white: 0.45, alpha: 1) : row == 0 ? gold : isToday ? cyan : white
            pixels("\(row + 1)", canvas, dot: 7.5 * u, row == 0 ? gold : pink, x: left, y: y)
            canvas.text(one.map { ArcadePower.long($0.day) } ?? "Still free", Canvas.font(36 * u, .semibold, design: .rounded), color, x: left + 100 * u, y: y + 13 * u, wide: w * 0.33)
            pixels(one.map { ArcadePower.form($0.points) } ?? "0", canvas, dot: 7.5 * u, color, x: right, y: y, .right)
        }
        canvas.text("Today \(ArcadePower.form(power.today))   \u{00b7}   Level \(power.level)   \u{00b7}   \(ArcadePower.form(power.count)) stages cleared", Canvas.font(28 * u, .semibold, design: .rounded), white, x: w / 2, y: h * 0.12, .center)
    }
}

/// Letters, land and creatures, made once.
enum ArcadeModels {
    // Seven rows of five from the top, a bit for each big pixel.
    private static let font: [Character: [UInt8]] = [
        "0": [14, 27, 27, 27, 27, 27, 14], "1": [6, 14, 6, 6, 6, 6, 15], "2": [30, 3, 3, 14, 24, 24, 31], "3": [30, 3, 3, 14, 3, 3, 30], "4": [27, 27, 27, 31, 3, 3, 3], "5": [31, 24, 30, 3, 3, 27, 14],
        "6": [14, 24, 30, 27, 27, 27, 14], "7": [31, 3, 3, 6, 6, 12, 12], "8": [14, 27, 27, 14, 27, 27, 14], "9": [14, 27, 27, 27, 15, 3, 14],
        "A": [14, 27, 27, 31, 27, 27, 27], "B": [30, 27, 27, 30, 27, 27, 30], "C": [15, 24, 24, 24, 24, 24, 15], "D": [30, 27, 27, 27, 27, 27, 30], "E": [31, 24, 24, 30, 24, 24, 31], "F": [31, 24, 24, 30, 24, 24, 24],
        "G": [15, 24, 24, 27, 27, 27, 15], "H": [27, 27, 27, 31, 27, 27, 27], "I": [15, 6, 6, 6, 6, 6, 15], "J": [3, 3, 3, 3, 3, 27, 14], "K": [27, 27, 30, 28, 30, 27, 27], "L": [24, 24, 24, 24, 24, 24, 31],
        "M": [17, 27, 31, 31, 21, 17, 17], "N": [17, 25, 29, 31, 23, 19, 17], "O": [14, 27, 27, 27, 27, 27, 14], "P": [30, 27, 27, 30, 24, 24, 24], "Q": [14, 27, 27, 27, 27, 30, 13], "R": [30, 27, 27, 30, 30, 27, 27],
        "S": [15, 24, 24, 14, 3, 3, 30], "T": [15, 6, 6, 6, 6, 6, 6], "U": [27, 27, 27, 27, 27, 27, 14], "V": [27, 27, 27, 27, 27, 14, 4], "W": [17, 17, 21, 31, 31, 27, 17], "X": [27, 27, 14, 4, 14, 27, 27],
        "Y": [27, 27, 27, 14, 4, 4, 4], "Z": [31, 3, 6, 4, 12, 24, 31], "+": [0, 4, 4, 31, 4, 4, 0], "-": [0, 0, 0, 14, 0, 0, 0], "!": [6, 6, 6, 6, 6, 0, 6], "?": [30, 3, 3, 14, 12, 0, 12], ",": [0, 0, 0, 0, 0, 6, 12], ":": [0, 6, 6, 0, 6, 6, 0]]
    /// The big pixels of a line, y up, and how long it is.
    static func letters(_ words: String) -> (on: [(Int, Int)], long: Int) {
        var x = 0, on: [(Int, Int)] = []
        for letter in words {
            guard let rows = font[letter] else { x += 3; continue }
            // Narrow ones do not take the room of five.
            let used = rows.reduce(0, |), first = (0..<5).first { used & (16 >> UInt8($0)) != 0 } ?? 0, last = (0..<5).last { used & (16 >> UInt8($0)) != 0 } ?? 4
            for (row, bits) in rows.enumerated() { for column in first...last where bits & (16 >> UInt8(column)) != 0 { on.append((x + column - first, 6 - row)) } }
            x += last - first + 2
        }
        return (on, max(0, x - 1))
    }
    static func signs(_ lines: [String], _ device: MTLDevice) -> MTLTexture? {
        var cells = [UInt8](repeating: 0, count: 128 * 80)
        for (row, words) in lines.prefix(10).enumerated() {
            let (on, long) = letters(words)
            for (x, y) in on where x < 127 { cells[(row * 8 + 6 - y) * 128 + x] = 1 }
            cells[row * 8 * 128 + 127] = UInt8(min(long, 126))
        }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: 128, height: 80, mipmapped: false)
        let texture = device.makeTexture(descriptor: form)
        texture?.replace(region: MTLRegionMake2D(0, 0, 128, 80), mipmapLevel: 0, withBytes: cells, bytesPerRow: 128)
        return texture
    }

    private static func dice(_ x: Int, _ y: Int, _ z: Int = 0) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263 &+ z &* 2147483647)
        h = (h ^ (h >> 13)) &* 1274126177
        return Float((h ^ (h >> 16)) & 0xffff) / 65535
    }
    /// Soft noise that repeats after 256.
    private static func hills(_ x: Int, _ y: Int, period: Int, layers: Int, seed: Int) -> Float {
        var sum: Float = 0, size: Float = 0.5, many = period, all: Float = 0
        for layer in 0..<layers {
            let fx = Float(x) * Float(many) / 256, fy = Float(y) * Float(many) / 256, ix = Int(fx), iy = Int(fy)
            var u = fx - Float(ix), v = fy - Float(iy)
            u = u * u * (3 - 2 * u); v = v * v * (3 - 2 * v)
            let s = seed + layer * 31, x1 = (ix + 1) % many, y1 = (iy + 1) % many
            let a = dice(ix, iy, s), b = dice(x1, iy, s), c = dice(ix, y1, s), d = dice(x1, y1, s)
            sum += size * (a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v)
            all += size; size *= 0.5; many *= 2
        }
        return sum / all
    }
    /// Two noises, how high the canyon is, and how high the houses are. 256 cells of 3 units, and then again.
    static func land(_ device: MTLDevice) -> MTLTexture? {
        var cells = [UInt16](repeating: 0, count: 256 * 256 * 4)
        func path(_ z: Float) -> Float { 6 * sin(z * 0.0245437) + 2.5 * sin(z * 0.0572686) }
        func fit(_ x: Float) -> UInt16 { UInt16(min(max(x, 0), 1) * 65535) }
        for y in 0..<256 { for x in 0..<256 {
            let i = (y * 256 + x) * 4, a = hills(x, y, period: 8, layers: 5, seed: 1), b = hills(x, y, period: 32, layers: 3, seed: 77)
            cells[i] = fit((a - 0.5) * 1.5 + 0.5)
            cells[i + 1] = fit((b - 0.5) * 1.5 + 0.5)
            // Table mountains: steep steps with flat tops.
            let z = Float(y) * 3, side = abs(Float(x < 128 ? x : x - 256) * 3 - path(z)), c = hills(x, y, period: 16, layers: 3, seed: 200)
            var edge = min(max((side + (c - 0.5) * 16 - 9) / 13, 0), 1); edge = edge * edge * (3 - 2 * edge)
            let steps = min(max((c - 0.18) * 1.5, 0), 1) * 5, part = steps - steps.rounded(.down), wall = min(max((part - 0.55) / 0.35, 0), 1)
            let tall = (steps.rounded(.down) + wall * wall * (3 - 2 * wall)) / 5
            cells[i + 2] = fit(edge * (0.12 + 0.80 * tall + 0.08 * dice(x, y, 5)))
        } }
        for y in 0..<128 { for x in 0..<128 {
            let z = (Float(y) + 0.5) * 6, side = abs((Float(x < 64 ? x : x - 128) + 0.5) * 6 - path(z)), r = dice(x, y, 9), area = hills(x * 2, y * 2, period: 16, layers: 2, seed: 400)
            // Water streets between them, and free sky over our way.
            let isFree = side < 9 || dice(x, y, 21) < 0.16 || x % 5 == 3 || y % 9 == 4
            cells[(y * 2 * 256 + x * 2) * 4 + 3] = isFree ? 0 : fit((0.10 + 0.90 * r * r * r + 0.35 * max(0, area - 0.45)) * min(1, 0.35 + (side - 9) / 40))
        } }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm, width: 256, height: 256, mipmapped: false)
        let texture = device.makeTexture(descriptor: form)
        texture?.replace(region: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0, withBytes: cells, bytesPerRow: 256 * 8)
        return texture
    }

    /// Five models one after another along z. The numbers are materials: 1 dark, 2 light, 3 pink, 4 cyan light, 5 fire, 6 glass, 7 belly, 8 pink light, 9 white light, 10 own color, 11 own light, 12 skin, 13 pale skin.
    static func voxels(_ device: MTLDevice) -> MTLTexture? {
        let w = 128, h = 64, d = 380
        var cells = [UInt8](repeating: 0, count: w * h * d)
        cells.withUnsafeMutableBufferPointer { all in
            func fill(_ size: (Int, Int, Int), _ from: Int, fine: Float = 2, _ make: (Float, Float, Float, Int, Int, Int) -> UInt8) {
                let mid = Float(size.0) / 2
                for z in 0..<size.2 { for y in 0..<size.1 { for x in 0..<size.0 {
                    // Both sides are the same.
                    let ax = abs(Float(x) + 0.5 - mid) / fine, fy = (Float(y) + 0.5) / fine, fz = (Float(z) + 0.5) / fine
                    all[((z + from) * h + y) * w + x] = make(ax, fy, fz, Int(ax), Int(fy), Int(fz))
                } } }
            }
            fill((128, 64, 192), 0, whale)
            fill((64, 24, 64), 192, ship)
            fill((64, 24, 64), 256, moth)
            fill((48, 56, 48), 320, lantern)
            fill((12, 8, 12), 368, fine: 1) { ax, y, z, i, j, k in
                if i == 4, j >= 2, j <= 5, k >= 2, k <= 8 { return k == 2 ? 5 : 2 }
                if i < 4, j == 4, k >= 4, k <= 6 { return 1 }
                return i < 2 && j >= 3 && j <= 5 && k >= 2 && k <= 10 ? (k > 7 && j == 5 ? 6 : k == 2 ? 5 : 10) : 0
            }
        }
        let form = MTLTextureDescriptor()
        form.textureType = .type3D
        form.pixelFormat = .r8Uint
        (form.width, form.height, form.depth) = (w, h, d)
        let texture = device.makeTexture(descriptor: form)
        texture?.replace(region: MTLRegionMake3D(0, 0, 0, w, h, d), mipmapLevel: 0, slice: 0, withBytes: cells, bytesPerRow: w, bytesPerImage: w * h)
        return texture
    }
    private static func ship(_ ax: Float, _ y: Float, _ z: Float, _ i: Int, _ j: Int, _ k: Int) -> UInt8 {
        // Hull, thinner to the nose.
        let part = z / 32, half = part < 0.2 ? 2.6 : 3.3 - 2.9 * max(0, (part - 0.25) / 0.75), top: Float = part > 0.45 && part < 0.72 ? 2.6 : 1.9 - 1.1 * max(0, part - 0.6) * 2
        if ax < half, abs(y - 5) < top, k > 2 {
            if j >= 6, i < 2, k >= 15, k <= 21 { return 6 }
            if j == 6, i == 0, k < 14 { return 4 }
            return j < 4 ? 1 : z.truncatingRemainder(dividingBy: 6) < 0.5 || abs(y - 4.75) < 0.3 ? 1 : k > 27 ? 10 : 2
        }
        // Two engines.
        let ex = ax - 5.5, ey = y - 5
        if ex * ex + ey * ey < 3.8, k < 12 { let r = ex * ex + ey * ey; return z < 1.2 ? (r < 1.5 ? 5 : z < 0.6 && r < 2.4 ? 0 : 1) : k < 3 ? 1 : k == 11 ? (r < 1.6 ? 6 : 1) : k == 5 ? 3 : z.truncatingRemainder(dividingBy: 2) < 0.5 ? 1 : 2 }
        // Wings that reach forward at the tips.
        if i >= 6, i < 15 {
            let lead = 15.5 - (ax - 6) * 0.65 + max(0, ax - 11) * 2.6, tail = 3 + (ax - 6) * 0.25, lift = 4 + Int((ax - 6) * 0.22)
            if z < lead, z > tail, j == lift || (i < 9 && j == lift - 1) { return z > lead - 1.2 ? 4 : i > 11 ? 10 : i == 10 ? 3 : (z + ax * 0.5).truncatingRemainder(dividingBy: 4) < 0.5 || ax.truncatingRemainder(dividingBy: 3) < 0.5 ? 1 : 2 }
        }
        // Fins at the tips, and a small one above.
        if i == 14 || i == 15, k > 3, k < 20, j >= 3, j < 5 + (k < 9 ? 5 - abs(k - 7) : 1) { return z < 4.5 ? (j == 4 || j == 3 ? 5 : 1) : k == 19 ? 4 : z.truncatingRemainder(dividingBy: 5) < 0.5 ? 1 : i == 15 ? 10 : 1 }
        if i == 2, y > 7, y < 9.5, z > 1.5 + (y - 7) * 0.8, z < 9 - (y - 7) { return y > 9 ? 8 : 10 }
        return 0
    }
    private static func moth(_ ax: Float, _ y: Float, _ z: Float, _ i: Int, _ j: Int, _ k: Int) -> UInt8 {
        let body = pow((z - 15) / 11, 2) + pow(ax / 2.7, 2) + pow((y - 6) / 2.6, 2)
        if body < 1 {
            if k > 21, i == 2 || i == 1, j >= 6 { return 9 }
            return k % 3 == 0 ? 11 : k > 18 ? 2 : 1
        }
        // Two pairs of wings with a lit eye on each.
        if abs(y - 6.5) < 0.6 || j == 7 && i < 5, ax < 15.8 {
            let a = pow((ax - 8.5) / 7.6, 2) + pow((z - 20 - ax * 0.18) / 7.2, 2), b = pow((ax - 7) / 6.4, 2) + pow((z - 8.5 + ax * 0.1) / 6, 2)
            if a < 1 || b < 1 {
                let m = a < 1 ? a : b, eye = a < 1 ? hypot(ax - 9.5, z - 21.5) : hypot(ax - 7.5, z - 8)
                if eye < 1.0 { return 9 }
                if eye < 2.2 { return 11 }
                if eye < 2.9 { return 1 }
                if m > 0.90 { return 11 }
                if m > 0.74 { return 1 }
                let vein = (atan2(z - 14, ax) * 7).truncatingRemainder(dividingBy: 1)
                return abs(vein) < 0.16 ? 3 : 10
            }
        }
        if k > 24, k < 31, j == 7 + (k - 25) / 2, i == 1 + (k - 24) / 2 { return k == 30 ? 9 : 1 }
        return 0
    }
    private static func lantern(_ ax: Float, _ y: Float, _ z: Float, _ i: Int, _ j: Int, _ k: Int) -> UInt8 {
        let cz = z - 12, r = hypot(ax, cz), angle = atan2(cz, ax)
        // A bell of glass ribs with a light in it.
        if y > 13 {
            let shell = 11.2 * sqrt(max(0, 1 - pow((y - 13) / 14.5, 2)))
            if r < shell, r > shell - 1.9 { let rib = abs(sin(angle * 4)); return y < 15 ? 9 : rib < 0.34 ? 11 : j % 4 == 0 && rib > 0.6 ? 0 : 10 }
            if hypot(r, y - 17) < 4.2 { return hypot(r, y - 17) < 3.2 ? 9 : 5 }
            return 0
        }
        // Arms that hang down.
        let n = Int(((angle + .pi) / (2 * .pi) * 8).rounded(.down)), mid = (Float(n) + 0.5) / 8 * 2 * .pi - .pi, reach: Float = 7.6 - (13 - y) * 0.16 + 1.2 * sin(y * 0.7 + Float(n))
        if hypot(ax - reach * cos(mid), cz - reach * sin(mid)) < (y > 7 ? 1.25 : 0.85), y > Float(n % 3) * 2 { return j % 4 == 1 ? 11 : j < 3 ? 9 : 1 }
        return 0
    }
    /// The giant. Its head is at the high end of z.
    private static func whale(_ ax: Float, _ y: Float, _ z: Float, _ i: Int, _ j: Int, _ k: Int) -> UInt8 {
        let t = z / 96, wide = z < 12 ? 1.6 + z * 0.12 : 14.5 * pow(max(0, sin(Float.pi * pow(min(1, (t - 0.06) / 0.94), 1.45))), 0.62) + 0.8, high = wide * (0.60 + 0.10 * t)
        let cy: Float = 14 + 2.5 * t, e = pow(ax / max(wide, 0.5), 2) + pow((y - cy) / max(high, 0.5), 2)
        if e < 1, z > 4 {
            let down = (cy - y) / max(high, 0.5)
            // The mouth, with fire behind the bars.
            if z > 74, abs(y - (cy - 2.6 + (z - 74) * 0.05)) < 1.1, e > 0.35 { return i % 3 == 0 ? 1 : 5 }
            if e < 0.62 { return 1 }
            // Eyes.
            if hypot(z - 73, y - cy - 1.6) < 1.7, ax > 6 { return hypot(z - 73.6, y - cy - 1.6) < 0.7 ? 1 : hypot(z - 73, y - cy - 1.6) < 1.2 ? 9 : 5 }
            if hypot(z - 73, y - cy - 1.6) < 3, ax > 6 { return 1 }
            if down > 0.40 { let groove = (ax + 0.4).truncatingRemainder(dividingBy: 2.5); return groove < 0.5 && z > 34 ? 8 : z.truncatingRemainder(dividingBy: 6) < 0.5 ? 1 : 13 }
            // A row of windows along the side, lit rings around the body.
            if abs(y - cy + 0.6) < 0.5, z.truncatingRemainder(dividingBy: 1.5) < 1, z > 16, z < 66 { return dice(k / 3, 3, 1) > 0.35 ? 11 : 1 }
            if (z - 5).truncatingRemainder(dividingBy: 13) < 0.5, z > 14, down < 0.05 { return 4 }
            if down < -0.72, k % 5 < 2 { return 7 }
            if z.truncatingRemainder(dividingBy: 6.5) < 0.5 || y.truncatingRemainder(dividingBy: 4) < 0.5 { return 1 }
            let plate = dice(Int(y / 4), Int(z / 6.5), 4)
            return plate > 0.72 ? 7 : plate < 0.12 && dice(Int(ax * 2), Int(y * 2), Int(z * 2)) > 0.6 ? 11 : 12
        }
        // Plates along the back.
        if i < 2, z > 22, z < 68 { let crest = high + 5.5 * abs(sin(z * 0.24)) * sin(Float.pi * (z - 22) / 46); if y > cy, y < cy + crest { return y > cy + crest - 0.6 ? 8 : 1 } }
        // Wide wings.
        if ax > 6, ax < 31.5 {
            let out = (ax - 6) / 25.5, lead = 66 - 24 * pow(out, 1.5), tail = 42 - 16 * out + 6 * sin(ax * 0.75) * out, thick = 2.4 * (1 - out) + 0.6
            if z < lead, z > tail, abs(y - cy + 1.5) < thick { return z > lead - 0.6 ? (abs(y - cy + 1.5) < 0.6 && ax.truncatingRemainder(dividingBy: 3) < 2 ? 8 : 1) : ax > 30.5 ? (z.truncatingRemainder(dividingBy: 4) < 1 ? 4 : 1) : ax.truncatingRemainder(dividingBy: 5) < 0.5 ? 1 : (z + ax * 0.6).truncatingRemainder(dividingBy: 9) < 0.5 ? 1 : dice(Int(ax / 5), Int(z / 5), 8) > 0.7 ? 7 : 12 }
        }
        // The tail lies flat.
        if z < 15, ax < 15 { let lead = 15 - pow(ax, 1.25) * 0.28, tail = 6 - ax * 0.62 + 0.03 * ax * ax; if z < lead, z > tail, abs(y - cy) < 1.1 { return z < tail + 0.6 ? 8 : ax.truncatingRemainder(dividingBy: 4) < 0.5 ? 1 : 12 } }
        return 0
    }
}

/// Everything that is heard, made from waves.
enum ArcadeSound {
    private static func soft(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }
    /// A thin piece of metal that is hit.
    private static func ring(_ t: Double, _ pitch: Double, _ down: Double) -> Double {
        guard t > 0 else { return 0 }
        return (Tone.sine(pitch, t) * exp(-t / down) + 0.6 * Tone.sine(pitch * 1.527, t) * exp(-t / (down * 0.7)) + 0.4 * Tone.sine(pitch * 2.41, t) * exp(-t / (down * 0.4)) + 0.2 * Tone.sine(pitch * 3.71, t) * exp(-t / (down * 0.2))) * min(t / 0.001, 1)
    }
    /// A big drum: it falls in pitch.
    private static func boom(_ t: Double, from: Double = 130, to: Double = 42, _ down: Double) -> Double {
        guard t > 0 else { return 0 }
        return sin(2 * .pi * (to * t + (from - to) * 0.045 * (1 - exp(-t / 0.045)))) * exp(-t / down) * min(t / 0.002, 1)
    }
    /// Many small high tones, one after another, thinner and thinner.
    private static func shards(_ samples: inout [Double], at start: Double, over length: Double, count: Int, loud: Double, low: Double, high: Double, scale: [Double]? = nil, seed: UInt64) {
        var dice = Tone.Noise(seed)
        for _ in 0..<count {
            let u = abs(dice.next()), when = start + length * u * u, pick = abs(dice.next())
            let pitch = scale.map { $0[Int(pick * 0.999 * Double($0.count))] * (abs(dice.next()) > 0.5 ? 2 : 1) } ?? low * pow(high / low, pick)
            let down = 0.05 + 0.16 * abs(dice.next()), gain = loud * (1 - 0.7 * u) * (0.4 + 0.6 * abs(dice.next())), first = Int(when * Tone.rate), many = Int(down * 5 * Tone.rate)
            guard first < samples.count else { continue }
            for i in 0..<min(many, samples.count - first) {
                let t = Double(i) / Tone.rate
                samples[first + i] += gain * exp(-t / down) * min(t / 0.0015, 1) * (sin(2 * .pi * pitch * t) + 0.35 * sin(2 * .pi * pitch * 2.76 * t) * exp(-t / (down * 0.3)))
            }
        }
    }
    private static func render(_ length: Double, _ wave: (Double) -> Double) -> [Double] { (0..<Int(length * Tone.rate)).map { wave(Double($0) / Tone.rate) } }
    private static func close(_ samples: [Double], size: Double, wet: Float, loud: Double) -> [Float] {
        let dry = samples.enumerated().map { i, x in Float(tanh(x * loud) * min(1, Double(samples.count - i) / 3000)) }
        let all = Tone.room(dry, size: size, wet: wet), peak = all.map(abs).max() ?? 1
        return peak > 0.9 ? all.map { $0 * 0.9 / peak } : all
    }
    /// Three saws a little apart for each tone, through one filter that opens.
    private struct Chord {
        var voices: [Tone.Voice], pitches: [Double], filter = Tone.Filter()
        init(_ pitches: [Double]) { self.pitches = pitches; voices = Array(repeating: Tone.Voice(), count: pitches.count * 3) }
        mutating func next(_ cut: Double, ring: Double = 0.2, bend: Double = 1) -> Double {
            var sum = 0.0
            for i in voices.indices { sum += voices[i].saw(pitches[i / 3] * bend * (1 + Double(i % 3 - 1) * 0.006)) }
            return filter.next(sum / Double(pitches.count * 3) * 1.6, cut, ring: ring)
        }
    }

    static let all: [String: @Sendable () -> [Float]] = [
        "enter": enter,
        "wake": {
            var wind = Tone.Noise(3), low = Tone.Filter(), chord = Chord([110, 164.81, 220, 277.18, 329.63])
            var all = render(2.4) { t in
                let up = soft(0, 0.5, t) * exp(-max(t - 0.5, 0) / 0.6)
                return low.next(wind.next(), 300 + 2600 * up, ring: 0.3) * up * 0.5 + chord.next(400 + 2600 * up) * up * 0.8 + boom(t - 0.30, 0.5) * 0.7
            }
            shards(&all, at: 0.3, over: 1.4, count: 60, loud: 0.05, low: 900, high: 3000, scale: [880, 1108.73, 1318.51, 1661.22], seed: 5)
            return close(all, size: 2, wet: 0.35, loud: 0.8)
        },
        "away": {
            // The hall goes quiet and the flight begins.
            var wind = Tone.Noise(8), low = Tone.Filter(), chord = Chord([55, 110, 138.59, 164.81, 246.94])
            var all = render(5) { t in
                let rise = soft(0, 2.2, t) * (1 - soft(2.8, 5, t))
                return low.next(wind.next(), 200 + 700 * rise, ring: 0.25) * rise * 0.35 + chord.next(220 + 1100 * rise, ring: 0.3) * rise * 0.8 + boom(t - 0.02, from: 90, to: 38, 0.7) * 0.5
            }
            shards(&all, at: 0.1, over: 1.8, count: 70, loud: 0.035, low: 700, high: 2600, scale: [554.37, 659.26, 987.77, 1108.73], seed: 12)
            return close(all, size: 3, wet: 0.45, loud: 0.7)
        },
        "done": { score(false) },
        "high": { score(true) },
        "alert": {
            // Power goes: a chord that sinks, and the hold is lost.
            var chord = Chord([98, 116.54, 146.83, 207.65]), buzz = Tone.Noise(4), low = Tone.Filter(), hum = Tone.Voice()
            let all = render(2.6) { t in
                let sink = 1 - 0.42 * soft(0.25, 1.9, t), level = min(t / 0.006, 1) * exp(-max(t - 0.4, 0) / 0.7)
                let gate = sin(t * 61) + sin(t * 97) > 0.4 ? 1.0 : 0.25
                return chord.next(1500 * exp(-t * 0.9) + 160, ring: 0.35, bend: sink) * level * 1.1 + low.next(buzz.next(), 1800 * exp(-t * 1.5) + 200) * gate * exp(-t / 0.35) * 0.35
                    + boom(t, from: 150, to: 36, 0.55) * 0.9 + boom(t - 0.22, from: 110, to: 33, 0.7) * 0.8 + hum.next(49 * sink) * level * 0.35
            }
            return close(all, size: 1.8, wet: 0.28, loud: 0.85)
        },
        "ping": {
            var wind = Tone.Noise(6), low = Tone.Filter()
            var all = render(0.95) { t in
                let pass = pow(min(t / 0.40, 1), 2) * exp(-max(t - 0.40, 0) / 0.05)
                return low.next(wind.next(), 500 + 2600 * pass, ring: 0.45) * pass * 0.45 + boom(t - 0.40, from: 210, to: 62, 0.13) * 0.9 + Tone.sine(196, t) * Tone.pluck(t, up: 0.004, down: 0.05) * 0.35
            }
            shards(&all, at: 0.41, over: 0.35, count: 26, loud: 0.07, low: 900, high: 3200, scale: [659.26, 783.99, 987.77, 1174.66], seed: 21)
            return close(all, size: 0.8, wet: 0.22, loud: 0.8)
        },
        "on": {
            var all = render(0.5) { t in boom(t, from: 160, to: 70, 0.10) * 0.5 }
            for (i, pitch) in [523.25, 783.99].enumerated() { for k in 0..<Int(0.35 * Tone.rate) { let t = Double(k) / Tone.rate, at = k + Int(Double(i) * 0.08 * Tone.rate); if at < all.count { all[at] += (Tone.sine(pitch, t) + 0.3 * Tone.sine(pitch * 2, t)) * Tone.pluck(t, up: 0.004, down: 0.09) * 0.32 } } }
            return close(all, size: 0.7, wet: 0.22, loud: 0.8)
        },
        "lock": {
            // A tube that is switched off.
            var line = Tone.Voice(), noise = Tone.Noise(9), low = Tone.Filter()
            let all = render(0.8) { t in line.next(1500 * exp(-t * 14) + 55) * exp(-t / 0.11) * 0.45 * min(t / 0.004, 1) + boom(t, from: 180, to: 48, 0.18) * 0.8 + low.next(noise.next(), 2400 * exp(-t * 12) + 100) * exp(-t / 0.07) * 0.4 }
            return close(all, size: 0.9, wet: 0.2, loud: 0.8)
        },
        "table": {
            // The tube opens, and five rows drop in.
            var hum = Tone.Voice(), chord = Chord([110, 146.83, 220, 293.66])
            var all = render(3.2) { t in
                var sum = boom(t - 0.17, from: 120, to: 50, 0.35) * 0.8 + hum.next(100) * exp(-t / 0.5) * 0.18 * min(t / 0.01, 1)
                for i in 0..<5 { sum += boom(t - 0.60 - 0.16 * Double(i), from: 240, to: 90, 0.07) * 0.5 }
                let level = soft(0.2, 1.2, t) * (1 - soft(1.6, 3.2, t))
                return sum + chord.next(300 + 1200 * level) * level * 0.45
            }
            for i in 0..<5 {
                let pitch = [440.0, 493.88, 587.33, 659.26, 880][i], first = Int((0.60 + 0.16 * Double(i)) * Tone.rate)
                for k in 0..<Int(0.6 * Tone.rate) where first + k < all.count { let t = Double(k) / Tone.rate; all[first + k] += (Tone.sine(pitch, t) + 0.3 * Tone.sine(pitch * 3, t) * exp(-t / 0.03)) * Tone.pluck(t, down: 0.13) * 0.24 }
            }
            return close(all, size: 1.6, wet: 0.3, loud: 0.8)
        },
    ]

    /// Points: a coin, steps that go up, and a warm end. Longer for a new high score.
    private static func score(_ isHigh: Bool) -> [Float] {
        let steps = isHigh ? [293.66, 369.99, 440, 587.33, 739.99, 880, 1174.66] : [293.66, 440, 587.33, 880], pace = isHigh ? 0.10 : 0.075
        let end = Double(steps.count) * pace, length = isHigh ? 3.4 : 2.0
        var chord = Chord([146.83, 220, 293.66, 369.99, 440])
        var all = render(length) { t in
            var sum = boom(t, from: 150, to: 55, 0.18) * 0.6 + ring(t, 1244, 0.22) * 0.13
            for (i, pitch) in steps.enumerated() {
                let x = t - Double(i) * pace
                if x > 0, x < 1.2 { sum += (Tone.sine(pitch, x) + 0.42 * Tone.sine(pitch * 2, x) * exp(-x / 0.06) + 0.2 * Tone.sine(pitch * 3, x) * exp(-x / 0.025)) * Tone.pluck(x, up: 0.004, down: 0.16) * 0.26 }
            }
            let x = t - end + pace, level = x > 0 ? min(x / 0.03, 1) * exp(-x / (isHigh ? 0.9 : 0.42)) : 0
            return sum + chord.next(500 + 2600 * level) * level * 0.65 + boom(x, from: 130, to: 49, isHigh ? 0.6 : 0.3) * 0.6
        }
        shards(&all, at: end, over: isHigh ? 1.8 : 0.8, count: isHigh ? 90 : 34, loud: 0.05, low: 900, high: 3000, scale: [880, 1174.66, 1479.98, 1760], seed: 31)
        return close(all, size: isHigh ? 2.2 : 1.5, wet: 0.30, loud: 0.85)
    }

    /// In time with the picture: coin 0, bounces 0.73 and 1.46, slot 1.75, tubes from 2.12, hits at 3.6, 4.0 and 4.4, glass 4.8, sun 8.0.
    private static func enter() -> [Float] {
        var air = Tone.Noise(1), airLow = Tone.Filter(), rush = Tone.Noise(2), rushLow = Tone.Filter(), rushTwo = Tone.Filter(), crash = Tone.Noise(3), crashLow = Tone.Filter()
        var hum = Tone.Voice(), humTwo = Tone.Voice(), rise = Tone.Voice(), engine = Tone.Voice(), bass = Tone.Voice(), bassLow = Tone.Filter()
        var stabs = [Chord([73.42, 146.83, 220, 293.66]), Chord([87.31, 174.61, 220, 349.23]), Chord([98, 196, 246.94, 392])]
        var pad = Chord([146.83, 220, 293.66, 329.63]), end = Chord([73.42, 146.83, 220, 293.66, 369.99, 440, 659.26])
        let walk = [73.42, 73.42, 146.83, 73.42, 110, 73.42, 130.81, 146.83]
        let onTimes = [2.12, 2.24, 2.31, 2.45, 2.52]
        var all = render(10.2) { t in
            var sum = 0.0
            if t < 2.2 {
                // It sings while it turns.
                let flip = 0.55 + 0.45 * sin(t * 26), near = soft(0, 1.2, t) * (1 - soft(1.70, 1.76, t))
                sum += (Tone.sine(1180, t) + 0.6 * Tone.sine(1801, t) + 0.35 * Tone.sine(2843, t)) * flip * near * 0.050
                sum += airLow.next(air.next(), 300 + 1300 * near * flip, ring: 0.4) * near * 0.42
                sum += ring(t - 0.73, 1180, 0.30) * 0.20 + ring(t - 1.46, 1320, 0.25) * 0.22
            }
            if t > 1.7, t < 4.2 {
                // Into the slot, and down.
                let x = t - 1.75
                sum += boom(x, from: 190, to: 44, 0.40) * 1.25 + (ring(x, 312, 0.10) + ring(x - 0.012, 527, 0.07)) * 0.45
                sum += ring(x - 0.13, 980, 0.05) * 0.16 + ring(x - 0.21, 870, 0.05) * 0.13 + ring(x - 0.27, 1040, 0.05) * 0.10
            }
            if t > 2.1, t < 5 {
                for on in onTimes { sum += boom(t - on - 0.16, from: 95, to: 52, 0.26) * 0.42 }
                let live = soft(2.1, 2.5, t) * (1 - soft(4.7, 4.85, t))
                sum += (hum.next(60) * 0.5 + humTwo.next(120.6) * 0.35) * live * 0.24
                sum += rise.next(180 + 420 * pow(soft(2.9, 3.6, t), 2)) * soft(2.9, 3.5, t) * (1 - soft(3.56, 3.62, t)) * 0.13
            }
            if t > 3.55, t < 5.2 {
                for i in 0..<3 {
                    let x = t - 3.6 - 0.4 * Double(i)
                    if x > 0 { sum += stabs[i].next(300 + 3200 * exp(-x * 7), ring: 0.3) * exp(-x / 0.20) * min(x / 0.004, 1) * 0.95 + boom(x, from: 170, to: 50, 0.20) * 0.95 }
                }
            }
            if t > 4.78, t < 6.4 {
                let x = t - 4.8
                if x > 0 { sum += crashLow.next(crash.next(), 6200 * exp(-x * 2.6) + 260) * exp(-x / 0.30) * 0.62 + boom(x, from: 140, to: 38, 0.6) * 1.0 }
            }
            if t > 4.8, t < 8.6 {
                let x = t - 4.8, fast = soft(0, 3.2, x), out = 1 - soft(8.0, 8.35, t)
                sum += rushLow.next(rush.next(), 260 + 2900 * fast * fast, ring: 0.45) * (0.10 + 0.42 * fast) * out + rushTwo.next(rush.next(), 140 + 200 * fast, ring: 0.6) * 0.30 * out
                sum += engine.saw(46 + 70 * fast * fast) * 0.06 * out
                let beat = x / 0.16, note = walk[Int(beat) % 8], part = beat - beat.rounded(.down)
                sum += bassLow.next(bass.saw(note), 260 + 1500 * fast * exp(-part * 3), ring: 0.5) * exp(-part * 1.6) * min(part / 0.03, 1) * 0.42 * out
                if Int(beat) % 4 == 0 { sum += boom(part * 0.16, from: 150, to: 50, 0.12) * 0.55 * out }
                sum += pad.next(300 + 2400 * fast * fast, bend: 1 + 0.0 * x) * soft(0.3, 2.6, x) * out * 0.60
            }
            if t > 7.98 {
                let x = t - 8.0
                if x > 0 { sum += boom(x, from: 160, to: 36.7, 1.0) * 1.35 + end.next(700 + 3600 * exp(-x * 1.6), ring: 0.15) * exp(-x / 0.85) * min(x / 0.006, 1) * 1.15 }
            }
            return sum
        }
        shards(&all, at: 4.8, over: 1.3, count: 170, loud: 0.075, low: 700, high: 4200, seed: 7)
        shards(&all, at: 8.02, over: 1.7, count: 120, loud: 0.06, low: 900, high: 3000, scale: [587.33, 739.99, 880, 1174.66, 1318.51, 1479.98], seed: 17)
        return close(all, size: 2.1, wet: 0.26, loud: 0.72)
    }
}

enum ArcadeParts {
    static let sky = """
    constexpr sampler arcadeWrap(filter::linear, address::repeat);
    // What the flight looks like at one moment.
    struct arcadeStage { float T, alt, roll, rock, city, space, sunY, night, dawn, z, x, war, dim, slits; };
    struct arcadeHit { float t; float3 n; int m; float ao; float2 at; };
    #define arcadeK .48
    #define arcadePx (.48 / 1080.)

    // Darker as the evening gets darker: yellow turns to ember, not to green.
    float3 arcadeDusk(float3 c, float k) { return c * k * mix(float3(1.04, .53, 1.10), float3(1), smoothstep(.55, 1., k)); }
    float arcadePath(float z) { return 6. * sin(z * .0245437) + 2.5 * sin(z * .0572686); }
    // The middle of the picture: the middle of a screen, never the gap between two.
    float arcadeMiddle(constant World &u) {
        float many = max(1., round(u.all.z / 1920.));
        return u.all.x + u.all.z * .5 + (fmod(many, 2.) < .5 ? u.all.z / many * .5 : 0.);
    }
    // A screen below the others looks down, from where they end. Alone, or in the top row, it looks ahead.
    bool arcadeIsLow(constant World &u) { return u.frame.y + u.frame.w < u.all.y + u.all.w - .5 * u.frame.w; }
    float arcadeLevel(constant World &u, float horizon) { return arcadeIsLow(u) ? 1. + horizon : horizon; }
    float3 arcadeRay(Corner in, constant World &u, float horizon, float roll) {
        float2 q = float2(u.frame.x + in.at.x * u.frame.z - arcadeMiddle(u), (in.at.y - horizon) * u.frame.w) / 1080. * arcadeK;
        float3 d = normalize(float3(sin(q.x), q.y, cos(q.x)));
        d.xy = turn(roll) * d.xy;
        return d;
    }
    // Where a direction is on this screen, in points.
    float2 arcadeSpot(float3 d, constant World &u, float horizon, float roll) {
        d.xy = turn(-roll) * d.xy;
        float across = length(d.xz);
        return float2(arcadeMiddle(u) - u.frame.x + atan2(d.x, d.z) / arcadeK * 1080., horizon * u.frame.w + d.y / max(across, .02) / arcadeK * 1080.);
    }

    arcadeStage arcadeFlight(float T) {
        arcadeStage s;
        s.T = T;
        float part = fmod(T, 360.) / 72., day = fract(T / 450.);
        int i = int(part);
        float f = fract(part), in = smoothstep(0., .20, f), out = 1 - smoothstep(.80, 1., f);
        s.rock = i == 1 ? in * out : 0;
        s.city = i == 2 ? in * out : 0;
        s.space = i == 3 ? smoothstep(0., .16, f) * (1 - smoothstep(.86, 1., f)) : 0;
        s.night = smoothstep(.24, .36, day) * (1 - smoothstep(.62, .74, day));
        s.dawn = smoothstep(.62, .74, day) * (1 - smoothstep(.93, 1., day));
        s.sunY = mix(mix(.125, -.30, s.night), .10, s.dawn) - .05 * smoothstep(0., .24, day) * (1 - s.night);
        s.sunY = mix(s.sunY, .16, s.space);
        s.alt = 2.3 + .35 * sin(T * .23) + 1.6 * s.rock + 5.5 * s.city + 70. * s.space * s.space;
        s.z = fract(T / 48.) * 768.;
        s.x = arcadePath(s.z);
        s.roll = -(arcadePath(s.z + 14.) - s.x) * .009 + .012 * sin(T * .37);
        s.war = .45 + .55 * max(s.space, s.city);
        s.dim = 1; s.slits = 0;
        return s;
    }
    float3 arcadeMix(float3 sunset, float3 night, float3 dawn, arcadeStage s) { return mix(mix(sunset, night, s.night), dawn, s.dawn); }
    float3 arcadeHaze(float f, arcadeStage s) {
        float3 c = arcadeMix(mix(float3(.30, .07, .34), float3(1., .36, .22), f), mix(float3(.030, .085, .17), float3(.06, .22, .33), f), mix(float3(.24, .30, .46), float3(.92, .50, .32), f), s);
        return mix(c, float3(.03, .012, .06), s.space);
    }
    float3 arcadeSunWay(arcadeStage s) { return normalize(float3(0, max(s.sunY, .02) + .06, 1)); }

    float3 arcadeSky(float3 d, arcadeStage s, texture2d<float> n, bool fine) {
        float y = max(d.y, 0.) , az = atan2(d.x, d.z), f = pow(.5 + .5 * cos(az), 4.);
        float3 low = arcadeHaze(f, s);
        float3 a = arcadeMix(mix(float3(.20, .045, .32), float3(.86, .13, .38), f), mix(float3(.014, .040, .11), float3(.026, .10, .20), f), mix(float3(.17, .26, .42), float3(.80, .42, .44), f), s);
        float3 b = arcadeMix(float3(.17, .035, .33), float3(.008, .016, .062), float3(.10, .19, .40), s);
        float3 c = arcadeMix(float3(.030, .014, .115), float3(.0035, .005, .024), float3(.025, .06, .19), s);
        float3 dark = float3(.006, .005, .020);
        a = mix(a, dark * 1.6, s.space); b = mix(b, dark, s.space); c = mix(c, dark, s.space);
        float3 o = mix(low, a, smoothstep(0., .075, y));
        o = mix(o, b, smoothstep(.05, .20, y));
        o = mix(o, c, smoothstep(.16, .42, y));
        float2 at = float2(az, d.y);
        if (s.space > 0) {
            // Gas between the stars, with dark lanes in it.
            float2 q = at * float2(.42, .75) + float2(s.T * .0007, 0);
            float g = n.sample(arcadeWrap, q).x, h = n.sample(arcadeWrap, q * 2.7 + g * .16).y, e = n.sample(arcadeWrap, q * 1.3 + .37).x;
            float thread_ = 1 - abs(n.sample(arcadeWrap, q * 2.1 + h * .10).x * 2 - 1);
            float gas = smoothstep(.30, .85, g * .62 + h * .30 + .16 * thread_), lane = smoothstep(.32, .64, e);
            o += s.space * mix(float3(.040, .012, .070), float3(.008, .040, .070), e) * (.4 + g);
            o += s.space * gas * lane * mix(float3(.34, .05, .36), float3(.03, .24, .36), smoothstep(.35, .7, e + .3 * sin(az * 1.3))) * .85;
            o += s.space * pow(gas * lane, 4.) * float3(1., .45, .35) * .55;
        }
        float stars = saturate(max(s.night, s.space) + .35 * smoothstep(.12, .4, y) * (1 - s.dawn));
        if (fine && stars > .01) {
            for (int i = 0; i < 2; i++) {
                float size = i == 0 ? .0075 : .021;
                float2 g = at / size, id = floor(g), r = hash22(id + float(i) * 57.);
                float big = pow(hash2(id + 11.), 6.);
                float2 e = (fract(g) - .15 - .7 * r) * size;
                float w = arcadePx * (.7 + 1.1 * big), l = exp(-dot(e, e) / (w * w));
                l *= step(.45, hash2(id + 31.)) * (.12 + 1.5 * big) * (.8 + .2 * sin(s.T * (1. + r.x * 2.) + r.y * 40.));
                o += stars * l * mix(float3(1., .72, .55), float3(.62, .82, 1.), r.x) * max(smoothstep(.02, .16, abs(d.y)), s.space);
            }
        }
        // The sun, in slices that sink. At night a cold planet stands there.
        float R = mix(.150, .115, s.space) * s.dim;
        float2 v = float2(az, d.y - s.sunY) / R;
        float r = length(v), px = arcadePx / R;
        float3 crown = arcadeMix(float3(1.06, .74, .22), float3(1.0, .8, .5), float3(1.08, .80, .42), s), foot = arcadeMix(float3(1.10, .06, .34), float3(1., .2, .4), float3(1.08, .30, .26), s);
        float3 glow = mix(foot, crown, .45) * (exp(-max(r - 1., 0.) * 2.1) * .17 + exp(-max(r - 1., 0.) * 9.) * .16);
        o += glow * mix(1., .35, s.space) * (1 - s.night * (1 - s.space));
        if (r < 1.02 && s.sunY > -.29) {
            float from = .12 + s.slits, down = -v.y, u1 = (down + from) / (1. + from);
            float g = pow(max(u1, 0.), .8) * 7.5 - s.T * .035, gap = mix(.04, .62, saturate(u1));
            float slope = max(6. * pow(max(u1, .02), -.2) / 1.12 * px, 1e-4), w = abs(fract(g) - .5);
            float slit = u1 > 0 ? smoothstep(gap * .5 + slope, gap * .5 - slope, w) * smoothstep(0., .06, u1) : 0;
            float3 disc = mix(crown, foot, smoothstep(-.85, .75, down)) * (1.10 - .30 * r * r);
            // Fire that moves a little inside it.
            disc *= .90 + .22 * n.sample(arcadeWrap, v * .11 + float2(0, s.T * .0011)).y;
            float in = smoothstep(1. + px, 1. - px, r);
            o = mix(o, mix(disc, o + foot * .10, slit), in * (1 - .55 * (1 - smoothstep(0., .035, y)) * (1 - s.space)));
        }
        if (s.space > 0) {
            // A planet with a ring, to the left.
            float2 p = float2(az + 1.08, d.y - .19) / .135;
            float2 q = turn(.42) * p;
            float pr = length(p), ring = length(q * float2(1., 4.6));
            float3 sun = normalize(float3(.86, .16, .32));
            if (pr < 1.02) {
                float3 m = float3(p, sqrt(max(1 - pr * pr, 0.)));
                float lit = saturate(dot(m, sun)), band = n.sample(arcadeWrap, float2(q.x * .05, q.y * .9 + q.x * q.x * .08)).x;
                float3 k = mix(float3(.10, .46, .56), float3(.92, .36, .48), smoothstep(.3, .7, band)) * (.55 + .7 * n.sample(arcadeWrap, q * float2(.10, 1.3)).y);
                float shade = smoothstep(.03, .10, abs(q.y + .20 - .02 * q.x * q.x));
                o = mix(o, k * (lit * 1.05 * mix(.35, 1., shade) + .006) + float3(.25, .55, .9) * pow(1 - m.z, 4.) * (lit + .03), s.space * smoothstep(1. + px, 1. - px, pr));
            }
            if (ring > 1.3 && ring < 2.35 && (pr > 1. || q.y < 0)) {
                float g = n.sample(arcadeWrap, float2(ring * .55, .3)).y, e = smoothstep(1.3, 1.36, ring) * smoothstep(2.35, 2.28, ring) * smoothstep(.02, .06, abs(ring - 1.93));
                float shade = smoothstep(.9, 1.05, length(float2(q.y * 1.4 + .15, q.x > 0 ? 2. : 1.)) );
                o += s.space * e * (.10 + .75 * g * g) * float3(.95, .62, .60) * mix(.25, 1., saturate(shade)) * .55;
            }
        }
        // Long thin clouds, lit from below.
        if (s.space < 1 && y < .4) {
            float2 q = float2(az * .16 + s.T * .00022, y * 1.25);
            float g = n.sample(arcadeWrap, q).x * .62 + n.sample(arcadeWrap, q * float2(2.6, 3.4) + .31).y * .38;
            float cloud = smoothstep(.50, .74, g) * smoothstep(.012, .06, y) * smoothstep(.40, .20, y) * (1 - s.space);
            float edge = saturate((g - n.sample(arcadeWrap, q - float2(0, .010)).x * .62 - .19) * 5.);
            float3 k = mix(a * .42 + b * .3, mix(low, crown, .25 * f) * (.95 + .5 * f), edge * (.35 + .65 * f));
            o = mix(o, k, cloud * mix(.62, .40, smoothstep(1.3, .8, r)));
        }
        return o;
    }

    // A line of width w that stays quiet when it is thinner than a pixel.
    float arcadeLine(float d, float w, float px) { return saturate(w / max(px, 1e-5)) * smoothstep(max(px, w) * .5 + px * .5, max(px, w) * .5 - px * .5, d); }

    float arcadeSwell(int2 v, float T, texture2d<float> n) {
        float4 m = n.read(uint2(v & 255));
        return .5 * sin(m.x * 26. + T * .9) + .5 * sin(m.y * 34. - T * 1.35);
    }
    // The height of the net of triangles, and how it leans.
    float3 arcadeFacet(float2 p, float T, texture2d<float> n) {
        int2 c = int2(floor(p)); float2 f = p - floor(p);
        float b = arcadeSwell(c + int2(1, 0), T, n), d = arcadeSwell(c + int2(0, 1), T, n);
        if (f.x + f.y < 1) { float a = arcadeSwell(c, T, n); return float3(a + f.x * (b - a) + f.y * (d - a), b - a, d - a); }
        float e = arcadeSwell(c + 1, T, n);
        return float3(e + (1 - f.x) * (d - e) + (1 - f.y) * (b - e), e - d, e - b);
    }

    // Mountains: exact triangles, cell after cell.
    bool arcadeRock(float3 o, float3 d, float amp, texture2d<float> n, int most, thread float &t, thread float3 &normal, thread float2 &in, thread float &high) {
        float2 p = o.xz / 3., g = d.xz / 3.;
        int2 c = int2(floor(p)), go = int2(g.x < 0 ? -1 : 1, g.y < 0 ? -1 : 1);
        float2 inv = 1 / max(abs(g), 1e-5), side = float2(g.x > 0 ? c.x + 1 - p.x : p.x - c.x, g.y > 0 ? c.y + 1 - p.y : p.y - c.y) * inv;
        float ta = 0, top = 34. * amp;
        for (int i = 0; i < most; i++) {
            float tb = min(side.x, side.y), ya = o.y + d.y * ta, yb = o.y + d.y * tb, low = min(ya, yb);
            if (d.y > 0 && ya > top) return false;
            if (low < top) {
                float h00 = n.read(uint2(c & 255)).z, h10 = n.read(uint2((c + int2(1, 0)) & 255)).z, h01 = n.read(uint2((c + int2(0, 1)) & 255)).z, h11 = n.read(uint2((c + 1) & 255)).z;
                float4 h = float4(h00, h10, h01, h11) * 34. * amp - 1.2;
                if (low < max(max(h.x, h.y), max(h.z, h.w))) {
                    float2 f = p - float2(c);
                    for (int k = 0; k < 2; k++) {
                        float2 s = k == 0 ? float2(h.y - h.x, h.z - h.x) : float2(h.w - h.z, h.w - h.y);
                        float a = k == 0 ? h.x : h.y + h.z - h.w;
                        float hit = (a + dot(s, f) - o.y) / (d.y - dot(s, g));
                        float2 at = f + g * hit;
                        bool lower = at.x + at.y < 1;
                        if (hit >= ta - 1e-3 && hit <= tb + 1e-3 && hit > 0 && lower == (k == 0)) {
                            t = hit; normal = normalize(float3(-s.x / 3., 1, -s.y / 3.)); in = at; high = o.y + d.y * hit;
                            return true;
                        }
                    }
                }
            }
            ta = tb;
            if (side.x < side.y) { side.x += inv.x; c.x += go.x; } else { side.y += inv.y; c.y += go.y; }
        }
        return false;
    }
    float3 arcadeRockColor(float3 p, float3 normal, float2 in, float t, float3 d, arcadeStage s, texture2d<float> n) {
        float f = pow(saturate(.5 + .5 * d.z / max(length(d.xz), .01)), 4.);
        float3 low = arcadeHaze(f, s), sun = arcadeSunWay(s);
        float lit = saturate(dot(normal, sun)), up = normal.y * .5 + .5, px = t * arcadePx;
        float layer = n.sample(arcadeWrap, float2(p.y * .021, .13)).y;
        // Layers of the stone, and grains close by.
        float near = saturate(1.6 - px * 14.), grain = n.sample(arcadeWrap, float2(p.x + p.z, p.y * 3.1) * .071).y - .5, strata = n.sample(arcadeWrap, float2(p.y * .11 + grain * .02, .41)).y - .5;
        float3 stone = (1 + (grain * 1.1 + strata * 1.3) * near) * mix(float3(.105, .055, .22), float3(.30, .095, .24), layer) * (.8 + .4 * hash2(floor(p.xz / 3.)));
        float3 o = stone * (mix(low, float3(.3, .2, .7), .4) * (.25 + .75 * up) + arcadeMix(float3(2.1, .75, .45), float3(.12, .32, .45), float3(1.8, 1.2, .8), s) * lit * 1.4);
        // A dark, wet shine.
        o += low * pow(1 - saturate(-dot(d, normal)), 4.) * .22;
        float e = min(min(in.x, in.y), abs(1 - in.x - in.y) * .707) * 3.;
        float line = arcadeLine(e, .05, px * 1.4);
        float climb = pow(.5 + .5 * sin(p.y * .55 - s.T * 1.1 + p.z * .02), 12.);
        o += line * mix(float3(.95, .10, .48), float3(.08, .66, .95), smoothstep(2., 16., p.y)) * (.34 + 1.5 * climb) * exp(-t * .012);
        return mix(low, o, exp(-t * t * .00011 - t * .003));
    }

    float arcadeTall(int2 c, arcadeStage s, texture2d<float> n, thread float &r) {
        r = hash2(float2(c & 127) + 3.);
        float h = n.read(uint2(c & 127) * 2).w;
        float mine = smoothstep(r * .6, r * .6 + .4, s.city);
        return h * 46. * mine - .3;
    }
    // A city of blocks on the water.
    bool arcadeCity(float3 o, float3 d, arcadeStage s, texture2d<float> n, int most, thread float &t, thread float3 &normal, thread float4 &id) {
        float2 p = o.xz / 6., g = d.xz / 6.;
        int2 c = int2(floor(p)), go = int2(g.x < 0 ? -1 : 1, g.y < 0 ? -1 : 1);
        float2 inv = 1 / max(abs(g), 1e-5), side = float2(g.x > 0 ? c.x + 1 - p.x : p.x - c.x, g.y > 0 ? c.y + 1 - p.y : p.y - c.y) * inv;
        float ta = 0;
        float3 iv = 1 / select(d, float3(1e-5), abs(d) < 1e-5);
        for (int i = 0; i < most; i++) {
            float tb = min(side.x, side.y), low = min(o.y + d.y * ta, o.y + d.y * tb), r;
            if (d.y > 0 && low > 50.) return false;
            float h = arcadeTall(c, s, n, r);
            if (h > .2 && low < h * 1.25 + 1) {
                float best = 1e6;
                for (int k = 0; k < 3; k++) {
                    // Foot, tower and mast.
                    float wide = k == 0 ? 2.35 : k == 1 ? 1.4 + .5 * r : .16, up = k == 0 ? h * (.30 + .35 * fract(r * 7.)) : k == 1 ? h : h * 1.22;
                    float3 mid = float3((float(c.x) + .5) * 6., 0, (float(c.y) + .5) * 6.), a = (mid + float3(-wide, -1, -wide) - o) * iv, b = (mid + float3(wide, up, wide) - o) * iv;
                    float3 lo = min(a, b), hi = max(a, b);
                    float tn = max(lo.x, max(lo.y, lo.z)), tf = min(hi.x, min(hi.y, hi.z));
                    if (tn < tf && tn > 0 && tn < best) {
                        best = tn;
                        normal = tn == lo.x ? float3(-go.x, 0, 0) : tn == lo.y ? float3(0, d.y > 0 ? -1 : 1, 0) : float3(0, 0, -go.y);
                        id = float4(r, up, float(k), wide);
                    }
                }
                if (best < 1e5) { t = best; return true; }
            }
            ta = tb;
            if (side.x < side.y) { side.x += inv.x; c.x += go.x; } else { side.y += inv.y; c.y += go.y; }
        }
        return false;
    }
    float3 arcadeCityColor(float3 p, float3 normal, float4 id, float t, float3 d, arcadeStage s, texture2d<float> n) {
        float f = pow(saturate(.5 + .5 * d.z / max(length(d.xz), .01)), 4.), px = t * arcadePx;
        float3 low = arcadeHaze(f, s), sun = arcadeSunWay(s);
        float r = id.x, r2 = fract(r * 17.3);
        float3 tint = r2 < .34 ? float3(1., .30, .62) : r2 < .62 ? float3(.16, .80, 1.) : r2 < .86 ? float3(1., .62, .22) : float3(.60, .42, 1.);
        float3 o = float3(.030, .026, .060) * (.6 + .8 * r) + low * (.05 + .10 * saturate(normal.y)) + low * saturate(dot(normal, sun)) * .28;
        float3 b = reflect(d, normal);
        o += arcadeHaze(pow(saturate(.5 + .5 * b.z), 4.), s) * (.05 + .5 * pow(1 - saturate(-dot(d, normal)), 5.));
        if (id.z < 1.5 && abs(normal.y) < .5) {
            float2 g = float2(abs(normal.x) > .5 ? p.z : p.x, p.y);
            float2 cell = float2(.52, .74), q = g / cell, w = floor(q), e = abs(fract(q) - .5) * cell;
            float fog = saturate(1.4 - px * 4.5);
            float2 soft = px * .8 + float2(.01);
            float pane = smoothstep(cell.x * .36 + soft.x, cell.x * .36 - soft.x, e.x) * smoothstep(cell.y * .30 + soft.y, cell.y * .30 - soft.y, e.y);
            float k = hash2(w + floor(r * 911.)), floors = hash2(float2(w.y, floor(r * 517.)));
            float on = step(.70 - .28 * step(.82, floors), k) * (.35 + .9 * fract(k * 31.));
            // Some change now and then.
            on *= .75 + .25 * sin(s.T * .2 + k * 90.);
            float3 warm = mix(tint, float3(1., .72, .42), step(.45, fract(k * 7.)) * .7);
            float blind = .55 + .45 * smoothstep(-.35, .4, fract(q.y) - .5 + .5 * fract(k * 13.)) + .25 * step(.5, fract(q.x * 2. + k));
            o += warm * mix(.105, on * pane * blind, fog) * .95;
            // The top floor and the foot are lit.
            float rim = arcadeLine(id.y - p.y - .10, .09, px), foot = exp(-max(p.y, 0.) * 1.3);
            o += tint * (rim * 1.7 + foot * .30);
            // Signs, one for some houses: a field of big pixels that runs.
            if (r > .60 && id.z > .5) {
                float2 m = float2(g.x - floor(g.x / 6.) * 6. - 3., p.y - id.y * .72);
                if (abs(m.x) < 1.05 && abs(m.y) < 2.8) {
                    float2 dot = floor((m + float2(0, s.T * .7)) / .35), e2 = abs(fract((m + float2(0, s.T * .7)) / .35) - .5);
                    float lamp = step(.52, hash2(float2(abs(dot.x + .5), fmod(dot.y, 16.)) + floor(r * 99.)));
                    o = mix(o, tint * (.10 + 1.5 * lamp * mix(.7, smoothstep(.48, .34, max(e2.x, e2.y)), saturate(1.5 - px * 5.))), .92);
                }
            }
        } else if (id.z > 1.5) o += float3(1., .16, .2) * smoothstep(id.y * .93, id.y, p.y) * (.5 + 1.5 * step(.6, fract(s.T * .4 + r)));
        else { float2 m = abs(fract(p.xz / 6.) - .5) * 6.; o += tint * arcadeLine(id.w - max(m.x, m.y) - .05, .10, px * 2.) * .8; }
        return mix(low, o, exp(-t * t * .00006 - t * .0022));
    }
    """
    static let ships = """
    // The models lie one after another in one block of voxels: size, and where it begins.
    int4 arcadeModel(int i) { return i == 0 ? int4(128, 64, 192, 0) : i == 1 ? int4(64, 24, 64, 192) : i == 2 ? int4(64, 24, 64, 256) : i == 3 ? int4(48, 56, 48, 320) : int4(12, 8, 12, 368); }
    // Wings and tails move by whole voxels: `an` is how far the wings beat, how far the body bends, and when.
    uint arcadeCell(texture3d<uint> v, int3 c, int4 m, float4 an) {
        if (any(c < 0) || any(c >= m.xyz)) return 0;
        int y = c.y;
        if (an.x != 0) { float w = abs(float(c.x) + .5 - m.x * .5) / (m.x * .5); y -= int(round(an.x * w * w)); }
        if (an.y != 0) { float w = 1 - float(c.z) / m.z; y -= int(round(an.y * sin(float(c.z) * .0275 + an.z) * (.15 + w * w))); }
        if (y < 0 || y >= m.y) return 0;
        return v.read(uint3(c.x, y, c.z + m.w)).r;
    }
    bool arcadeCast(texture3d<uint> v, float3 o, float3 d, int4 m, float4 an, int most, thread arcadeHit &h) {
        d = select(d, float3(1e-5), abs(d) < 1e-5);
        float3 inv = 1 / d, a = -o * inv, b = (float3(m.xyz) - o) * inv, lo = min(a, b), hi = max(a, b);
        float t = max(max(lo.x, max(lo.y, lo.z)), 0.), end = min(hi.x, min(hi.y, hi.z));
        if (t >= end) return false;
        int3 go = int3(sign(d)), c = clamp(int3(floor(o + d * (t + 1e-3))), int3(0), m.xyz - 1);
        float3 side = (float3(c) + max(float3(go), 0.) - o) * inv, add = abs(inv);
        int axis = t == lo.x ? 0 : t == lo.y ? 1 : 2;
        for (int i = 0; i < most; i++) {
            uint k = arcadeCell(v, c, m, an);
            if (k > 0) {
                int3 n = int3(0); n[axis] = -go[axis];
                int3 e = int3(0), f = int3(0); e[(axis + 1) % 3] = 1; f[(axis + 2) % 3] = 1;
                float3 p = o + d * t; float2 uv = saturate(float2(p[(axis + 1) % 3] - c[(axis + 1) % 3], p[(axis + 2) % 3] - c[(axis + 2) % 3]));
                int3 q = c + n;
                float l = arcadeCell(v, q - e, m, an) > 0, r = arcadeCell(v, q + e, m, an) > 0, w = arcadeCell(v, q - f, m, an) > 0, x = arcadeCell(v, q + f, m, an) > 0;
                float dark = max(max(l * (1 - uv.x), r * uv.x), max(w * (1 - uv.y), x * uv.y));
                h.t = t; h.n = float3(n); h.m = int(k); h.ao = 1 - .62 * dark * dark; h.at = uv;
                return true;
            }
            if (side.x < side.y && side.x < side.z) { t = side.x; side.x += add.x; c.x += go.x; axis = 0; }
            else if (side.y < side.z) { t = side.y; side.y += add.y; c.y += go.y; axis = 1; }
            else { t = side.z; side.z += add.z; c.z += go.z; axis = 2; }
            if (t >= end) return false;
        }
        return false;
    }
    // Lit by the sun, the sky, and a soft lamp beside the camera. `size`: pixels in a voxel.
    float3 arcadeSkin(arcadeHit h, float3 n, float3 d, float3 tint, float size, float power, arcadeStage s) {
        float3 base = float3(.05), own = float3(0);
        switch (h.m) {
        case 1: base = float3(.085, .090, .155); break;
        case 2: base = float3(.62, .66, .78); break;
        case 3: base = float3(.55, .06, .26); break;
        case 4: own = float3(.10, .95, 1.25); break;
        case 5: own = mix(float3(1.7, .55, .12), float3(1.6, 1.3, .9), power); break;
        case 6: base = float3(.02, .05, .09); own = float3(.02, .10, .16); break;
        case 7: base = float3(.30, .25, .48); break;
        case 8: own = float3(1.35, .16, .62); break;
        case 9: own = float3(1.35, 1.25, 1.1); break;
        case 10: base = tint * .55; own = tint * .10; break;
        case 11: own = tint * 1.25; break;
        case 12: base = float3(.20, .16, .40); break;
        default: base = float3(.30, .24, .46); break;
        }
        float3 sun = arcadeSunWay(s), low = arcadeHaze(.8, s);
        float3 lamp = normalize(float3(-.55, .75, -.55));
        float edge = min(min(h.at.x, 1 - h.at.x), min(h.at.y, 1 - h.at.y));
        float cut = size > 3 ? smoothstep(0., max(1.2 / size, .06), edge) : 1.;
        float3 light = low * .55 * (.55 + .45 * n.y) + float3(.10, .09, .20) + s.space * (float3(.16, .10, .30) + float3(.45, .16, .50) * saturate(n.y * .7 - n.z * .2)) + arcadeMix(float3(2.2, 1.0, .6), float3(.3, .6, .8), float3(2., 1.5, 1.1), s) * saturate(dot(n, sun)) * .9 + float3(.62, .70, 1.) * saturate(dot(n, lamp)) * .85;
        float3 r = reflect(d, n);
        float shine = pow(1 - saturate(-dot(d, n)), 5.);
        float3 o = base * light * h.ao * mix(.62, 1., cut) + arcadeHaze(saturate(.5 + .5 * r.z), s) * saturate(.4 + r.y) * (.04 + .55 * shine) * h.ao;
        o += base * (1 - cut) * .25 * saturate(n.y + .4);
        return o + own * mix(.75, 1., cut) * (h.m == 6 ? 1. + 4. * shine : 1.);
    }
    // One model in the air. `way` is where it flies to, `lean` how it banks.
    bool arcadeCraft(texture3d<uint> v, float3 d, float3 at, float3 way, float lean, float scale, int which, float4 an, float3 tint, float power, arcadeStage s, thread float &best, thread float3 &color) {
        int4 m = arcadeModel(which);
        float R = length(float3(m.xyz)) * .5 * scale, b = dot(at, d), off = dot(at, at) - b * b;
        if (b < 0 || off > R * R || b - R > best) return false;
        float3 f = normalize(way), r = normalize(cross(float3(0, 1, 0), f)), up = cross(f, r);
        float cl = cos(lean), sl = sin(lean);
        float3 rr = r * cl + up * sl; up = up * cl - r * sl; r = rr;
        float3 o = -at / scale, lo = float3(dot(o, r), dot(o, up), dot(o, f)) + float3(m.xyz) * .5, ld = float3(dot(d, r), dot(d, up), dot(d, f)) / scale;
        arcadeHit h;
        if (!arcadeCast(v, lo, ld, m, an, 330, h) || h.t > best) return false;
        float3 n = normalize(r * h.n.x + up * h.n.y + f * h.n.z);
        best = h.t;
        color = arcadeSkin(h, n, d, tint, scale / max(h.t * arcadePx, 1e-4), power, s);
        return true;
    }
    // Light along a piece of a line in the air, seen from the eye.
    float arcadeBeam(float3 d, float3 a, float3 b, float w) {
        float3 e = b - a; float el = dot(e, e), de = dot(d, e), da = dot(d, a), ea = dot(e, a), k = el - de * de;
        float s = k > 1e-5 ? saturate((de * da - ea) / k) : 0; float3 p = a + e * s; float t = max(dot(p, d), 0.);
        float away = length(p - d * t), px = t * arcadePx;
        w = max(w, px * .7);
        return exp(-away * away / (w * w)) * step(.1, t);
    }

    // A shot: a white heart, colored light around it, thin at both ends.
    float3 arcadeShot(float3 d, float3 a, float3 b, float3 tint) {
        float3 e = b - a, m = (a + b) * .5; float half_ = length(e) * .5;
        float along = dot(m, d) > 0 ? saturate(1 - length(cross(normalize(m), d)) * length(m) / (half_ + .3)) : 0;
        float thin = pow(along, .6);
        return (tint * (arcadeBeam(d, a, b, .13) * .55 + arcadeBeam(d, a, b, .5) * .10) + float3(1.6) * arcadeBeam(d, a, b, .035)) * thin;
    }

    // Our own ship and its two friends. In front of the camera.
    float3 arcadeLead(float T, int i) {
        if (i > 0) T -= i == 1 ? .55 : .85;
        float3 p = float3(3.1 * sin(T * .31) + 1.1 * sin(T * .83), -.75 + .55 * sin(T * .47), 12.5 + 1.8 * sin(T * .21));
        return i == 0 ? p : p + (i == 1 ? float3(-4.6, 1.0 + .3 * sin(T * .7), 3.5) : float3(5.0, 1.7 + .3 * sin(T * .9), 6.));
    }
    // The fourth ship, low over the water: only a screen that looks down sees it. `mid`: the middle of that screen.
    float3 arcadeBelow(float3 c, float3 d, float mid, arcadeStage s, texture3d<uint> v, float depth) {
        float T = s.T, a = mid + .055 * sin(T * .43) + .025 * sin(T * 1.1), side = .055 * .43 * cos(T * .43) + .0275 * cos(T * 1.1);
        float3 at = float3(sin(a), -.415 + .022 * sin(T * .7), cos(a)) * 4.3, way = normalize(float3(side * 6., .02 * cos(T * .7), 1));
        float best = depth, water = -s.alt; float3 hit = float3(0);
        if (s.space < .5 && s.city < .5 && d.y < 0) {
            // Two lines of foam behind it, and its fire on the water.
            float3 p = d * (max(water, -2.6) / d.y) ; float2 w = p.xz - at.xz; float back = max(-w.y, 0.);
            float foam = exp(-pow((abs(w.x) - .16 - back * .22) / (.035 + back * .05), 2.)) * smoothstep(0., .4, back) * exp(-back * .7);
            c += foam * (.35 + .65 * noise2(float2(p.x * 9., (p.z + s.z) * 5.))) * arcadeHaze(.8, s) * .55;
            c += float3(1., .42, .12) * exp(-dot(w + float2(0, .7), w + float2(0, .7)) * 1.6) * .16;
            c *= 1 - .45 * exp(-dot(w * float2(1.3, 1.6), w * float2(1.3, 1.6)) * 2.2);
        }
        if (arcadeCraft(v, d, at, way, side * -10., .0235, 1, float4(0), float3(1., .52, .12), .5 + .5 * sin(T * 29.), s, best, hit)) c = hit;
        float lean = side * -10.; float3 flat_ = normalize(cross(float3(0, 1, 0), way)), wing = flat_ * cos(lean) + cross(way, flat_) * sin(lean), tail = at - way * .76 - cross(way, wing) * .045;
        for (int k = -1; k < 2; k += 2) { float3 e = tail + wing * (k * .258); c += float3(1.5, .52, .16) * (arcadeBeam(d, e, e - way * .30, .040) * .7 + arcadeBeam(d, e, e - way * .08, .16) * .16); }
        return c;
    }
    struct arcadeFoe { float3 at, way; float lean, f, show; int which; float3 tint; };
    arcadeFoe arcadeFoeAt(int i, float T, float war) {
        float P = 11. + i * 2.7, q = T / P + hash1(i + 3.), c = floor(q), f = fract(q), h = hash1(c * 7.1 + i * 3.7), h2 = hash1(c * 3.3 + i * 9.1);
        float side = h > .5 ? 1. : -1.;
        float a = side * mix(-2.7, 2.7, f) - .5, far = mix(20., 46., h2) + 8. * sin(f * 6.3), y = mix(1.5, 9., hash1(c + i * 1.7)) + 2.6 * sin(f * 9. + h * 6.);
        arcadeFoe o;
        float a2 = a + side * .03, y2 = mix(1.5, 9., hash1(c + i * 1.7)) + 2.6 * sin((f + .0055) * 9. + h * 6.);
        o.at = float3(sin(a) * far, y, cos(a) * far);
        o.way = float3(sin(a2) * far, y2, cos(a2) * far) - o.at;
        o.lean = -side * (.35 + .3 * sin(f * 9.));
        o.f = f; o.which = i % 3 == 2 ? 3 : i % 3 == 1 ? 1 : 2;
        o.show = step(h2 * .9 + .1, war) * step(f, .82);
        o.tint = i % 3 == 0 ? float3(1., .32, .20) : i % 3 == 1 ? float3(1., .55, .12) : float3(.62, .35, 1.);
        return o;
    }
    // The giant: in the stars, and over the sea after them.
    bool arcadeGiant(float T, thread float3 &at, thread float3 &way) {
        float t = fmod(T, 360.);
        float f = t > 226 && t < 282 ? (t - 226) / 56. : t > 298 && t < 354 ? (t - 298) / 56. : -1;
        if (f < 0) return false;
        float side = t < 290 ? 1. : -1., a = side * mix(-2.9, 2.9, f) - .4, far = 78. - 20. * sin(f * 3.14);
        at = float3(sin(a) * far, far * .125 + 2. * sin(f * 11.), cos(a) * far);
        way = float3(cos(a) * side, .10 * cos(f * 11.), -sin(a) * side);
        return true;
    }
    bool arcadeGiantCast(texture3d<uint> v, float3 from, float3 d, arcadeStage s, float grow, thread float &best, thread float3 &color) {
        float3 at, way;
        if (!arcadeGiant(s.T, at, way)) return false;
        float T = s.T;
        return arcadeCraft(v, d, at - from, way, .10 * sin(T * .3), .31 * grow, 0, float4(11. * sin(T * .8), 6.5, T * .95, 0), float3(1., .42, .16), .5 + .5 * sin(T * .7), s, best, color);
    }

    float3 arcadeFar(float3 o, float3 d, arcadeStage s, texture2d<float> n) {
        float3 c = arcadeSky(d, s, n, false);
        float t, high; float3 normal; float2 in; float4 id;
        if (s.rock > .01 && arcadeRock(o, d, s.rock, n, 18, t, normal, in, high)) c = arcadeRockColor(o + d * t, normal, in, t, d, s, n);
        if (s.city > .01 && arcadeCity(o, d, s, n, 16, t, normal, id)) c = arcadeCityColor(o + d * t, normal, id, t, d, s, n);
        return c;
    }
    float3 arcadeSea(float3 o, float3 d, float t, arcadeStage s, texture2d<float> n, texture3d<uint> v, float lines) {
        float fade = exp(-t * .020), amp = .20 * fade;
        float3 p = o + d * t, w = float3(0);
        for (int i = 0; i < 2; i++) { w = arcadeFacet(p.xz / 1.5, s.T, n); t = max(t + (w.x * amp - p.y) / min(d.y, -.03) * .8, .05); p = o + d * t; }
        w = arcadeFacet(p.xz / 1.5, s.T, n);
        float3 normal = normalize(float3(-w.y * amp / 1.5, 1, -w.z * amp / 1.5));
        // Small ripples, and farther out what is left of all of them.
        float2 rip = n.sample(arcadeWrap, p.xz * .0208333 + s.T * .0016).xy + n.sample(arcadeWrap, p.zx * .0416667 - s.T * .0023).yx - 1.;
        normal = normalize(normal + float3(rip.x * .05, 0, rip.y * .07) * (.10 + .8 * (1 - fade)));
        float3 r = reflect(d, normal);
        r.y = abs(r.y) + .004;
        r = normalize(r);
        float see = pow(1 - saturate(-dot(d, normal)), 5.), f = pow(saturate(.5 + .5 * d.z / max(length(d.xz), .01)), 4.);
        float3 mirror = arcadeFar(p + float3(0, .05, 0), r, s, n), low = arcadeHaze(f, s);
        float best = 1e6; float3 g;
        if (arcadeGiantCast(v, float3(0, p.y - o.y, 0) + float3(p.x - o.x, 0, p.z - o.z), r, s, 1., best, g)) mirror = mix(low, g, .8);
        float3 deep = arcadeMix(float3(.030, .010, .075), float3(.004, .016, .038), float3(.020, .055, .095), s) + low * .05 * saturate(w.x * .5 + .4);
        float3 c = mix(deep, min(mirror, 1.6) * mix(float3(1., .55, .85), float3(1), smoothstep(.05, .5, see)), .16 + .15 * smoothstep(-.20, -.45, d.y) + .80 * see * (1 - .15 * smoothstep(-.20, -.45, d.y)));
        // The net, in light. It pulses away from us.
        float2 e = p.xz / 1.5; e = abs(fract(e - .5) - .5) * 1.5;
        float2 q = fract(p.xz / 1.5);
        float px = t * arcadePx, run = pow(.5 + .5 * sin(p.z * .10 - s.T * 2.2 + p.x * .02), 24.);
        float net = max(arcadeLine(e.x, .022, px * 1.2), max(arcadeLine(e.y, .022, px / max(-d.y, .02)), .45 * arcadeLine(abs(1 - q.x - q.y) * 1.05, .018, px / max(-d.y * 1.6, .03))));
        float3 neon = mix(float3(.06, .62, .92), arcadeMix(float3(1., .16, .55), float3(.32, .25, 1.), float3(1., .45, .45), s), smoothstep(8., 70., t));
        c += net * neon * lines * (.20 + .28 * saturate(w.x + .2) + 1.1 * run) * exp(-t * .012);
        return mix(low, c, exp(-t * .0042));
    }
    // All of it, without the ships.
    float3 arcadeLand(float3 d, arcadeStage s, texture2d<float> n, texture3d<uint> v, float lines, thread float &depth) {
        float3 o = float3(s.x, s.alt, s.z), c;
        depth = 1e6;
        float t = d.y < -.0004 ? -o.y / d.y : 1e6, hit, high; float3 normal; float2 in; float4 id;
        if (s.rock > .01 && arcadeRock(o, d, s.rock, n, 62, hit, normal, in, high) && hit < t) { depth = hit; return arcadeRockColor(o + d * hit, normal, in, hit, d, s, n); }
        if (s.city > .01 && arcadeCity(o, d, s, n, 46, hit, normal, id) && hit < t) { depth = hit; return arcadeCityColor(o + d * hit, normal, id, hit, d, s, n); }
        if (t < 3000. && s.space < .995) {
            c = arcadeSea(o, d, t, s, n, v, lines);
            depth = t;
            if (s.space > 0) c = mix(c, arcadeSky(d, s, n, true), smoothstep(.1, .9, s.space));
            // Far off, the edge of the sea is soft.
            return mix(c, arcadeSky(float3(d.x, .001, d.z), s, n, false), smoothstep(700., 3000., t) * (1 - s.space));
        }
        return arcadeSky(d, s, n, true);
    }
    float3 arcadeShips(float3 c, float3 d, arcadeStage s, texture3d<uint> v, float depth, int foes) {
        float best = depth, T = s.T; float3 hit = float3(0);
        float2 f = normalize(d.xz); float3 low = arcadeHaze(pow(saturate(.5 + .5 * f.y), 4.), s);
        if (arcadeGiantCast(v, float3(0), d, s, 1., best, hit)) c = mix(low * .8, hit, exp(-best * .0065));
        for (int i = 0; i < 3; i++) {
            float3 a = arcadeLead(T, i), b = arcadeLead(T + .1, i);
            float side = (b.x - a.x) * 10.;
            if (arcadeCraft(v, d, a, float3(side * .10, (b.y - a.y) * 1.2, 1), side * .22, i == 0 ? .046 : .037, 1, float4(0), i == 0 ? float3(.1, .8, 1.) : float3(1., .24, .55), .5 + .5 * sin(T * 31. + i * 2.), s, best, hit)) c = hit;
            float3 tail = a - float3(side * .10, 0, 1) * (i == 0 ? 1.3 : 1.05);
            if (tail.z < best) for (int k = -1; k < 2; k += 2) {
                float3 e = tail + float3(k * (i == 0 ? .50 : .41) * cos(side * .22), k * .45 * sin(side * .22) - .08, 0);
                c += float3(1.5, .52, .16) * (arcadeBeam(d, e, e - float3(0, 0, .45 + .1 * sin(T * 43.)), .075) * .55 + arcadeBeam(d, e, e - float3(0, 0, .1), .30) * .16);
            }
        }
        for (int i = 0; i < foes; i++) {
            arcadeFoe o = arcadeFoeAt(i, T, s.war);
            float beat = sin(T * (5. + i));
            if (o.show > 0) {
                if (arcadeCraft(v, d, o.at, o.way, o.lean, .055, o.which, o.which == 2 ? float4(6.4 * beat, 0, 0, 0) : o.which == 3 ? float4(0, 2.4, -T * 3., 0) : float4(0), o.tint, .5, s, best, hit)) c = mix(low, hit, exp(-best * .010));
                // Now and then it shoots, or is shot at.
                float shot = fract(T * 1.9 + i * .37);
                if (hash1(floor(T * 1.9 + i * .37) + i) > .62 && s.war > .5) {
                    float3 w = normalize(o.way), a = o.at + w * (2. + 60. * shot);
                    if (length(a) < depth) c += arcadeShot(d, a, a + w * 5., i % 3 == 1 ? float3(.15, .9, 1.4) : float3(1.5, .25, .20)) * 1.5;
                }
            } else if (o.f > .82 && o.f < .90 && step(hash1(floor(T / (11. + i * 2.7) + hash1(i + 3.)) * 3.3 + i * 9.1) * .9 + .1, s.war) > 0) {
                float k = (o.f - .82) * (11. + i * 2.7);
                arcadeFoe b = arcadeFoeAt(i, T - k, s.war);
                float off = 1 - dot(normalize(b.at), d);
                c += float3(1.5, .7, .3) * exp(-k * 5.) * (exp(-off * 9000.) * 2. + exp(-off * 700.) * .5);
            }
        }
        return c;
    }
    """
    static let shows = """
    // Words made of voxels. Each row of the texture is one line in big pixels, its length is in the last column.
    float arcadeLong(texture2d<uint> w, int row) { return float(w.read(uint2(127, row * 8)).r); }
    uint arcadeLetter(texture2d<uint> w, int row, int2 c) { return c.x < 0 || c.y < 0 || c.y > 6 || c.x > 126 ? 0 : w.read(uint2(c.x, row * 8 + 6 - c.y)).r; }
    // `q` from the middle of the words, `size` of one big pixel, both in the same measure. The alpha tells whether it is hit.
    float4 arcadeSign(texture2d<uint> w, int row, float2 q, float size, float yaw, float pitch, int deep, float3 tint, float power, float gone) {
        float wide = arcadeLong(w, row), e = 3.2 / size;
        if (wide < 1 || abs(q.x) > (wide * .5 + 6) * size * 1.4 || abs(q.y) > 9. * size * 1.4) return float4(0);
        float3 o = float3(0, 0, -e), d = normalize(float3(q / size, e));
        o.xz = turn(yaw) * o.xz; d.xz = turn(yaw) * d.xz; o.yz = turn(pitch) * o.yz; d.yz = turn(pitch) * d.yz;
        int3 m = int3(int(wide), 7, deep);
        o += float3(m) * .5;
        d = select(d, float3(1e-5), abs(d) < 1e-5);
        float3 inv = 1 / d, a = -o * inv, b = (float3(m) - o) * inv, lo = min(a, b), hi = max(a, b);
        float t = max(max(lo.x, max(lo.y, lo.z)), 0.), end = min(hi.x, min(hi.y, hi.z));
        if (t >= end) return float4(0);
        int3 go = int3(sign(d)), c = clamp(int3(floor(o + d * (t + 1e-3))), int3(0), m - 1);
        float3 side = (float3(c) + max(float3(go), 0.) - o) * inv, add = abs(inv);
        int axis = t == lo.x ? 0 : t == lo.y ? 1 : 2;
        for (int i = 0; i < 90; i++) {
            if (arcadeLetter(w, row, c.xy) > 0 && hash2(float2(c.xy) + 7.) >= gone) {
                float3 p = o + d * t; float2 uv = axis == 2 ? fract(p.xy) : axis == 0 ? fract(p.yz) : fract(p.xz);
                float edge = min(min(uv.x, 1 - uv.x), min(uv.y, 1 - uv.y)), px = 1. / (size * 1080.), cut = smoothstep(0., max(px * 1.3, .07), edge);
                float3 k;
                float up = (float(c.y) + uv.y * (axis == 2 ? 1. : 0.)) / 7.;
                if (axis == 2) k = mix(tint, float3(1.), .10 + .45 * up) * (.55 + .75 * up) * power * mix(.62, 1., cut) * (.92 + .16 * hash2(float2(c.xy)));
                else k = tint * (axis == 1 ? (go.y < 0 ? .60 : .10) : .24) * (1. - .55 * float(c.z) / deep) * mix(.6, 1., cut) * min(power, 1.2);
                return float4(k, 1);
            }
            if (side.x < side.y && side.x < side.z) { t = side.x; side.x += add.x; c.x += go.x; axis = 0; }
            else if (side.y < side.z) { t = side.y; side.y += add.y; c.y += go.y; axis = 1; }
            else { t = side.z; side.z += add.z; c.z += go.z; axis = 2; }
            if (t >= end) break;
        }
        return float4(0);
    }
    // How a thing comes in: fast, a little too far, and back.
    float arcadeSpring(float t) { return t <= 0 ? 0 : 1 - exp(-t * 9.) * cos(t * 17.); }
    // The face of a small block seen from the front.
    float arcadeBevel(float2 f) { float e = min(min(f.x, 1 - f.x), min(f.y, 1 - f.y)); return smoothstep(.02, .12, e) * (.62 + .38 * smoothstep(.0, .3, e) + .5 * smoothstep(.80, .95, f.y) * smoothstep(.0, .1, e)); }

    // The light of the hall, as shiny things see it.
    float3 arcadeHall(float3 d) {
        float a = atan2(d.x, d.z) * 1.273, y = d.y; int i = int(floor(a)); float f = fract(a) - .5, k = hash1(float(i & 7) + 2.);
        float3 hue = k < .3 ? float3(1., .18, .55) : k < .6 ? float3(.12, .75, 1.) : k < .85 ? float3(1., .55, .16) : float3(.5, .3, 1.);
        float3 c = float3(.012, .008, .03) + hue * smoothstep(.36, .26, abs(f)) * (smoothstep(.12, .05, abs(y - .02)) * .8 + smoothstep(.07, .03, abs(y - .34)) * 1.9);
        c += float3(1., .12, .5) * exp(-pow((y - .72) * 16., 2.)) * 2.6 + float3(.1, .7, 1.) * exp(-pow((y - .55) * 30., 2.)) * 1.5;
        c += float3(1., .8, .55) * exp(-pow((y - .93) * 7., 2.)) * 1.2;
        return c + hue * .05 * smoothstep(.1, -.6, y);
    }
    // Two rows of machines and the aisle between them. Lengths in meters, the eye is at 0.
    float arcadeBoxes(float3 p, thread int &part) {
        p.y += 1.12;
        float z = abs(p.z) - 3.3, i = floor(p.x / .94); float3 q = float3(p.x - (i + .5) * .94, p.y, z);
        float2 yz = q.yz - float2(.93, .10); yz = turn(.16) * yz;
        float3 a = abs(q - float3(0, .44, .44)) - float3(.29, .45, .36);
        float3 b = abs(q - float3(0, 1.28, .60)) - float3(.29, .50, .24);
        float3 s = float3(abs(abs(q.x) - .305), abs(q.y - .95), abs(q.z - .50)) - float3(.014, .96, .36);
        float2 e = q.yz - float2(1.72, .30); e = turn(-.12) * e;
        float3 m = float3(abs(q.x), abs(e.x), abs(e.y)) - float3(.292, .125, .16);
        float3 k = float3(abs(q.x), abs(yz.x), abs(yz.y)) - float3(.30, .035, .21);
        float d0 = length(max(a, 0.)) + min(max(a.x, max(a.y, a.z)), 0.), d1 = length(max(b, 0.)) + min(max(b.x, max(b.y, b.z)), 0.);
        float d2 = length(max(s, 0.)) + min(max(s.x, max(s.y, s.z)), 0.) - .006, d3 = length(max(m, 0.)) + min(max(m.x, max(m.y, m.z)), 0.), d4 = length(max(k, 0.)) + min(max(k.x, max(k.y, k.z)), 0.) - .01;
        float3 w = q - float3(-.15, 0, .10); float stick = min(length(float2(length(w.xz), max(abs(w.y - 1.01) - .05, 0.))) - .007, length(w - float3(0, 1.075, 0)) - .024);
        float d = min(min(min(d0, d1), min(d2, min(d3, d4))), stick);
        part = d == stick ? 5 : d == d3 ? 3 : d == d1 ? 1 : d == d4 ? 4 : d == d2 ? 2 : 0;
        return d;
    }
    float3 arcadeHue(float k) { return k < .28 ? float3(1., .14, .46) : k < .56 ? float3(.08, .66, 1.) : k < .8 ? float3(1., .46, .10) : float3(.50, .22, 1.); }
    float3 arcadeMachine(float3 p, float3 n, float3 d, int part, float3 lampAt, float lamp, float t) {
        float row = p.z > 0 ? 0. : 50., i = floor(p.x / .94) + row, k = hash1(i + 4.); float3 hue = arcadeHue(k), q = float3(p.x - (floor(p.x / .94) + .5) * .94, p.y + 1.12, abs(p.z) - 3.3);
        float3 l = lampAt - p; float far = length(l); l /= far;
        float3 gold = float3(1., .60, .20) * lamp / (.35 + far * far * .55), r = reflect(d, n);
        float shine = pow(saturate(dot(r, l)), 30.) * 1.6, f = pow(1 - saturate(-dot(d, n)), 5.);
        // Neon above, the lit signs in front, and what comes back from the floor.
        float3 around = float3(.75, .10, .42) * (.30 + .60 * saturate(n.y)) + float3(.10, .16, .40) * .20 + hue * .12 * smoothstep(1.75, .7, q.y) * smoothstep(.0, .9, q.y) * saturate(n.y * .6 + .5);
        float3 base = float3(.050, .044, .072);
        // What the sign throws down on the desk and the glass.
        around += hue * (.55 * saturate(n.y) + .16) * exp(-abs(1.62 - q.y) * 1.9) * step(q.y, 1.66) * smoothstep(.75, .0, q.z);
        // The paint on the side: broad stripes that rise.
        if (part == 2) { float s = q.y * .8 + q.z * 1.1 + hash1(i) * 2.; float2 g = float2(fract(s * 2.2), fract(s * 6.6)); base = mix(base, hue * .30, step(.55, g.x)); base = mix(base, float3(.42, .40, .46), step(.93, g.x)); }
        float3 c = base * (around * 2.2 + gold * saturate(dot(n, l)) * 3.) + (gold * shine + float3(.9, .10, .42) * smoothstep(.10, .0, abs(r.y - .62)) * .35) * (.10 + .8 * f);
        if (part == 5) c = (q.y > 1.05 ? float3(.75, .03, .04) : float3(.30, .30, .34)) * (around * 1.8 + .05 + gold * saturate(dot(n, l)) * 2.) + float3(1., .75, .8) * pow(saturate(dot(n, normalize(float3(-.3, .8, p.z > 0 ? -.5 : .5)))), 40.) * .8;
        if (part == 3 && abs(n.x) < .5 && abs(n.y) < .6) {
            // The sign, lit from behind by two tubes: a pattern of big pixels, never the same.
            float2 g = float2(q.x, q.y - 1.72), w = floor(g / .0235); float on = step(.52, hash2(float2(abs(w.x + .5) + fmod(i, 60.) * 13., w.y + 20.))), frame = smoothstep(.262, .252, abs(g.x)) * smoothstep(.108, .100, abs(g.y));
            float3 e = mix(hue * .34, mix(hue, float3(1., .95, .85), .38) * 1.25, on * step(abs(g.x), .22));
            float tubes = .72 + .5 * exp(-pow((abs(g.x) - .10) * 9., 2.));
            // One of them has a tired lamp.
            float tired = k > .92 ? .55 + .45 * step(.3, hash1(floor(t * 17.))) : 1.;
            c = mix(float3(.05, .045, .06), e * tubes * tired, frame);
        } else if (part == 1 && abs(n.x) < .5) {
            // The dark tube, with the hall in it.
            float2 g = float2(q.x, q.y - 1.30) / float2(.235, .20); float in = smoothstep(1.02, .98, pow(pow(abs(g.x), 6.) + pow(abs(g.y), 6.), 1. / 6.));
            float3 b = normalize(float3(-g.x * .34, -g.y * .30 + .10, p.z > 0 ? -1 : 1)), rr = reflect(d, b);
            float3 glass = float3(.006, .010, .012) + float3(1., .12, .46) * smoothstep(.05, .0, abs(rr.y - .50)) * .30 + arcadeHue(hash1(floor(rr.x * 5.) + i)) * smoothstep(.09, .03, abs(rr.y - .16)) * .13 + float3(1., .66, .26) * lamp * (pow(saturate(dot(rr, l)), 900.) * 1.5 + pow(saturate(dot(rr, l)), 40.) * .10);
            c = mix(float3(.012, .011, .016) + hue * .035, glass, in);
        } else if (part == 4 && n.y > .3) {
            c += hue * .10 * smoothstep(-.1, .3, q.z);
            for (int b = 0; b < 4; b++) { float2 e = q.xz - float2(b == 0 ? -.15 : .02 + b * .062, .10 + (b % 2) * .025); float r2 = length(e); float3 h = b == 0 ? float3(1., .12, .10) : b == 1 ? float3(.1, .8, 1.) : b == 2 ? float3(1., .75, .1) : float3(1., .2, .6); c = mix(c, h * (b == 0 ? .5 : 1.1), smoothstep(.020, .015, r2)); c += h * exp(-r2 * 34.) * .20; }
        } else if (part == 0 && abs(n.z) > .5) {
            float2 e = abs(float2(abs(q.x) - .045, q.y - .52)), o = e - float2(.030, .040);
            c = mix(c, float3(.055, .05, .065) + gold * .1, smoothstep(.004, 0., max(o.x, o.y)));
            c += float3(1., .16, .04) * (smoothstep(.003, .0, max(e.x - .006, e.y - .017)) * 1.4 + exp(-length(e) * 22.) * .22);
        }
        return c;
    }
    float3 arcadeAisle(float3 d, float3 lampAt, float lamp, float t) {
        float3 o = float3(t * .35, 0, 0), c = float3(0), keep = float3(1); lampAt.x += o.x;
        float all = 0;
        for (int bounce = 0; bounce < 2; bounce++) {
            float x = 0; int part = 0; bool hit = false; float floor_ = d.y < 0 ? (-1.12 - o.y) / d.y : 1e5;
            for (int i = 0; i < (bounce == 0 ? 64 : 34); i++) {
                float3 p = o + d * x; float h = arcadeBoxes(p, part);
                if (h < .0012 + x * .0004) { hit = true; break; }
                x += min(h * .92, .42);
                if (x > min(floor_, 34.)) break;
            }
            float fog = exp(-min(x, 34.) * .055);
            float3 mist = float3(.085, .018, .080);
            // The neon tubes under the ceiling, along both rows.
            float3 glow = float3(0);
            for (int s = -1; s < 2; s += 2) { float3 a = float3(o.x - 40., 1.42 - o.y * 1., 2.9 * s); float3 e = float3(1, 0, 0); float3 nn = cross(d, e); float dist = abs(dot(float3(0, a.y, a.z - o.z), normalize(nn))); float ahead = dot(cross(float3(0, a.y, a.z - o.z), e), nn); if (ahead > 0) glow += (s > 0 ? float3(1., .10, .42) : float3(.10, .55, 1.)) * (exp(-dist * dist * 9000.) * 2.4 + exp(-dist * 7.) * .16); }
            if (hit) {
                float3 p = o + d * x; int no; const float2 e = float2(1, -1) * .0012;
                float3 n = normalize(e.xyy * arcadeBoxes(p + e.xyy, no) + e.yyx * arcadeBoxes(p + e.yyx, no) + e.yxy * arcadeBoxes(p + e.yxy, no) + e.xxx * arcadeBoxes(p + e.xxx, no));
                c += keep * (arcadeMachine(p, n, d, part, lampAt, lamp, t) * fog + mist * (1 - fog));
                all += x;
                break;
            }
            c += keep * (glow * (bounce == 0 ? 1. : .7) + mist * (1 - fog));
            if (floor_ > 34. || bounce == 1) break;
            // A dark floor, polished, with bits of color in it.
            float3 p = o + d * floor_; float2 g = p.xz / .06; float bit = step(.90, hash2(floor(g))), px = floor_ * .0009;
            float3 l = lampAt - p; float far = length(l);
            c += keep * exp(-floor_ * .055) * (mix(float3(.006, .005, .014), arcadeHue(hash2(floor(g) + 9.)) * .10, bit * saturate(1 - px * 14.)) + float3(1., .6, .2) * lamp * .05 / (.3 + far * far));
            keep *= .10 + .75 * pow(1 + d.y, 4.); keep *= exp(-floor_ * .055);
            o = p + float3(0, .002, 0); d = reflect(d, normalize(float3((noise2(p.xz * 9.) - .5) * .02, 1, (noise2(p.zx * 9. + 7.) - .5) * .02)));
        }
        return c;
    }

    float3 arcadeCoinAt(float t, constant World &u) {
        float s = saturate(t / 1.75), from = u.origin.x - u.all.x > u.all.z * .5 ? u.all.x - 520. : u.all.x + u.all.z + 520.;
        float row = u.all.w < u.frame.w * 1.5 ? u.origin.y : u.all.y + u.all.w - 540., b = fract(s * 2.4), hop = (4. * b * (1 - b) - .55) * 330. * (1 - .35 * s);
        float end = smoothstep(.70, .97, s);
        float x = saturate(s / .97);
        return float3(mix(from, u.origin.x, x * (1.35 - .35 * x)), mix(row + hop, u.origin.y, end * end), mix(430., 150., end) * (1 - smoothstep(.95, 1., s) * .5));
    }
    float arcadeCoinRise(float2 p, bool head, texture2d<uint> w, texture3d<uint> v) {
        float r = length(p);
        if (r > .985) return 0;
        if (r > .86) return 1;
        float a = atan2(p.y, p.x) / 6.2831853 * 28.; float2 e = float2((fract(a) - .5) * 6.28 * .76 / 28., r - .76);
        if (max(abs(e.x), abs(e.y)) < .028) return .8;
        if (r > .64) return .0;
        if (head) { int2 c = int2(floor(p / .0185 + float2(32., 31.))); if (any(c < 0) || any(c > 63)) return 0; float h = 0; for (int y = 10; y < 18; y += 2) if (v.read(uint3(c.x, y, c.y + 256)).r > 0) { uint k = v.read(uint3(c.x, y, c.y + 256)).r; h = k == 9 ? .4 : k == 11 ? 1. : .7; } return h; }
        int2 c = int2(floor(float2(p.x / .125 + 2.5, p.y / .125 + 3.5)));
        return arcadeLetter(w, 9, c) > 0 && c.x < 5 ? 1. : 0.;
    }
    float4 arcadeCoin(float2 q, float spin, float lean, float t, texture2d<uint> w, texture3d<uint> v) {
        if (dot(q, q) > 1.35) return float4(0);
        float3 o = float3(0, 0, -7), d = normalize(float3(q, 7));
        float2x2 a = turn(lean), b = turn(spin);
        o.xy = a * o.xy; d.xy = a * d.xy; o.yz = turn(.18) * o.yz; d.yz = turn(.18) * d.yz; o.xz = b * o.xz; d.xz = b * d.xz;
        const float h = .085;
        float best = 1e6; float3 n = float3(0); float2 at = float2(0); bool flat_ = false;
        float tc = ((d.z > 0 ? -h : h) - o.z) / d.z; float2 p = o.xy + d.xy * tc;
        if (tc > 0 && dot(p, p) < 1) { best = tc; n = float3(0, 0, d.z > 0 ? -1 : 1); at = p; flat_ = true; }
        float A = dot(d.xy, d.xy), B = dot(o.xy, d.xy), C = dot(o.xy, o.xy) - 1, D = B * B - A * C;
        if (D > 0) { float ts = (-B - sqrt(D)) / A; float z = o.z + d.z * ts; if (ts > 0 && abs(z) < h && ts < best) { best = ts; float2 e = o.xy + d.xy * ts; float g = atan2(e.y, e.x) * 90.; n = normalize(float3(e + float2(-e.y, e.x) * .55 * sin(g), 0)); flat_ = false; } }
        if (best > 1e5) return float4(0);
        float shade = 1;
        if (flat_) {
            float2 m = float2(at.x * -n.z, at.y); bool head = n.z < 0;
            const float e = .010;
            float c = arcadeCoinRise(m, head, w, v), l = arcadeCoinRise(m - float2(e, 0), head, w, v), r = arcadeCoinRise(m + float2(e, 0), head, w, v), dn = arcadeCoinRise(m - float2(0, e), head, w, v), up = arcadeCoinRise(m + float2(0, e), head, w, v);
            float2 s = float2(l - r, dn - up);
            n = normalize(float3(s.x * -n.z * .8, s.y * .8, n.z) + float3(at * .16, 0));
            shade = mix(.50, 1.05, c) * (.93 + .14 * hash2(floor(m * 190.)));
        }
        float3 r = reflect(d, n);
        r.xz = r.xz * b; n.xz = n.xz * b;
        float3 env = arcadeHall(normalize(r + float3(0, .12, 0))); env = mix(env, float3(dot(env, float3(.4, .4, .2))), .72); float3 gold = float3(1., .66, .24);
        float key = pow(saturate(dot(r, normalize(float3(-.4, .75, -.55)))), 24.);
        float3 c = gold * (env * 1.9 + .05 + .16 * saturate(n.y * .6 + .4) + .24 * saturate(-n.z)) * shade + float3(1., .86, .6) * key * 2.6 * shade;
        return float4(c, 1);
    }

    // The glass of a tube: q from the middle, in heights. Gives how far inside the glass, and the bent place.
    float arcadeTube(thread float2 &q, float aspect) {
        float2 h = float2(aspect * .5 - .030, .470);
        float d = toBox(q, h, .055);
        q *= 1 + .050 * dot(q, q) * float2(.55, 1.);
        return d;
    }
    // What the gun and the mask make of a color. px in pixels.
    float3 arcadeMask(float2 px, float3 c, float strength) {
        float l = sqrt(saturate(max(c.r, max(c.g, c.b))));
        float y = fract(px.y / 4.) - .5, w = mix(.17, .40, l), beam = exp(-y * y / (2 * w * w)) * mix(1.9, 1.18, l);
        int k = int(fmod(px.x, 3.));
        float3 grille = k == 0 ? float3(1.9, .55, .55) : k == 1 ? float3(.55, 1.9, .55) : float3(.55, .55, 1.9);
        return c * mix(float3(1), beam * grille, strength);
    }
    // My own test picture: channel by channel, so that the three guns can miss each other.
    float arcadeTest(float2 p, int k, float t) {
        float2 g = abs(fract(p / .1 + .5) - .5) * .1;
        float c = .26 * smoothstep(.0030, .0012, min(g.x, g.y));
        c += .7 * smoothstep(.0062, .0040, max(g.x, g.y)) ;
        float r = length(p);
        c = max(c, smoothstep(.005, .003, abs(r - .405)));
        // Steps of color on the left and right, steps of gray at the foot.
        float2 a = abs(p);
        if (a.x > .50 && a.x < .72 && a.y < .30) {
            float i = floor((p.y + .30) / .075);
            float3 hue = .5 + .5 * cos(6.2831853 * (i / 8. + float3(0, .33, .67)) + (p.x > 0 ? 3.1416 : 0.));
            c = hue[k] * (a.x > .61 ? .85 : .42);
        }
        if (r < .27) {
            float s = floor(fract(atan2(p.y, p.x) / 6.2831853 * 24.) * 2.), ring = floor(r / .045);
            c = r > .215 ? s * .8 : .02 + .05 * fmod(ring, 2.);
        }
        if (a.x < .36 && p.y < -.315 && p.y > -.365) c = floor((p.x + .36) / .72 * 9.) / 8.;
        return c * (.95 + .05 * sin(p.y * 40. + t * 50.));
    }
    float4 arcadeTubeShow(Corner in, constant World &u, float t, float on, texture2d<float> n, texture3d<uint> v, texture2d<uint> w) {
        float2 q = centered(in, u), px = in.at * u.frame.zw; float aspect = u.frame.z / u.frame.w;
        float2 p = q; float d = arcadeTube(p, aspect);
        float tt = t - on;
        float wide = smoothstep(0., .10, tt), tall = max(.0035, tt < .20 ? .0035 : arcadeSpring((tt - .20) * .8));
        float3 c = float3(0);
        float2 e = float2(p.x / max(wide, .02), p.y / tall);
        float hot = 1 + 7. * exp(-max(tt - .16, 0.) * 9.);
        if (tt > 0 && abs(e.y) < .5 && abs(e.x) < aspect * .5) {
            // Big picture pixels, and the three guns that find each other slowly.
            float2 r = (floor(e * 270.) + .5) / 270.;
            if (t < 3.6) {
                float miss = .030 * exp(-tt * 3.4) + .0016;
                c = float3(arcadeTest(e * (1 + miss) + float2(miss * .4, 0), 0, t), arcadeTest(e, 1, t), arcadeTest(e * (1 - miss) - float2(miss * .3, miss * .2), 2, t));
                c *= float3(.95, .92, 1.);
                // A moth of voxels turns in the middle.
                float spin = t * 2.6 + u.count.z; float3 o = float3(0, 0, -120), dd = normalize(float3(r * 290., 120.));
                if (length(r) < .22) {
                    o.yz = turn(.5) * o.yz; dd.yz = turn(.5) * dd.yz; o.xz = turn(spin) * o.xz; dd.xz = turn(spin) * dd.xz;
                    arcadeHit h; int4 m = arcadeModel(2);
                    if (arcadeCast(v, o + float3(m.xyz) * .5, dd, m, float4(6. * sin(t * 9.), 0, 0, 0), 170, h)) {
                        arcadeStage s = arcadeFlight(0.); float3 nn = h.n; nn.xz = nn.xz * turn(spin); nn.yz = nn.yz * turn(.5);
                        c = arcadeSkin(h, nn, float3(0, 0, 1), float3(1., .5, .12), 4., 1., s) * 1.5;
                    }
                }
                c += float3(.4, .6, 1.) * exp(-pow((fract(t * 1.3) - .5 - e.y) * 12., 2.)) * .06;
            } else {
                float beat = t - 3.6, b = fmod(beat, .4), hit = exp(-b * 9.), k = floor(beat / .4);
                float a = atan2(r.y, r.x) / 6.2831853 * 14. + t * .55, ray = smoothstep(.46, .54, abs(fract(a) - .5) * 2.);
                float3 back = mix(float3(.20, .015, .22), float3(.75, .06, .36), ray) * (.25 + .9 * hit) * (1.15 - length(r) * .8) + float3(1., .5, .2) * exp(-length(r) * 5.) * .45 * hit;
                // Lines of blocks run to the edges.
                float2 far = abs(r) / float2(aspect, 1.); float ring = max(far.x, far.y);
                back += float3(.1, .75, 1.) * step(.5, fract(ring * 9. - t * 3.2)) * step(.5, fract((far.x > far.y ? r.y : r.x) * 22.)) * smoothstep(.22, .5, ring) * .35;
                c = back;
                float3 tint = k < 1 ? float3(.12, .85, 1.) : k < 2 ? float3(1., .20, .55) : float3(1., .72, .16);
                float size = (.0185 + .0045 * hit) * mix(.6, 1., arcadeSpring(beat * 1.6)) * (1 + 2.2 * pow(saturate((t - 4.45) / .35), 3.));
                float4 word = arcadeSign(w, 2, r, size, .30 * sin(t * 3.1) - .1, .16 + .10 * hit, 5, tint, 1.35 + 1.3 * hit, 0.);
                c = mix(c, word.rgb, word.a);
            }
            c *= hot * (1 + .06 * sin(t * 120.) * exp(-tt * 2.));
        }
        c = arcadeMask(px, c, .82 * smoothstep(.0, .3, tt)) ;
        // The line itself, before it opens.
        c += float3(.75, .88, 1.) * exp(-pow(p.y / .004, 2.)) * smoothstep(wide * aspect * .5, wide * aspect * .5 - .05, abs(p.x)) * step(0., tt) * exp(-max(tt - .2, 0.) * 9.) * 3.2;
        c += float3(.35, .5, 1.) * exp(-abs(p.y) * 10.) * step(0., tt) * exp(-max(tt - .12, 0.) * 6.) * .5;
        // The hall in the glass, brighter at the rim.
        float3 mirror = arcadeHall(normalize(reflect(float3(q * .6, 1), normalize(float3(-q * .9, -1)))));
        float rim = smoothstep(-.10, 0., d);
        c += mirror * (.030 + .10 * rim) + float3(.004, .006, .010);
        c *= 1 - .55 * smoothstep(-.12, 0., d);
        float inside = smoothstep(.0012, -.0012, d);
        // Black plastic around it, lit by the picture.
        float glow = tt > 0 ? smoothstep(0., .3, tt) : 0;
        float3 frame = float3(.010, .010, .016) + arcadeHall(normalize(float3(q.x, q.y + .3, -.4))) * .035 + float3(.32, .16, .34) * glow * exp(-max(d, 0.) * 70.) * .55 + float3(.25, .3, .4) * exp(-pow((d - .004) / .0016, 2.)) * .25;
        return float4(mix(frame, c, inside), 1);
    }

    arcadeStage arcadeRush(float t) {
        // The flight at the start: faster and faster, into the sun.
        arcadeStage s = arcadeFlight(0.);
        s.T = 14. + t * 1.15;
        s.z = 230. + 34. * t + 17. * t * t;
        s.rock = smoothstep(.35, 1.0, t) * (1 - smoothstep(2.0, 2.7, t));
        s.x = arcadePath(s.z) * .8;
        s.alt = 1.7 + .7 * t + 1.2 * s.rock;
        s.sunY = .125;
        s.roll = .10 * sin(t * 2.4) * (1 - smoothstep(2.2, 3.1, t));
        s.war = 1;
        s.dim = 1 + 2.6 * pow(saturate((t - 1.3) / 1.9), 2.6);
        return s;
    }
    // Opens in blocks, from `o` outwards. Gives how much is still covered, and light at the edge.
    float2 arcadeOpen(float2 g, float2 o, float reach, float x) {
        float size = 36.; float2 c = floor(g / size), f = fract(g / size);
        float r = length((c + .5) * size - o) / reach * .8 + hash2(c + 5.) * .20, k = saturate((x * 1.18 - r) / .13);
        float in = max(abs(f.x - .5), abs(f.y - .5)) * 2.;
        return float2(1 - step(1 - k, in + 1e-3) * step(1e-4, k), k > 0 && k < 1 ? smoothstep(.35, 0., abs(in - (1 - k))) * (1 - k * .5) : 0.);
    }
    float4 arcadeStart(Corner in, constant World &u, texture2d<float> n, texture3d<uint> v, texture2d<uint> w) {
        float t = u.time.x; float2 g = globalPoint(in, u), q = centered(in, u);
        float mid = u.frame.x + u.frame.z * .5, rank = abs(mid - u.origin.x) / max(u.all.z, 1.), on = 2.12 + rank * .85;
        float4 o = float4(0, 0, 0, smoothstep(0., .25, t));
        if (t > 9.45) return float4(0);
        if (t < 4.82) {
            float3 coin = arcadeCoinAt(t, u);
            float3 c = float3(0);
            if (t < on + .35) {
                float lamp = t < 1.78 ? 1. : 1.9 * exp(-(t - 1.78) * 4.);
                float level = arcadeLevel(u, .42); float3 d = arcadeRay(in, u, level, 0.);
                float a = (coin.x - arcadeMiddle(u)) / 1080. * arcadeK, up = ((coin.y - u.frame.y) / u.frame.w - level) * u.frame.w / 1080. * arcadeK;
                // The coin is a lamp.
                c = arcadeAisle(d, float3(sin(a), clamp(up, -.62, .42), cos(a)) * 1.7, lamp, t) * smoothstep(0., .5, t) * (1 - smoothstep(on - .25, on, t));
            }
            if (t < 1.75) {
                // It leaves a little of itself behind while it moves.
                for (int i = 2; i >= 0; i--) {
                    float3 k = arcadeCoinAt(t - i * .011, u); float s = saturate(t / 1.75);
                    float spin = mix((t - i * .011) * 13., 6.2831853 * 3.75, smoothstep(.8, .97, s));
                    float4 m = arcadeCoin((g - k.xy) / k.z, spin, .35 * sin(t * 5.) * (1 - smoothstep(.7, .95, s)), t, w, v);
                    c = mix(c, m.rgb, m.a * (i == 0 ? 1. : .30));
                }
                c += float3(1., .6, .2) * exp(-length(g - coin.xy) / coin.z * 1.6) * .16;
            }
            // The slot it falls into.
            float2 e = (g - u.origin.xy) / 1080. + float2(0, 1.05 * (1 - arcadeSpring((t - .80) * .75)));
            float seen = step(.80, t) * (1 - smoothstep(2.0, 2.25, t)), kick = t > 1.75 ? exp(-(t - 1.75) * 6.) : 0;
            if (seen > 0 && abs(e.x) < .7 && abs(e.y) < .7) {
                float plate = toBox(e, float2(.115, .185), .018), slot = toBox(e, float2(.0085, .092), .006);
                float3 k = float3(.032, .028, .046) * (.7 + 1.6 * smoothstep(-.1, .18, e.y)) + arcadeHall(normalize(float3(e.x * 2., e.y * 2. + .5, -1))) * .06;
                k += float3(.55, .55, .7) * exp(-pow((plate + .006) / .0022, 2.)) * smoothstep(-.12, .2, e.y) * .5;
                for (int i = 0; i < 4; i++) { float2 b = e - float2(i % 2 ? .088 : -.088, i / 2 ? .158 : -.158); float r = length(b); k = mix(k, float3(.16, .15, .2) * (1.2 + b.y * 90.) * smoothstep(.0012, .0025, abs(b.x + b.y * .5)), smoothstep(.0095, .0085, r)); }
                float lit = .55 + .25 * sin(t * 14.) + 5. * kick;
                k += float3(1., .20, .045) * (exp(-max(slot, 0.) * 60.) * .9 + exp(-max(slot, 0.) * 12.) * .22) * lit;
                k = mix(k, float3(.9, .20, .05) * lit * .5 + float3(1.5, .9, .5) * kick, smoothstep(.001, -.001, slot));
                c = mix(c * (1 - .55 * exp(-max(plate, 0.) * 9.) * seen), k, smoothstep(.0012, -.0012, plate) * seen);
            }
            if (t > 1.75) {
                float r = length(g - u.origin.xy) / 1080.;
                c += float3(1., .44, .13) * (exp(-r * 3.4) * .85 + .035) * exp(-(t - 1.75) * 7.) + float3(1., .4, .12) * exp(-pow((r - (t - 1.75) * 9.) * 3.2, 2.)) * exp(-(t - 1.75) * 4.) * .38;
            }
            if (t > on - .3) { float4 tube = arcadeTubeShow(in, u, t, on, n, v, w); c = mix(c, tube.rgb, smoothstep(on - .3, on - .05, t)); }
            o.rgb = c * o.a;
            return o;
        }
        float r = t - 4.8;
        arcadeStage s = arcadeRush(r);
        float2 shake = (float2(noise2(float2(t * 23., 1.)), noise2(float2(t * 21., 9.))) - .5) * .010 * smoothstep(.3, 3.1, r);
        float3 d = arcadeRay(in, u, arcadeLevel(u, .42), s.roll); d.xy += shake; d = normalize(d);
        float3 c = float3(0); float cover = 1, edge = 0;
        if (t > 8.0) { float2 k = arcadeOpen(g, u.origin.xy, u.origin.z, (t - 8.02) / 1.05); cover = k.x; edge = k.y; }
        if (cover > 0) {
            float depth;
            c = arcadeLand(d, s, n, v, 2.0, depth);
            c = arcadeShips(c, d, s, v, depth, 7);
            if (arcadeIsLow(u)) c = arcadeBelow(c, d, (mid - arcadeMiddle(u)) / 1080. * arcadeK, s, v, depth);
            float2 sun = float2(atan2(d.x, d.z), d.y - s.sunY); float l = length(sun);
            c += float3(1.3, .72, .38) * exp(-l * mix(12., 1.0, smoothstep(1.6, 3.2, r))) * smoothstep(1.2, 2.8, r) * (1 - smoothstep(2.8, 3.2, r) * .8) * .72;
            // Speed pulls the light out from the middle.
            float a = atan2(sun.y, sun.x) * 40.; float ray = pow(noise2(float2(a, r * 9. - l * 2.)), 5.);
            c += float3(1., .62, .5) * ray * smoothstep(.10, .6, l) * smoothstep(.9, 3., r) * .9;
            // Inside the sun it is orange, not white: nothing here may blind.
            float most = max(c.r, max(c.g, c.b)), limit = mix(4., .62, smoothstep(1.5, 2.6, r));
            c *= min(1., limit / max(most, .001));
            c = mix(c, mix(float3(.62, .29, .11), float3(.46, .07, .22), smoothstep(.15, 1.5, l)) * (.86 + .5 * ray), smoothstep(2.1, 3.1, r) * .92);
            // After the white it is night, so that the score can shine.
            if (t > 8.) c = mix(c, float3(.10, .012, .10) + float3(.45, .06, .20) * exp(-length(q) * 2.5), smoothstep(8.0, 8.28, t));
            // The glass goes: block after block leaves, and the flight is behind it.
            if (r < .75) {
                float size = 27.; float2 cell = floor(q * 1080. / size), f = fract(q * 1080. / size);
                float when = .02 + length(cell) * size / 1080. * .26 + hash2(cell + 3.) * .16, k = saturate((r - when) / .10);
                float3 hue = mix(float3(1., .24, .55), mix(float3(.15, .8, 1.), float3(1., .72, .2), step(.6, hash2(cell + 9.))), step(.4, hash2(cell)));
                float in2 = max(abs(f.x - .5), abs(f.y - .5)) * 2.;
                if (k < 1 && in2 < 1 - k * .9) c = hue * (.35 + 1.2 * hash2(cell + 1.)) * arcadeBevel((f - .5) / (1 - k * .9) + .5) * (.5 + 1.6 * k + .8 * exp(-length(q) * 3.));
            }
        }
        float flash = t > 8.0 ? exp(-(t - 8.0) * 4.5) : 0;
        c *= 1 - .0 * flash;
        o = float4(c * cover, cover);
        o.rgb += float3(1.3, .75, .40) * edge * smoothstep(9.2, 8.6, t) + float3(.5, .2, .1) * flash * .5 * (1 - cover);
        // The high score, in front of everything.
        float x = t - 7.95;
        if (x > 0 && x < 1.5) {
            float gone = smoothstep(1.0, 1.35, x), size = .0175 * arcadeSpring(x) * (1 + .5 * gone);
            float2 at = q - float2(0, .05 + .35 * gone * gone);
            if (size > .001) {
                float pool = smoothstep(.16, -.02, toBox(q - float2(0, .10), float2(.52, .21), .12)) * smoothstep(0., .15, x) * (1 - gone) * .84;
                o = over(float4(0, 0, 0, pool), o);
                float4 a = arcadeSign(w, 4, at, size * 1.25, .45 * exp(-x * 3.) * cos(x * 9.), .20, 5, float3(1., .70, .16), 1.5 + 2. * exp(-x * 6.), gone);
                float4 b = arcadeSign(w, 3, at - float2(0, .165), size * .62, .45 * exp(-x * 3.) * cos(x * 9.), .20, 4, float3(.12, .85, 1.), 1.5, gone);
                o = over(b, over(a, o));
            }
        }
        return o;
    }
    float arcadeWalk(constant World &u) { return u.values.w >= 0 ? u.values.w : fmod(u.time.x, 7200.); }
    float3 arcadeRoam(Corner in, constant World &u, float T, texture2d<float> n, texture3d<uint> v, float fall) {
        arcadeStage s = arcadeFlight(T);
        s.dim = 1;
        float3 d = arcadeRay(in, u, arcadeLevel(u, .40 + .02 * sin(T * .11)), s.roll);
        d.y += .5 * fall; d = normalize(d);
        float depth;
        float3 c = arcadeLand(d, s, n, v, 1., depth);
        c = arcadeShips(c, d, s, v, depth, 7);
        if (arcadeIsLow(u)) c = arcadeBelow(c, d, (u.frame.x + u.frame.z * .5 - arcadeMiddle(u)) / 1080. * arcadeK, s, v, depth);
        float2 q = centered(in, u);
        return c * (1.02 - .34 * q.y * q.y);
    }
    fragment float4 arcadeShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]],
                               texture2d<float> words [[texture(0)]], texture2d<float> n [[texture(1)]], texture3d<uint> v [[texture(2)]], texture2d<uint> w [[texture(3)]]) {
        float t = u.time.x; float2 g = globalPoint(in, u), q = centered(in, u), e = (g - u.origin.xy) / 1080.;
        switch (u.kind.x) {
        case enter: return arcadeStart(in, u, n, v, w);
        case away: {
            float2 cell = floor(g / 36.), f = fract(g / 36.);
            float k = saturate((t / 2.1 - hash2(cell + 2.) * .55 - .25 * noise2(cell * .11)) / .2);
            if (k <= 0) return float4(0);
            float in2 = max(abs(f.x - .5), abs(f.y - .5)) * 2., cover = step(in2, k + 1e-3);
            float3 c = arcadeRoam(in, u, arcadeWalk(u), n, v, 0.) * smoothstep(0., 2.6, t);
            c += float3(.10, .65, .9) * (k < 1 ? smoothstep(.3, 0., abs(in2 - k)) * .5 : 0.);
            return float4(c * cover, cover);
        }
        case wake: {
            float x = t / 1.55; float2 k = arcadeOpen(g, u.origin.xy, u.origin.z, x);
            if (t > 2.2) return float4(0);
            float3 c = float3(0);
            if (k.x > 0) { c = arcadeRoam(in, u, arcadeWalk(u) + t * t * 1.2, n, v, 0.); c += float3(1.2, .7, .4) * exp(-length(e) * 2.2) * smoothstep(0., .25, t) * .9; }
            return float4(c * k.x + float3(1.2, .62, .35) * k.y * smoothstep(2.1, 1.3, t), k.x);
        }
        case done: {
            float4 o = float4(0);
            float gone = smoothstep(2.35, 2.95, t), rise = gone * gone * .55, big = u.more.y > .5 ? 1. : 0.;
            if (max(abs(e.x), abs(e.y)) < 1.) {
                float long_ = arcadeLong(w, 0), size = min(.0215, .95 / max(long_, 1.)) * arcadeSpring(t) * (1 + .12 * exp(-max(t - .02, 0.) * 5.));
                float2 at = e - float2(0, .02 - .30 * exp(-t * 7.) + rise);
                float pool = smoothstep(.18, -.02, toBox(e - float2(0, rise * .5), float2(.46, big > 0 ? .25 : .19), .12)) * smoothstep(0., .2, t) * (1 - gone) * .80;
                o.a = pool;
                // Rays behind it, thin and short.
                float a = atan2(e.y, e.x), ray = pow(noise2(float2(a * 9. + 40., t * .7)), 4.);
                o.rgb += mix(float3(1., .5, .16), float3(1., .2, .5), .5 + .5 * sin(a * 3.)) * ray * exp(-length(e) * 4.5) * exp(-t * 1.5) * 1.5;
                o.rgb += float3(1., .6, .25) * exp(-length(e) * 5.) * exp(-t * 5.) * 1.2;
                if (size > .001) {
                    float yaw = 1.3 * exp(-t * 3.2) * cos(t * 7.) + .10 * sin(t * 2.);
                    o = over(arcadeSign(w, 0, at, size, yaw, .22, 5, big > 0 ? float3(1., .28, .55) : float3(1., .70, .16), 1.35 + 1.8 * exp(-t * 5.), gone), o);
                    float t2 = t - .38;
                    if (t2 > 0) o = over(arcadeSign(w, 1, at + float2(0, .155), .0088 * arcadeSpring(t2), -.6 * exp(-t2 * 4.), .22, 4, float3(.12, .85, 1.), 1.4, gone), o);
                    float t3 = t - .75;
                    if (t3 > 0 && big > 0) o = over(arcadeSign(w, 5, at - float2(0, .165), .0110 * arcadeSpring(t3) * (1 + .05 * sin(t * 18.)), .5 * exp(-t3 * 4.), .22, 4, float3(1., .72, .18), 1.6, gone), o);
                }
            }
            // On every screen a line of light runs along the foot, away from there.
            float run = abs(g.x - u.origin.x) - t * 3600.;
            float2 f = float2(fract(g.x / 18.), (g.y - u.frame.y) / 18.); float col = floor(g.x / 18.), high = floor(1 + 5. * hash1(fmod(col, 211.)) * exp(-pow((run + 700.) / 620., 2.)) * 1.6);
            if (f.y < high && run < 0) { float k = exp(run / 900.) ; o.rgb += mix(float3(1., .3, .5), float3(1., .75, .25), hash1(fmod(col, 97.))) * arcadeBevel(float2(f.x, fract(f.y))) * k * .75; }
            return o;
        }
        case alert: {
            float4 o = float4(0);
            float hard = exp(-t * 2.3) + .5 * exp(-pow((t - .55) * 9., 2.)), fade = 1 - smoothstep(2.6, 3.2, t);
            // The picture loses its hold: torn bands with snow in them.
            float2 px = in.at * u.frame.zw;
            float step_ = floor(t * 24.);
            for (int i = 0; i < 4; i++) {
                float y = hash1(step_ * .37 + i * 5.3 + u.count.z), h = .004 + .05 * pow(hash1(step_ + i * 2.1), 3.);
                float band = step(abs(in.at.y - y), h) * step(hash1(step_ * 1.7 + i), hard);
                float snow = hash2(floor(float2(px.x / 6. + hash1(floor(px.y / 3.) + step_) * 80., px.y / 3.)) + step_ * 3.);
                o = over(float4(float3(.9, .10, .10) * snow * .8 * band, band * .42), o);
            }
            float scan = .5 + .5 * sin(px.y * 1.5708);
            float edge = smoothstep(.30, .95, length((in.at - .5) * float2(1.7, 1.8)));
            o.rgb += float3(.95, .05, .06) * edge * (.16 + .55 * hard) * fade * (.65 + .35 * scan) * (.8 + .2 * sin(t * 9.));
            o.a = max(o.a, edge * .35 * fade);
            if (max(abs(e.x), abs(e.y)) < 1.) {
                float drop = t < .22 ? 1 - pow(t / .22, 2.) : -.05 * exp(-(t - .22) * 7.) * abs(sin((t - .22) * 15.)) * -1.;
                float2 at = e - float2(0, .05 + drop * .6);
                float shut = smoothstep(2.65, 2.9, t);
                at.y /= max(1 - shut, .02);
                o = over(float4(0, 0, 0, smoothstep(.18, -.02, toBox(e, float2(.52, .20), .12)) * .82 * smoothstep(0., .2, t) * fade), o);
                float bad = step(.86, hash1(floor(t * 14.))) * .5;
                float slip = (hash1(floor(e.y * 60.) + step_) - .5) * .05 * (hard + bad) * step(.6, hash1(floor(e.y * 25.) + step_));
                if (shut < 1) {
                    o = over(arcadeSign(w, 6, at + float2(slip, 0), .0165, .06 * sin(t * 1.4), .20, 5, float3(1., .09, .10), 1.5 + 2. * exp(-max(t - .2, 0.) * 7.), 0.), o);
                    if (t > .8 && fract(t * 1.6) < .72) o = over(arcadeSign(w, 7, at + float2(slip, .165), .0088, 0., .20, 4, float3(1., .55, .22), 1.3, 0.), o);
                }
                o.rgb += float3(1., .5, .4) * exp(-pow((e.y - .05) / .003, 2.)) * smoothstep(.62 * (1 - smoothstep(2.9, 3.15, t)), 0., abs(e.x)) * smoothstep(2.7, 2.85, t) * step(t, 3.15) * 2.;
            }
            return o;
        }
        case ping: {
            float4 o = float4(0); const float size = 20.; float2 c = (floor(g / size) + .5) * size, f = fract(g / size);
            float2 way = u.origin.xy - u.from.xy; float long_ = max(length(way), 1.), s = 1 - pow(1 - saturate(t / .42), 2.2);
            float2 dir = way / long_, rel = c - u.from.xy; float along = dot(rel, dir) / long_;
            float off = abs(dot(rel, float2(-dir.y, dir.x))), wide = mix(40., 230., saturate(along)) ;
            float r = hash2(floor(g / size) + 3.);
            if (along > 0 && along < 1) {
                float after = s - along;
                float k = after > 0 ? exp(-after * 7.) * exp(-max(t - .35, 0.) * 7.) * smoothstep(wide, wide * .2, off + r * 90.) * step(.35, r) : 0;
                o.rgb += mix(float3(.10, .75, 1.), float3(1., .22, .55), saturate(off / wide + after)) * arcadeBevel(f) * k * 2.;
            }
            if (t > .36) {
                float x = t - .36, d = toBox(c - u.origin.xy, u.from.zw, 14.), front = 240. * (1 - exp(-x * 5.));
                float k = d > -size ? exp(-pow((d - front) / (24. + 60. * x), 2.)) * exp(-x * 3.6) * step(.25, r) : 0;
                float hop = saturate(1.1 - abs(d - front) / 60.);
                o.rgb += mix(float3(1., .75, .25), float3(1., .2, .5), saturate(front / 200.)) * arcadeBevel((f - .5) / max(hop, .2) + .5) * k * 1.6;
                float line = toBox(g - u.origin.xy, u.from.zw, 12.);
                o.rgb += float3(.2, .85, 1.) * (exp(-pow(line / 2.2, 2.)) + .22 * exp(-abs(line) / 16.) * step(0., line)) * exp(-x * 4.5) * 1.3;
            }
            return o;
        }
        case cut: {
            float a = saturate(t / .17), b = saturate((t - .15) / .13), y = abs(in.at.y - .5) * 2.;
            float open = max(1 - a * a * (3 - 2 * a), .0), wide = 1 - b * b;
            float cover = max(smoothstep(open - .002, open + .002, y), step(.999, a));
            float line = exp(-pow((y - open) * mix(60., 240., a), 2.)) + (a >= 1 ? exp(-pow(y * 260., 2.)) * smoothstep(wide, wide - .1, abs(in.at.x - .5) * 2.) * 3. : 0);
            return float4(float3(.75, .9, 1.) * line * 1.8 * (1 - smoothstep(.27, .30, t)), t > .28 ? 1. : cover);
        }
        default: {
            // The table of the best days, on a tube.
            float out = smoothstep(u.time.y - .55, u.time.y - .30, t), back = u.time.y - .30;
            if (t > u.time.y - .06) return float4(0);
            float aspect = u.frame.z / u.frame.w; float2 p = q; float d2 = arcadeTube(p, aspect);
            float tall = t < .18 ? .003 : max(arcadeSpring((t - .18) * .85), .003); tall = min(tall, max(1 - out, .003));
            float wide = smoothstep(0., .1, t) * (1 - smoothstep(back, back + .2, t));
            float2 b = float2(p.x, p.y / tall);
            float cover = smoothstep(0., .15, t) * (1 - smoothstep(back - .1, back + .15, t));
            float3 c = float3(0);
            if (abs(b.y) < .5 && t < back) {
                arcadeStage s = arcadeFlight(30. + t); s.T -= 7300.; s.z = fract(t / 30.) * 768.; s.x = arcadePath(s.z); s.dim = 1.1;
                float3 d = normalize(float3(sin(b.x * arcadeK), (b.y + .24) * arcadeK, cos(b.x * arcadeK))); float depth;
                c = arcadeDusk(arcadeLand(d, s, n, v, 1.4, depth), mix(1., .26, smoothstep(.62, .0, abs(b.y - .02))));
                float2 at = float2(b.x / aspect, b.y) + .5;
                // The rows drop in one by one.
                float row = clamp(floor((.70 - at.y) / .098), -1., 5.), late = t - .55 - .16 * max(row + 1., 0.);
                float slide = late < 0 ? 1. : 1 - arcadeSpring(late * .8);
                float2 e2 = at + float2(slide * .6 * (fmod(row, 2.) < .5 ? 1. : -1.), 0);
                float4 s4 = e2.x > 0 && e2.x < 1 ? sheet(words, e2) : float4(0);
                float blink = 1 + 1.6 * exp(-max(late, 0.) * 6.);
                c = c * (1 - s4.a * .9) + s4.rgb * blink * 1.15;
                c = arcadeMask(in.at * u.frame.zw, c, .34);
            }
            c += float3(.7, .85, 1.) * exp(-pow(p.y / .004, 2.)) * smoothstep(wide * aspect * .5, wide * aspect * .5 - .06, abs(p.x)) * (exp(-max(t - .18, 0.) * 9.) + smoothstep(back - .2, back, t)) * 2.6;
            c *= 1 - .5 * smoothstep(-.12, 0., d2);
            c += arcadeHall(normalize(reflect(float3(q * .6, 1), normalize(float3(-q * .9, -1))))) * (.02 + .07 * smoothstep(-.1, 0., d2));
            c = mix(float3(.010, .010, .016) + float3(.25, .10, .25) * exp(-max(d2, 0.) * 70.) * .5, c, smoothstep(.0012, -.0012, d2));
            return float4(c * cover, cover);
        }
        }
    }
    """
    static let places = """
    // Blocks of a far city, three rows with haze between them.
    float3 arcadeFarCity(float3 c, float3 d, arcadeStage s, float power) {
        float az = atan2(d.x, d.z), y = d.y, f = pow(.5 + .5 * cos(az), 4.);
        if (y > .16 || y < 0) return c;
        float3 low = arcadeHaze(f, s);
        for (int i = 0; i < 3; i++) {
            float w = i == 0 ? .0100 : i == 1 ? .0150 : .0230, a = az + i * 3.7 + s.x * .00004 * (i + 1) * (i + 1), id = floor(a / w), r = hash1(id * .37 + i * 11.);
            float part = .5 + .5 * sin(id * w * 5.1 + i * 2.), h = (.006 + .070 * pow(r, 2.6) * part + .012 * r) * (1. + .28 * i);
            // Steps at the top, as blocks have.
            float x = fract(a / w), in = abs(x - .5);
            float kind = fract(r * 23.), lean = x - .5;
            h *= kind < .30 ? (in > .40 ? .55 : 1.) : kind < .55 ? (in > .32 ? .72 : in > .16 ? .90 : 1.) : kind < .75 ? (lean > .10 ? .78 : lean < -.42 ? .4 : 1.) : (lean < -.05 ? .86 : lean > .44 ? .5 : 1.);
            if (kind > .8 && in < .05) h += .009;
            h = ceil(h / .0021) * .0021;
            if (y < h) {
                float3 k = mix(mix(low, float3(.10, .03, .20), .55), float3(.012, .010, .034), .42 + .28 * i);
                k = mix(k, low * .8, exp(-y * 60.) * (.50 - .13 * i));
                float2 g = float2(x * 7., y / .0030), e = abs(fract(g) - .5);
                float on = step(.80, hash2(float2(floor(g.x) + id * 9., floor(g.y) + i * 40.))) * smoothstep(.42, .25, e.x) * smoothstep(.45, .25, e.y);
                float3 lamp = r < .4 ? float3(1., .60, .28) : r < .72 ? float3(.95, .26, .50) : float3(.20, .72, .95);
                c = k + lamp * on * (.16 + .13 * i) * power;
            }
        }
        return c;
    }
    arcadeStage arcadeEvening(float T, float speed) {
        arcadeStage s = arcadeFlight(0.);
        s.T = T - 7300.; s.z = fract(T * speed) * 768.; s.x = arcadePath(s.z); s.alt = 3.2 + .3 * sin(T * .05); s.roll = 0; s.sunY = .012; s.war = 0; s.dim = 1; s.slits = .55;
        return s;
    }
    fragment float4 arcadeBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> n [[texture(0)]], texture3d<uint> v [[texture(1)]], texture2d<uint> w [[texture(2)]]) {
        arcadeStage s = arcadeEvening(u.time.z * .5, 1. / 1200.);
        s.night = .36; s.sunY = .045;
        float3 d = arcadeRay(in, u, .36, 0.), c;
        if (d.y > 0) c = arcadeFarCity(arcadeSky(d, s, n, true), d, s, 1.);
        else {
            float t = min(-s.alt / min(d.y, -.0004), 3000.);
            c = arcadeSea(float3(s.x, s.alt, s.z), d, t, s, n, v, .55);
            c = mix(c, arcadeFarCity(arcadeSky(float3(d.x, .002, d.z), s, n, false), float3(d.x, .002, d.z), s, 1.), smoothstep(500., 3000., t) * .6);
            c += arcadeFarCity(float3(0), normalize(float3(d.x, -d.y * 1.05 + .001, d.z)), s, 1.) * .22 * exp(d.y * 14.);
            c *= mix(float3(1), float3(.74, .92, 1.45), smoothstep(0., -.10, d.y));
        }
        float2 q = centered(in, u);
        c = arcadeDusk(c, .44 - .12 * dot(q, q));
        // Nothing brighter than this behind the work.
        c = c / (1 + 1.1 * max(c.r, max(c.g, c.b)));
        return float4(c, 1);
    }

    // The live screen. Three marks for each AI; the third is where its lane is, in points.
    fragment float4 arcadePanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]],
                                texture2d<float> words [[texture(0)]], texture2d<float> n [[texture(1)]], texture3d<uint> v [[texture(2)]], texture2d<uint> w [[texture(3)]]) {
        float2 q = centered(in, u), size = u.frame.zw, p = q; float aspect = size.x / size.y, unit = min(size.x / 1920., size.y / 1080.), T = u.time.z;
        float edge = toBox(q, float2(aspect * .5 - .008, .492), .045);
        p *= 1 + .016 * dot(p, p) * float2(.5, 1.);
        float2 at = float2(p.x / aspect, p.y) + .5, px = at * size / unit;
        arcadeStage s = arcadeEvening(T, 1. / 400.);
        s.sunY = .115; s.alt = 2.4; s.slits = 0;
        float3 d = normalize(float3(sin(p.x * arcadeK), (at.y - .235) * arcadeK, cos(p.x * arcadeK))), c;
        if (d.y > 0) c = arcadeFarCity(arcadeSky(d, s, n, true), d, s, 1.6);
        else {
            float t = min(-s.alt / min(d.y, -.0004), 3000.);
            c = arcadeSea(float3(s.x, s.alt, s.z), d, t, s, n, v, .9);
            c += arcadeFarCity(float3(0), normalize(float3(d.x, -d.y * 1.05 + .001, d.z)), s, 1.) * .25 * exp(d.y * 14.);
        }
        c = arcadeDusk(c, mix(.50, .40, smoothstep(.30, .12, at.y)) * (1 - .45 * smoothstep(.78, .95, at.y)));
        int many = u.count.y / 3; 
        arcadeStage lit = s; lit.night = 0; lit.sunY = .12;
        for (int i = 0; i < many; i++) {
            float4 a = marks[i * 3], b = marks[i * 3 + 1], r = marks[i * 3 + 2] / unit;
            // The plate with the words and the lane.
            float2 m = px - (r.xy + r.zw * .5), h = r.zw * .5;
            float plate = toBox(m, h, 10.);
            float3 hue = a.x == 0 ? float3(.10, .80, 1.) : a.x == 1 ? float3(1., .68, .18) : a.x == 2 ? float3(1., .12, .14) : float3(.66, .42, 1.);
            c += hue * exp(-max(plate, 0.) / 9.) * .05 * step(0., plate);
            if (plate > 0) continue;
            c = mix(c, float3(.014, .008, .040) + hue * .018 * smoothstep(-h.y, h.y, m.y), .80 * smoothstep(0., -1.5, plate));
            c += hue * smoothstep(1.6, .4, abs(plate + 1.)) * (.10 + .26 * smoothstep(0., h.y, m.y));
            float2 l = px - float2(r.x + r.z * (b.w > .5 ? .47 : .43), r.y);  float wide = r.z * (b.w > .5 ? .53 : .57) - 30., tall = r.w;
            if (l.x < -46. || l.x > wide + 30.) continue;
            // The lane: blocks in perspective, seen a little from above.
            float gate = 64., len = wide - gate, step_ = len / floor(len / 21.), go = a.y >= 0 ? saturate(a.y) : .10, y0 = tall * .15;
            if (a.x == 1) go = 1;
            float x = l.x + (l.y - y0 - 13.) * -.35 * step(y0 + 13., l.y);
            if (x > 0 && x < len && l.y > y0 && l.y < y0 + 22.) {
                float k = (floor(x / step_) + .5) * step_ / len, f = fract(x / step_); bool top = l.y > y0 + 13.;
                float2 e = float2(f, top ? (l.y - y0 - 13.) / 9. : (l.y - y0) / 13.);
                float on = k < go ? 1. : 0., bev = smoothstep(.02, .14, min(f, 1 - f)) * smoothstep(0., .10, min(e.y, 1 - e.y));
                float3 fill = mix(float3(1., .20, .55), hue, k) ;
                if (a.x == 2) fill = float3(.55, .05, .07);
                float run = a.x == 0 ? pow(.5 + .5 * cos((k * 9. - T * .55) * 6.2831853 / 3.), 18.) : 0;
                float3 col = on > 0 ? fill * (top ? .95 : .50 + .25 * e.y) * (1 + .5 * run) : float3(.075, .065, .15) * (top ? 1.5 : .8) + hue * run * (a.y < 0 ? .5 : .10);
                c = mix(c, col, bev);
                c += fill * on * (1 - bev) * .12;
            }
            // It mirrors in the plate below.
            if (x > 0 && x < len * go && l.y < y0) c += hue * .20 * exp((l.y - y0) / 5.);
            // The gate.
            float2 z = l - float2(len + 31., y0 + 6.); 
            float ring = max(abs(z.x + z.y * .10) / 23., (z.y - 8.) / 56.);
            if (ring < 1 && z.y > 0) {
                float inner = max(abs(z.x + z.y * .10) / 13., (z.y - 8.) / 46.);
                float2 e = fract(z / 5.); float bev = arcadeBevel(e), lit_ = a.x == 1 ? 1. : .30 + .12 * sin(T * 1.3 + floor(z.y / 5.) * .6);
                if (inner > 1) c = mix(float3(.05, .04, .10), hue * (lit_ + .5 * step(.7, hash2(floor(z / 5.) + i))), .75) * bev;
                else c = mix(c, hue * (.10 + .30 * lit_ * (.5 + .5 * sin(z.y * .35 - T * 2.2 + sin(z.x * .4)))), .7);
            }
            // Its ship. Only the box around it is looked at.
            float hover = sin(T * 1.3 + b.x * 40.), sick = a.x == 2 ? 1. : 0.;
            float2 mid = float2(clamp(go * len, 40., len - (a.x == 1 ? -18. : 20.)), y0 + 47. + (tall > 112. ? 6. : 0.) + hover * 2.2 * (1 - sick) - sick * 9.);
            float2 o = l - mid;
            float scale = 1.72;
            float3 fwd = normalize(float3(.94, .02 - .22 * sick, -.42 + .10 * sin(T * .7 + b.x * 9.))), across = normalize(cross(float3(0, 1, 0), fwd)), up = cross(fwd, across);
            float roll = .16 * sin(T * .9 + b.x * 20.) + .55 * sick; float3 r2 = across * cos(roll) + up * sin(roll); up = up * cos(roll) - across * sin(roll); across = r2;
            float3 look = normalize(float3(0, -.50, 1));
            float3 right = float3(1, 0, 0), upward = cross(look, right);
            if (abs(o.x) < 72. && abs(o.y) < 54.) {
                float3 e = (right * o.x + upward * o.y) / scale - look * 90.;
                int which = a.x == 3 ? 3 : b.x < .5 || a.x == 2 ? 1 : b.x < .75 ? 2 : 1; int4 mm = arcadeModel(which);
                float3 lo2 = float3(dot(e, across), dot(e, up), dot(e, fwd)) + float3(mm.xyz) * .5, ld = float3(dot(look, across), dot(look, up), dot(look, fwd));
                float4 an = which == 2 ? float4(6. * sin(T * 3.), 0, 0, 0) : which == 3 ? float4(0, 2., -T * 1.4, 0) : float4(0);
                arcadeHit hit;
                if (arcadeCast(v, lo2, ld, mm, an, 170, hit)) {
                    float3 nn = across * hit.n.x + up * hit.n.y + fwd * hit.n.z;
                    float3 tint = .5 + .5 * cos(6.2831853 * (b.x * 3. + float3(0, .33, .67)));
                    c = arcadeSkin(hit, nn, look, mix(hue, tint, .35), scale, .5 + .5 * sin(T * 9.), lit) * mix(1.25, .42, sick);
                }
            }
            if (a.x == 0) {
                // The engines' light on the lane.
                float2 e = o + float2(46., 0.); c += float3(1., .45, .12) * exp(-dot(e * float2(.05, .11), e * float2(.05, .11))) * (.50 + .1 * sin(T * 11.));
            }
            if (sick > 0) { float2 e = o - float2(-6., 18.); float smoke = noise2(float2(e.x * .10 + sin(e.y * .1), e.y * .07 - T * 1.1)); c = mix(c, float3(.16, .08, .10), smoothstep(.45, .9, smoke) * exp(-pow(e.x / (7. + max(e.y, 0.) * .35), 2.)) * smoothstep(-6., 6., e.y) * smoothstep(40., 10., e.y) * .8); c += float3(1., .25, .06) * exp(-dot(o, o) / 160.) * (.35 + .25 * noise2(float2(T * 6., 2.))); }
            // Little helpers fly along.
            int team = min(int(a.w), 6);
            for (int j = 0; j < team; j++) {
                float2 h2 = o - float2(-74. - 27. * j, 8. * sin(T * 1.1 + j * 1.7) + (j % 2 ? 12. : -2.));
                if (abs(h2.x) < 15. && abs(h2.y) < 15. && mid.x - 74. - 27. * j > -20.) {
                    float3 e = (right * h2.x + upward * h2.y) / 1.9 - look * 30.; int4 mm = arcadeModel(4); arcadeHit hit;
                    if (arcadeCast(v, float3(dot(e, across), dot(e, up), dot(e, fwd)) + float3(mm.xyz) * .5, float3(dot(look, across), dot(look, up), dot(look, fwd)), mm, float4(0), 40, hit)) {
                        float3 nn = across * hit.n.x + up * hit.n.y + fwd * hit.n.z; c = arcadeSkin(hit, nn, look, float3(1., .30, .6), 1.9, .8, lit) * 1.3; }
                }
            }
        }
        if (many == 0) {
            // Nobody plays: a ship waits over the sea.
            float2 o = px - float2(960., 560. + 7. * sin(T * .8)); 
            if (abs(o.x) < 330. && abs(o.y) < 200.) {
                float a = T * .25; float3 fwd = float3(sin(a), 0, cos(a)), across = float3(cos(a), 0, -sin(a)), up = float3(0, 1, 0), look = normalize(float3(0, -.42, 1)), upward = cross(look, float3(1, 0, 0));
                float3 e = (float3(1, 0, 0) * o.x + upward * o.y) / 7. - look * 100.; int4 mm = arcadeModel(1); arcadeHit hit;
                if (arcadeCast(v, float3(dot(e, across), dot(e, up), dot(e, fwd)) + float3(mm.xyz) * .5, float3(dot(look, across), dot(look, up), dot(look, fwd)), mm, float4(0), 170, hit))
                    c = arcadeSkin(hit, across * hit.n.x + up * hit.n.y + fwd * hit.n.z, look, float3(.1, .8, 1.), 7., .5, lit);
            }
        }
        // The words, with guns that miss a little at the rim.
        float2 miss = p * dot(p, p) * .0011;
        float4 a = sheet(words, at); float r = sheet(words, at + miss).r, b = sheet(words, at - miss).b;
        c = c * (1 - a.a) + float3(r, a.g, b) * 1.12;
        c = arcadeMask(in.at * size * u.time.w, c, .13);
        c *= 1 - .42 * smoothstep(-.16, 0., edge);
        float3 mirror = arcadeHall(normalize(reflect(float3(q * .6, 1), normalize(float3(-q * .9, -1)))));
        c += mirror * (.006 + .05 * smoothstep(-.09, 0., edge));
        return float4(mix(float3(.006, .006, .010) + float3(.12, .05, .14) * exp(-max(edge, 0.) * 90.), c, smoothstep(.0012, -.0012, edge)), 1);
    }

    vertex Dust arcadeDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float i = float(iid), t = u.time.x; float4 r = float4(hash1(i * .731 + 1.), hash1(i * .417 + 7.), hash1(i * .293 + 13.), hash1(i * .619 + 29.));
        float3 hue = r.w < .34 ? float3(1., .22, .55) : r.w < .62 ? float3(.12, .80, 1.) : r.w < .9 ? float3(1., .66, .18) : float3(1., .95, .85);
        float2 at = float2(0), size = float2(3), way = float2(1, 0), base = u.frame.xy; float3 c = float3(0); float show = 0;
        float2 tumble = float2(cos(t * (2. + 9. * r.x) + i), sin(t * (2. + 9. * r.x) + i));
        if (u.kind.x == enter) {
            if (t < 2.7) {
                if (iid < 2600) {
                    // Sparks that the coin loses.
                    float when = r.x * 1.7, x = t - when;
                    if (x > 0 && x < .9) {
                        float3 k = arcadeCoinAt(when, u); float a = r.y * 6.2831853;
                        at = k.xy - base + float2(cos(a), sin(a)) * k.z * .95 + (float2(cos(a), sin(a)) * 260. * r.z + float2(0, 160.)) * x - float2(0, 900.) * x * x;
                        size = float2(2.2 + 3. * r.w) * (1 - x / .9); c = float3(1., .62, .22) * 1.3 * exp(-x * 2.5); show = 1; way = tumble;
                    }
                } else if (iid < 5200 && t > 1.74) {
                    float x = t - 1.74, a = r.y * 6.2831853, v = 2400. * pow(r.z, .9);
                    at = u.origin.xy - base + float2(cos(a), sin(a)) * v * (1 - exp(-x * 2.6)) / 2.6 - float2(0, 520.) * x * x;
                    size = float2(3. + 6. * r.w) * saturate(1 - x / .95); c = mix(float3(1., .35, .1), float3(1., .8, .4), r.x) * 1.5; show = 1; way = tumble;
                }
            } else if (t > 4.8 && t < 6.5 && iid < 5400) {
                // The glass of this screen, in pieces, past the eye.
                float x = t - 4.8; float2 p = (float2(fmod(i, 120.), floor(i / 120.)) + float2(hash1(i + u.count.z * 91.), r.w)) / float2(120., 45.);
                float2 q = (p - .5) * u.frame.zw; float late = length(q) / 1080. * .26 + r.x * .16; x -= late;
                if (x > 0) {
                    float near = 1 - x * (.7 + 1.7 * r.y);
                    if (near > .09) { at = u.frame.zw * .5 + (q + (r.zw - .5) * 260. * x) / near - float2(0, 240.) * x * x; size = float2(2. + 5.5 * r.z * r.z) / near; way = tumble; c = hue * (.30 + .75 * r.x) * smoothstep(.09, .35, near) * smoothstep(1.35, .5, x); show = 1; }
                }
            } else if (t >= 6.5 && t < 8.1 && iid < 3000) {
                // Bits that rush by.
                float x = t - 4.8, z = 1 - fract(r.z + x * (.6 + .25 * x)); float3 p = float3((r.x < .5 ? -1. : 1.) * (2. + 56. * abs(r.x - .5)), (r.y - .3) * 16., z * 100. - 30.);
                float2 a = arcadeSpot(normalize(p), u, arcadeLevel(u, .42), 0.), b = arcadeSpot(normalize(p + float3(0, 0, 3.5)), u, arcadeLevel(u, .42), 0.);
                at = (a + b) * .5; way = a - b; size = float2(max(length(a - b) * .5, 1.5), 1. + 30. / max(length(p), 5.)); c = mix(float3(1., .55, .4), float3(.4, .8, 1.), step(.6, r.w)) * smoothstep(70., 30., p.z) * smoothstep(2., 8., length(p)) * .55 * (1 - .75 * smoothstep(2.2, 3., x)); show = length(a - b) < 900. ? 1 : 0;
            } else if (t > 7.98 && iid < 5200) {
                // The high score: gold and neon over all screens, and it falls.
                float x = t - 7.98, a = r.y * 6.2831853, v = 5400. * pow(r.z, .72);
                float2 from = iid % 2 ? u.origin.xy : u.frame.xy + u.frame.zw * float2(.5, .55);
                if (iid % 2 == 0) v *= .55;
                at = from - base + float2(cos(a), sin(a) * .8) * v * (1 - exp(-x * 1.9)) / 1.9 - float2(0, 380.) * x * x;
                size = float2(2.5 + 6.5 * r.w * r.w) * saturate((1.42 - x) * 2.2); c = hue * (.5 + .7 * r.x) * (.7 + .5 * sin(t * 20. + i)); way = tumble; show = x < 1.4 ? 1 : 0;
            }
        } else if (u.kind.x == away) {
            float T = arcadeWalk(u);
            arcadeStage s = arcadeFlight(T);
            if (iid < 1200) {
                // Fine spray and embers in the air we fly through.
                float z = 1 - fract(r.z + T * .115); float3 p = float3((r.x - .5) * 90., -s.alt * .8 + r.y * 14., z * 60. - 6.);
                if (s.space > .5) p.y = (r.y - .4) * 40.;
                float2 a = arcadeSpot(normalize(p), u, arcadeLevel(u, .40 + .02 * sin(T * .11)), s.roll), b = arcadeSpot(normalize(p + float3(0, 0, .30)), u, arcadeLevel(u, .40 + .02 * sin(T * .11)), s.roll);
                at = (a + b) * .5; way = a - b; size = float2(clamp(length(a - b) * .5, .9, 60.), clamp(9. / length(p), .9, 2.4)); float3 low = arcadeHaze(.7, s);
                c = mix(low * 1.6 + .05, float3(.4, .7, 1.), s.space) * .30 * smoothstep(60., 30., length(p)) * smoothstep(1.5, 9., length(p)); show = length(a - b) < 300. ? 1 : 0;
            } else if (iid < 4000) {
                // What is left of a ship that was hit.
                int k = int(iid) % 7; arcadeFoe o = arcadeFoeAt(k, T, s.war); float P = 11. + k * 2.7, x = (o.f - .82) * P;
                float q = T / P + hash1(k + 3.), h2 = hash1(floor(q) * 3.3 + k * 9.1);
                if (x > 0 && x < 1.9 && h2 * .9 + .1 <= s.war) {
                    arcadeFoe b = arcadeFoeAt(k, T - x, s.war); float a = r.y * 6.2831853, z = r.z * 2 - 1, m = sqrt(1 - z * z);
                    float3 p = b.at + float3(cos(a) * m, z, sin(a) * m) * (1.5 + 7. * r.x) * (1 - exp(-x * 2.2)) + normalize(b.way) * x * 4. - float3(0, 1.2 * x * x, 0);
                    at = arcadeSpot(normalize(p), u, arcadeLevel(u, .40 + .02 * sin(T * .11)), s.roll); size = float2(.09 / arcadePx / length(p)) * (.5 + r.w); size = max(size, 1.2); way = tumble;
                    c = mix(mix(float3(1.4, 1.1, .7), float3(1.2, .4, .1), saturate(x * 1.6)), o.tint, .3) * saturate(1.9 - x) * 1.2; show = 1;
                }
            }
            c *= smoothstep(1.2, 3., t);
        } else if (u.kind.x == wake) {
            float x = t - r.x * .5; float a = r.y * 6.2831853;
            if (iid < 3000 && x > 0 && x < 1.5) { at = u.origin.xy - base + float2(cos(a), sin(a)) * (u.origin.z * .85 * saturate(x / 1.5) + 60.) * (.6 + .4 * r.z); size = float2(2. + 4. * r.w); way = tumble; c = hue * .7 * (1.5 - x); show = 1; }
        } else if (u.kind.x == done) {
            if (iid < 1500) {
                float a = r.y * 6.2831853, v = 1700. * pow(r.z, .9), x = t;
                at = u.origin.xy - base + float2(cos(a), sin(a) * .75 + .15) * v * (1 - exp(-x * 2.4)) / 2.4 * 1.6 - float2(0, 230.) * x * x;
                size = float2(2.5 + 6. * r.w * r.w) * saturate(1.5 - x * (.5 + .5 * r.x)); c = hue * 1.1; way = tumble; show = x < 2.6 ? 1 : 0;
            } else if (iid < 2100) {
                // The rest rises with the points.
                float x = t - 2.3 - r.x * .4; if (x > 0) { at = u.origin.xy - base + float2((r.y - .5) * 900., (r.z - .5) * 180. + 60. * x + 900. * x * x); size = float2(2. + 4. * r.w) * saturate(1.1 - x); way = tumble; c = float3(1., .7, .25); show = 1; }
            }
        } else if (u.kind.x == alert && iid < 900) {
            float x = t - .22 - r.x * .1, a = r.y * 3.14159, v = 200. + 900. * r.z;
            if (x > 0 && x < 1.8) { at = u.origin.xy - base + float2((r.w - .5) * 800., 30.) + float2(cos(a), sin(a)) * v * x * .6 - float2(0, 900.) * x * x; size = float2(2.5 + 5. * r.w) * saturate(1.6 - x); way = tumble; c = float3(1., .16, .08) * 1.2; show = 1; }
        } else if (u.kind.x == ping && iid < 700) {
            float x = t - .36 - r.w * .04; float2 h = u.from.zw;
            if (x > 0 && x < 1.) {
                float k = r.x * 4.; float2 e = k < 1 ? float2(r.y * 2 - 1, 1) : k < 2 ? float2(r.y * 2 - 1, -1) : k < 3 ? float2(1, r.y * 2 - 1) : float2(-1, r.y * 2 - 1);
                float2 out = k < 2 ? float2(0, e.y) : float2(e.x, 0);
                at = u.origin.xy - base + e * h + out * (60. + 420. * r.z) * (1 - exp(-x * 4.)) * .6 - float2(0, 260.) * x * x; size = float2(2. + 4.5 * r.z) * (1 - x); way = tumble; c = hue; show = 1;
            }
        } else if (u.kind.x == act && t < 1.6 && iid < 800) {
            float x = t - .15, a = r.y * 6.2831853; if (x > 0) { at = u.frame.zw * .5 + float2(cos(a) * 1.6, sin(a)) * (150. + 800. * r.z) * (1 - exp(-x * 3.)); size = float2(2. + 5. * r.w) * saturate(1.4 - x); way = tumble; c = hue * .8; show = 1; }
        }
        if (show > 0 && (any(at < -120.) || any(at > u.frame.zw + 120.))) show = 0;
        return piece(vid, at, size, way, float4(c, show), u);
    }
    // A small block, not a ball: three faces with their own light.
    fragment float4 arcadeDustLight(Dust in [[stage_in]]) {
        float2 p = in.at; float edge = max(abs(p.x), abs(p.y));
        float face = p.y > .38 + p.x * .22 ? 1.25 : p.x > .45 ? .42 : .78;
        return float4(in.color.rgb * face * smoothstep(1., .82, edge), 0);
    }
    """
}
