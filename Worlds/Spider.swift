import AppKit

// Spider: hanging on silk over a night city. Threads tie the open windows to the projects of the AIs.

extension World {
    static var spider: World {
        var one = World(key: "spider", color: NSColor(srgbRed: 0.62, green: 0.86, blue: 1, alpha: 1), second: NSColor(srgbRed: 1, green: 0.70, blue: 0.36, alpha: 1),
                        board: "Web of Windows", shader: spiderLook)
        one.hello = "The web is up, and you are at the center of it."
        one.voice = (0.92, 0.47)
        (one.enter, one.wake, one.done, one.alert, one.ping, one.act) = (9.6, 3.2, 3.4, 3.4, 1.6, 7)
        one.opens = 4.75
        (one.backRate, one.panelRate) = (18, 30)
        one.glow = ([0.75, 0.42], [0.35, 0.25], [0.5, 0.28])
        one.dust = [.show: 9000, .back: 700, .panel: 900]
        one.sounds = SpiderSound.all
        one.marks = { place, content, power, size in
            guard let web = power as? SpiderPower else { return [] }
            return place == .panel ? web.board(content, size).marks : place == .show ? web.ties : []
        }
        one.write = { canvas, content, power in (power as? SpiderPower)?.write(canvas, content) }
        one.power = { SpiderPower($0) }
        return one
    }
}

// MARK: - What it does

/// Finds which windows belong to which project.
@MainActor final class SpiderPower: Power {
    struct Window: Sendable { var app: String; var title: String; var frame: CGRect }
    private var windows: [Window] = [], names: [(project: String, title: String, state: Float)] = []
    private var isReading = false, read = -100.0, isMadeUp = false, mayRead = true
    private var laid: (key: String, board: Layout)?
    /// Only in checks.
    private var madeUp: [Agents.Session]?
    private(set) var ties: [SIMD4<Float>] = []
    private let queue = DispatchQueue(label: "look.spider", qos: .utility)
    /// Checks must not see the user's windows.
    private var isLive: Bool { host is LookAndGrab }

    override func start() { if !isLive { makeUp() } }
    override func stop() { (windows, ties, laid) = ([], [], nil) }

    override func update(_ content: Board.Content) {
        names = content.sessions.map { ($0.project, $0.title, Self.state($0)) }
        tie()
        let now = CACurrentMediaTime()
        guard isLive, !isMadeUp, !isReading, now - read > 4 else { return }
        (isReading, read) = (true, now)
        // The first screen is where both ways to count begin.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        mayRead = AXIsProcessTrusted()
        let withTitles = mayRead
        queue.async { [weak self] in
            let new = Self.open(top: top, withTitles: withTitles)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.isReading = false
                self.windows = new
                self.tie()
            } }
        }
    }
    static func state(_ one: Agents.Session) -> Float { one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2 }

    /// All open windows, in AppKit's coordinates. Titles stay in memory and are only compared.
    nonisolated private static func open(top: CGFloat, withTitles: Bool) -> [Window] {
        let me = ProcessInfo.processInfo.processIdentifier, all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var found: [(pid: pid_t, app: String, frame: CGRect)] = []
        for one in all.prefix(150) {
            guard one[kCGWindowLayer as String] as? Int == 0, let pid = one[kCGWindowOwnerPID as String] as? pid_t, pid != me, (one[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let bounds = one[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 160, frame.height > 110 else { continue }
            found.append((pid, one[kCGWindowOwnerName as String] as? String ?? "", frame))
            if found.count == 32 { break }
        }
        var titles: [pid_t: [(String, CGRect)]] = [:]
        // An app that hangs must not hold this up for long.
        let until = Date().addingTimeInterval(1.5)
        if withTitles {
            for pid in Set(found.map(\.pid)) where Date() < until {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                guard let list = value(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
                for window in list.prefix(12) where Date() < until {
                    AXUIElementSetMessagingTimeout(window, 0.2)
                    guard let title = value(window, kAXTitleAttribute) as? String, let place = value(window, kAXPositionAttribute), let extent = value(window, kAXSizeAttribute),
                          CFGetTypeID(place) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID() else { continue }
                    var origin = CGPoint.zero, size = CGSize.zero
                    AXValueGetValue(place as! AXValue, .cgPoint, &origin)
                    AXValueGetValue(extent as! AXValue, .cgSize, &size)
                    titles[pid, default: []].append((title, CGRect(origin: origin, size: size)))
                }
            }
        }
        return found.map { one in
            func far(_ b: CGRect) -> CGFloat { abs(b.minX - one.frame.minX) + abs(b.minY - one.frame.minY) + abs(b.width - one.frame.width) + abs(b.height - one.frame.height) }
            let best = titles[one.pid]?.min { far($0.1) < far($1.1) }
            return Window(app: one.app, title: best.map { far($0.1) < 24 ? $0.0 : "" } ?? "",
                          frame: CGRect(x: one.frame.minX, y: top - one.frame.maxY, width: one.frame.width, height: one.frame.height))
        }
    }
    nonisolated private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    // MARK: Who belongs together

    /// The title has the project's name as words of its own, or the start of the AI's title.
    private func project(of window: Window) -> (name: String, state: Float)? {
        let title = window.title.lowercased()
        guard !title.isEmpty else { return nil }
        for one in names {
            let project = one.project.lowercased(), session = one.title.lowercased().prefix(28)
            if session.count >= 10, title.contains(session) { return (one.project, best(one.project)) }
            guard project.count >= 3, let place = title.range(of: project) else { continue }
            let before = place.lowerBound == title.startIndex ? nil : title[title.index(before: place.lowerBound)], after = place.upperBound == title.endIndex ? nil : title[place.upperBound]
            if !(before?.isLetter ?? false), !(after?.isLetter ?? false) { return (one.project, best(one.project)) }
        }
        return nil
    }
    /// An error is told first, then work, then what is done.
    private func best(_ project: String) -> Float {
        let all = names.filter { $0.project == project }.map(\.state)
        return [2, 0, 3, 1].first { all.contains($0) } ?? 1
    }
    /// Parts of a title, as apps write them: "main.swift — shop".
    private func parts(_ window: Window) -> Set<String> {
        var text = window.title
        for mark in [" \u{2014} ", " \u{2013} ", " | ", " \u{00b7} "] { text = text.replacingOccurrences(of: mark, with: " - ") }
        return Set(text.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { $0.count >= 3 && $0 != window.app.lowercased() })
    }
    /// Windows by project. Those without an AI count if they share a part of their titles.
    private func groups() -> [(name: String?, state: Float, windows: [Window])] {
        var known: [String: [Window]] = [:], order: [String] = [], rest: [Window] = []
        for window in windows {
            if let found = project(of: window) {
                if known[found.name] == nil { order.append(found.name) }
                known[found.name, default: []].append(window)
            } else { rest.append(window) }
        }
        var all: [(name: String?, state: Float, windows: [Window])] = order.map { ($0, best($0), known[$0]!) }
        while let first = rest.first {
            let mine = parts(first), same = rest.filter { !parts($0).isDisjoint(with: mine) }
            rest.removeFirst()
            guard same.count > 1 else { continue }
            rest.removeAll { one in same.contains { $0.frame == one.frame && $0.title == one.title } }
            all.append((nil, 4, same))
        }
        return all
    }

    /// Threads between the real windows. Two marks for each: from, to; what the AI does, a number of its own, when it flies, 0.
    private func tie() {
        var new: [SIMD4<Float>] = [], count = 0
        for group in groups() where group.windows.count > 1 {
            let all = group.windows.prefix(8).sorted { $0.frame.midX < $1.frame.midX }
            var pairs = zip(all, all.dropFirst()).map { ($0, $1) }
            if all.count > 2 { pairs.append((all[0], all[all.count - 1])) }
            for (a, b) in pairs where count < 24 {
                let from = Self.edge(of: a.frame, to: b.frame), to = Self.edge(of: b.frame, to: a.frame)
                new.append(SIMD4(Float(from.x), Float(from.y), Float(to.x), Float(to.y)))
                new.append(SIMD4(group.state, World.seed("\(count)"), Float(count) * 0.16, 0))
                count += 1
            }
        }
        ties = new
        laid = nil
    }
    /// The point on the edge of a window that looks at another one.
    private static func edge(of a: CGRect, to b: CGRect) -> CGPoint {
        let d = CGPoint(x: b.midX - a.midX, y: b.midY - a.midY), k = min(a.width / 2 / max(abs(d.x), 1), a.height / 2 / max(abs(d.y), 1))
        return CGPoint(x: a.midX + d.x * min(k, 1), y: a.midY + d.y * min(k, 1))
    }

    // MARK: Commands

    override var commands: [Command] {
        [Command(title: "Show the Web", heard: ["show the web", "show me the web", "show my web"]) { [weak self] in self?.show() }]
    }
    private func show() {
        let all = groups(), tied = all.filter { $0.windows.count > 1 }, count = tied.reduce(0) { $0 + $1.windows.count }, single = all.count - tied.count
        if tied.isEmpty {
            let words = isLive && !mayRead ? "I need the Accessibility permission to see which windows belong together."
                : single > 0 ? "Each project has only one window open, so there is nothing to tie." : "No open windows belong to the same project."
            host.tell(words)
            host.speak(words)
            return
        }
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.sound("web", volume: 0.6)
        host.speak("\(count) windows hang together in \(tied.count) project\(tied.count == 1 ? "" : "s").")
    }

    // MARK: Checks

    override func pretend(_ what: String) {
        switch what {
        case "alone": (windows, isMadeUp) = ([], true)
        case "many": makeUp(many: true)
        case "show": show()
        case "none": madeUp = []
        case "one": madeUp = [.init(id: "a1", title: "Fix the login screen", project: "shop", state: .working, date: Date(), left: 1300, progress: 0.35, doing: "Edits LoginView.swift")]
        case "twelve":
            let states: [Agents.State] = [.working, .finished, .working, .stopped]
            madeUp = (0..<12).map { .init(id: "m\($0)", title: "Task number \($0 + 1) with quite a long title that does not fit in one line", project: ["shop", "site", "billing", "a-project-with-a-long-name", "tools"][$0 % 5], state: states[$0 % 4], date: Date().addingTimeInterval(-600), left: 900, progress: Double($0) / 12, doing: "Runs the tests") }
        default: makeUp()
        }
        if let madeUp { names = madeUp.map { ($0.project, $0.title, Self.state($0)) } }
        tie()
    }
    private func makeUp(many: Bool = false) {
        isMadeUp = true
        let apps = [("Xcode", "LoginView.swift \u{2014} shop"), ("Safari", "shop \u{2013} Pull requests"), ("Terminal", "site \u{2014} npm run dev"), ("Safari", "site \u{2014} Front page"), ("Preview", "billing invoice.pdf"),
                    ("Terminal", "billing \u{2014} psql"), ("Mail", "Inbox"), ("Figma", "site - Pictures"), ("Notes", "Shopping list"), ("Calendar", "December"), ("Music", "Songs"), ("Messages", "Studio")]
        windows = []
        var next = 0
        for (index, screen) in host.screens.enumerated() {
            let f = screen.frame, few: [CGRect] = index % 3 == 1 ? [CGRect(x: 0.06, y: 0.10, width: 0.52, height: 0.74), CGRect(x: 0.5, y: 0.2, width: 0.42, height: 0.66)] : index % 3 == 2 ? [] : [CGRect(x: 0.12, y: 0.14, width: 0.62, height: 0.7)]
            let places = many ? few + [CGRect(x: 0.02, y: 0.5, width: 0.4, height: 0.45), CGRect(x: 0.55, y: 0.05, width: 0.4, height: 0.4)] : few
            for one in places {
                windows.append(Window(app: apps[next % apps.count].0, title: apps[next % apps.count].1, frame: CGRect(x: f.minX + one.minX * f.width, y: f.minY + one.minY * f.height, width: one.width * f.width, height: one.height * f.height)))
                next += 1
            }
        }
    }

    // MARK: The live screen

    /// Where everything is on the live screen, in points, and what the shader gets of it.
    struct Layout {
        struct Row { var session: Agents.Session; var y: CGFloat; var state: Float }
        struct Knot { var name: String; var y: CGFloat; var state: Float }
        struct Node { var app: String; var at: CGPoint; var isTied: Bool }
        var marks: [SIMD4<Float>] = [], rows: [Row] = [], knots: [Knot] = [], nodes: [Node] = [], more: [(CGPoint, Int)] = []
        var step: CGFloat = 0, high: CGFloat = 1080
    }
    static let knotX: CGFloat = 935, rowX: CGFloat = 1120, endX: CGFloat = 1866

    func board(_ content: Board.Content, _ size: CGSize) -> Layout {
        var content = content
        if let madeUp { content.sessions = madeUp }
        let key = "\(size) \(windows.count) " + content.sessions.prefix(12).map { "\($0.id)\(Self.state($0))\($0.progress ?? -1)" }.joined()
        if let laid, laid.key == key { return laid.board }
        let new = lay(content, size)
        laid = (key, new)
        return new
    }
    private func lay(_ content: Board.Content, _ size: CGSize) -> Layout {
        let unit = min(size.width / 1920, size.height / 1080), high = size.height / unit
        var board = Layout()
        board.high = high
        // The AIs of one project hang next to each other.
        var order: [String] = []
        for one in content.sessions.prefix(12) where !order.contains(one.project) { order.append(one.project) }
        let sessions = order.flatMap { name in content.sessions.prefix(12).filter { $0.project == name } }
        board.step = min(150, (high - 110) / CGFloat(max(sessions.count, 1)))
        let top = high / 2 + board.step * CGFloat(sessions.count) / 2 - board.step + 6
        board.rows = sessions.enumerated().map { .init(session: $1, y: top - CGFloat($0) * board.step, state: Self.state($1)) }
        board.knots = order.map { name in
            let mine = board.rows.filter { $0.session.project == name }
            return .init(name: name, y: mine.map(\.y).reduce(0, +) / CGFloat(mine.count) + 10, state: best(name))
        }
        // A small map of the screens. Higher than it is in truth, so that the names have room.
        let screens = host.screens.map(\.frame), whole = screens.dropFirst().reduce(screens.first ?? CGRect(x: 0, y: 0, width: 1, height: 1)) { $0.union($1) }
        let wide = min(CGFloat(740), 460 * whole.width / whole.height), tall = min(CGFloat(430), 2.2 * wide * whole.height / whole.width), left = CGFloat(62), low = high * 0.5 - tall / 2 - 34
        func onMap(_ p: CGPoint) -> CGPoint { CGPoint(x: left + (p.x - whole.minX) / whole.width * wide, y: low + (p.y - whole.minY) / whole.height * tall) }
        let places = screens.map { frame -> CGRect in let a = onMap(frame.origin), b = onMap(CGPoint(x: frame.maxX, y: frame.maxY)); return CGRect(x: a.x + 4, y: a.y + 4, width: b.x - a.x - 8, height: b.y - a.y - 8) }
        var links: [(CGPoint, CGPoint, Float)] = []
        for (index, place) in places.enumerated() {
            let here = windows.filter { window in screens.firstIndex { $0.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) } == index }
            // The same app for the same project is one node.
            var nodes: [(window: Window, project: (name: String, state: Float)?, count: Int)] = []
            for one in here {
                let mine = project(of: one)
                if let k = nodes.firstIndex(where: { $0.window.app == one.app && $0.project?.name == mine?.name }) { nodes[k].count += 1 } else { nodes.append((one, mine, 1)) }
            }
            let most = max(1, Int((place.height - 14) / 36)), shown = nodes.sorted { ($0.project == nil ? 1 : 0) < ($1.project == nil ? 1 : 0) }.prefix(most)
            var taken: [CGFloat] = []
            for one in shown.sorted(by: { $0.window.frame.midY > $1.window.frame.midY }) {
                let true_ = onMap(CGPoint(x: one.window.frame.midX, y: one.window.frame.midY))
                // Names stand below each other, as near to the true place as they can.
                let slots = (0..<most).map { place.maxY - 25 - CGFloat($0) * (place.height - 14) / CGFloat(most) }.filter { !taken.contains($0) }
                guard let y = slots.min(by: { abs($0 - true_.y) < abs($1 - true_.y) }) else { continue }
                taken.append(y)
                let at = CGPoint(x: place.maxX - 34 + (true_.x - place.minX) / place.width * 16, y: y)
                board.nodes.append(.init(app: one.window.app + (one.count > 1 ? " \u{00d7}\(one.count)" : ""), at: at, isTied: one.project != nil))
                if let project = one.project, let knot = board.knots.first(where: { $0.name == project.name }) { links.append((at, CGPoint(x: Self.knotX, y: knot.y), project.state)) }
            }
            if nodes.count > shown.count { board.more.append((CGPoint(x: place.minX + 40, y: place.minY + 8), nodes.count - shown.count)) }
        }
        links = Array(links.prefix(24))
        let k = Float(unit)
        func mark(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) * k }
        board.marks = [SIMD4(Float(board.rows.count), Float(links.count), Float(board.nodes.count), Float(places.count)), mark(Self.knotX, high * 0.5, Self.rowX, Self.endX),
                       mark(560, high - 128, 20 + 22 * content.processor, 0), mark(726, high - 128, 20 + 22 * content.memory, 0)]
        for row in board.rows {
            let knot = board.knots.first { $0.name == row.session.project }!
            board.marks += [mark(Self.knotX, knot.y, Self.rowX, row.y), SIMD4(row.state, Float(row.session.progress ?? -1), World.seed(row.session.id), Float(board.step) * k)]
        }
        for (a, b, state) in links { board.marks += [mark(a.x, a.y, b.x, b.y), SIMD4(state, World.seed("\(a.x)\(a.y)"), 0, 0)] }
        board.marks += board.nodes.map { mark($0.at.x, $0.at.y, $0.isTied ? 9 : 6, 0) }
        board.marks += places.map { mark($0.midX, $0.midY, $0.width / 2, $0.height / 2) }
        return board
    }

    func write(_ canvas: Canvas, _ content: Board.Content) {
        let board = board(content, canvas.size), unit = canvas.unit, high = board.high, now = content.now
        canvas.context.saveGState()
        canvas.context.scaleBy(x: unit, y: unit)
        defer { canvas.context.restoreGState() }
        let white = NSColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1), soft = NSColor(srgbRed: 0.72, green: 0.80, blue: 0.88, alpha: 1)
        func tint(_ state: Float) -> NSColor {
            switch state {
            case 0: NSColor(srgbRed: 0.58, green: 0.90, blue: 1, alpha: 1)
            case 1: NSColor(srgbRed: 0.62, green: 1, blue: 0.78, alpha: 1)
            case 2: NSColor(srgbRed: 1, green: 0.50, blue: 0.42, alpha: 1)
            default: NSColor(srgbRed: 0.84, green: 0.80, blue: 1, alpha: 1)
            }
        }
        // The time, and what the day has.
        canvas.text(Say.clock(now), Canvas.font(112, .thin), white, x: 56, y: high - 150)
        canvas.text(Say.day(now), Canvas.font(27, .regular), soft, x: 62, y: high - 194)
        for (x, name, share) in [(CGFloat(560), "Processor", content.processor), (726, "Memory", content.memory)] {
            canvas.text(Say.percent(share), Canvas.font(26, .medium), white, x: x, y: high - 208, .center)
            canvas.text(name, Canvas.font(18), soft, x: x, y: high - 232, .center)
        }
        for node in board.nodes { canvas.text(node.app, Canvas.font(18, node.isTied ? .semibold : .regular), node.isTied ? white : soft, x: node.at.x - 15, y: node.at.y - 6, .right, wide: 134) }
        for (at, count) in board.more { canvas.text("+\(count)", Canvas.font(18, .medium), soft, x: at.x, y: at.y, .right) }
        var y = 176.0
        canvas.text("Next", Canvas.font(20, .semibold), soft, x: 62, y: y)
        if content.events.isEmpty { canvas.text(content.knowsCalendar ? "Nothing more today" : "No calendar", Canvas.font(24), soft, x: 62, y: y - 38) }
        for event in content.events.prefix(3) {
            y -= 38
            canvas.text(Say.time(event.start), Canvas.font(24, .medium), NSColor(srgbRed: 1, green: 0.80, blue: 0.52, alpha: 1), x: 62, y: y)
            canvas.text(event.title, Canvas.font(24), white, x: 200, y: y, wide: 590)
        }
        // The projects, where the threads meet.
        for knot in board.knots { canvas.text(knot.name, Canvas.font(21, .semibold), tint(knot.state), x: Self.knotX + 2, y: knot.y + 20, .center, wide: 170) }
        let isTight = board.step < 100, wide = Self.endX - Self.rowX - 6
        for row in board.rows {
            let one = row.session, title = CGFloat(isTight ? 25 : 28)
            var line = Say.state(one, at: now)
            line = line.prefix(1).uppercased() + line.dropFirst()
            if let progress = one.progress, one.state == .working { line += " \u{00b7} " + Say.percent(progress) }
            var base = row.y + 13
            if !isTight, let doing = one.doing, one.state == .working {
                canvas.text(doing, Canvas.font(20), soft, x: Self.rowX, y: base, wide: wide)
                base += 28
            }
            canvas.text(line, Canvas.font(20, .medium), tint(row.state), x: Self.rowX, y: base, wide: wide)
            canvas.text(one.title, Canvas.font(title, .semibold), white, x: Self.rowX, y: base + (isTight ? 25 : 30), wide: wide)
        }
        if board.rows.isEmpty {
            canvas.text("Nothing in the web", Canvas.font(34, .medium), white, x: Self.rowX, y: high / 2 + 20)
            canvas.text("No Claude Code sessions today", Canvas.font(22), soft, x: Self.rowX, y: high / 2 - 16)
        }
    }
}
// MARK: - Looks

private let spiderLook = """
// ---- The city: towers on blocks of 64 m, an avenue along z where x is near 0. It repeats every 900 blocks, which is as far as the walk-away goes in two hours.
struct SpiderEye { float3 at; float yaw, roll, lean, f; float2 mid; };
constant float spiderBlock = 64.;
constant float3 spiderMoon = float3(-.25523, .20324, .94529);
constant float3 spiderSilkColor = float3(.80, .92, 1.);

float3 spiderRay(float2 g, SpiderEye e) {
    float2 q = turn(-e.roll) * (g - e.mid);
    float a = q.x / e.f + e.yaw;
    return normalize(float3(sin(a), q.y / e.f + e.lean, cos(a)));
}
// The same way back, for what is far away.
float2 spiderSpot(float3 d, SpiderEye e) {
    float2 q = float2(atan2(d.x, d.z) - e.yaw, d.y / length(d.xz) - e.lean) * e.f;
    return e.mid + turn(e.roll) * q;
}
SpiderEye spiderEye(constant World &u) {
    SpiderEye e;
    bool one = u.all.w < 1300.;
    e.f = min(max(u.all.z / 2.6, u.all.w * 1.2), 2800.);
    e.mid = u.all.xy + u.all.zw * float2(.5, one ? .62 : .69);
    e.at = float3(0, 190, 0); e.yaw = 0; e.roll = 0; e.lean = 0;
    return e;
}
// From anchor to anchor: 24 s and three blocks each. Every fifth one goes deep.
SpiderEye spiderSwing(constant World &u, float t) {
    SpiderEye e = spiderEye(u);
    float n = floor(t / 24.), f = t / 24. - n, deep = fmod(n, 5.) == 4. ? 1. : 0.;
    float w = 6.28318 * f, low = .5 - .5 * cos(w);
    e.at.z = (n + f - sin(w) / 6.28318 * .72) * 192.;
    e.at.y = 196. + 22. * sin(6.28318 * t / 720.) - low * mix(38., 142., deep);
    float side = (fmod(n, 2.) * 2. - 1.) * sin(3.14159 * f);
    e.at.x = 13. * side;
    e.roll = -.035 * side * (1. + deep);
    e.yaw = .05 * side + .16 * sin(6.28318 * t / 400.);
    e.lean = -.03 * sin(w) * (1. + 2. * deep) + .13 * deep * low;
    return e;
}

// How much of a stripe from a to b is in a pixel of width w.
float spiderBand(float x, float a, float b, float w) { return saturate((x - a) / w + .5) * saturate((b - x) / w + .5); }

float3 spiderGlow(float3 d) {
    float m = max(dot(d, spiderMoon), 0.);
    float3 c = mix(float3(.056, .076, .112), float3(.007, .013, .032), smoothstep(-.02, .36, d.y));
    c += float3(.075, .046, .026) * exp(-max(d.y, 0.) * 14.);
    return c + float3(.10, .14, .20) * (pow(m, 14.) * .32 + pow(m, 120.) * .55);
}
float3 spiderSky(float3 d, float t, bool rich) {
    float3 c = spiderGlow(d);
    float2 a = float2(atan2(d.x, d.z), d.y);
    float m = acos(clamp(dot(d, spiderMoon), -1., 1.));
    float2 q = float2(a.x * 2.4, a.y * 7.5) + float2(6.28318 * 3. * t / 7200., 0) * 1.;
    float cloud = 0;
    if (rich) {
        cloud = smoothstep(.36, .70, fbm2(q + .9 * noise2(q * 1.4 + 7.) + 3.) + .06 * sin(6.28318 * t / 900.));
        float2 g = a * 420.; float2 i = floor(g);
        float star = step(.9945, hash2(i)) * smoothstep(.5, .1, length(fract(g) - .5 - .3 * (hash22(i + 9.) - .5)));
        c += float3(.6, .7, .9) * star * smoothstep(.05, .3, d.y) * (.2 + .8 * hash2(i + 4.)) * (1 - cloud) * (.75 + .25 * sin(t * (2. + 3. * hash2(i + 2.)))) ;
    }
    // The moon, with its dark seas.
    float r = .036;
    float3 side = normalize(cross(float3(0, 1, 0), spiderMoon)), up = cross(spiderMoon, side);
    float2 p = float2(dot(d, side), dot(d, up)) / r;
    float seas = smoothstep(.38, .66, fbm2(p * 1.35 + 21.)) * .5 + .22 * smoothstep(.45, .7, noise2(p * 5. + 3.));
    float crater = .10 * noise2(p * 13.);
    float disc = smoothstep(r * 1.02, r * .975, m);
    float3 moon = float3(.84, .83, .79) * (1.02 - seas * .62 - crater) * (.62 + .38 * sqrt(saturate(1 - dot(p, p))));
    c = mix(c, moon, disc * (1 - cloud * .72));
    c += float3(.36, .46, .60) * exp(-max(m - r, 0.) * 26.) * .20 * (1 - disc);
    float3 lit = float3(.036, .044, .066) + float3(.42, .52, .68) * (exp(-m * 5.5) * .42 + .35 * exp(-m * 22.));
    return mix(c, lit, cloud * .80 * smoothstep(-.02, .10, d.y));
}

// What stands in a block: how wide its three steps are, how high, and what it is made of.
struct SpiderTower { float2 middle; float3 wide, deep, high; float4 kind; };
SpiderTower spiderTower(float2 cell) {
    SpiderTower b;
    float2 id = float2(cell.x + 200., fmod(fmod(cell.y, 900.) + 900., 900.));
    float4 h = float4(hash22(id + 3.7), hash22(id + 91.3)); float2 k = hash22(id + 171.9);
    b.kind = float4(h.w, k.x, k.y, hash2(id + 55.));
    float tall = 32. + 88. * h.x * h.x + step(.70, h.y) * (70. + 150. * h.z);
    bool edge = abs(cell.x) < 1.5;
    if (edge) tall = min(tall, 236.) * .88;
    float w = mix(19., 26., k.x), d = mix(19., 26., k.y);
    float a = mix(.80, .92, h.z), c = mix(.42, .62, h.w);
    bool slab = h.w > .62;
    b.wide = w * (slab ? float3(1, 1, .5) : float3(1, a, c)); b.deep = d * (slab ? float3(1, 1, .4) : float3(1, a, c * .95));
    b.high = tall * (slab ? float3(.999, 1, 1) + float3(0, 0, 5. / tall) : float3(mix(.30, .62, k.y), mix(.82, .92, k.x), 1));
    b.middle = cell * spiderBlock + (hash22(id + 33.) - .5) * 5.;
    return b;
}

float3 spiderStreet(float3 p, float t, float px) {
    // Along z in the avenue and between blocks, and across.
    float2 c = p.xz, k = floor(c / spiderBlock + .5);
    float3 g = float3(.012, .013, .016);
    for (int i = 0; i < 2; i++) {
        float2 q = i == 0 ? c : c.yx;
        float off; float half_; float road;
        if (i == 0 && abs(q.x) < 42.) { off = q.x; half_ = 23.; road = 0.; }
        else { road = floor(q.x / spiderBlock) + 1.; off = q.x - (road - .5) * spiderBlock; half_ = 5.6; road = fmod(road, 900.) + float(i) * 17.; }
        if (abs(off) > half_ + 9.) continue;
        float w = max(px, .3);
        // Lamps, each with its pool of light.
        float each = 27., at = q.y / each, n = floor(at), y = (at - n - .5) * each, s = abs(off) - half_ - 1.;
        float3 warm = hash2(float2(road + 60., 2.)) > .45 ? float3(1., .55, .20) : float3(.95, .86, .72);
        float r2 = s * s + y * y;
        g += warm * (.30 * exp(-r2 / 80.) + 2.6 * exp(-r2 / max(.5, px * px * 1.4)) * min(1., 1. / (px * 1.2))) * smoothstep(half_ + 9., half_, abs(off));
        g += warm * .040 * smoothstep(half_ + 8., half_ - 2., abs(off));
        if (abs(off) > half_) continue;
        float lanes = i == 0 && road == 0. ? 3. : 1., wide = (half_ - 1.5) / lanes, lane = floor(abs(off) / wide), side = off > 0 ? 1. : -1., mid = abs(off) - (lane + .5) * wide;
        g += .05 * spiderBand(abs(abs(off) - wide * round(abs(off) / wide)), -.12, .12, w) * step(.5, fract(q.y / 9.));
        float speed = (13. + 3. * lane) * side, gap = 21. + 5. * lane, z = q.y + speed * t, m = floor(z / gap), id = hash2(float2(fmod(fmod(m, 2000.) + 2000., 2000.), road * 7. + lane + side * 3. + 9.));
        float x = (fract(z / gap) - .3 - .4 * id) * gap;
        float busy = step(hash2(float2(road, 5.)) * .5 + (lanes > 2. ? .1 : .35), id);
        // Those that come nearer show their front lights, the others are red.
        float3 lamp = side > 0 ? float3(1., .93, .80) : float3(1., .07, .03);
        float w2 = max(.55, px * .9), two = exp(-pow((abs(mid) - .75) / w2, 2.)) , e = max(.9, px * .8);
        float ahead = -side * x;
        g += lamp * busy * (two * exp(-x * x / (e * e)) * 5. * min(1., .9 / px) + (side > 0 ? .55 : .20) * exp(-mid * mid / 3.5) * smoothstep(-1., 1., side > 0 ? -ahead : ahead) * exp(-abs(x) / (side > 0 ? 7. : 3.)));
    }
    return g;
}

float3 spiderWall(float3 p, float3 n, float3 d, float far, SpiderTower b, int step_, float t, float f) {
    float2 l = p.xz - b.middle;
    bool roof = n.y > .5;
    float moon = saturate(dot(n, spiderMoon));
    float3 stone = mix(float3(.55, .56, .62), float3(.70, .58, .48), b.kind.z);
    if (roof) {
        float2 e = float2(b.wide[step_], b.deep[step_]) - abs(l);
        float rim = exp(-min(e.x, e.y) * 1.2);
        float2 g = l / 5.5; float box = step(.80, hash2(floor(g) + b.kind.x * 90.)) ;
        return stone * (.030 + .085 * moon * (1 - .55 * box) + .10 * rim) * float3(.62, .82, 1.15);
    }
    bool onX = abs(n.x) > .5;
    float x = onX ? l.y : l.x, side = onX ? b.deep[step_] : b.wide[step_], y = p.y, slant = max(abs(dot(d, n)), .06);
    float px = far / f, wx = px / slant, wy = px * 1.05;
    float style = b.kind.x;
    // Windows: how wide, how high, and how much of it is glass.
    float2 cell = style < .30 ? float2(2.5, 3.7) : style < .62 ? float2(3.4, 3.9) : style < .82 ? float2(1.7, 4.1) : float2(5.6, 3.6);
    float4 pane = style < .30 ? float4(.24, .76, .24, .80) : style < .62 ? float4(.10, .90, .34, .80) : style < .82 ? float4(.07, .93, .10, .90) : float4(.03, .97, .30, .76);
    float2 g = float2(x + side, y) / cell, id = floor(g), q = g - id, w = float2(wx, wy) / cell;
    float glass = spiderBand(q.x, pane.x, pane.y, w.x) * spiderBand(q.y, pane.z, pane.w, w.y);
    float share = (pane.y - pane.x) * (pane.w - pane.z), blur = smoothstep(.45, 1.1, max(w.x, w.y));
    glass = mix(glass, share, blur);
    float2 key = id + float2(b.kind.y * 800. + (onX ? 60. : 0.) + (n.x + n.z > 0 ? 130. : 0.), float(step_) * 7. + b.kind.z * 300.);
    float floor_ = hash2(float2(key.y, b.kind.w * 500.)), one = hash2(key), busy = .06 + .24 * b.kind.w * b.kind.w + (floor_ > .90 ? .55 : 0.);
    // A few go on and off.
    one = fract(one + step(.93, hash2(key + 7.)) * floor(t / 40. + one * 9.) * .37);
    float on = step(1 - busy, one), bright = .35 + 1.5 * pow(hash2(key + 41.), 3.);
    float tone = hash2(key * float2(.31, 1) + 77.);
    float3 lamp = tone < .50 ? float3(1., .70, .36) : tone < .80 ? float3(1., .86, .64) : float3(.72, .87, 1.);
    // Ceiling lights inside, and blinds, seen from near.
    float near = smoothstep(.10, .03, max(w.x, w.y));
    float inside = mix(1., (.55 + .75 * smoothstep(pane.z, pane.w, q.y)) * (hash2(key + 5.) > .6 ? smoothstep(-.02, .02, q.y - mix(.3, .7, tone)) * .7 + .3 : 1.) * (.82 + .18 * sin(q.x * 38.)), near);
    float3 shine = lamp * bright * inside * on;
    float3 usual = float3(.95, .78, .55) * busy * .72;
    float sky = .5 + .5 * dot(n, float3(-.86, 0, .5));
    float3 c = stone * (float3(.034, .050, .084) * (.35 + 1.5 * sky * sky) * (.45 + .75 * smoothstep(0., 200., y)) + float3(.105, .150, .220) * moon * smoothstep(10., 120., y) + float3(.17, .100, .050) * exp(-y / 15.));
    // Piers and floors catch some of the light.
    float pier = mix(spiderBand(q.x, .0, .07, w.x), .07, blur);
    c *= 1. + pier * .9 + .25 * (hash2(float2(floor(x / 7.), b.kind.y * 90.)) - .5);
    float corner = exp(-(side - abs(x)) / max(.35, wx * .8));
    c += float3(.075, .105, .15) * corner * (.25 + moon) * smoothstep(20., 140., y) * min(1., .8 / wx);
    // Glass shows the sky, and the lights across the street.
    float3 r = reflect(d, n);
    float fresnel = .10 + .75 * pow(1 - slant, 4.);
    float3 seen = spiderGlow(r) * (style > .62 ? 1.5 : .8) + float3(.7, .9, 1.2) * pow(max(dot(r, spiderMoon), 0.), 260.) * 1.6;
    if (r.y < .25) seen += float3(1., .75, .45) * .10 * smoothstep(.62, .9, noise2(float2(x * .4 + r.x * 30., y * .5 + r.y * 40.)));
    c = mix(c, c * .4 + seen * fresnel, glass);
    c += mix(shine, usual, blur) * glass + stone * usual * .055 * smoothstep(-.4, 1., noise2(float2(x, y) * .11));
    // The crown of some is lit, and shops at the street.
    float top = b.high[step_] - y;
    if (step_ > 0 && b.kind.y > .60) c += (b.kind.z > .5 ? float3(1., .74, .42) : float3(.50, .78, 1.)) * (.22 * exp(-top / 2.2) + .75 * spiderBand(top, .4, .9, wy));
    if (y < 7.) c += (hash2(float2(floor(x / 6.), b.kind.x * 70.)) > .4 ? float3(1., .62, .30) : float3(.62, .85, 1.)) * .62 * smoothstep(7., 5., y) * smoothstep(0., 1.5, y) * (.25 + .75 * mix(step(.35, hash2(float2(floor(x / 1.1), b.kind.y * 30.))) * spiderBand(fract(x / 1.1), .06, .94, wx / 1.1), .6, smoothstep(.3, .9, wx)));
    return c;
}

// The light that comes from one direction. `steps`: how many blocks it looks through.
float3 spiderCity(float3 o, float3 d, float t, float f, int steps, bool rich) {
    d += 1e-5;
    float2 m = 1. / d.xz, way = sign(d.xz), cell = floor(o.xz / spiderBlock + .5);
    float2 next = ((cell + .5 * way) * spiderBlock - o.xz) * m, add = abs(m) * spiderBlock;
    float my = 1. / d.y, ground = d.y < 0 ? -o.y * my : 1e9, in_ = 0, far = 1e9;
    float3 n = float3(0, 1, 0); SpiderTower b; int which = -1; float masts = 0; float3 mastLight = 0;
    for (int i = 0; i < steps; i++) {
        float out = min(next.x, next.y);
        if (d.y > 0 && o.y + d.y * in_ > 300.) break;
        if (abs(cell.x) > .5) {
            SpiderTower one = spiderTower(cell);
            if (min(o.y + d.y * in_, o.y + d.y * min(out, ground)) < one.high.z + 46.) {
            float2 nn = m * (o.xz - one.middle);
            for (int k = 0; k < 3; k++) {
                float2 e = abs(m) * float2(one.wide[k], one.deep[k]);
                float a = max(-nn.x - e.x, -nn.y - e.y), z = min(-nn.x + e.x, -nn.y + e.y);
                if (a > z || z < 0) continue;
                // From above onto the roof, or through a wall.
                float roof = (one.high[k] - o.y) * my, y = o.y + d.y * max(a, 0.);
                if (y <= one.high[k]) { if (a > 0 && a < far - .01) { far = a; n = (-nn.x - e.x > -nn.y - e.y) ? float3(-way.x, 0, 0) : float3(0, 0, -way.y); which = k; b = one; } }
                else if (d.y < 0 && roof < z && roof < far - .01) { far = roof; n = float3(0, 1, 0); which = k; b = one; }
            }
            // A mast with a red lamp on the high ones.
            if (one.high.z > 170. && one.kind.z > .35) {
                float2 to = one.middle - o.xz; float along = dot(to, d.xz) / dot(d.xz, d.xz), off = abs(to.x * d.z - to.y * d.x) / length(d.xz), y = o.y + d.y * along, w = max(along / f, .001);
                if (along > 0 && along < far) {
                    float up = y - one.high.z, tip = 34. * one.kind.x + 12.;
                    if (up > 0 && up < tip) masts = max(masts, saturate(.45 / w * .8) * smoothstep(w * .9 + .3, w * .3, off));
                    float2 q = float2(off, up - tip) / max(w, .12);
                    mastLight += float3(1., .08, .04) * (3.5 * exp(-dot(q, q) * .22) + .5 * exp(-length(q) * .16)) * pow(.5 + .5 * sin(t * 2.6 + one.kind.w * 40.), 4.) * exp(-along * .0009);
                }
            }
            }
        }
        if (far < out || ground < out) break;
        in_ = out;
        if (next.x < next.y) { next.x += add.x; cell.x += way.x; } else { next.y += add.y; cell.y += way.y; }
        if (in_ > 4200.) break;
    }
    float3 c; bool sky = false;
    if (which >= 0 && far < ground) c = spiderWall(o + d * far, n, d, far, b, which, t, f);
    else if (ground < 4300. && ground < in_ + 130.) { far = ground; float3 p = o + d * far; c = spiderStreet(p, t, far / f / max(-d.y, .12) * .8); }
    else { sky = true; far = d.y > .02 ? 9000. : 4300.; c = spiderSky(d, t, rich); }
    // Haze: thick and warm down in the streets, thin and blue above.
    if (!sky) {
        float a = .020, s = abs(d.y) < 1e-3 ? 1e-3 : d.y, deep = .0060 * exp(-o.y * a) * (1 - exp(-clamp(s * far * a, -9., 30.))) / (s * a), thin = far * .00074;
        float y = o.y + d.y * far, warm = saturate(deep / (deep + thin + 1e-4));
        float drift = rich ? .72 + .56 * noise2(float2((o.x + d.x * far) * .009 + t * .02, y * .02 + (o.z + d.z * min(far, 900.)) * .004)) : 1.;
        float veil = 1 - exp(-(deep * drift + thin));
        float3 haze = mix(spiderGlow(normalize(float3(d.x, max(d.y, .01), d.z))) * .95, float3(.360, .215, .112), warm * .60);
        c = mix(c, haze, veil);
    }
    c = mix(c, float3(.010, .012, .018) + spiderGlow(d) * .5, masts * exp(-min(far, 2000.) * .0004));
    return c + mastLight;
}

// ---- Silk
float3 spiderColors(float x) { return .5 + .5 * cos(6.28318 * (x + float3(0, .33, .67))); }

struct SpiderSilk {
    float3 light;      // what the threads and drops add
    float cover;       // how much of what is behind they hide
    float2 bend;       // from -1 to 1: where in a drop this is
    float drop;        // how much of a drop there is
    float2 mesh;       // which mesh of the web this is
    float edge;        // from 0 at its threads to 1 in its middle
    float out;         // how far from the hub, 1 is the frame
};
// A thread bright only where it lies across the way to the light, with colors to both sides of that.
float3 spiderGleam(float2 dir, float2 p, float2 moon, float color) {
    float2 to = p - moon; float r = length(to) + 1.;
    float c = abs(dot(dir, to / r)), g = exp(-c * c * 6.) + .20;
    float3 hue = mix(float3(1), spiderColors(c * 1.15 + r / 700.) * 1.5, color);
    return spiderSilkColor * hue * g * (.22 + 1.25 / (1. + r * r / 1.6e6));
}
// Light of a line `d` away that is thinner than a pixel, and `soft` wide out of focus.
float spiderLine(float d, float thick, float px, float soft) { float w = max(thick, px * .75) + soft; return exp(-d * d / (w * w)) * min(1., (thick * 1.25 + .1 * px) / w) ; }

void spiderBall(float2 off, float r, float2 p, float2 moon, float px, float soft, float strength, thread SpiderSilk &o) {
    float l = length(off);
    if (l > r + soft + px * 2.) return;
    if (soft > r * .5) {
        // Out of focus: a round spot, brighter at its edge.
        float R = r + soft, d = smoothstep(R, R - px * 1.5, l) * (.6 + .6 * smoothstep(R * .5, R, l));
        o.light += mix(spiderSilkColor, spiderColors(l / R * .6 + r), .35) * d * strength * r * r / (R * R) * 1.1;
        return;
    }
    float a = smoothstep(r + px * .6, r - px * .6, l);
    float2 n = off / r, m = normalize(moon - p);
    if (a > o.drop) { o.drop = a; o.bend = n; }
    // The lamp on the side of the light, and the light gathered on the other side.
    float2 h = n - m * .52, k = n + m * .62;
    float spot = max(.05, .16 * px / r);
    o.light += a * strength * (float3(1.6, 1.75, 1.9) * exp(-dot(h, h) / (spot * .55)) + mix(float3(.7, .85, 1.), spiderColors(l / r * .9), .4) * .55 * exp(-dot(k, k) / .10));
    o.cover = max(o.cover, a * smoothstep(.55, 1.05, l / r) * .75);
}

// Where the frame is in a direction, and between which of its corners.
float spiderFrame(float th, float R, float seed, thread float2 &P0, thread float2 &P1) {
    const float K = 7.; float x = th / 6.28318 * K, i = floor(x);
    if (x < i + (hash1(fmod(i + K, K) + seed) - .5) * .5) i -= 1.;
    else if (x >= i + 1. + (hash1(fmod(i + 1. + K, K) + seed) - .5) * .5) i += 1.;
    float i0 = fmod(i + K, K), i1 = fmod(i + 1. + K, K);
    float a0 = (i + (hash1(i0 + seed) - .5) * .5) / K * 6.28318, a1 = (i + 1. + (hash1(i1 + seed) - .5) * .5) / K * 6.28318;
    P0 = R * (.90 + .26 * hash1(i0 + seed + 20.)) * (1. - .17 * sin(a0)) * float2(cos(a0), sin(a0));
    P1 = R * (.90 + .26 * hash1(i1 + seed + 20.)) * (1. - .17 * sin(a1)) * float2(cos(a1), sin(a1));
    float2 e = P1 - P0, d = float2(cos(th), sin(th));
    float cross_ = max(d.x * e.y - d.y * e.x, 1e-3), F = (P0.x * P1.y - P0.y * P1.x) / cross_, f = saturate(dot(d * F - P0, e) / dot(e, e));
    return F * (1. - .34 * f * (1 - f));
}

// An orb web around 0. `spun` from 0 to 1: how much is built. `dew`: how wet it is. `keep`: 1, less when it tears.
void spiderOrb(float2 p, float R, float rings, float seed, float spun, float dew, float t, float px, float2 moon, float soft, float thick, thread SpiderSilk &o) {
    float r = length(p) + 1e-3, th = atan2(p.y, p.x);
    if (th < 0) th += 6.28318;
    float2 er = p / r;
    // The frame: seven anchors.
    float2 P0, P1; float a0, a1;
    float F = spiderFrame(th, R, seed, P0, P1), grow = saturate(spun / .22);
    float2 e = P1 - P0, ed = normalize(e);
    float ft = saturate(dot(p - P0, e) / dot(e, e)), fd = (r - F) * abs(er.x * ed.y - er.y * ed.x);
    o.out = r / F;
    if (r > F * .9) {
        float3 frame = spiderGleam(ed, p, moon, .3) * spiderLine(fd, thick * 1.3, px, soft) * step(ft, grow) * 1.25;
        // Threads from the frame out to where it hangs.
        float r0 = length(P0), r1 = length(P1), d0 = (p.y * P0.x - p.x * P0.y) / r0, d1 = (p.y * P1.x - p.x * P1.y) / r1;
        bool left = abs(d0) < abs(d1); float rr = left ? r0 : r1, dd = left ? d0 : d1;
        if (r > rr * .97 && dot(p, left ? P0 : P1) > 0) frame += spiderGleam(er, p, moon, .3) * spiderLine(dd, thick * 1.5, px, soft) * smoothstep(rr * .97, rr, r) * smoothstep(R * 2.7, R * 1.5, r) * grow * 1.3;
        o.light += frame;
        if (r > F * 1.004) return;
    }

    // Radii, not evenly spaced.
    float N = 25. + floor(hash1(seed + 3.) * 9.), x = th / 6.28318 * N, i = floor(x);
    if (x < i + (hash1(fmod(i + N, N) * 1.7 + seed) - .5) * .56) i -= 1.;
    else if (x >= i + 1. + (hash1(fmod(i + 1. + N, N) * 1.7 + seed) - .5) * .56) i += 1.;
    float i0 = fmod(i + N, N), i1 = fmod(i + 1. + N, N);
    a0 = (i + (hash1(i0 * 1.7 + seed) - .5) * .56) / N * 6.28318; a1 = (i + 1. + (hash1(i1 * 1.7 + seed) - .5) * .56) / N * 6.28318;
    float d0 = r * sin(th - a0), d1 = r * sin(a1 - th), f = saturate((th - a0) / (a1 - a0)), mid = (a0 + a1) * .5;
    float s0 = saturate((spun - .16 - .22 * hash1(i0 + seed + 60.)) / .12) * F, s1 = saturate((spun - .16 - .22 * hash1(i1 + seed + 60.)) / .12) * F;
    float hub = smoothstep(R * .012, R * .05, r);
    float3 gleam = spiderGleam(er, p, moon, .26) * (.45 + .55 * hub);
    o.light += gleam * (spiderLine(d0, thick, px, soft) * step(r, s0) + spiderLine(d1, thick, px, soft) * step(r, s1));
    // The spiral: straight from one radius to the next, at the same share of both, and hanging a little.
    float2 Q0, Q1; float F0 = spiderFrame(a0, R, seed, Q0, Q1), F1 = spiderFrame(a1, R, seed, Q0, Q1);
    // Rounder than the frame.
    F0 = min(F0, mix(F0, R * .96 * (1. - .17 * sin(a0)), .55)); F1 = min(F1, mix(F1, R * .96 * (1. - .17 * sin(a1)), .55));
    float wide = sin(a1 - a0), S = d1 / (wide * F0) + d0 / (wide * F1);
    float2 u0 = float2(cos(a0), sin(a0)) * F0, u1 = float2(cos(a1), sin(a1)) * F1, tangent = normalize(u1 - u0), out = float2(tangent.y, -tangent.x);
    float slope = abs(dot(out, u0)), k = pow(max(S, 1e-4), .86) * rings, gap = slope / rings / (.86 * pow(max(S, .01), -.14));
    float2 m0 = u0 * S, m1 = u1 * S; float whole = length(m1 - m0) + 1e-3, along = saturate(dot(p - m0, tangent) / whole);
    float hang = 4. * along * (1 - along), low = (.17 * sin(mid) + .11) * min(1., whole / gap), tilt = low * gap * 4. * (1 - 2. * along) / whole, lie = 1. / sqrt(1 + tilt * tilt);
    k += hang * low + x / N;
    float n = floor(k + .5);
    float jit = mix(hash2(float2(n, i0) + seed), hash2(float2(n, i1) + seed), f) - .5;
    float d = (k - n - jit * .30) * gap;
    bool in_ = S < .965 && S > .115 && r < F * .985;
    float done_ = saturate((spun - .42) / .58), at = 1.12 * (1 - done_);
    bool made = S > at || spun >= 1.;
    float broken = hash2(float2(n + 3., i0) + seed * 1.3);
    o.mesh = float2(floor(k), i0); o.edge = 4. * f * (1 - f) * (S > .115 ? min(1., 6. * fract(k) * (1 - fract(k))) : 1.);
    if (in_ && made && broken > .03) {
        o.light += spiderGleam(tangent, p, moon, .42) * spiderLine(d * lie, thick * .85, px, soft) * (.75 + .5 * hash2(float2(n, 4.) + seed));
        // Beads of dew along it.
        if (dew > 0 && abs(d) < gap * .5) {
            float q = along * whole, bead = max(px * 5.5, R / rings * (.24 + .16 * hash2(float2(n, i0) + 9. + seed))), m = floor(q / bead);
            float h = hash2(float2(m + 40., n * 3.1 + i0 * 11.) + seed);
            float size = bead * (.15 + .20 * h * h + (h > .93 ? .16 : 0.)) * smoothstep(h * .7, h * .7 + .3, dew);
            float c = (m + .5 + .25 * (h - .5)) * bead;
            if (size > px * .55 && c > size && c < whole - size) {
                float2 off = tangent * (q - c) + out * (d + gap * low * (4. * c / whole * (1 - c / whole) - hang)) + float2(0, size * .22);
                spiderBall(off, size, p, moon, px, soft, .9, o);
            }
        }
    }
    // The hub: a small, dense and untidy spiral.
    if (S < .062 && S > .008 && spun > .4) { float y = S * 95. + x / N; o.light += spiderGleam(tangent, p, moon, .4) * spiderLine((fract(y + .3 * noise2(p / R * 60.)) - .5) * R / 95., thick * .8, px, soft) * .8; }
}
// Some large drops that hang in the web, wide enough to see the city in them. `fall`: seconds since they let go.
void spiderDrops(float2 p, float R, float seed, float dew, float fall, float t, float px, float2 moon, thread SpiderSilk &o) {
    for (int i = 0; i < 9; i++) {
        float h = hash1(float(i) * 3.1 + seed), g = hash1(float(i) * 7.7 + seed + 4.), a = (float(i) + h * .8) / 9. * 6.28318;
        float2 at = R * (.24 + .60 * g) * float2(cos(a), sin(a) * .9);
        // Now and then one gets too heavy.
        float turn_ = 40. + 50. * h, w = fract(t / turn_ + g), full = saturate(w / .8), size = R * (.019 + .024 * h * h + .010 * g) * dew * pow(full, .5), y = 0;
        if (w > .94) { float q = (w - .94) * turn_; y = 980. * q * q; size *= .92; }
        if (fall > h * .5) { float q = fall - h * .5; y = 980. * q * q; }
        if (y > 3500. || size < px * 2.) continue;
        float2 off = p - at + float2(0, size * .9 + y);
        // Longer at the top while it hangs.
        off.y *= y > 0 ? 1. / (1. + min(y / 2600., .5)) : off.y > 0 ? .86 : 1.03;
        spiderBall(off, size, p, moon, px, 0, 1., o);
    }
}
// One long thread from a to b that sags. `out` of 1 is all of it. It trembles by `shake`.
float2 spiderThread(float2 p, float2 a, float2 b, float sag, float shake, float phase, float out, float thick, float px) {
    float2 e = b - a; float l = length(e); e /= max(l, 1e-3);
    float x = dot(p - a, e) / l;
    if (x < -.002 || x > out + .001) return float2(0, x);
    float2 n = float2(-e.y, e.x);
    float bow = 4. * x * (1 - x), y = -sag * bow * n.y + shake * (sin(3.14159 * x * 3. + .6) * sin(phase) + .5 * sin(3.14159 * x * 7.) * sin(phase * 2.3 + 1.)) * min(1., 8. * min(x, 1 - x));
    float d = dot(p - a, n) - y;
    return float2(spiderLine(d, thick, px, 0) + .035 * exp(-abs(d) / (thick * 7.)), x);
}

float3 spiderGrade(float3 c, float2 at) { float2 v = at - .5; return c * (1 - dot(v, v) * .55); }

// What the world behind looks like through a drop.
float3 spiderThrough(SpiderSilk o, float3 d, SpiderEye e, float t, int steps, bool rich) {
    if (o.drop > .4) {
        float2 b = o.bend; float l = min(length(b), .999);
        // A ball of water turns the ray to the other side, more and more toward its edge.
        float a = 1.25 * l + .65 * l * l * l * l; float2 w = l > 0 ? b / l * a : float2(0);
        float yaw = atan2(spiderMoon.x, spiderMoon.z) * .45 - w.x * .8, up = .10 - w.y * .62;
        d = normalize(float3(sin(yaw), up, cos(yaw)));
        float3 c = spiderCity(e.at, d, t, e.f * .035, max(steps - 14, 16), false);
        return c * 2.1 * (1 - smoothstep(.70, 1., l) * .85) + float3(.012, .018, .028);
    }
    return spiderCity(e.at, d, t, e.f, steps, rich);
}
float2 spiderBreeze(float2 g, float t, float amount) {
    float a = noise2(g / 900. + float2(t * .22, 3.)) - .5, b = noise2(g / 520. + float2(9., t * .31)) - .5;
    return float2(a, b * .7) * amount;
}

// ---- Behind the windows
fragment float4 spiderBack(Corner in [[stage_in]], constant World &u [[buffer(0)]]) {
    float2 g = globalPoint(in, u); float t = u.time.z, px = 1. / u.time.w;
    SpiderEye e = spiderEye(u);
    e.at = float3(9. * sin(6.28318 * t / 240.), 214. + 14. * sin(6.28318 * t / 360.), 300. + 170. * sin(6.28318 * t / 1800.));
    float3 d = spiderRay(g, e);
    float2 moon = spiderSpot(spiderMoon, e);
    SpiderSilk o = {}; 
    // One web in a corner of each screen, another corner each time.
    float s = float(u.count.z), H = u.frame.w, side = fmod(s, 2.) < .5 ? 1. : 0.;
    float2 hub = u.frame.xy + u.frame.zw * float2(mix(.25, .75, side), fmod(s, 3.) < .5 ? .62 : fmod(s, 3.) < 1.5 ? .42 : .55);
    float2 p = g - hub + spiderBreeze(g, t, 9.);
    p *= 1. + dot(p, float2(side > .5 ? .12 : -.12, .05)) / H;
    if (u.look.w > .5) { float r = length(p); p += normalize(p + .01) * .8 * sin(r * .035 - t * 5.) * exp(-pow((r - fract(t / 9.) * H * 1.3) / 90., 2.)); }
    spiderOrb(p, H * .43, 22., 3. + s * 7.3, 1., .55, t, px, moon - hub, 0., .55, o);
    float3 c = spiderThrough(o, d, e, t, 26, false);
    // Dark and without much contrast, so that windows and icons stay in front.
    float l = dot(c, float3(.3, .5, .2));
    c = c / (1. + 1.9 * l) * .80;
    c = mix(c, c * float3(.80, .95, 1.15), .5) * (.88 + .12 * u.look.x);
    c = c * (1 - o.cover * .5) + o.light * .34;
    return float4(spiderGrade(c, in.at), 1);
}

// ---- The live screen
float3 spiderTint(float state) { return state < .5 ? float3(.50, .88, 1.) : state < 1.5 ? float3(.50, 1., .72) : state < 2.5 ? float3(1., .30, .22) : state < 3.5 ? float3(.78, .72, 1.) : float3(.62, .70, .80); }

fragment float4 spiderPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]]) {
    float2 g = in.at * u.frame.zw; float t = u.time.z, px = 1. / u.time.w, H = u.frame.w, unit = min(u.frame.z / 1920., H / 1080.);
    SpiderEye e = spiderEye(u);
    e.at = float3(9. * sin(6.28318 * t / 240.), 176. + 14. * sin(6.28318 * t / 360.), 1400. + 170. * sin(6.28318 * t / 1800.));
    float2 moon = float2(u.frame.z * .47, H * 1.12);
    float3 d = spiderRay(u.frame.xy + g, e);
    SpiderSilk o = {};
    if (u.count.y < 4) return float4(spiderCity(e.at, d, t, e.f, 30, true) * .3, 1);
    float4 many = marks[0], line = marks[1];
    int rows = int(many.x), links = int(many.y), nodes = int(many.z), places = int(many.w);
    // The whole panel hangs in one large web, around where the projects are.
    float2 p = g - line.xy + spiderBreeze(g, t, 5.);
    spiderOrb(p, H * .74, 19., 5.4, 1., .5, t, px, moon - line.xy, 0., .5 * unit, o);
    float3 web = o.light * .30; o.light = 0; o.cover *= .4; o.drop *= .999;
    float3 add = 0;
    // Two drops as large as the load, on threads from above.
    for (int i = 0; i < 2; i++) {
        float4 m = marks[2 + i]; float a = .014 * sin(t * 1.1 + float(i) * 2.) ;
        float2 q = turn(-a) * (g - float2(m.x, H + 60.)) + float2(m.x, H + 60.);
        if (q.y > m.y + m.z * .8) add += spiderSilkColor * spiderLine(q.x - m.x, .6 * unit, px, 0.) * .9;
        float2 off = q - m.xy; off.y *= off.y > 0 ? .84 : 1.03;
        off.x *= off.y > 0 ? 1. + .30 * pow(off.y / m.z, 2.) : 1.;
        spiderBall(off, m.z, q, float2(u.frame.z * .5, H * 1.4), px, 0., 1.1, o);
    }
    // Threads from the windows to their projects.
    int at = 4 + rows * 2;
    for (int i = 0; i < links; i++) {
        float4 a = marks[at + i * 2], b = marks[at + i * 2 + 1];
        float busy = b.x < .5 ? 1. : 0.;
        if (g.x < a.x - 4. || g.x > a.z + 4.) continue;
        float2 th = spiderThread(g, a.xy, a.zw, (b.x > 1.5 && b.x < 2.5 ? 40. : 15.) * unit, busy * 2.2 * unit, t * 23. + b.y * 60., 1., .85 * unit, px);
        float torn = b.x > 1.5 && b.x < 2.5 ? step(.055, abs(th.y - .52)) : 1.;
        float run = busy * exp(-pow((th.y - fract(t * .22 + b.y)) * 14., 2.));
        add += mix(spiderSilkColor, spiderTint(b.x), .75) * th.x * torn * (.62 + .9 * run + (b.x > .5 && b.x < 1.5 ? .35 : 0.));
    }
    // Each AI has a thread of its own.
    for (int i = 0; i < rows; i++) {
        float4 a = marks[4 + i * 2], b = marks[5 + i * 2];
        if (g.x < a.x || abs(g.y - (a.y + a.w) * .5) > abs(a.y - a.w) * .5 + 60. * unit) continue;
        float x = g.x, f = smoothstep(a.x, a.z - 8. * unit, x), sag = 7. * unit, end = u.frame.z + 30.;
        float w = saturate((x - a.z) / (end - a.z)), y = mix(a.y, a.w, f) - sag * 4. * w * (1 - w);
        float slope = (a.w - a.y) * 6. * f * (1 - f) / max(a.z - a.x, 1.) ;
        bool works = b.x < .5, done = b.x > .5 && b.x < 1.5, torn = b.x > 1.5 && b.x < 2.5;
        float whole = saturate((x - a.x) / (end - a.x)), life = 1;
        if (works) y += 1.9 * unit * (sin(whole * 28.) * sin(t * 26. + b.z * 40.) + .5 * sin(whole * 61.) * sin(t * 41. + b.z * 9.)) * (.4 + .6 * noise2(float2(t * .8, b.z * 50.)));
        if (torn) {
            // Broken in the middle, both ends hang down.
            float q = (whole - .56) / .10, to = min(b.w * .13, 17. * unit);
            life = step(1., abs(q));
            y -= to * exp(-max(abs(q) - 1., 0.) * 2.6) * (1. + .10 * sin(t * 1.3 + b.z * 9.));
        }
        float dist = (g.y - y) / sqrt(1 + slope * slope);
        float3 tint = spiderTint(b.x);
        float s = spiderLine(dist, .95 * unit, px, 0.) * life;
        float run = works ? exp(-pow((whole - fract(t * .16 + b.z)) * 13., 2.)) : 0.;
        add += mix(spiderSilkColor, tint, .7) * s * (torn ? .85 : .75 + 1.1 * run + (done ? .55 : 0.));
        add += tint * exp(-abs(dist) / (9. * unit)) * life * (done ? .085 : .035 + .05 * run) * step(a.x, x);
        // Beads up to where it is, and a large one there.
        float part = done ? 1. : b.y, from = a.z, to = min(u.frame.z - 54. * unit, end);
        if (part >= 0 && x > from - 20. * unit && !torn) {
            float bead = 15. * unit, m = floor((x - from) / bead), h = hash2(float2(m + 3., b.z * 700.)), c = from + (m + .5 + .4 * (h - .5)) * bead, z = (1.5 + 2.4 * h * h) * unit, stop = mix(from, to, part);
            if (m >= 0 && c < stop - 6. * unit) spiderBall(float2(x - c, g.y - y + z * .3), z, g, float2(g.x - 300., H * 1.5), px, 0., .9, o);
            if (!done) spiderBall(float2(x - stop, (g.y - y + 5. * unit) * (g.y > y - 5. * unit ? .86 : 1.)), 8.5 * unit, g, float2(g.x - 300., H * 1.5), px, 0., 1., o);
        }
    }
    // The windows, and the screens they are on, as thin frames of silk.
    at += links * 2;
    for (int i = 0; i < nodes; i++) { float4 a = marks[at + i]; if (abs(g.x - a.x) < 14. * unit && abs(g.y - a.y) < 14. * unit) spiderBall(g - a.xy, a.z * .85, g, float2(u.frame.z * .4, H * 1.4), px, 0., 1., o); }
    at += nodes;
    float inside = 0;
    for (int i = 0; i < places; i++) {
        float4 a = marks[at + i]; float2 q = abs(g - a.xy) - a.zw; float b = max(q.x, q.y);
        if (b > 12. * unit) continue;
        if (b < 0) inside = 1;
        float across = (g.x - a.x) / a.z, down = (g.y - a.y) / a.w;
        // The sides are pulled in a little, as threads are.
        float dx = abs(g.x - a.x) - a.z + 3. * unit * (1 - down * down), dy = abs(g.y - a.y) - a.w + 4. * unit * (1 - across * across);
        float s = (abs(down) < 1.08 ? spiderLine(dx, .6 * unit, px, 0.) : 0.) + (abs(across) < 1.06 ? spiderLine(dy, .6 * unit, px, 0.) : 0.);
        add += spiderSilkColor * s * .55;
    }
    float3 c = o.drop > .4 ? spiderThrough(o, d, e, t, 32, true) : .5 * (spiderCity(e.at, spiderRay(u.frame.xy + g + .27 * px, e), t, e.f, 32, true) + spiderCity(e.at, spiderRay(u.frame.xy + g - .27 * px, e), t, e.f, 32, true));
    float l = dot(c, float3(.3, .5, .2));
    if (o.drop > .4) c = c * .9 + .01; else {
        c = c / (1. + 1.3 * l) * .72;
        // Darker where words stand.
        float right = smoothstep(line.z - 260. * unit, line.z, g.x), top = smoothstep(H - 330. * unit, H - 200. * unit, g.y) * smoothstep(960. * unit, 700. * unit, g.x), low = smoothstep(290. * unit, 190. * unit, g.y) * smoothstep(1000. * unit, 700. * unit, g.x);
        c *= 1 - .62 * max(max(right, inside * .8), max(top * .75, low));
    }
    c = c * (1 - o.cover) + web * (1 - .6 * inside) * (1 - .55 * smoothstep(line.z - 60. * unit, line.z + 40. * unit, g.x)) + o.light + add;
    // The words, with a dark edge and light that runs over them.
    float2 s = 1.6 * unit / u.frame.zw;
    float shade = sheet(words, in.at + s * float2(1, -1)).a + sheet(words, in.at + s * float2(-1, -1)).a + sheet(words, in.at + s * float2(1, 1)).a + sheet(words, in.at + s * float2(-1, 1)).a;
    float4 text = sheet(words, in.at);
    c *= 1 - min(.7, shade * .3);
    c = c * (1 - text.a) + text.rgb * mix(float3(1), .82 + .36 * spiderColors((g.x * .5 + g.y) / (900. * unit) + t * .015), .28);
    return float4(c, 1);
}

// ---- Shows
constant float spiderShots = 26.;
float spiderShot(float i) { return .3 + 2.5 * sqrt(i / 25.); }
// The windows whose middle is on this screen, at most four. -1: none.
int4 spiderNear(constant World &u, constant float4 *windows) {
    int4 mine = -1; int n = 0;
    for (int i = 0; i < u.count.x && n < 4; i++) { float2 q = windows[i].xy - u.frame.xy; if (all(q > 0) && all(q < u.frame.zw) && windows[i].z > 90.) mine[n++] = i; }
    return mine;
}
// From one edge of all screens to another.
void spiderEnds(float i, constant World &u, thread float2 &a, thread float2 &b) {
    float4 h = float4(hash1(i + .3), hash1(i + 5.1), hash1(i + 9.7), hash1(i + 14.2)); float k = fmod(i, 3.);
    float2 A = k < .5 ? float2(0, h.x) : k < 1.5 ? float2(h.x * .8, 1) : float2(h.x * .9, 0), B = k < .5 ? float2(1, h.y) : k < 1.5 ? float2(.25 + h.y * .75, 0) : float2(1, .3 + .7 * h.y);
    if (i < .5) { A = float2(0, .52); B = float2(1, .86); }
    if (fmod(i, 2.) > .5) { float2 c = A; A = B; B = c; }
    a = u.all.xy + (A * 1.04 - .02) * u.all.zw; b = u.all.xy + (B * 1.04 - .02) * u.all.zw;
}
// Where a box ends in a direction from a point in it.
float2 spiderEdge(float2 p, float2 dir, float2 low, float2 high) {
    float2 k = max((low - p) / dir, (high - p) / dir); return p + dir * min(k.x, k.y);
}
// The threads of the start: the first 26 go over all screens, the others belong to this one. Gives the moment each is shot.
float spiderTie(float i, constant World &u, constant float4 *windows, int4 mine, thread float2 &a, thread float2 &b) {
    if (i < spiderShots) {
        spiderEnds(i, u, a, b);
        // They stick to windows, if there are any.
        if (i > .5 && u.count.x > 0) {
            float4 w = windows[int(hash1(i + 61.) * .999 * float(min(u.count.x, 16)))];
            float2 d = normalize(a - w.xy + 1e-3 + (float2(hash1(i + 71.), hash1(i + 81.)) - .5) * w.zw * 1.2);
            b = spiderEdge(w.xy, d, w.xy - w.zw, w.xy + w.zw);
        }
        // Each second one is only heard, and seen on single screens: too many long ones hide each other.
        return fmod(i, 2.) > .5 || i > 21. ? 99. : spiderShot(i);
    }
    float k = i - spiderShots, h = hash1(i * 1.31 + float(u.count.z) * 17.3), g = hash1(i * 2.17 + float(u.count.z) * 9.1), f = (k + h) / 22. * 6.28318 * 3.;
    float2 low = u.frame.xy, high = low + u.frame.zw, dir = float2(cos(f), sin(f)) + 1e-4;
    int n = mine[0] < 0 ? 0 : mine[1] < 0 ? 1 : mine[2] < 0 ? 2 : mine[3] < 0 ? 3 : 4;
    if (n > 0) {
        float4 w = windows[mine[int(k) % n]]; float2 wl = w.xy - w.zw, wh = w.xy + w.zw;
        b = spiderEdge(w.xy, dir, wl, wh);
        if (fmod(k, 5.) > 2.5) { float o = f + 3.14159 + (g - .5) * 1.7; a = spiderEdge(w.xy, float2(cos(o), sin(o)) + 1e-4, wl, wh); }
        else { float o = f + (g - .5) * .9; float2 q = clamp(b, low + 4., high - 4.); a = spiderEdge(q, float2(cos(o), sin(o)) + 1e-4, low, high); }
    } else {
        // Nothing to tie: they cut the corners.
        float2 m = low + u.frame.zw * (.5 + .7 * (float2(h, g) - .5));
        a = spiderEdge(m, dir, low, high); float o = f + 2. + 1.4 * g; b = spiderEdge(m, float2(cos(o), sin(o)) + 1e-4, low, high);
    }
    // In time with the snaps that are heard.
    return spiderShot(min(25., floor(k * 1.15)));
}
// A real thread: shot out, it hits, sags, swings, and is pulled tight at the end.
void spiderSpun(float2 p, float2 a, float2 b, float id, float age, float s, float wall, float px, float4 lamps, thread float3 &light, thread float &dark) {
    float2 e = b - a; float l = length(e); if (l < 30.) return; e /= l;
    float2 n = float2(-e.y, e.x), w = p - a; float along = dot(w, e), x = along / l, side = dot(w, n);
    float4 h = float4(hash1(id * 1.7 + 2.), hash1(id * 2.9 + 5.), hash1(id * 4.3 + 8.), hash1(id * 5.9 + 11.));
    float S = min(l * (.05 + .07 * h.y), 210.);
    float out = saturate(age / .16), hit = age - .16;
    if (abs(side) > S * 1.5 + 90. || along < -110. || along > l + 110.) return;
    float pull = smoothstep(2.88, 3.3, s) * (.80 + .2 * h.w);
    float flash = hit < 0 ? 1. : exp(-hit * 11.);
    // The tip, and the spot of glue where it sticks.
    float2 tip = a + e * l * out; float fly = length(p - tip);
    if (hit < 0) { float2 q = float2(dot(p - tip, e), dot(p - tip, n)); q.x *= q.x < 0 ? .13 : 1.; float r2 = dot(q, q); light += spiderSilkColor * (1.6 * exp(-r2 / 5.) + .10 * exp(-r2 / 220.)); }
    else light += spiderSilkColor * flash * (.9 * exp(-fly * fly / 20.) + .12 * exp(-fly * fly / 900.));
    if (x < 0 || x > out) return;
    // Its shape.
    float bow = 4. * x * (1 - x), sag = S * (hit < 0 ? .22 * out : 1 - .78 * exp(-hit * 3.) * cos(hit * 10.)) * (1 - .70 * pull);
    float swing = hit < 0 ? 0. : S * .38 * exp(-hit * 1.1) * sin(hit * (4.5 + 3. * h.z)) * (1 - pull) + S * .05 * sin(s * 1.9 + h.x * 40.) * (1 - pull);
    float back = l * (out - x), wave = min(1., back / 160.) * min(1., along / 60.) * (hit < 0 ? 15. : 15. * exp(-hit * 6.)) * sin(along / 58. - age * 70.);
    float tremble = pull * 2.2 * sin(x * 3.14159 * (3. + floor(h.y * 5.))) * sin(s * (60. + 30. * h.z));
    float y = -sag * bow * n.y + swing * bow + wave + tremble, bend = (-sag * n.y + swing) * 4. * (1 - 2. * x) / l, d = (side - y) / sqrt(1 + bend * bend);
    if (abs(d) > 44.) return;
    // Some are near and out of focus, some are a strand of three, most are single and fine.
    bool near = h.x < .13 && s - age > 1., strand = h.x > .60;
    float soft = near ? 4. + 7. * h.z : 0., thick = near ? 2.1 : strand ? .62 : .42 + .40 * h.z;
    float line = 0, end = min(along, l * out - along);
    float foot = 20. + 22. * h.w;
    if (end < foot && !near) {
        // Splayed where it holds.
        float o = pow(1 - end / foot, 1.4), one = along < l * .5 ? 0. : 5.;
        for (int k = -2; k <= 2; k++) { float r_ = hash1(id * 3.1 + float(k) + one); line = max(line, spiderLine(d - (float(k) * 2.6 + (r_ - .5) * 5.) * o, thick * .7, px, 0.) * (k == 0 ? 1. : saturate((foot - end) / 9.) * (.25 + .6 * r_))); }
    } else if (strand) {
        for (int k = 0; k < 3; k++) line = max(line, spiderLine(d - (2.6 - 1.4 * pull) * sin(along / (46. + 22. * h.y) + float(k) * 2.09 + .7 * sin(along / 130. + float(k))), thick, px, 0.) * (.75 + .25 * float(k == 0)));
    } else line = spiderLine(d, thick, px, soft);
    // Light only where a lamp reaches it, and where the shock runs back from the hit.
    float shine = 0;
    for (int k = 0; k < 2; k++) { float2 q = (k == 0 ? lamps.xy : lamps.zw) - a; float far = abs(dot(q, n)), at = (along - dot(q, e)) / (90. + .42 * far); shine += exp(-at * at) * 300. / (300. + far); }
    float shock = hit > 0 ? exp(-pow((l - along - hit * 5200.) / 150., 2.)) * exp(-hit * 1.4) + (s > 2.9 ? .55 * pull * exp(-pow((fract(x - s * 1.7 + h.x) - .5) * 9., 2.)) : 0.) : .5 * exp(-back / 260.);
    float grain = .45 + .9 * noise2(float2(along / 17., id * 3.)), v = .13 + (1.05 * shine * shine + 1.3 * shock) * grain;
    float3 hue = mix(float3(1), spiderColors(along / 330. + h.y) * 1.5, .12);
    light += spiderSilkColor * hue * line * v * (near ? .55 : 1.);
    dark = max(dark, line * (near ? .5 : .85));
    // A few fine drops.
    if (hit > 0 && !near) {
        float each = 54. + 90. * h.w, m = floor(along / each), r_ = hash2(float2(m + 7., id * 5.)), r = 1.1 + 2.1 * r_ * r_, c = (m + .3 + .4 * r_) * each;
        float2 q = float2(along - c, d + r * .7 * e.x); float a_ = smoothstep(r + px * .6, r - px * .6, length(q)) * step(.35, r_) * smoothstep(.1, .5, hit);
        float2 t = q / r - float2(-.3, .35); light += a_ * spiderSilkColor * (.12 + (.35 + 1.5 * shine) * exp(-dot(t, t) * 5.)); dark = max(dark, a_ * .8);
    }
}
SpiderEye spiderDive(constant World &u, float s) {
    SpiderEye e = spiderEye(u);
    float f = clamp((s - 5.) / 2.6, 0., 1.) * 2. - 1.; f = s < 5. ? -1. : f; float w = f * 1.5708, c = cos(w);
    e.at = float3(11. * sin(f * 3.6), 236. - 190. * c * c + 26. * max(f, 0.), 8000. + 470. * sin(w) + 16. * s);
    e.roll = .24 * sin(f * 3.1); e.yaw = .10 * sin(f * 3.6);
    e.lean = f < 0 ? -.34 * sin(3.14159 * smoothstep(-1., 0., f)) : .15 * f * f;
    e.f *= 1 - .34 * c;
    return e;
}
// Opens mesh by mesh, from the hub outward. How much is left.
float spiderTear(SpiderSilk o, float s, float long_) {
    float h = hash2(o.mesh + 7.), when = (.06 + .66 * saturate(o.out * .85) + .22 * h) * long_;
    float g = (s - when) / (.16 * long_);
    return g <= 0 ? 1. : g >= 1 ? 0. : smoothstep(1.02 - g, .94 - g, o.edge - .03);
}
void spiderShadow(thread float4 &c, float dark) { c.a = c.a + (1 - c.a) * dark; }

fragment float4 spiderShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    float2 g = globalPoint(in, u); float s = u.time.x, L = max(u.time.y, .1), t = u.time.z, px = 1. / u.time.w; int kind = u.kind.x;
    float2 at = u.origin.xy; float R = max(u.origin.z, 900.), wall = max(1., u.all.z / 3400.);
    float4 c = 0;

    if (kind == away) {
        float open = smoothstep(.2, 2.3, s);
        SpiderEye e = spiderSwing(u, t);
        float2 moon = spiderSpot(spiderMoon, e);
        // Each two minutes: spun, wet, and gone when the camera dives.
        float life = fmod(t, 120.), round_ = fmod(floor(t / 120.), 60.), spun = saturate(life / 17.), dew = smoothstep(14., 60., life), fall = life - 95.;
        SpiderSilk o = {};
        float gust = smoothstep(90., 95., life) * smoothstep(99., 95., life);
        float keep = 1 - smoothstep(95.5, 99.5, life);
        if (keep > 0) {
            float2 blow = spiderBreeze(g, t, 34.) + spiderBreeze(g * 2.3, t * 3.1, 46. * gust) + float2(18. * sin(6.28318 * t / 24.), 0);
            // A web for about each one and a half screens.
            float many = max(1., floor(u.all.z / 2700. + .5)), wide = u.all.z / many;
            float n = clamp(floor((g.x - u.all.x) / wide), 0., many - 1.);
            for (int k = 0; k < 2; k++) {
                float m = k == 0 ? n : n + (fract((g.x - u.all.x) / wide) > .5 ? 1. : -1.);
                if (m < 0. || m >= many) continue;
                float seed = 11. + m * 5.3 + round_ * 1.37, h = hash1(seed), size = min(wide * .40, min(u.all.w * .68, 860.)) * (.86 + .28 * h);
                float2 hub = u.all.xy + float2((m + .32 + .36 * hash1(seed + 1.)) * wide, u.all.w * (many < 1.5 ? .53 : .72) + (hash1(seed + 2.) - .5) * 160.);
                float2 p = g - hub + blow; float2 tilt = float2(.34 * (h - .5), .15) / size;
                float bent = clamp(dot(p, tilt), -.22, .22); p *= 1. + bent;
                // It tears from the hub, and the rest swings away.
                float tear = max(0., life - 95.8 - .4 * h);
                float soft = 26. * max(0., abs(bent) - .08);
                SpiderSilk w = {};
                spiderOrb(p * (1 + tear * tear * .05) - float2(0, tear * tear * 40.), size, 27., seed, spun, dew * (1 - smoothstep(0., .8, fall)), t, px, moon - hub, soft, .92, w);
                float hold = tear > 0 ? spiderTear(w, tear, 3.4) : 1.;
                w.light *= hold; w.cover *= hold; w.drop *= hold;
                spiderDrops(p, size, seed, dew, fall, t, px, moon - hub, w);
                o.light += w.light; o.cover = max(o.cover, w.cover);
                if (w.drop > o.drop) { o.drop = w.drop; o.bend = w.bend; }
            }
        }
        // Two rays for each pixel, so that edges are smooth.
        float3 v = o.drop > .4 ? spiderThrough(o, spiderRay(g, e), e, t, 44, true) : .5 * (spiderCity(e.at, spiderRay(g + float2(.27, .27) * px, e), t, e.f, 44, true) + spiderCity(e.at, spiderRay(g - float2(.27, .27) * px, e), t, e.f, 44, true));
        v = v * 1.22 * (1 - o.cover) + o.light * 1.45;
        return float4(spiderGrade(v, in.at) * open, open);
    }

    if (kind == wake) {
        SpiderEye e = spiderSwing(u, t);
        SpiderSilk o = {};
        float2 p = g - at; float snap = exp(-s * 5.) * sin(s * 42.);
        p *= 1. + .03 * snap;
        spiderOrb(p, R * 1.05, 23., 4.2, 1., .8, t, px, spiderSpot(spiderMoon, e) - at, 0., 1.1, o);
        float left = spiderTear(o, s - .35, 1.7), fade = 1 - smoothstep(1.7, 2.7, s);
        if (left > 0) c = float4(spiderThrough(o, spiderRay(g, e), e, t, 34, false) * 1.22, 1) * left;
        spiderShadow(c, saturate(dot(o.light, .2)) * fade * .6);
        c.rgb += o.light * fade * (left * .6 + .75) + spiderSilkColor * .5 * o.drop * 0.;
        return c;
    }

    if (kind == enter) {
        float black = smoothstep(3.3, 4.35, s);
        // Threads over the desktop.
        float dark = 0; float3 light = 0;
        if (s < 5.0) {
            float away_ = s < 4.9 ? 1. : exp((s - 4.9) * 3.4);
            float2 p = (g - at) / away_ + at;
            int4 mine = spiderNear(u, windows);
            // Two lamps for each screen, that move slowly. The threads shine only where these reach them.
            float2 middle = u.frame.xy + u.frame.zw * .5; float k0 = float(u.count.z) * 1.7;
            float4 lamps = float4(middle + u.frame.zw * float2(.36 * sin(s * .8 + k0), .30 * cos(s * .6 + k0)), middle + u.frame.zw * float2(.42 * cos(s * .7 + 2. + k0), -.36 * sin(s * .9 + 1. + k0)));
            for (float i = 0; i < spiderShots + 22.; i++) {
                float2 a, b; float age = s - spiderTie(i, u, windows, mine, a, b);
                if (age > 0) spiderSpun(p, a, b, i + (i < spiderShots ? 0. : k0 * 31.), age, s, wall, px, lamps, light, dark);
            }
            light *= (1 - .72 * smoothstep(3.5, 4.5, s)) * (1 - smoothstep(4.7, 5.0, s));
            dark *= 1 - black;
        }
        // Night falls while the threads close in.
        float2 rim = in.at - .5; float seen = min(.93, .90 * pow(smoothstep(.2, 3.35, s), 1.25) * (1. + .5 * dot(rim, rim)));
        c.a = max(max(seen, black), max(seen, dark * .82));
        c.rgb = 0;
        if (s > 3.2) {
            SpiderEye e = spiderDive(u, s);
            // The first web grows, and then we go through it. The second one catches us.
            bool second = s > 6.2;
            float hitAt = 7.45, hit = s - hitAt, zoom = second ? (hit < 0 ? .12 + .88 * pow(saturate(1 + hit / .5), 3.) : 1. + .075 * exp(-hit * 3.4) * sin(hit * 27.)) : s < 4.85 ? 1. + .012 * sin(s * 71.) * smoothstep(3.2, 4.4, s) : exp(pow(s - 4.85, 1.5) * 4.6);
            float spun = second ? 1. : saturate((s - 3.15) / 1.6);
            SpiderSilk o = {};
            float2 p = (g - at) / zoom, moon = spiderSpot(spiderMoon, e) - at;
            if (hit > 0) p += spiderBreeze(g, s * 6., 50. * exp(-hit * 1.6));
            else p += 5. * wall * float2(noise2(g / 260. + s * 21.) - .5, noise2(g / 260. - s * 19.) - .5) * smoothstep(3.3, 4.2, s) * smoothstep(5., 4.8, s);
            bool there = second ? hit > -.5 : s < 5.75;
            if (there) spiderOrb(p, R * 1.05, second ? 23. : 26., second ? 4.2 : 8.8, spun, second ? .75 : smoothstep(4.3, 4.8, s), s, px / zoom, second ? moon : float2(0, R * .22), 0., 1.05, o);
            float fade = second ? smoothstep(-.5, -.2, hit) : 1 - smoothstep(5.05, 5.4, s);
            o.light *= fade; o.cover *= fade; o.drop *= fade;
            float left = second && hit > 0 ? spiderTear(o, s - 7.95, 1.0) : 1.;
            float flash = exp(-pow((s - 4.8) / .16, 2.)), wet = 1. + 2.4 * flash;
            if (left > 0 && black > 0) {
                float3 v = 0; float speed = s > 5. && s < 7.6 ? pow(max(cos((s - 6.3) / 1.3 * 1.5708), 0.), .7) : 0.;
                if (speed > .1 && o.drop < .4) {
                    // A film camera's shutter stays open for a moment.
                    float j = fract(52.9829 * fract(dot(in.position.xy, float2(.06711, .00584))));
                    for (int k = 0; k < 4; k++) { SpiderEye f = spiderDive(u, s - (float(k) + j) * .0042); v += .25 * spiderCity(f.at, spiderRay(g, f), t, f.f, 26, false); }
                } else v = spiderThrough(o, spiderRay(g, e), e, t, 34, false);
                v *= 1.35;
                // Threads whip by.
                if (speed > 0) for (int k = 0; k < 9; k++) {
                    float q = s * 2.1 + float(k) / 9., m = floor(q), f = fract(q), h = hash1(m * 9. + float(k)) * 6.28318, near = .07 / (1.02 - f);
                    float2 dir = float2(cos(h), sin(h)), n = float2(-dir.y, dir.x), w = (g - e.mid) / (u.frame.w * wall);
                    float2 th = spiderThread(w * 1000., (n * near - dir * 5.) * 1000., (n * near + dir * 5.) * 1000., 30. * f, 12. * f, s * 60. + float(k), 1., .8 + 5. * f * f * f, .7);
                    v += spiderSilkColor * mix(float3(1), spiderColors(th.y * 9. + f) * 1.4, .24) * th.x * speed * smoothstep(0., .35, f) * (.25 + 1.1 * pow(noise2(float2(th.y * 26. - s * 9., float(k) * 7.)), 2.));
                }
                v = spiderGrade(v, in.at) * left * black;
                c.rgb += v; c.a = max(c.a * (second ? 0. : 1.), left * black);
            } else if (second) c.a = 0;
            float silk = second ? 1 - smoothstep(8.6, 9.15, s) : 1.;
            // Loose threads fall and curl once their meshes are gone.
            spiderShadow(c, saturate(dot(o.light, .22)) * silk * .55);
            c.rgb = c.rgb * (1 - o.cover * left) + o.light * silk * wet * (second ? (left < .5 ? 1.0 : 1.5) : 2.1);
            c.rgb += spiderSilkColor * flash * .10;
            if (second && hit > 0) c.rgb += spiderSilkColor * exp(-hit * 11.) * .30;
        }
        c.rgb += light;
        return c;
    }

    if (kind == cut) {
        float a = saturate(s / .28);
        SpiderSilk o = {};
        if (s < .6) spiderOrb((g - at) * (1 + a * 1.6), R, 22., 4.2, 1., 0., t, px, float2(0, 60.), 0., 1.1, o);
        return float4(o.light * .8 * (1 - smoothstep(.12, .5, s)), a);
    }

    if (kind == done) {
        // A small web of silver spins itself, its drops light up once from the hub outward, and it falls apart mesh by mesh.
        float2 p = g - at - float2(0, 20.); float big = 250., gone = s - (L - 1.25);
        float spun = saturate(s / .72), end = smoothstep(L - .75, L - .1, s);
        SpiderSilk o = {};
        p += spiderBreeze(g, t, 8.) + p * .03 * exp(-s * 3.) * sin(s * 40.);
        spiderOrb(p + float2(0, max(gone, 0.) * max(gone, 0.) * 40.), big, 15., 6.1, spun, smoothstep(.55, .95, s), t, px, float2(-90., 250.), 0., .55, o);
        float left = gone > 0 ? spiderTear(o, gone, 1.05) : 1., r = length(p), wave_ = (s - .95) * 700.;
        float shine = exp(-pow((r - wave_) / 60., 2.)) + .5 * exp(-pow((r - wave_ + 170.) / 80., 2.)), show = (1 - end) * smoothstep(0., .10, s);
        // Dark behind it, or silver could not be seen on a white window.
        float shade = .74 * exp(-pow(r / 265., 4.)) * smoothstep(0., .45, s) * (1 - smoothstep(0., .9, gone));
        float3 gold = mix(float3(1), float3(.70, 1., .82), .35), silver = mix(float3(dot(o.light, float3(.33))), o.light, .35);
        c.a = max(shade, saturate(dot(o.light, .3)) * .7 * left) * show;
        c.rgb = silver * gold * (1.05 + 2.2 * shine) * show * mix(.30, 1., smoothstep(8., 95., r)) * mix(.06, 1., left);
        // It runs on over all screens along a few long threads.
        for (int i = 0; i < 5; i++) {
            float a = 6.28318 * (float(i) + .5 * hash1(float(i) + 2.)) / 5.; float2 dir = float2(cos(a), sin(a) * .5);
            float2 th = spiderThread(g, at, at + normalize(dir) * R * 1.1, 60. + 70. * hash1(float(i) + 9.), 9. * exp(-s * 1.8), s * 60. + float(i), saturate(s / .4), .55, px);
            float far = th.y * R * 1.1, w = exp(-pow((far - (s - .95) * 3800.) / 260., 2.));
            c.rgb += spiderSilkColor * gold * th.x * show * (.20 + .9 * w) * smoothstep(big * .9, big * 1.3, far);
            c.a = max(c.a, th.x * .4 * show);
        }
        return c;
    }

    if (kind == alert) {
        // All threads are pulled until they break, one by one, and whip back.
        float end = 1 - smoothstep(L - .9, L - .1, s); float3 hot = float3(1., .20, .13);
        float2 v = abs(in.at - .5) * 2.; float rim = pow(max(v.x, v.y), 5.);
        float beat = .55 + .45 * sin(s * 9.) * exp(-s * .8);
        c.rgb = hot * rim * .30 * beat * end * smoothstep(0., .25, s); c.a = rim * .38 * end * smoothstep(0., .25, s);
        for (int i = 0; i < 13; i++) {
            float h = hash1(float(i) * 2.3 + 1.), when = .55 + .085 * float(i) + .12 * h, gone = s - when; float2 a, b; spiderEnds(float(i) + 40., u, a, b);
            float out = saturate(s / .22), where = .3 + .4 * hash1(float(i) + 8.);
            float shake = gone < 0 ? (3. + 9. * s) * wall : 0.;
            float2 e = b - a; float l = length(e); e /= l; float x = dot(g - a, e) / l; float2 n = float2(-e.y, e.x);
            if (gone < 0) {
                float2 th = spiderThread(g, a, b, 0., shake, s * 90. + h * 20., out, 1.1, px);
                float bright = 1. + 2.5 * smoothstep(-.2, 0., gone);
                c.rgb += mix(spiderSilkColor, hot, smoothstep(.1, .5, s)) * th.x * bright; c.a = max(c.a, th.x * .6);
                continue;
            }
            // Each half shrinks to its anchor, in waves that grow toward the loose end, and falls.
            for (int k = 0; k < 2; k++) {
                float y = k == 0 ? x : 1 - x, len = (k == 0 ? where : 1 - where) * (1 - .55 * (1 - exp(-gone * 3.)));
                if (y < 0 || y > len) continue;
                float f = y / len, curl = 130. * wall * f * f * exp(-gone * 1.1) * sin(f * 11. - gone * 17. + h * 9.), drop_ = 420. * gone * gone * f * f;
                float d = dot(g - a, n) - curl + drop_ * n.y;
                float line = spiderLine(d * .75, 1.1, px, 0.) + .04 * exp(-abs(d) / 9.);
                c.rgb += mix(hot, float3(1., .75, .55), f * f * exp(-gone * 4.)) * line * end * (1. + 2. * exp(-gone * 6.) * f); c.a = max(c.a, line * .5 * end);
            }
            float2 q = g - (a + e * where * l); float r = length(q) / wall;
            c.rgb += float3(1., .55, .35) * exp(-gone * 13.) * (3. * exp(-r / 13.) + .55 * exp(-r / 100.));
        }
        return c;
    }

    if (kind == ping) {
        // The window lands in a net that gives way and springs back.
        float2 half_ = max(u.from.zw, float2(120, 90)), p = g - at; float hit = max(s - .06, 0.), end = 1 - smoothstep(.8, L - .1, s);
        float2 back = u.from.xy - at; float l = length(back);
        // The thread it hung on.
        if (l > 40.) {
            float2 th = spiderThread(g, u.from.xy, at, 40. * exp(-s * 6.), 26. * exp(-s * 5.), s * 80., 1., 1., px);
            float gone = smoothstep(0., .5, s); float v = th.x * smoothstep(gone - .02, gone + .25, th.y) * end * step(.02, max(abs(p.x) - half_.x, abs(p.y) - half_.y));
            c.rgb += spiderSilkColor * v * 1.4; c.a = max(c.a, v * .4);
        }
        float2 q = abs(p) - half_; float e = length(max(q, 0.)) + min(max(q.x, q.y), 0.);
        float spring = exp(-hit * 5.5) * sin(hit * 38.) * 16.;
        for (int i = 0; i < 26; i++) {
            if (hash1(float(i) + 3.) < .12) continue;
            float f = float(i) / 26. * 6.28318; float2 dir = normalize(float2(cos(f), sin(f)) * half_);
            float2 a = dir * min(half_.x / max(abs(dir.x), .01), half_.y / max(abs(dir.y), .01)), b = a + dir * (260. + 420. * hash1(float(i) + 11.));
            float out = saturate(s / .09), fade = end * (1 - smoothstep(.45 + .35 * hash1(float(i)), 1.25, s));
            float2 th = spiderThread(p, a - dir * abs(spring) * .4, b, 6., abs(spring) * .10, s * 75. + float(i), out, .95, px);
            float v = th.x * fade * (1 - .85 * th.y);
            c.rgb += spiderSilkColor * mix(float3(1), spiderColors(th.y + float(i) * .3) * 1.5, .16) * v * (1.1 + 1.8 * exp(-hit * 7.)); c.a = max(c.a, v * .45);
        }
        // Two rounds of net between them, bent by the hit.
        float turn_ = atan2(p.y / half_.y, p.x / half_.x) / 6.28318 * 26., wob = 13. * abs(sin(turn_ * 3.14159));
        for (int k = 0; k < 3; k++) {
            float d = e - 26. - 30. * float(k) - 9. * float(k * k) + wob * (1. + .4 * float(k)) - spring * (1. - .25 * float(k)), v = spiderLine(d * .8, .75, px, 0.) * end * step(.12, hash2(float2(floor(turn_), float(k)))) * smoothstep(.03, .10, s) * (1 - smoothstep(.4, 1.1 - .15 * float(k), s));
            c.rgb += spiderSilkColor * mix(float3(1), spiderColors(turn_ * .13 + float(k) * .3) * 1.5, .2) * v * 1.0; c.a = max(c.a, v * .4);
        }
        float glow = exp(-abs(e) / 10.) * exp(-hit * 6.) * step(-2., e);
        c.rgb += spiderSilkColor * glow * .8;
        return c;
    }

    if (kind == act) {
        // The real windows of one project, tied together.
        float end = 1 - smoothstep(L - .9, L - .1, s), begin = smoothstep(0., .4, s);
        c.a = .34 * begin * end;
        float over_ = 0;
        for (int i = 0; i + 1 < u.count.y; i += 2) {
            float4 m = marks[i], b = marks[i + 1];
            float age = s - .25 - b.z; if (age < 0) continue;
            float2 lo = min(m.xy, m.zw) - 190., hi = max(m.xy, m.zw) + 190.;
            if (any(g < lo) || any(g > hi)) continue;
            float2 e = m.zw - m.xy; float l = max(length(e), 1.); e /= l; float2 n = float2(-e.y, e.x);
            float3 tint = mix(spiderSilkColor, spiderTint(b.x), .55);
            bool works = b.x < .5, torn = b.x > 1.5 && b.x < 2.5;
            float2 q = float2(dot(g - m.xy, e) / l, dot(g - m.xy, n));
            // Wide at the windows and narrow between them, as threads are that pull at each other.
            float w0 = min(l * .5, 190.), z0 = abs(2. * q.x - 1), W = w0 * (.24 + .76 * pow(z0, 1.7)), sag = (l * (torn ? .055 : .024) + 4.) * 4. * q.x * (1 - q.x), y = q.y + sag * n.y;
            float slope = w0 * .76 * 1.7 * 2. / l * pow(z0, .7);
            if (q.x > 0 && q.x < 1) {
                for (int k = 0; k < 9; k++) {
                    float h = hash1(b.y * 90. + float(k) * 3.3), late = age - .035 * float(k), out = saturate(late / .22), hit = late - .22;
                    if (late < 0 || q.x > out) continue;
                    float at_ = (float(k) - 4.) / 4. + .12 * (h - .5), shake = (16. * exp(-max(hit, 0.) * 3.) + (works ? 1.8 : .3)) * sin(3.14159 * q.x * (2. + floor(h * 3.))) * sin(s * 44. + h * 30.);
                    float d = (y - at_ * W - shake) / sqrt(1 + pow(slope * at_, 2.)), v = spiderLine(d, k == 4 ? 1.2 : .75, px, 0.) + .03 * exp(-abs(d) / 7.);
                    if (torn) v *= step(.05 + .05 * h, abs(q.x - .5 + .14 * (h - .5)));
                    float run = works ? exp(-pow((q.x - fract(s * .45 + h)) * 8., 2.)) : b.x < 1.5 ? .6 : 0.;
                    c.rgb += tint * mix(float3(1), spiderColors(q.x * 3. + h) * 1.4, .18) * v * end * (.80 + 1.9 * run + 1.6 * exp(-max(hit, 0.) * 6.)); over_ = max(over_, v);
                }
                // Short threads across, each of them hanging between two long ones.
                float cells = max(4., floor(l / 30.)), lane = (y / max(W, 1.)) * 4., bow = abs(sin(lane * 3.14159)), z = q.x * cells + (q.x < .5 ? .42 : -.42) * bow, m = floor(z + .5);
                float wide = z - m - (hash2(float2(m, floor(lane + .0)) + b.y * 50.) - .5) * .5, d = wide * l / cells;
                float v = spiderLine(d * .8, .6, px, 0.) * smoothstep(1.04, .98, abs(y) / W) * step(q.x, saturate((age - .3) / .5)) * step(.14, hash2(float2(m + 9., floor(lane)) + b.y * 20.)) * (torn ? step(.11, abs(q.x - .5)) : 1.) * end;
                c.rgb += tint * v * .5; over_ = max(over_, v * .7);
            }
        }
        // The edges of all windows get a thin gleam.
        for (int i = 0; i < u.count.x; i++) {
            float4 w = windows[i]; float2 q = abs(g - w.xy) - w.zw; float d = length(max(q, 0.)) + min(max(q.x, q.y), 0.);
            if (d > 40. || d < -8.) continue;
            c.rgb += spiderSilkColor * (.45 * exp(-d * d / 2.) + .10 * exp(-abs(d) / 9.)) * begin * end;
        }
        spiderShadow(c, over_ * .45 * end);
        return c;
    }
    return c;
}

// ---- Drops and mist, moved by the chip
vertex Dust spiderDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    float i = float(iid); float3 h = float3(hash1(i * .137 + .1), hash1(i * .211 + 3.), hash1(i * .317 + 7.));
    float2 size = u.frame.zw, at = 0, half_ = 0, way = float2(1, 0); float4 c = 0; float s = u.time.x, t = u.time.z, wall = max(1., u.all.z / 3400.); int kind = u.kind.x;
    if (u.kind.y > 0) {
        // Behind windows and on the live screen: a little mist in the moonlight.
        float slow = .25 + .75 * h.z;
        at = fract(float2(h.x + t * .0022 * slow + .015 * sin(t * .11 + h.y * 30.), h.y - t * .0016 * slow)) * (size + 40.) - 20.;
        half_ = float2(.8 + 1.5 * h.z * h.z);
        c = float4(float3(.10, .14, .19) * (.25 + h.z) * (.6 + .4 * sin(t * .5 + h.x * 40.)), 1);
    } else if (kind == away) {
        if (iid < 5200) {
            // Fine rain, near and far, that comes and goes.
            float near = h.z * h.z, rain = smoothstep(.50, .75, .5 + .5 * sin(6.28318 * t / 300. + 1.)), fall = (520. + 900. * near);
            at = float2(fract(h.x + .11 * sin(6.28318 * t / 600.)), 1 - fract(h.y + t * floor(fall / size.y * 60. + .5) / 60.)) * (size + 120.) - 60.;
            way = float2(-.10, -1); half_ = float2(5. + 17. * near, .55 + .5 * near);
            c = float4(float3(.42, .52, .64) * (.05 + .20 * near) * rain * smoothstep(.2, 2.3, s), rain > .01 ? 1. : 0.);
        } else {
            // All drops that fly off when the web tears.
            float age = fmod(t, 120.) - 95.2 - h.x * 2.2; if (age > 0 && age < 2.4) {
                float2 from = float2(h.y, hash1(i * .73)) * size, v = (float2(hash1(i * .91), hash1(i * .57)) - .5) * float2(420., 300.);
                at = from + v * age - float2(0, 490. * age * age); way = v - float2(0, 980. * age); half_ = float2(1.6 + 3. * age + 2. * h.z, 1.1 + 1.1 * h.z);
                c = float4(float3(.8, .95, 1.1) * (1 - age / 2.4) * .8, 1);
            }
        }
    } else if (kind == enter || kind == wake) {
        float hit = kind == wake ? .35 : 7.95, long_ = kind == wake ? 1.7 : 1.;
        if (iid < 4200) {
            // From the meshes that open.
            float a = h.x * 6.28318, r = sqrt(h.y) * u.origin.z; float2 dir = float2(cos(a), sin(a)); float age = s - hit - (.06 + .56 * h.y + .15 * h.z) * long_;
            if (age > 0 && age < 1.1) { float2 v = dir * (180. + 520. * h.z) * wall; at = u.origin.xy + dir * r + v * age - float2(0, 700. * age * age) - u.frame.xy; way = v - float2(0, 1400. * age); half_ = float2(2. + 7. * h.z, .9 + 1.1 * h.z) ; c = float4(float3(.8, .95, 1.15) * pow(1 - age / 1.1, 1.5) * 1.2, 1); }
        } else if (kind == enter && s < 3.6) {
            // Off each thread that snaps tight.
            float2 a, b; float k = floor(h.x * 48.), age = s - .16 - spiderTie(k, u, windows, spiderNear(u, windows), a, b);
            if (age > 0 && age < .9) { float2 v = (float2(h.z, hash1(i * .77)) - .5) * 420. * wall; at = mix(a, b, h.y) + v * age - float2(0, 520. * age * age) - u.frame.xy; way = v - float2(0, 1040. * age); half_ = float2(1.6 + 3. * h.z, .8 + .6 * h.z); c = float4(float3(.75, .9, 1.05) * (1 - age / .9), 1); }
        } else if (kind == enter && s > 5.1 && s < 7.6) {
            // Mist that rushes past.
            SpiderEye e = spiderEye(u); float f = fract(h.x + s * (.9 + .5 * h.z)), a = h.y * 6.28318, r = (.02 + .10 * h.z) / (1.03 - f) * u.all.w * .9; float2 dir = float2(cos(a), sin(a));
            at = e.mid + dir * r * float2(wall * .8, 1) - u.frame.xy; way = dir; half_ = float2(2. + 46. * f * f, .6 + 1. * f * f); c = float4(float3(.35, .45, .58) * f * sin((s - 5.1) / 2.5 * 3.14159), 1);
        }
    } else if (kind == done && iid < 1500) {
        float age = s - u.time.y + 1.15 - h.z * .6 - h.x * .15, a = h.y * 6.28318, r = sqrt(h.z) * 290.;
        if (age > 0 && age < 1.) { at = u.origin.xy + float2(cos(a), sin(a)) * r - float2(0, 600. * age * age) - u.frame.xy; way = float2(0, 1); half_ = float2(2. + 8. * age, 1.2); c = float4(float3(.55, 1., .75) * (1 - age) * .8, 1); }
    } else if (kind == ping && iid < 420) {
        float age = s - .05 - .03 * h.x, a = h.y * 6.28318; float2 dir = float2(cos(a), sin(a)), half2 = max(u.from.zw, float2(120, 90));
        if (age > 0 && age < .8) { float2 v = dir * (120. + 460. * h.z); at = u.origin.xy + dir * min(half2.x / max(abs(dir.x), .01), half2.y / max(abs(dir.y), .01)) + v * age - float2(0, 500. * age * age) - u.frame.xy; way = v - float2(0, 1000. * age); half_ = float2(2. + 5. * h.z, 1.1); c = float4(float3(.75, .9, 1.05) * (1 - age / .8), 1); }
    } else if (kind == alert && iid < 2600) {
        float k = floor(h.x * 13.), q = hash1(k * 2.3 + 1.), age = s - (.55 + .085 * k + .12 * q);
        if (age > 0 && age < .9) { float2 a, b; spiderEnds(k + 40., u, a, b); float d = h.y * 6.28318; float2 v = float2(cos(d), sin(d)) * (60. + 640. * h.z * h.z) * wall; at = mix(a, b, .3 + .4 * hash1(k + 8.)) + v * age - float2(0, 600. * age * age) - u.frame.xy; way = v - float2(0, 1200. * age); half_ = float2(2. + 7. * h.z, 1.); c = float4(float3(1., .42, .22) * (1 - age / .9), 1); }
    }
    return piece(vid, at, half_, way, c, u);
}
"""

// MARK: - Sounds

/// Plucked threads, air, and something heavy below.
private enum SpiderSound {
    /// The same times as in the shader.
    static let shots = (0..<26).map { 0.3 + 2.5 * sqrt(Double($0) / 25) }

    /// A thread that is plucked: a wave runs back and forth in a line and gets duller. Added to `to`.
    static func string(_ to: inout [Float], at: Double, pitch: Double, gain: Double, down: Double, dull: Double = 0.5, bend: Double = 0, seed: UInt64 = 1) {
        let start = Int(at * Tone.rate), size = max(4, Int(Tone.rate / pitch)), end = min(to.count, start + Int(down * 3 * Tone.rate))
        guard start < end else { return }
        var noise = Tone.Noise(seed), line = [Double](repeating: 0, count: size), soft = 0.0
        for i in line.indices { soft += (noise.next() - soft) * 0.55; line[i] = soft }
        let keep = pow(0.001, Double(size) / Tone.rate / (down * 2.2))
        var place = 0.0, last = 0.0
        for i in start..<end {
            let t = Double(i - start) / Tone.rate, step = 1 + bend * exp(-t * 9)
            // Read a little faster at first: a pull makes it higher.
            place += step
            while place >= Double(size) { place -= Double(size) }
            let a = Int(place), b = (a + 1) % size, x = line[a] + (line[b] - line[a]) * (place - Double(a))
            let new = (x * (1 - dull * 0.5) + last * dull * 0.5) * keep
            last = x
            line[a] = new
            to[i] += Float(x * gain * min(1, t / 0.0008))
        }
    }
    /// Air that is cut: noise around a pitch that moves.
    static func air(_ to: inout [Float], at: Double, length: Double, from: Double, till: Double, gain: Double, peak: Double = 0.6, ring: Double = 0.6, seed: UInt64 = 5) {
        var noise = Tone.Noise(seed), filter = Tone.Filter()
        let start = Int(at * Tone.rate), count = Int(length * Tone.rate)
        for i in 0..<count where start + i < to.count {
            let x = Double(i) / Double(count), shape = x < peak ? pow(x / peak, 2) : pow((1 - x) / (1 - peak), 1.5)
            _ = filter.next(noise.next(), from * pow(till / from, x), ring: ring)
            to[start + i] += Float(filter.middle * shape * gain)
        }
    }
    /// A deep blow whose pitch drops.
    static func low(_ to: inout [Float], at: Double, from: Double, till: Double, down: Double, gain: Double) {
        var voice = Tone.Voice()
        let start = Int(at * Tone.rate), end = min(to.count, start + Int(down * 6 * Tone.rate))
        guard start < end else { return }
        for i in start..<end { let t = Double(i - start) / Tone.rate; to[i] += Float(voice.next(till + (from - till) * exp(-t * 14)) * Tone.pluck(t, up: 0.004, down: down) * gain) }
    }
    /// The dry click of something that sticks.
    static func snap(_ to: inout [Float], at: Double, gain: Double, seed: UInt64) {
        var noise = Tone.Noise(seed), filter = Tone.Filter()
        let start = Int(at * Tone.rate)
        for i in 0..<1800 where start + i < to.count { let t = Double(i) / Tone.rate; _ = filter.next(noise.next(), 2300, ring: 0.3); to[start + i] += Float(filter.middle * exp(-t * 190) * gain) }
    }
    static func empty(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * Tone.rate)) }
    /// As loud as `peak`, whatever was added.
    static func level(_ all: [Float], _ peak: Float) -> [Float] { let most = all.reduce(0) { max($0, abs($1)) }; return most > 0 ? all.map { $0 / most * peak } : all }
    static let scale = [73.4, 110, 146.8, 164.8, 220, 246.9, 293.7, 329.6, 440, 493.9]

    static let all: [String: @Sendable () -> [Float]] = [
        "enter": {
            var x = empty(9.0)
            for (i, at) in shots.enumerated() {
                let near = i < 5 ? 1.0 : 0.55, seed = UInt64(i + 2)
                air(&x, at: max(0, at - 0.02), length: 0.2, from: 900, till: 4200, gain: 0.55 * near, peak: 0.8, seed: seed)
                snap(&x, at: at + 0.16, gain: 1.5 * near, seed: seed)
                string(&x, at: at + 0.16, pitch: scale[(i * 7 + i / 3) % scale.count] * (i % 5 == 4 ? 2 : 1), gain: 1.1 * near, down: i < 5 ? 0.9 : 0.45, bend: 0.05, seed: seed)
                if i < 6 { low(&x, at: at + 0.16, from: 120, till: 48, down: 0.12, gain: 0.35) }
            }
            // All pull tight: a tone that climbs and trembles.
            var voices = [Tone.Voice](repeating: .init(), count: 5), noise = Tone.Noise(77), filter = Tone.Filter()
            for i in Int(2.8 * Tone.rate)..<Int(5.0 * Tone.rate) {
                let t = max(0, Double(i) / Tone.rate - 2.8), f = 55 * pow(2, t * 0.75), swell = pow(min(t / 1.95, 1), 1.7) * min(1, max(0, 2.2 - t) / 0.12)
                var sum = 0.0
                for k in voices.indices { sum += voices[k].saw(f * [1, 1.5, 2.01, 3.02, 4.03][k]) * [0.3, 0.2, 0.16, 0.1, 0.07][k] }
                _ = filter.next(sum + noise.next() * 0.12, 300 + 2600 * swell)
                x[i] += Float(filter.next(sum, 260 + 2400 * swell) * swell * 1.25 * (0.72 + 0.28 * sin(t * (40 + t * 22))))
            }
            // The web builds itself: many small plucks, faster and higher.
            for i in 0..<34 { let f = Double(i) / 34; string(&x, at: 3.25 + 1.45 * pow(f, 0.75), pitch: scale[i * 3 % 10] * (f > 0.5 ? 4 : 2), gain: 0.4 + 0.2 * f, down: 0.22, seed: UInt64(i + 60)) }
            for (k, pitch) in [587.3, 880, 1174.7, 1760].enumerated() { string(&x, at: 4.78 + Double(k) * 0.012, pitch: pitch, gain: 0.26, down: 1.1, dull: 0.25, seed: UInt64(k + 200)) }
            // Down between the towers.
            low(&x, at: 5.0, from: 110, till: 31, down: 0.5, gain: 0.9)
            air(&x, at: 4.95, length: 2.6, from: 260, till: 900, gain: 2.4, peak: 0.52, ring: 0.35, seed: 31)
            air(&x, at: 5.3, length: 1.9, from: 1500, till: 700, gain: 1.3, peak: 0.52, ring: 0.5, seed: 33)
            for i in 0..<8 { air(&x, at: 5.35 + Double(i) * 0.24, length: 0.2, from: 3400, till: 700, gain: 1.1, peak: 0.4, seed: UInt64(i + 90)) }
            // Caught, and it tears.
            low(&x, at: 7.45, from: 160, till: 36, down: 0.32, gain: 1.15)
            for (k, pitch) in [73.4, 110, 146.8, 220].enumerated() { string(&x, at: 7.45 + Double(k) * 0.008, pitch: pitch, gain: 0.55, down: 0.9, bend: 0.09, seed: UInt64(k + 120)) }
            for i in 0..<26 { let at = 7.98 + 0.8 * pow(Double(i) / 26, 0.8); snap(&x, at: at, gain: 2.4 * (1 - Double(i) / 40), seed: UInt64(i + 300)); string(&x, at: at, pitch: scale[(i * 3) % 10] * 3, gain: 0.3, down: 0.14, bend: -0.2, seed: UInt64(i + 330)) }
            // Quiet parts come forward, loud ones become round.
            return level(Tone.room(x.map { tanh($0 * 1.5) * 0.8 }, size: 1.6, wet: 0.32), 0.88)
        },
        "wake": {
            var x = empty(2.3)
            string(&x, at: 0, pitch: 110, gain: 0.6, down: 0.7, bend: 0.08, seed: 3); string(&x, at: 0.005, pitch: 220, gain: 0.4, down: 0.7, bend: 0.08, seed: 4)
            snap(&x, at: 0, gain: 1, seed: 9)
            for i in 0..<20 { let at = 0.4 + 1.1 * pow(Double(i) / 20, 0.8); snap(&x, at: at, gain: 0.6, seed: UInt64(i + 40)); string(&x, at: at, pitch: scale[i * 3 % 10] * 2, gain: 0.13, down: 0.25, seed: UInt64(i + 50)) }
            air(&x, at: 0.3, length: 1.4, from: 400, till: 2200, gain: 0.5, peak: 0.4, ring: 0.3)
            return level(Tone.room(x, size: 1.2, wet: 0.35), 0.7)
        },
        "away": {
            var x = empty(5)
            air(&x, at: 0, length: 5, from: 240, till: 420, gain: 0.8, peak: 0.45, ring: 0.45, seed: 12)
            air(&x, at: 0.6, length: 4, from: 700, till: 380, gain: 0.3, peak: 0.5, ring: 0.7, seed: 13)
            for (i, pitch) in [146.8, 220, 329.6, 246.9].enumerated() { string(&x, at: 0.15 + Double(i) * 0.62, pitch: pitch, gain: 0.3, down: 1.6, dull: 0.7, seed: UInt64(i + 6)) }
            return level(Tone.room(x, size: 2.4, wet: 0.5), 0.55)
        },
        "done": {
            var x = empty(1.9)
            for (i, pitch) in [293.7, 440, 587.3, 880].enumerated() { string(&x, at: Double(i) * 0.13, pitch: pitch, gain: 0.42, down: 0.9, dull: 0.35, seed: UInt64(i + 14)); snap(&x, at: Double(i) * 0.13, gain: 0.25, seed: UInt64(i + 4)) }
            string(&x, at: 0.95, pitch: 1174.7, gain: 0.3, down: 0.8, dull: 0.2, seed: 21); string(&x, at: 0.95, pitch: 146.8, gain: 0.35, down: 0.9, seed: 22)
            return level(Tone.room(x, size: 1.6, wet: 0.4), 0.6)
        },
        "alert": {
            var x = empty(2.0)
            string(&x, at: 0, pitch: 58, gain: 0.8, down: 0.5, dull: 0.2, bend: 0.12, seed: 5); string(&x, at: 0, pitch: 61.7, gain: 0.7, down: 0.5, dull: 0.2, bend: 0.12, seed: 6)
            for i in 0..<13 { let at = 0.6 + 0.09 * Double(i); snap(&x, at: at, gain: 1.6, seed: UInt64(i + 70)); string(&x, at: at, pitch: 233 * pow(0.93, Double(i)), gain: 0.34, down: 0.16, bend: -0.35, seed: UInt64(i + 80)) }
            low(&x, at: 0.6, from: 130, till: 38, down: 0.3, gain: 0.8)
            return level(Tone.room(x, size: 1.4, wet: 0.35), 0.75)
        },
        "ping": {
            var x = empty(0.8)
            snap(&x, at: 0, gain: 1.4, seed: 8); low(&x, at: 0, from: 150, till: 62, down: 0.09, gain: 0.7)
            string(&x, at: 0, pitch: 146.8, gain: 0.5, down: 0.35, bend: 0.1, seed: 9); string(&x, at: 0.004, pitch: 220, gain: 0.34, down: 0.3, bend: 0.1, seed: 10)
            return level(Tone.room(x, size: 0.8, wet: 0.25), 0.65)
        },
        "on": {
            var x = empty(0.5)
            air(&x, at: 0, length: 0.14, from: 1200, till: 3800, gain: 0.5, peak: 0.6); snap(&x, at: 0.1, gain: 0.8, seed: 2); string(&x, at: 0.1, pitch: 293.7, gain: 0.45, down: 0.3, bend: 0.05, seed: 3)
            return level(Tone.room(x, size: 0.7, wet: 0.3), 0.5)
        },
        "lock": {
            var x = empty(0.7)
            air(&x, at: 0, length: 0.28, from: 2600, till: 260, gain: 0.8, peak: 0.3); low(&x, at: 0.2, from: 110, till: 40, down: 0.14, gain: 0.9); string(&x, at: 0.2, pitch: 73.4, gain: 0.5, down: 0.4, seed: 4)
            return level(Tone.room(x, size: 0.9, wet: 0.3), 0.6)
        },
        "web": {
            var x = empty(1.6)
            for i in 0..<9 { let at = 0.12 + 0.11 * Double(i); air(&x, at: at, length: 0.15, from: 900, till: 3600, gain: 0.35, peak: 0.8, seed: UInt64(i + 3)); snap(&x, at: at + 0.13, gain: 0.7, seed: UInt64(i + 5)); string(&x, at: at + 0.13, pitch: scale[(i * 2) % 10], gain: 0.4, down: 0.55, bend: 0.05, seed: UInt64(i + 7)) }
            return level(Tone.room(x, size: 1.4, wet: 0.35), 0.65)
        },
    ]
}
