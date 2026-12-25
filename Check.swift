import AppKit

/// Checks the rules without a camera, and the pinch on a recording of Fling's camera test.
/// Prints the claps in a sound file: one sound a line, 16000 floats a second.
func checkSound(_ path: String) {
    let data = try! Data(contentsOf: URL(fileURLWithPath: path))
    let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    var sound = ClapSound(), all: [String] = []
    for start in stride(from: 0, to: samples.count, by: 512) {
        let part = Array(samples[start..<min(start + 512, samples.count)])
        all += sound.process(part, endingAt: Double(start + part.count) / ClapSound.rate).map { String(format: "%.2f", $0.time) }
    }
    print(all.joined(separator: " "))
}

/// The rules of the styles.
private func checkStyles() {
    for (text, style) in [("Batman mode", Style.batman), ("bat man mode.", .batman), ("Go to Iron Man mode", .ironMan), ("OK, regular mode please", .regular)] {
        precondition(Style.said(text) == style, text)
    }
    for one in Style.allCases {
        for text in ["\(one.rawValue) mode", "\(one.rawValue.lowercased()) mode.", "Switch to \(one.rawValue) mode please"] { precondition(Style.said(text) == one, text) }
        precondition(Style.said(one.rawValue) == nil && Style.said("\(one.rawValue) mode is on") == nil && Style.said("I like \(one.rawValue) mode") == nil, one.rawValue)
    }
    precondition(Style.said("The Matrix mode") == .matrix && Style.said("deep see mode") == .deepSea && Style.said("dark mode") == nil && Style.said("commode") == nil)
    precondition(Agents.doing("Edit", ["file_path": "/a/b/main.swift"]) == "Edits main.swift" && Agents.doing("Bash", ["command": "secret", "description": "Run the tests"]) == "Run the tests")
    precondition(Agents.doing("Bash", ["command": "secret"]) == "Runs a command" && Agents.doing("mcp__x__update_plan", [:]) == nil)
    precondition(Plan(steps: ["completed", "in_progress", "pending", "completed"]).share == 0.5 && Plan().share == nil)
    MainActor.assumeIsolated {
        // Nobody can hear them apart if two modes, or a mode and the mask, share a phrase.
        for one in Style.allCases {
            guard let world = World.of(one) else { continue }
            let heard = SilentHost().phrases(of: world)
            precondition(Set(heard).count == heard.count, "\(one.rawValue) hears the same twice")
            for text in heard { precondition(Style.said(text) == nil && Mask.said(text) == nil && text.split(separator: " ").count > 1, "\(one.rawValue): \(text)") }
        }
    }
    for text in ["Batman", "I think Batman mode should be darker", "Batman mode is cool", "mode", "", "the regular mode is on"] {
        precondition(Style.said(text) == nil, text)
    }

    var desk = Presence(), time = 0.0, changes: [String] = []
    func pass(_ seconds: Double, face: Bool, idle: (Double) -> Double) {
        for step in 0..<Int(seconds * 30) {
            time += 1.0 / 30
            if let change = desk.see(isFace: face, isHand: false, idle: idle(Double(step) / 30), at: time) { changes.append("\(change)") }
        }
    }
    pass(60, face: true) { $0 }
    pass(19, face: false) { 60 + $0 }
    pass(5, face: true) { 80 + $0 }
    precondition(changes.isEmpty, "a short look away")
    pass(60, face: false) { _ in 1 }
    precondition(changes.isEmpty, "somebody types without being seen")
    pass(25, face: false) { $0 }
    precondition(changes == ["left"])
    pass(0.1, face: true) { 30 + $0 }
    pass(2, face: false) { 30 + $0 }
    precondition(changes == ["left"], "one wrong image")
    pass(1, face: true) { 40 + $0 }
    precondition(changes == ["left", "back"])
    pass(25, face: false) { 40 + $0 }
    pass(1, face: false) { _ in 0.1 }
    precondition(changes == ["left", "back", "left", "back"], "the mouse brings it back")

    var light = Spotlight()
    precondition(light.look(at: 0, time: 0) && !light.look(at: 1, time: 1) && !light.look(at: 0, time: 1.2))
    precondition(!light.look(at: 1, time: 2) && !light.look(at: nil, time: 2.1) && !light.look(at: 1, time: 2.2) && light.look(at: 1, time: 2.6) && light.screen == 1)

    // Sessions as Claude Code writes them.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("look-check-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let project = folder.appendingPathComponent("p"), start = Date().addingTimeInterval(-60)
    try! FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let form = ISO8601DateFormatter()
    form.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let now = form.string(from: Date()), old = form.string(from: Date().addingTimeInterval(-600))
    func line(_ type: String, _ reason: String, _ date: String, _ place: String, _ more: String = "") -> String {
        "{\"type\":\"\(type)\",\"isSidechain\":false,\"cwd\":\"/x/\(place)\",\"timestamp\":\"\(date)\",\"message\":{\"stop_reason\":\"\(reason)\"}\(more)}\n"
    }
    let rest = "{\"type\":\"system\"}\nnot json\n"
    for (name, text) in [
        ("done", line("user", "", now, "shop") + line("assistant", "end_turn", now, "elsewhere") + "{\"type\":\"ai-title\",\"aiTitle\":\"New name\"}\n" + rest),
        ("working", line("assistant", "end_turn", now, "a") + line("assistant", "tool_use", now, "a") + rest),
        ("asked", line("assistant", "end_turn", now, "b") + line("user", "", now, "b")),
        ("before", line("assistant", "end_turn", old, "c") + rest),
        ("failed", line("assistant", "stop_sequence", now, "my-site", ",\"isApiErrorMessage\":true")),
    ] { try! text.write(to: project.appendingPathComponent(name + ".jsonl"), atomically: true, encoding: .utf8) }
    let news = Agents(folder: folder).news(since: start)
    precondition(news == .init(finished: ["shop"], stopped: ["my site"]), "\(news)")
    precondition(Agents.sentence(news) == "One A.I. finished, in shop. One stopped with an error, in my site.")
    precondition(Agents.sentence(.init()) == nil && spoken(minutes: 30) == nil && spoken(minutes: 2400) == "40 minutes" && spoken(minutes: 3700) == "one hour")
    let began = Date(), real = Agents().news(since: Date().addingTimeInterval(-3 * 3600))
    print(String(format: "styles pass; real sessions read in %.0f ms: %d finished, %d with an error", Date().timeIntervalSince(began) * 1000, real.finished.count, real.stopped.count))
    let titled = Agents(folder: folder).sessions(since: start)
    precondition(titled.count == 4 && titled.filter { $0.state == .working }.count == 2, "\(titled)")
    precondition(titled.first { $0.id == "done.jsonl" }?.title == "New name", "\(titled)")

    // Sub-agents: at work, answered, handed back, set to work again after that, and stopped from outside.
    let place = project.appendingPathComponent("done/subagents")
    try! FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    func part(_ type: String, _ reason: String, _ content: String) -> String { "{\"type\":\"\(type)\",\"message\":{\"stop_reason\":\"\(reason)\",\"content\":[\(content)]}}\n" }
    let bash = "{\"type\":\"tool_use\",\"name\":\"Bash\"}", back = "{\"type\":\"tool_use\",\"name\":\"SubagentHandback\"}", result = "{\"type\":\"tool_result\"}", words = "{\"type\":\"text\"}"
    let handed = part("assistant", "tool_use", back) + part("user", "", result)
    let files = [
        ("work", part("assistant", "tool_use", bash)), ("next", part("assistant", "tool_use", bash) + part("user", "", result)), ("answer", part("assistant", "end_turn", words)),
        ("back", handed), ("again", handed + part("user", "", words)), ("killed", part("assistant", "tool_use", bash)),
    ]
    for (name, text) in files { try! text.write(to: place.appendingPathComponent("agent-\(name).jsonl"), atomically: true, encoding: .utf8) }
    let parent = project.appendingPathComponent("done.jsonl"), later = form.string(from: Date().addingTimeInterval(1))
    let notice = "{\"type\":\"queue-operation\",\"operation\":\"enqueue\",\"timestamp\":\"\(later)\",\"content\":\"<task-notification><task-id>killed</task-id><status>killed</status></task-notification>\"}\n"
    try! (String(contentsOf: parent, encoding: .utf8) + notice).write(to: parent, atomically: true, encoding: .utf8)
    let team = Agents(folder: folder), busyOne = team.sessions(since: start).first { $0.id == "done.jsonl" }!
    precondition(busyOne.state == .working && busyOne.helpers == 3, "\(busyOne)")
    precondition(Board.ago(busyOne, at: Date()) == "3 sub-agents working" && team.news(since: start).finished.isEmpty)
    for name in ["work", "next", "again"] { try! part("assistant", "end_turn", words).write(to: place.appendingPathComponent("agent-\(name).jsonl"), atomically: true, encoding: .utf8) }
    precondition(team.news(since: start).finished == ["shop"], "all are done now")
    // A command in the background: running, done, stopped, and one that is likely a server.
    func launched(_ id: String, _ date: String) -> String { "{\"type\":\"user\",\"timestamp\":\"\(date)\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"content\":\"Command running in background with ID: \(id). Output is\"}]}}\n" }
    let hours = form.string(from: Date().addingTimeInterval(-7200)), said = line("assistant", "end_turn", now, "tests"), side = project.appendingPathComponent("side.jsonl")
    let told = "{\"type\":\"queue-operation\",\"operation\":\"enqueue\",\"timestamp\":\"\(now)\",\"content\":\"<task-notification><task-id>b1</task-id><status>completed</status>\"}\n"
    let stop = "{\"type\":\"assistant\",\"timestamp\":\"\(now)\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"TaskStop\",\"input\":{\"task_id\":\"b1\"}}]}}\n"
    for (text, isWaiting) in [(launched("b1", now) + said, true), (launched("b1", now) + told + said, false), (launched("b1", now) + stop + said, false), (launched("b1", hours) + said, false)] {
        try! text.write(to: side, atomically: true, encoding: .utf8)
        let one = Agents(folder: folder).sessions(since: start).first { $0.id == "side.jsonl" }!
        precondition(one.isWaiting == isWaiting && one.state == (isWaiting ? .working : .finished), "\(one)")
        precondition(Board.ago(one, at: Date()) == (isWaiting ? "waiting for a command" : "finished just now"))
    }
    for one in Agents().sessions(since: Date().addingTimeInterval(-3 * 3600)) { print("real session \(one.id.prefix(8)): \(Board.ago(one, at: Date()))") }

    // The time that is left, from the steps of a plan.
    var plan = Plan()
    func call(_ input: [String: Any]) -> [String: Any] { ["type": "assistant", "message": ["content": [["type": "tool_use", "name": "mcp__x__update_plan", "input": input]]]] }
    let zero = Date(timeIntervalSince1970: 0)
    plan.take(call(["items": [["status": "in_progress"], ["status": "pending"], ["status": "pending"], ["status": "pending"]]]), at: zero)
    precondition(plan.left(at: zero.addingTimeInterval(300)) == nil, "nothing is done yet")
    plan.take(call(["advance": true]), at: zero)
    precondition(plan.steps == ["completed", "in_progress", "pending", "pending"])
    let early = plan.left(at: zero.addingTimeInterval(300))!
    plan.take(["type": "user", "message": ["content": "<task-notification>"]], at: zero)
    plan.take(call(["done": [2, 3], "start": 4]), at: zero)
    let late = plan.left(at: zero.addingTimeInterval(300))!
    precondition(early > late && (300...600).contains(early) && late < 200, "\(early) \(late)")
    precondition(plan.left(at: zero.addingTimeInterval(20)) == nil, "too soon to tell")
    plan.take(call(["advance": true]), at: zero)
    precondition(plan.left(at: zero.addingTimeInterval(300)) == nil, "all steps are done")
    plan.take(["type": "user", "message": ["content": "And now this"]], at: zero)
    precondition(plan.steps.isEmpty && plan.began == nil)
    precondition([40, 290, 1300, 3500, 5600].map(Plan.spoken) == ["about 1 min", "about 5 min", "about 20 min", "about 1 hour", "about 1.5 hours"])
    precondition(Mask.said("Iron Man mask") == .on && Mask.said("Put on the Iron Man mask.") == .on && Mask.said("mask off") == .off && Mask.said("Take off the mask") == .off)
    precondition(Mask.said("Iron Man mode") == nil && Mask.said("I like the Iron Man mask") == nil && Style.said("Iron Man mask") == nil)

    var watch = Watch()
    func one(_ state: Agents.State, _ seconds: Double) -> Int {
        let now = start.addingTimeInterval(seconds)
        return watch.see([.init(id: "a", title: "", project: "a", state: state, date: now)], at: now).count
    }
    precondition(one(.finished, 0) == 0 && one(.working, 10) == 0 && one(.finished, 40) == 0 && one(.finished, 49) == 0, "a short answer")
    precondition(one(.working, 50) == 0 && one(.working, 100) == 0 && one(.finished, 200) == 0 && one(.finished, 210) == 1 && one(.finished, 215) == 0)
    precondition(one(.working, 220) == 0 && one(.finished, 380) == 0 && one(.working, 384) == 0 && one(.finished, 390) == 0 && one(.finished, 400) == 1, "it went on by itself in between")
    precondition(one(.working, 500) == 0 && one(.stopped, 510) == 1, "an error is always told")
    var vitals = Vitals()
    _ = vitals.processor()
    usleep(200_000)
    let busy = vitals.processor(), full = Vitals.memory()
    precondition((0...1).contains(busy) && (0.02...1).contains(full), "\(busy) \(full)")
    print(String(format: "processor %.0f%%, memory %.0f%%", busy * 100, full * 100))
    for (hour, words) in [(3, "Good evening."), (8, "Good morning."), (13, "Good afternoon."), (20, "Good evening.")] {
        precondition(greeting(at: Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date())!) == words)
    }
    for kind in Sounds.Kind.allCases {
        let samples = Sounds.samples(kind), peak = samples.map(abs).max()!
        precondition(peak > 0.2 && peak <= 1 && samples.allSatisfy(\.isFinite) && NSSound(data: Sounds.file(samples)) != nil, "\(kind)")
    }
}

func check(_ path: String) {
    checkStyles()
    // Screen 1 is below screen 0, screen 2 to the right of both. Up and down only the eyes change.
    var model = GazeModel()
    for (screen, across, eye) in [(0, 0.3, 0.13), (1, 0.0, 0.10), (2, -0.8, 0.13)] {
        for (x, y) in [(0.2, 0.2), (0.8, 0.2), (0.8, 0.8), (0.2, 0.8)] {
            model.spots.append(Spot(screen: screen, x: x, y: y, look: Look(
                yaw: across - (x - 0.5) * 0.3, pitch: 0, eyeX: 0, eyeY: eye - (y - 0.5) * 0.01)))
        }
    }
    let low = model.gaze(Look(yaw: 0.05, pitch: -0.3, eyeX: 0, eyeY: 0.1))!, high = model.gaze(Look(yaw: 0.25, pitch: -0.3, eyeX: 0, eyeY: 0.13))!
    precondition(low.screen == 1 && high.screen == 0)
    // A glance: the head stays and the eyes go to the screen on the right.
    precondition(model.gaze(Look(yaw: 0.3, pitch: 0, eyeX: -0.27, eyeY: 0.13))!.screen == 2)
    let corner = model.gaze(Look(yaw: -0.89, pitch: 0, eyeX: 0, eyeY: 0.127))!
    precondition(corner.screen == 2 && abs(corner.x - 0.8) < 0.01 && abs(corner.y - 0.8) < 0.01)
    precondition(model.gaze(Look(yaw: -0.3, pitch: 0, eyeX: 0, eyeY: 0.13), current: 0)!.screen == 0, "no flutter at the border")
    precondition(model.gaze(Look(yaw: -0.7, pitch: 0), current: 0)!.screen == 2, "without eyes")
    var part = Part()
    part.follow(Gaze(screen: 0, x: 0.55, y: 0.9))
    precondition(!part.isRight && part.isLow)
    part.follow(Gaze(screen: 0, x: 0.7, y: 0.5))
    part.follow(Gaze(screen: 0, x: 0.45, y: 0.3))
    precondition(part.isRight && !part.isLow)
    let glance = Look(yaw: 1, pitch: 0, eyeX: 0.1, eyeY: 0.1)
    precondition(Look.middle([glance, glance, Look(yaw: 2, pitch: 2)]).eyeX == 0.1, "one bad image")

    // The owner's first two runs, each also tested with what the other one learned.
    struct OldRun: Decodable {
        struct Try: Decodable { let asked: Int; let look: Look? }
        let learned: [Int: [Look]]; let tries: [Try]
    }
    let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LookAndGrab")
    let runs = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.lastPathComponent.hasPrefix("result-") }.sorted { $0.path < $1.path }
        .compactMap { try? JSONDecoder().decode(OldRun.self, from: Data(contentsOf: $0)) }
    for (i, run) in runs.enumerated() {
        for (k, teacher) in runs.enumerated() {
            let model = GazeModel(spots: teacher.learned.flatMap { screen, looks in
                looks.enumerated().map { Spot(screen: screen, x: $0.offset == 0 ? 0.3 : 0.7, y: 0.5, look: $0.element) }
            })
            let right = run.tries.filter { $0.look.flatMap { model.gaze($0) }?.screen == $0.asked }.count
            print("run \(i + 1), learned from run \(k + 1): \(right) of \(run.tries.count)")
        }
    }
    var blinks = BlinkFilter()
    precondition(!blinks.isBlinking(Look(yaw: 0, pitch: 0, eyeX: 0, eyeY: 0.11), at: 0))
    precondition(blinks.isBlinking(Look(yaw: 0, pitch: 0, eyeX: 0, eyeY: 0.02), at: 0.1))
    precondition(blinks.isBlinking(Look(yaw: 0, pitch: 0, eyeX: 0, eyeY: 0.09), at: 0.2))
    precondition(!blinks.isBlinking(Look(yaw: 0, pitch: 0, eyeX: 0, eyeY: 0.11), at: 0.31))

    // The runs with four parts, as they would go now, blinks left out.
    let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.lastPathComponent.hasPrefix("parts-") }.sorted { $0.path < $1.path }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    for run in files.compactMap({ try? decoder.decode(Report.self, from: Data(contentsOf: $0)) }) {
        let model = GazeModel(spots: run.learned)
        var right = 0, sides = 0, heights = 0
        for look in run.tries {
            var blinks = BlinkFilter()
            let open = look.images.enumerated().filter { !blinks.isBlinking($0.element, at: Double($0.offset) / 30) }.map(\.element)
            guard !open.isEmpty, let gaze = model.gaze(.middle(open)), gaze.screen == look.screen else { continue }
            right += 1
            if (gaze.x > 0.5) == (look.x > 0.5) { sides += 1 }
            if (gaze.y > 0.5) == (look.y > 0.5) { heights += 1 }
        }
        print("parts: screen \(right) of \(run.tries.count) (was \(run.tries.filter(\.isRight).count)), side \(sides), height \(heights)")
    }
    precondition(PinchSwitch().isHeld == false)

    checkHands()
    checkPretendWindows()
    checkSlides()
    precondition(Part(isRight: true, isLow: false).zone(knowsSides: true, knowsHeights: true) == .topRight)
    precondition(Part(isRight: true, isLow: true).zone(knowsSides: true, knowsHeights: false) == .rightHalf)
    precondition(Part().zone(knowsSides: false, knowsHeights: true) == nil)

    // Everything Fling's camera test recorded from the MacBook. It shows no motion that is meant to do anything but
    // pinches, but what was asked for came too fast, so the steps are only a rough guide.
    struct Recording: Decodable {
        struct Step: Decodable { let motion: String; let screen: Int }
        struct Frame: Decodable { let time: Double; let step: Int; let isNow: Bool; let isSide: Bool; let aspectRatio: Double; let hands: [HandPoints] }
        let steps: [Step]; let frames: [Frame]
    }
    // What the AIs did, for the list while nobody is there.
    let noon = Date(timeIntervalSince1970: 1_000_000)
    func session(_ state: Agents.State, _ doing: String?) -> Agents.Session { .init(id: "a", title: "Login", project: "shop", state: state, date: noon, doing: doing) }
    var steps = BoardKeeper.steps([], from: [], to: [session(.working, "Runs the tests")], at: noon)
    precondition(steps.map(\.text) == ["Runs the tests"])
    steps = BoardKeeper.steps(steps, from: [session(.working, "Runs the tests")], to: [session(.working, "Runs the tests")], at: noon)
    precondition(steps.count == 1, "the same work is only told once")
    steps = BoardKeeper.steps(steps, from: [session(.working, "Runs the tests")], to: [session(.finished, nil)], at: noon.addingTimeInterval(9))
    precondition(steps.count == 2 && steps.contains { $0.text == "Finished: Login" })
    precondition(MainActor.assumeIsolated { Hud.until(noon.addingTimeInterval(3000), from: noon) == "in 50 min" && Hud.until(noon.addingTimeInterval(9000), from: noon) == "in 2 h 30 min" && Hud.until(noon, from: noon) == "now" })
    precondition(MainActor.assumeIsolated { Hud.span(188_000) == "2 days, 4 h" && Hud.speed(3_400_000) == "3.4 MB/s" })
    precondition(Machine.plain("Google Chrome Helper (Renderer)") == "Google Chrome" && Machine.plain("Xcode") == "Xcode")
    // The weather: an answer as it comes, a wrong one, and a place that is not exact.
    let sky = Data("""
    {"current":{"temperature_2m":55.2,"apparent_temperature":51.7,"weather_code":3,"is_day":0},
     "hourly":{"time":[996400,1003600,1007200],"precipitation_probability":[90,20,70]},"daily":{"temperature_2m_max":[57.1,50],"temperature_2m_min":[44.4,40]}}
    """.utf8), weather = Sky.read(sky, at: noon)
    precondition(weather?.words == "Cloudy" && weather?.high == 57.1 && weather?.wet == Date(timeIntervalSince1970: 1_007_200) && weather?.trouble == nil)
    precondition(Sky.read(Data("{}".utf8), at: noon) == nil && Sky.rough(12.3456) == 12.3 && Sky.degrees(-0.4) == "0\u{00B0}")
    // What Eva gets, without telling her.
    var told: [(String, [String: Any])] = []
    let real = Eva.send
    Eva.send = { told.append(($0, $1)) }
    Eva.modeIsOn(signals: true)
    Eva.isBack(after: 60, news: "One finished.", signals: true)
    Eva.isBack(after: nil, news: nil, signals: false)
    Eva.isReady()
    Eva.send = real
    precondition(told.map(\.0) == ["mode", "back", "back", "ready"] && told.map { $0.1["signals"] as? Bool ?? false } == [true, true, false, false])
    precondition(told[1].1["gone"] as? Double == 60 && told[1].1["news"] as? String == "One finished." && told[2].1.isEmpty && told[3].1.isEmpty)
    // Four other screens, four different parts, and over the clouds all of them have their turn.
    precondition(MainActor.assumeIsolated { Set((0..<4).map(Walls.part)).count == 4 && Set(AwayWork.order).count == WorkPanel.Part.allCases.count })
    guard path != "--check" else { return print("checks passed, without a recording") }
    let recording = try! JSONDecoder().decode(Recording.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    var motions = HandMotions(), start: Double?, knob = Knob(), turns = 0
    for frame in recording.frames where frame.isSide {
        start = start ?? frame.time
        let clearest = frame.hands.max { a, b in
            a.values.reduce(0) { $0 + $1.confidence } < b.values.reduce(0) { $0 + $1.confidence }
        }
        for event in motions.process(clearest, aspect: frame.aspectRatio, at: frame.time, isBusy: false) {
            if event == .grab { knob = Knob() }
            print(String(format: "%6.1f s", frame.time - start!), recording.steps[frame.step].motion, recording.steps[frame.step].screen, event)
        }
        if let turn = motions.hold?.turn {
            let wasOn = knob.isOn
            if knob.update(turn, at: frame.time) != nil, !wasOn { turns += 1; print("        knob on", frame.time - start!) }
        }
    }
    // Both cameras, because one of them often saw two hands. Nobody clapped, but here two knocks are heard every two
    // seconds, so only what the camera sees keeps it from locking.
    for isSide in [true, false] {
        var clap = DoubleClap(), locks = 0, blocked = 0, pairs = 0, next = 0.0, knocks: [Double] = []
        for frame in recording.frames where frame.isSide == isSide {
            if next == 0 { next = frame.time + 1 }
            if frame.time > next + 0.5 { knocks += [next, next + 0.3]; next += 2; pairs += 1 }
            let heard = knocks.map { ClapSound.Heard(time: $0, loudness: -20) }
            knocks = []
            if clap.process(frame.hands, heard: heard, aspect: frame.aspectRatio, at: frame.time, isBusy: false) { locks += 1 }
            if clap.isClapping(at: frame.time) { blocked += 1 }
        }
        print("camera \(isSide ? 1 : 2): \(locks) false locks from \(pairs) double knocks, \(blocked) images taken for clapping")
        precondition(locks * 20 <= pairs)
    }
    print("volume changed by mistake while only holding: \(turns)")
    print("checks passed")
}

/// A hand facing the camera, one hand size tall. `x` moves all of it.
private func hand(x: Double = 0.5, index: Double, middle: Double, others: Double = 1.8, isStruck: Bool = false) -> HandPoints {
    // Aspect ratio 1. The wrist is at the bottom, the knuckles 0.2 above it.
    func p(_ dx: Double, _ dy: Double) -> Point3 { Point3(x: x + dx * 0.2, y: 0.3 + dy * 0.2, confidence: 0.9) }
    return [
        "wrist": p(0, 0), "indexKnuckle": p(-0.3, 0.95), "middleKnuckle": p(0, 1), "ringKnuckle": p(0.2, 0.95), "littleKnuckle": p(0.4, 0.85),
        "thumbTip": p(-0.6, 1.1), "indexTip": p(-0.6 + index * 0.6, 1.1 + index * 0.8),
        "middleTip": isStruck ? p(0.05, 0.6) : p(-0.6 + middle * 0.6, 1.1 + middle * 0.8),
        "ringTip": p(0.25, others), "littleTip": p(0.55, others - 0.2),
    ]
}

private func checkHands() {
    /// Seconds and shape, at 30 images a second. Nil is no hand.
    func run(_ steps: [(Double, (Double) -> HandPoints?)], isBusy: Bool = false) -> [HandEvent] {
        var motions = HandMotions(), time = 0.0, events: [HandEvent] = []
        for (seconds, shape) in steps {
            for i in 0..<Int((seconds * 30).rounded()) {
                events += motions.process(shape(Double(i) / 30), aspect: 1, at: time, isBusy: isBusy)
                time += 1 / 30
            }
        }
        return events
    }
    let open = hand(index: 1, middle: 1), one = hand(index: 0.1, middle: 0.9), two = hand(index: 0.12, middle: 0.15)
    let fist = hand(index: 0.1, middle: 0.1, others: 0.7)
    let press = hand(index: 0.6, middle: 0.1, others: 0.9), struck = hand(index: 0.6, middle: 0, others: 0.9, isStruck: true)
    /// An open hand that rests is also a palm. That is checked on its own.
    func isPalm(_ event: HandEvent) -> Bool { if case .palm = event { return true } else { return false } }
    func expect(_ all: [HandEvent], _ wanted: [HandEvent], _ name: String) {
        let events = wanted.contains(where: isPalm) ? all : all.filter { !isPalm($0) }
        precondition(events == wanted, "\(name): \(events)")
    }
    expect(run([(1, { _ in open }), (1, { _ in one }), (1, { _ in open })]), [.grab, .letGo(withTwo: false)], "one finger")
    expect(run([(1, { _ in open }), (1, { _ in two }), (1, { _ in open })]), [.grab, .withTwo, .letGo(withTwo: true)], "two fingers")
    expect(run([(1, { _ in open }), (1, { _ in one }), (0.5, { _ in two }), (0.1, { _ in one }), (1, { _ in open })]),
           [.grab, .withTwo, .letGo(withTwo: true)], "the middle finger joins later and opens first")
    expect(run([(1, { _ in open }), (1, { _ in one }), (0.3, { _ in nil }), (0.5, { _ in one }), (1, { _ in nil })]),
           [.grab, .letGo(withTwo: false)], "out of sight for a moment, then for good")
    expect(run([(1, { _ in open }), (1, { _ in one }), (0.5, { _ in fist }), (1, { _ in open })]),
           [.grab, .letGo(withTwo: false)], "closing the hand while holding")
    expect(run([(1, { _ in open }), (2, { _ in fist }), (1, { _ in open })]), [], "a fist")
    expect(run([(1, { _ in open }), (0.05, { _ in one }), (1, { _ in open })]), [], "a single misread image")
    expect(run([(1, { _ in open }), (1, { _ in one }), (1, { _ in open })], isBusy: true), [], "while typing")
    let snap: [(Double, (Double) -> HandPoints?)] = [(0.3, { _ in press }), (0.4, { _ in struck })]
    expect(run([(1, { _ in open })] + snap), [.snap], "one snap")
    expect(run([(1, { _ in open })] + snap + snap), [.snap, .secondSnap], "two snaps")
    expect(run([(1, { _ in open })] + snap + [(3, { _ in open })] + snap), [.snap, .snap], "two snaps far apart")
    // The user faces the camera, so their right is the left of the image.
    func slide(_ sign: Double, _ speed: Double) -> [(Double, (Double) -> HandPoints?)] {
        [(0.5, { _ in hand(x: 0.5 - sign * 0.25, index: 1, middle: 1) }),
         (0.5 / speed, { hand(x: 0.5 - sign * 0.25 + sign * speed * $0, index: 1, middle: 1) }),
         (1, { _ in hand(x: 0.5 + sign * 0.25, index: 1, middle: 1) })]
    }
    expect(run(slide(-1, 2.5)), [.slide(.next)], "slide right")
    expect(run(slide(1, 2.5)), [.slide(.previous)], "slide left")
    expect(run(slide(1, 0.5)), [], "slow movement")

    func lift(_ y: Double, _ shape: HandPoints) -> HandPoints { shape.mapValues { Point3(x: $0.x, y: $0.y + y, confidence: $0.confidence) } }
    let curled = hand(index: 0.35, middle: 0.35, others: 0.7).merging(
        ["indexTip": Point3(x: 0.45, y: 0.45, confidence: 0.9), "middleTip": Point3(x: 0.5, y: 0.45, confidence: 0.9), "thumbTip": Point3(x: 0.4, y: 0.42, confidence: 0.9)]) { $1 }
    let pointing = curled.merging(["indexTip": Point3(x: 0.42, y: 0.7, confidence: 0.9)]) { $1 }
    expect(run([(1, { _ in open }), (0.6, { _ in curled }), (1, { _ in open })]), [.pop], "a fist pops open")
    expect(run([(1, { _ in open }), (0.2, { _ in curled }), (1, { _ in open })]), [], "a hand that closes for a moment")
    expect(run([(1, { _ in open }), (1, { _ in curled }), (0.6, { _ in nil }), (1, { _ in open })]), [], "a fist that went away")
    expect(run([(1, { _ in open }), (1, { _ in one }), (0.8, { _ in curled }), (1, { _ in open })]).filter { $0 == .pop }, [], "closing the hand after a pinch")
    expect(run([(1, { _ in open }), (3, { _ in pointing })]), [.point], "pointing")
    expect(run([(1, { _ in open }), (0.6, { _ in pointing }), (1, { _ in open })]), [], "pointing for a moment")
    let thumbsUp = curled.merging(["thumbTip": Point3(x: 0.45, y: 0.62, confidence: 0.9)]) { $1 }
    expect(run([(1, { _ in open }), (2, { _ in thumbsUp }), (1, { _ in open })]), [.thumbUp], "thumbs up, once, and no full screen")
    expect(run([(1, { _ in open }), (0.5, { _ in thumbsUp }), (1, { _ in open })]), [], "thumbs up for a moment")
    expect(run([(1, { _ in open }), (1.2, { _ in thumbsUp }), (0.2, { _ in curled }), (1, { _ in open })]), [.thumbUp], "thumb down, then open")
    // Up and down, 0.4 image heights are two palm lengths.
    func stroke(_ sign: Double, seconds: Double) -> [(Double, (Double) -> HandPoints?)] {
        [(0.6, { _ in lift(-sign * 0.2, open) }), (seconds, { lift(-sign * 0.2 + sign * 0.4 * $0 / seconds, open) }), (0.6, { _ in lift(sign * 0.2, open) })]
    }
    expect(run(stroke(1, seconds: 0.25)), [.up], "swipe up")
    expect(run(stroke(-1, seconds: 0.25)), [.down], "swipe down")
    expect(run(stroke(1, seconds: 0.25) + stroke(-1, seconds: 0.25)), [.up], "the hand comes back")
    expect(run(stroke(1, seconds: 1.2)), [], "raised slowly")
    expect(run([(1, { _ in nil })] + stroke(1, seconds: 0.25).dropFirst()), [], "raised into the picture")
    expect(run(stroke(-1, seconds: 0.25).dropLast() + [(1, { _ in nil })]), [], "taken out of the picture")

    // Two fingers up, 0.2 image heights is one palm length.
    let twoUp = pointing.merging(["middleTip": Point3(x: 0.5, y: 0.72, confidence: 0.9)]) { $1 }
    /// Upside down around the wrist, and back into the picture.
    let twoDown = twoUp.mapValues { Point3(x: $0.x, y: 1 - $0.y, confidence: $0.confidence) }
    /// Points scrolled up and down, and the events.
    func scrolled(_ steps: [(Double, (Double) -> HandPoints?)], rate: Double = 30) -> (Double, Double, [HandEvent]) {
        var motions = HandMotions(), time = 0.0, up = 0.0, down = 0.0, events: [HandEvent] = []
        for (seconds, shape) in steps {
            for i in 0..<Int((seconds * rate).rounded()) {
                events += motions.process(shape(Double(i) / rate), aspect: 1, at: time, isBusy: false)
                if let step = motions.scroll { if step > 0 { up += step } else { down -= step } }
                time += 1 / rate
            }
        }
        return (up, down, events.filter { !isPalm($0) })
    }
    for rate in [30.0, 15] {
        let up = scrolled([(1.35, { _ in twoUp }), (0.5, { _ in curled })], rate: rate)
        precondition(up.0 > 550 && up.0 < 900 && up.1 == 0 && up.2 == [.scroll], "two fingers up for a second, \(up)")
        let down = scrolled([(1.35, { _ in twoDown }), (0.5, { _ in nil })], rate: rate)
        precondition(down.1 > 550 && down.1 < 900 && down.0 == 0 && down.2 == [.scroll], "two fingers down, \(down)")
        let both = scrolled([(1, { _ in twoUp }), (0.1, { _ in nil }), (1, { _ in twoDown })], rate: rate)
        precondition(both.0 > 200 && both.1 > 200, "one after the other, \(both)")
    }
    precondition(scrolled([(0.25, { _ in twoUp }), (1, { _ in curled })]).2 == [], "two fingers for a moment")
    precondition(scrolled([(2, { _ in pointing })]).2 == [.point], "one finger does not scroll")

    // A flat palm.
    let flat = open.merging(["indexTip": Point3(x: 0.42, y: 0.7, confidence: 0.9), "middleTip": Point3(x: 0.5, y: 0.72, confidence: 0.9),
                             "ringTip": Point3(x: 0.55, y: 0.7, confidence: 0.9), "littleTip": Point3(x: 0.62, y: 0.64, confidence: 0.9),
                             "thumbTip": Point3(x: 0.3, y: 0.45, confidence: 0.9)]) { $1 }
    precondition(run([(0.6, { _ in flat })]) == [], "a palm for a moment")
    expect(run([(1.2, { _ in flat })]), [.palm(.short)], "a palm")
    expect(run([(4, { _ in flat })]), [.palm(.short), .palm(.long)], "a palm that stays")
    expect(run([(3, { t in lift(0.12 * sin(t * 5), flat) })]).filter(isPalm).map { _ in .lock }, [], "a waving hand")
    precondition(!(run([(2, { _ in curled })]) + run([(2, { _ in twoUp })]) + run([(2, { _ in pointing })])).contains(where: isPalm), "no palm")
    var onOff = OnOff()
    precondition(onOff.see(.short, at: 0) && onOff.isOn && !onOff.see(.long, at: 1.2) && onOff.isOn, "the same palm does not turn it off")
    precondition(!onOff.rest(at: 9.9, isHolding: false))
    onOff.act(at: 9.9)
    precondition(!onOff.rest(at: 19.8, isHolding: false) && !onOff.rest(at: 60, isHolding: true) && !onOff.rest(at: 69, isHolding: false))
    precondition(onOff.rest(at: 70.1, isHolding: false) && !onOff.isOn && !onOff.rest(at: 90, isHolding: false), "ten seconds without a motion")
    precondition(onOff.see(.short, at: 100) && !onOff.see(.short, at: 103) && onOff.see(.long, at: 104.2) && !onOff.isOn, "another long palm turns it off")
    var left = 420.0, ticks = 0
    while Scroller.step(left) != 0 { left -= Double(Scroller.step(left)); ticks += 1 }
    precondition(abs(left) < 1 && ticks < 45, "it ends, \(left) \(ticks)")

    // Two hands, 0.2 image heights is one palm length.
    func both(_ gap: Double) -> [HandPoints] { [hand(x: 0.5 - gap * 0.1, index: 1, middle: 1), hand(x: 0.5 + gap * 0.1, index: 1, middle: 1)] }
    /// How many times it locks, and what one hand alone would do meanwhile.
    func clapped(_ times: Int, every: Double = 0.45, asOne: Bool = false, seconds: Double = 0.12, isBusy: Bool = false, rate: Double = 30, isHeard: Bool = false, apart: Double = 2.4, isBlurred: Bool = false) -> (Int, [HandEvent]) {
        var clap = DoubleClap(), told = 0, choice = HandChoice(), motions = HandMotions(), locks = 0, events: [HandEvent] = []
        for i in 0..<Int(rate * (2.5 + Double(times) * every)) {
            let time = Double(i) / rate, since = time - 1, turn = since.truncatingRemainder(dividingBy: every)
            var gap = apart
            if since >= 0, since < Double(times) * every { gap = turn < seconds ? apart - (apart - 0.4) * turn / seconds : turn < seconds + 0.08 ? 0.4 : min(0.4 + (apart - 0.4) * (turn - seconds - 0.08) / seconds, apart) }
            // Quick hands are only seen before and after, not in between.
            let isMoving = since >= 0 && since < Double(times) * every
            let hands = isBlurred && isMoving ? [] : asOne && gap < min(1.5, apart * 0.8) ? [hand(x: 0.5, index: 1, middle: 1)] : both(gap)
            var heard: [ClapSound.Heard] = []
            if isHeard, told < times, since >= Double(told) * every + seconds + 0.12 {
                heard = [.init(time: 1 + Double(told) * every + seconds, loudness: -20)]
                told += 1
            }
            if clap.process(hands, heard: heard, aspect: 1, at: time, isBusy: isBusy) { locks += 1 }
            events += motions.process(choice.choose(hands, aspect: 1, at: time), aspect: 1, at: time, isBusy: isBusy || clap.isClapping(at: time))
        }
        return (locks, events.filter { !isPalm($0) })
    }
    /// The sound comes when the hands meet, and is known a little later.
    for rate in [30.0, 20, 12] {
        for every in [0.2, 0.3, 0.45, 0.7] {
            for asOne in [false, true] {
                for apart in [1.4, 1.8, 2.4] {
                    func times(_ count: Int, isHeard: Bool = true) -> (Int, [HandEvent]) {
                        clapped(count, every: every, asOne: asOne, seconds: every * 0.35, rate: rate, isHeard: isHeard, apart: apart)
                    }
                    let name = "\(rate) \(every) \(asOne) \(apart)"
                    precondition(times(2) == (1, []), "two claps, \(name): \(times(2))")
                    precondition(times(1) == (0, []) && times(3) == (0, []) && times(6) == (0, []), "another number of claps, \(name)")
                    precondition(times(2, isHeard: false) == (0, []), "seen and not heard, \(name)")
                }
            }
        }
    }
    precondition(clapped(2, isHeard: true, isBlurred: true).0 == 0, "heard, but the hands were never seen together")
    precondition(clapped(2, isBusy: true, isHeard: true).0 == 0, "heard while typing")
    // Below, both(2) is talking with both hands up.
    precondition(clapped(2, every: 0.3, seconds: 0.1, isHeard: true, apart: 2.4).0 == 1)
    // Snapping or knocking twice, with one hand, with none, or with the other one far away.
    for hands in [[open], [], both(4), both(2)] {
        var clap = DoubleClap(), locks = 0
        for i in 0..<90 {
            let heard = i == 30 || i == 42 ? [ClapSound.Heard(time: Double(i) / 30 - 0.1, loudness: -20)] : []
            if clap.process(hands, heard: heard, aspect: 1, at: Double(i) / 30, isBusy: false) { locks += 1 }
        }
        precondition(locks == 0, "not two hands")
    }
    precondition(clapped(2, every: 1.4, isHeard: true).0 == 0, "two claps far apart")

    var knob = Knob(), change: Double?
    for i in 0..<30 { change = knob.update(10 * sin(Double(i)), at: Double(i) / 30) }
    precondition(change == nil, "trembling")
    for i in 30..<60 { change = knob.update(80, at: Double(i) / 30) }
    precondition(change! > 0.3 && change! < 0.6, "turned, \(change!)")

    func stretched(_ part: Part, _ x: Double, _ y: Double) -> Stretch.Size? {
        var stretch = Stretch()
        for i in 0..<60 {
            let isMoved = i >= 25
            stretch.update(Hold(x: isMoved ? x : 0, y: isMoved ? y : 0, size: 0.1, turn: 0), part: part, halfHeight: true, at: Double(i) / 30)
        }
        // Looking elsewhere now changes nothing.
        stretch.update(Hold(x: x, y: y, size: 0.1, turn: 0), part: Part(isRight: !part.isRight, isLow: part.isLow), halfHeight: true, at: 2)
        precondition(!stretch.isOn || stretch.anchor == part)
        return stretch.size
    }
    precondition(stretched(Part(), 0.02, 0) == nil, "trembling")
    let wide = stretched(Part(), 0.4, 0)!
    precondition(wide.width == 1 && wide.height == 0.5)
    let low = stretched(Part(isRight: true, isLow: true), 0.11, -0.11)!
    precondition(abs(low.width - 1.0 / 3) < 0.01 && abs(low.height - 2.0 / 3) < 0.01, "right low corner, \(low)")
    precondition(Stretch.frame(low, at: Part(isRight: true, isLow: true), in: CGRect(x: 0, y: 0, width: 900, height: 900)) == CGRect(x: 600, y: 300, width: 300, height: 600))
}

/// A screen with a row of Spaces: ordinary windows on the desktop, and full screen ones beside it.
private final class PretendScreen: WindowListing, SpaceRows, SpaceSystem {
    let windowsOnDesktop: [PretendWindow], full: [PretendWindow], display: Display
    /// Numbers of the desktop's windows from front to back.
    var order: [Int], current: Int, pointer: CGPoint? = CGPoint(x: 5000, y: 500)
    let desktop: Int
    init(_ display: Display, desktopWindows: Int, fullBefore: Int = 0, fullAfter: Int) {
        self.display = display
        windowsOnDesktop = (0..<desktopWindows).map { PretendWindow(CGRect(x: 100 + 50 * Double($0), y: 100, width: 700, height: 500)) }
        full = (0..<(fullBefore + fullAfter)).map { _ in PretendWindow(display.frame, isFull: true) }
        order = Array(0..<desktopWindows)
        desktop = fullBefore
        current = desktop
        for (index, window) in windowsOnDesktop.enumerated() {
            window.onRaise = { [unowned self] in order = [index] + order.filter { $0 != index } }
        }
    }
    func windows() throws -> [ListedWindow] {
        if current != desktop { return [ListedWindow(id: 100 + UInt32(current), processID: 1, frame: display.frame)] }
        return order.map { ListedWindow(id: UInt32($0), processID: 1, frame: windowsOnDesktop[$0].place) }
    }
    func applicationWindow(for window: ListedWindow) -> ApplicationWindow? {
        let index = Int(window.id)
        return ApplicationWindow(appName: "App", window: index < 100 ? windowsOnDesktop[index] : full[index - 100 - (index - 100 > desktop ? 1 : 0)])
    }
    func row(on display: Display) -> SpaceRow? { SpaceRow(areFull: (0...full.count).map { $0 != desktop }, current: current) }
    func movePointer(to point: CGPoint) -> Bool { pointer = point; return true }
    func setting(_ side: SpaceSide) -> SpaceShortcut.Setting { .on(.standard(side)) }
    func post(_ shortcut: SpaceShortcut) -> Bool {
        precondition(display.frame.contains(pointer!), "the keys must go to this screen")
        current = min(max(current + (shortcut == .standard(.right) ? 1 : -1), 0), full.count)
        return true
    }
    func wait(_ seconds: TimeInterval) {}
    /// "0", "1"... for the window in front, "F0"... for a full screen one.
    var shown: String { current == desktop ? order.first.map(String.init) ?? "-" : "F\(current)" }
}

private func checkSlides() {
    let screen = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1055), isMain: true)
    func walk(_ pretend: PretendScreen, _ directions: [SwipeDirection]) -> [String] {
        directions.map {
            let problem = Slide(direction: $0, display: screen, listing: pretend, spaces: pretend, rows: pretend, clock: NoWait(), ownProcessID: 99).perform()
            return problem == nil ? pretend.shown : "!"
        }
    }
    let there = [SwipeDirection](repeating: .previous, count: 5), back = [SwipeDirection](repeating: .next, count: 5)
    // The owner's case: two small windows, and a full screen one beside them. Each has its turn, both ways round.
    precondition(walk(PretendScreen(screen, desktopWindows: 2, fullAfter: 1), there) == ["F1", "1", "0", "F1", "1"])
    precondition(walk(PretendScreen(screen, desktopWindows: 2, fullAfter: 1), back) == ["1", "F1", "0", "1", "F1"])
    precondition(walk(PretendScreen(screen, desktopWindows: 1, fullAfter: 1), [.previous, .next, .previous]) == ["F1", "0", "F1"])
    precondition(walk(PretendScreen(screen, desktopWindows: 3, fullAfter: 0), back) == ["1", "2", "0", "1", "2"])
    precondition(walk(PretendScreen(screen, desktopWindows: 2, fullBefore: 1, fullAfter: 2), there) == ["F2", "F3", "F0", "1", "0"])
    precondition(walk(PretendScreen(screen, desktopWindows: 1, fullAfter: 0), [.next]) == ["!"])
}

private final class PretendWindow: FullScreenWindow {
    var place: CGRect, isFull: Bool, isClosed = false, raised = 0
    init(_ place: CGRect, isFull: Bool = false) { self.place = place; self.isFull = isFull }
    var isFullScreen: Bool { isFull }
    var fullScreenState: Bool? { isFull }
    var isFullScreenSettable: Bool { true }
    var isPositionSettable: Bool { !isFull }
    var isSizeSettable: Bool { !isFull }
    func setFullScreen(_ on: Bool) throws { isFull = on }
    var onRaise: (() -> Void)?
    func bringForward() { raised += 1; onRaise?() }
    func close() throws { isClosed = true }
    var isMinimised = false
    func setMinimised(_ minimised: Bool) throws { isMinimised = minimised }
    func frame() throws -> CGRect { place }
    func setPosition(_ position: CGPoint) throws { place.origin = position }
    func setSize(_ size: CGSize) throws { place.size = size }
}
private struct NoWait: MoveClock {
    var now: TimeInterval { 0 }
    func wait(_ seconds: TimeInterval) {}
}

private func checkPretendWindows() {
    func display(_ id: UInt32, _ x: Double) -> Display {
        Display(id: id, frame: CGRect(x: x, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: x, y: 25, width: 1920, height: 1055), isMain: id == 1)
    }
    struct Pretend: WindowListing {
        var all: [PretendWindow]
        func windows() throws -> [ListedWindow] {
            all.enumerated().map { ListedWindow(id: UInt32($0.offset), processID: 1, frame: $0.element.place) }
        }
        func applicationWindow(for window: ListedWindow) -> ApplicationWindow? {
            ApplicationWindow(appName: "App \(window.id)", window: all[Int(window.id)])
        }
    }
    let one = display(1, 0), two = display(2, 1920), area = one.visibleFrame
    func found(_ windows: [PretendWindow], _ zone: SnapZone?) -> UInt32? {
        try? GrabbedWindow.lookedAt(zone?.frame(in: area), on: one, in: Pretend(all: windows), ownProcessID: 99).id
    }
    let left = PretendWindow(SnapZone.leftHalf.frame(in: area)), right = PretendWindow(SnapZone.rightHalf.frame(in: area))
    precondition(found([left, right], .topRight) == 1 && found([left, right], .topLeft) == 0 && found([left, right], nil) == 0)
    let small = PretendWindow(CGRect(x: 560, y: 240, width: 800, height: 600)), big = PretendWindow(area)
    precondition(found([small, big], .topLeft) == 0, "a small window in the middle is in front of everything")
    precondition(found([left], .topRight) == 0, "nothing there, so the only one")
    precondition(found([PretendWindow(two.frame)], nil) == nil, "on another screen")
    precondition(found([small, PretendWindow(one.frame, isFull: true)], .topLeft) == 1, "full screen")

    // Only messages are emptied, never documents.
    let page = CGRect(x: 0, y: 0, width: 1000, height: 800), chat = CGRect(x: 100, y: 650, width: 800, height: 120)
    func clears(_ box: CGRect, _ words: String? = "Hello", document: String? = nil, title: String? = "Chat") -> Bool {
        TextBox.mayClear(box: box, window: page, words: words, document: document, title: title)
    }
    precondition(clears(chat) && clears(chat, nil) && clears(chat, document: "https://example.com"), "a message")
    precondition(!clears(page) && !clears(chat, String(repeating: "a", count: 5001)), "too large")
    precondition(!clears(chat, document: "file:///notes.txt") && !clears(chat, title: "Plan - Google Docs"), "a document")

    // Moved and undone, ordinary and in full screen.
    for isFull in [false, true] {
        let window = PretendWindow(isFull ? one.frame : CGRect(x: 100, y: 125, width: 800, height: 600), isFull: isFull), before = window.place
        let grabbed = try! GrabbedWindow.lookedAt(nil, on: one, in: Pretend(all: [window]), ownProcessID: 99)
        let undo = try! Undo(grabbed)
        _ = try! grabbed.move(to: two, displays: [one, two], clock: NoWait())
        precondition(window.place.midX > 1920 && window.isFull == isFull && window.raised == 1)
        try! undo.perform(clock: NoWait())
        precondition(window.place == before && window.isFull == isFull)
        let wanted = SnapZone.bottomRight.frame(in: two.visibleFrame)
        _ = try! WindowPlacement(kind: .snap(.bottomRight), window: grabbed, display: two, frame: wanted).perform(clock: NoWait())
        precondition(window.place == wanted && !window.isFull)
        let again = try! Undo(grabbed)
        try! toggleFullScreen(grabbed, clock: NoWait())
        precondition(window.isFull)
        try! toggleFullScreen(grabbed, clock: NoWait())
        precondition(!window.isFull && window.place == wanted)
        try! grabbed.window.setMinimised(true)
        try! again.perform(clock: NoWait())
        precondition(!window.isMinimised && window.place == wanted)
        _ = CloseRequest(window: grabbed).perform()
        precondition(window.isClosed)
    }
}

/// Uses real windows, but only those of the process given last, which must be a test program.
@MainActor func checkWindows() {
    let owner = Int32(CommandLine.arguments.last!)!
    guard AXIsProcessTrusted() else { return print("No Accessibility permission here, so not checked") }
    let displays = Display.connected()
    func pause() { Thread.sleep(forTimeInterval: 0.6) }
    /// Only the test program's windows are looked at.
    struct Own: WindowListing {
        let system = SystemWindows(), owner: pid_t
        func windows() throws -> [ListedWindow] { try system.windows().filter { $0.processID == owner } }
        func applicationWindow(for window: ListedWindow) -> ApplicationWindow? { system.applicationWindow(for: window) }
        func applicationWindows(for windows: [ListedWindow]) -> [ApplicationWindow?] { system.applicationWindows(for: windows) }
    }
    let listing = Own(owner: owner)
    guard let first = displays.first(where: \.isMain), let second = displays.first(where: { !$0.isMain }) else { return print("Needs two screens") }
    do {
        func ids(_ display: Display) throws -> [UInt32] { try listing.windows().filter { display.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }.map(\.id) }
        print("windows on the main screen", try ids(first).count)
        let window = try GrabbedWindow.lookedAt(nil, on: first, in: listing)
        let before = try window.window.frame(), undo = try Undo(window)
        _ = try window.move(to: second, displays: displays)
        pause()
        let moved = try window.window.frame()
        print("moved to the other screen:", second.frame.contains(CGPoint(x: moved.midX, y: moved.midY)))
        try undo.perform()
        pause()
        print("undone:", SystemWindows.isSame(try window.window.frame(), before))
        for zone in [SnapZone.topRight, .bottomLeft, .leftHalf] {
            let wanted = zone.frame(in: second.visibleFrame)
            _ = try WindowPlacement(kind: .snap(zone), window: window, display: second, frame: wanted).perform()
            pause()
            print("fills the \(zone.title):", SystemWindows.isSame(try window.window.frame(), wanted))
        }
        // Another one in the right half. Which one is meant depends on where the user looks.
        let other = try GrabbedWindow.lookedAt(nil, on: first, in: listing)
        _ = try WindowPlacement(kind: .snap(.rightHalf), window: other, display: second, frame: SnapZone.rightHalf.frame(in: second.visibleFrame)).perform()
        pause()
        let left = try GrabbedWindow.lookedAt(SnapZone.topLeft.frame(in: second.visibleFrame), on: second, in: listing)
        let right = try GrabbedWindow.lookedAt(SnapZone.topRight.frame(in: second.visibleFrame), on: second, in: listing)
        print("finds the window that is looked at:", left.id == window.id && right.id == other.id)
        let front = try ids(second).first
        let result = TargetedSwipe(direction: .next, display: second).perform(listing: listing, spaces: nil)
        pause()
        let after = try ids(second).first
        print("slide brings another forward:", problem(with: result) == nil && front != after)
        let count = try listing.windows().count
        print(CloseRequest(window: other).perform())
        pause()
        print("closed:", try listing.windows().count == count - 1)
    } catch { print("FAILED", error) }
}
