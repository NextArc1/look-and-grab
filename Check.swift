import AppKit

/// Checks the rules without a camera, and the pinch on a recording of Fling's camera test.
func check(_ path: String) {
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
    func expect(_ events: [HandEvent], _ wanted: [HandEvent], _ name: String) {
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
