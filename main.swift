import AppKit
import AVFoundation
import Carbon.HIToolbox
import Speech
import Vision

// Look at a screen, and the hand acts on its window. One camera, no settings. Pictures are never saved.

final class Eye: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Sight { let time: Double; let look: Look?; let events: [HandEvent]; let isSteady: Bool; let isHandSeen: Bool; var hold: Hold?; var notes: [String] = []; var scroll: Double? }
    var onSight: ((Sight) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "look.camera", qos: .userInteractive)
    /// Only used on `queue`.
    private var motions = HandMotions()
    private var choice = HandChoice()
    private var clap = DoubleClap()
    let ear = Ear()
    private let face: VNDetectFaceRectanglesRequest = {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision3
        return request
    }()
    private let features: VNDetectFaceLandmarksRequest = {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        return request
    }()
    private let hands: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        return request
    }()

    /// Returns what went wrong.
    func start() -> String? {
        if session.inputs.isEmpty {
            guard let device = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first,
                let input = try? AVCaptureDeviceInput(device: device) else { return "The MacBook's camera was not found." }
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { return "The camera could not be opened." }
            session.addInput(input)
            session.addOutput(output)
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        }
        control.async {
            self.queue.sync { (self.motions, self.choice, self.clap) = (HandMotions(), HandChoice(), DoubleClap()) }
            if !self.session.isRunning { self.session.startRunning() }
        }
        ear.start()
        return nil
    }

    func stop() {
        control.async { if self.session.isRunning { self.session.stopRunning() } }
        ear.stop()
    }
    /// Starting and stopping wait for the images, so not on their queue.
    private let control = DispatchQueue(label: "look.camera.control")

    /// macOS says how long ago the keyboard and mouse were used, not what for.
    private static var isBusy: Bool {
        ([.keyDown, .leftMouseDown, .rightMouseDown, .leftMouseDragged] + (Scroller.wasJustTurned() ? [] : [.scrollWheel]) as [CGEventType]).contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < 0.5
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        let handler = VNImageRequestHandler(cvPixelBuffer: image)
        try? handler.perform([face, hands])
        // The nearest face is the user's.
        let nearest = face.results?.max { $0.boundingBox.width < $1.boundingBox.width }
        let size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        var look: Look?
        if let nearest, let yaw = nearest.yaw?.doubleValue, let pitch = nearest.pitch?.doubleValue {
            features.inputFaceObservations = [nearest]
            try? handler.perform([features])
            let eyes = features.results?.first.flatMap { Self.eyes($0, in: size) }
            look = Look(yaw: yaw, pitch: pitch, eyeX: eyes.map { Double($0.x) }, eyeY: eyes.map { Double($0.y) })
        }
        let all = (hands.results ?? []).compactMap(Self.points)
        let aspect = size.width / size.height, isBusy = Self.isBusy
        let isLock = clap.process(all, heard: ear.take(), aspect: aspect, at: time, isBusy: isBusy)
        let hand = choice.choose(all, aspect: aspect, at: time)
        var events = motions.process(hand, aspect: aspect, at: time, isBusy: isBusy || clap.isClapping(at: time))
        if isLock { events.append(.lock) }
        let sight = Sight(
            time: time, look: look, events: events, isSteady: motions.isSteady, isHandSeen: hand != nil,
            hold: motions.hold, notes: clap.notes, scroll: motions.scroll)
        DispatchQueue.main.async { self.onSight?(sight) }
    }

    /// The pupils from the middle of their eyes, in eye widths, on average over the eyes that can be seen.
    private static func eyes(_ face: VNFaceObservation, in size: CGSize) -> CGPoint? {
        guard let marks = face.landmarks else { return nil }
        let places = [(marks.leftEye, marks.leftPupil), (marks.rightEye, marks.rightPupil)].compactMap {
            eye, pupil -> CGPoint? in
            guard let outline = eye?.pointsInImage(imageSize: size), outline.count >= 4,
                  let point = pupil?.pointsInImage(imageSize: size).first,
                  let left = outline.min(by: { $0.x < $1.x }), let right = outline.max(by: { $0.x < $1.x }),
                  right.x - left.x > 4 else { return nil }
            let width = right.x - left.x
            // From the corners, because the lids move with the look.
            return CGPoint(x: (point.x - (left.x + right.x) / 2) / width, y: (point.y - (left.y + right.y) / 2) / width)
        }
        guard !places.isEmpty else { return nil }
        let count = CGFloat(places.count)
        return CGPoint(x: places.reduce(0) { $0 + $1.x } / count, y: places.reduce(0) { $0 + $1.y } / count)
    }

    private static func points(_ hand: VNHumanHandPoseObservation) -> HandPoints? {
        guard let all = try? hand.recognizedPoints(.all) else { return nil }
        let names: [(String, VNHumanHandPoseObservation.JointName)] = [
            ("wrist", .wrist), ("thumbTip", .thumbTip), ("indexTip", .indexTip), ("middleTip", .middleTip),
            ("ringTip", .ringTip), ("littleTip", .littleTip), ("indexKnuckle", .indexMCP),
            ("middleKnuckle", .middleMCP), ("ringKnuckle", .ringMCP), ("littleKnuckle", .littleMCP),
        ]
        var points: HandPoints = [:]
        for (name, joint) in names {
            if let p = all[joint] { points[name] = Point3(x: p.location.x, y: p.location.y, confidence: Double(p.confidence)) }
        }
        return points
    }
}

/// See-through and click-through, over everything.
final class Overlay: NSWindow {
    let label = NSTextField(labelWithString: "")
    init(_ frame: NSRect, fontSize: CGFloat) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        level = .screenSaver
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let view = NSView()
        view.wantsLayer = true
        contentView = view
        label.font = .boldSystemFont(ofSize: fontSize)
        label.textColor = .white
        label.alignment = .center
        label.maximumNumberOfLines = 3
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -20),
        ])
    }
    func paint(_ color: NSColor, radius: CGFloat = 0, border: NSColor? = nil, width: CGFloat = 14) {
        contentView?.layer?.backgroundColor = color.cgColor
        contentView?.layer?.cornerRadius = radius
        contentView?.layer?.borderColor = border?.cgColor
        contentView?.layer?.borderWidth = border == nil ? 0 : width
    }
}

struct Report: Codable {
    struct Try: Codable {
        let screen: Int, x: Double, y: Double
        let seenScreen: Int?, seenX: Double?, seenY: Double?
        let look: Look?
        /// Every image of the last half second, to see how much a look trembles.
        let images: [Look]
        let seconds: Double
        var isRight: Bool { seenScreen == screen }
    }
    let date: Date
    let reusedOldLearning: Bool
    let learned: [Spot]
    let screens: [[Double]]
    let tries: [Try]
}

/// What the last test says can be relied on. Kept with what was learned.
struct Memory: Codable {
    var model = GazeModel()
    var knowsSides = false
    var knowsHeights = false
    /// The frames of the screens it was learned with.
    var screens: [[Double]]?
}

@MainActor
final class LookAndGrab: NSObject, NSApplicationDelegate, NSWindowDelegate {
    enum Mode { case idle, learn(Int), test(Int), mark, live }
    typealias Place = (screen: Int, x: Double, y: Double)

    private let eye = Eye()
    private var screens: [NSScreen] = []
    /// In the order of `screens`.
    private var displays: [Display] = []
    private var borders: [Overlay] = []
    private var dot: Overlay!
    /// Where the window would go, and the window a second snap would close.
    private var ghost: Overlay!
    private var note: Overlay!
    private var panel: NSWindow!
    private let text = NSTextField(wrappingLabelWithString: "")
    private var buttons: [NSButton] = []
    private var status: NSStatusItem!
    private var hotKeys: HotKeys?
    /// Windows are changed one after the other, away from the main thread: leaving full screen takes seconds.
    private let worker = DispatchQueue(label: "look.windows", qos: .userInitiated)

    private var mode = Mode.idle
    private var memory = Memory()
    /// Off by the user's choice, or on but waiting for the screens it was learned with.
    private var wantsLive = false
    private var blinks = BlinkFilter()
    private var isReused = false
    private var recent: [(time: Double, look: Look)] = []
    private var stepStart: Double?
    private var order: [Place] = []
    private var tries: [Report.Try] = []

    // Where the user looks:
    private var part = Part()
    private var current: Int?
    private var lookedAt = -Double.infinity
    private var handSeenAt = -Double.infinity
    // What the hand holds, and where it would go:
    private var held: (window: GrabbedWindow, source: Int, since: Double)?
    private var isWithTwo = false
    private var target: (screen: Int, part: Part)?
    private var closing: GrabbedWindow?
    private var undos: [Undo] = []
    private var knob = Knob()
    private var volumeBefore: Double?
    private var stretch = Stretch()
    private let overview = Overview()
    private let scroller = Scroller()
    /// Whether there is a window for the fingers that scroll now.
    private var canScroll = false
    private var onOff = OnOff()
    /// When the latest image was taken.
    private var now = 0.0
    /// What was spoken and not sent yet.
    private var draft: TextBox.Draft?
    /// Slides that are not done yet. A hand can wave faster than macOS changes windows.
    private var slidesWaiting = 0
    /// Then the camera is off, so that nobody walking by can do anything.
    private var isLocked = false
    // What it all looks like:
    private var style = Style.regular
    private let show = Show()
    private let agents = Agents()
    private let sounds = Sounds()
    private let voice = Voice()
    private let keeper = BoardKeeper()
    /// What still has to be said, until nobody speaks.
    private var toSay: [Agents.Session] = []
    private var presence = Presence()
    private var spotlight = Spotlight()
    /// When the user left, by the calendar.
    private var leftOn = Date()

    private var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LookAndGrab")
    }
    private var file: URL { folder.appendingPathComponent("learned-parts.json") }
    private var isLearned: Bool { memory.model.screens.count == screens.count && memory.screens == frames }
    private var frames: [[Double]] {
        screens.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height].map(Double.init) }
    }

    private func paintBorders() {
        let color = style == .batman ? Show.cold.withAlphaComponent(0.55) : style == .ironMan ? Armor.ice.withAlphaComponent(0.8) : .systemBlue
        borders.forEach { $0.paint(.clear, border: color, width: style == .regular ? 8 : 2) }
    }

    private static func number(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
    private func name(_ screen: Int) -> String {
        func isBuiltIn(_ index: Int) -> Bool { Self.number(screens[index]).map { CGDisplayIsBuiltin($0) != 0 } ?? false }
        if isBuiltIn(screen) { return "MacBook" }
        // Counted from the left without the MacBook.
        let others = screens.indices.filter { !isBuiltIn($0) }
        return "Monitor \((others.firstIndex(of: screen) ?? screen) + 1)"
    }

    private static let help = """
        Look at a screen and hold your flat palm up to the camera for a second: motions are on. They go off by themselves after 10 seconds without one, or if you hold up your palm for 2 seconds. Then:

        \u{2022} Pinch (thumb + index), look at another screen, let go: the window moves there.
        \u{2022} Pinch with two fingers (thumb + index + middle), look at a part of a screen, let go: the window fills that part. To make it another size, hold on and move your hand before you let go.
        \u{2022} Slide your open hand left or right: changes windows, also full screen ones.
        \u{2022} Make a fist and pop it open: full screen. Again: back to its size before.
        \u{2022} Hold up only your index finger: empties the text box there and starts dictation. Thumbs up: sends it.
        \u{2022} Swipe your open hand up: shows all windows. Swipe down: closes that again, or minimizes the window.
        \u{2022} Point two fingers up or down and hold them there: scrolls that way, faster after a while.
        \u{2022} Pinch and turn your hand like a knob: volume.
        \u{2022} Snap twice: closes the window with the red frame.
        \u{2022} Clap twice: locks the Mac.

        Say "Iron Man mode", "Batman mode" or "Regular mode", with nothing before or after it. The menu can do it too.

        Undo the last change: Control + Option + Command + Z
        On or off: Control + Option + Command + L
        """

    // MARK: Start

    /// Runs with saved looks instead of the camera, and asks for no permission.
    private static let isChecking = CommandLine.arguments.contains("--check-app")
    private func checkApp() {
        guard isLearned else { print("Nothing learned for these screens"); exit(1) }
        goLive()
        var time = 0.0, right = 0
        for spot in memory.model.spots {
            for _ in 0..<20 {
                time += 1.0 / 30
                eye.onSight?(.init(time: time, look: spot.look, events: [], isSteady: false, isHandSeen: true))
            }
            if current == spot.screen, borders.enumerated().allSatisfy({ $0.element.isVisible == ($0.offset == spot.screen) }) { right += 1 }
        }
        print("frame on the right screen for \(right) of \(memory.model.spots.count) looks; sides \(memory.knowsSides), heights \(memory.knowsHeights)")
        for event in [HandEvent.grab, .withTwo, .letGo(withTwo: true), .snap, .secondSnap] {
            time += 1.0 / 30
            eye.onSight?(.init(time: time, look: memory.model.spots[0].look, events: [event], isSteady: true, isHandSeen: true))
        }
        print("without permission it says:", note.isVisible ? note.label.stringValue : "nothing")
        if let view = panel.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments.last!))
        }
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        dot = Overlay(NSRect(x: 0, y: 0, width: 240, height: 240), fontSize: 34)
        ghost = Overlay(NSRect(x: 0, y: 0, width: 520, height: 320), fontSize: 34)
        note = Overlay(NSRect(x: 0, y: 0, width: 760, height: 110), fontSize: 22)
        makePanel()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Memory.self, from: data) { memory = old }
        readScreens()
        // Learned before the screens were kept with it.
        if memory.screens == nil, memory.model.screens.count == screens.count { memory.screens = frames }
        voice.onStyle = { [weak self] style in MainActor.assumeIsolated { self?.use(style) } }
        eye.ear.voice = voice
        eye.onSight = { [weak self] sight in MainActor.assumeIsolated { self?.see(sight) } }
        hotKeys = HotKeys { [weak self] key in
            MainActor.assumeIsolated { key == .undo ? self?.undo() : self?.toggle() }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for (name, action) in [("com.apple.screenIsLocked", #selector(screenLocked)), ("com.apple.screenIsUnlocked", #selector(screenUnlocked))] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: action, name: Notification.Name(name), object: nil, suspensionBehavior: .deliverImmediately)
        }
        if Self.isChecking { return checkApp() }
        AVCaptureDevice.requestAccess(for: .video) { isAllowed in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard isAllowed else {
                    return self.rest("The camera is not allowed. Turn it on in System Settings > Privacy & Security > Camera, then open this app again.")
                }
                // For the claps. Everything else works without it.
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        if self.isLearned { self.goLive() } else { self.rest(Self.teachingText) }
                        // Only for the names of the styles. The menu can choose them too.
                        SFSpeechRecognizer.requestAuthorization { _ in self.voice.start() }
                    } }
                }
            } }
        }
        rest(isLearned ? "Starting\u{2026}" : Self.teachingText)
        showPanel()
    }

    private static let teachingText = """
        First it learns how you look at your screens. Teach My Look shows four dots on each screen. Look at each \
        the way you normally would. Then it tests itself. It takes about a minute and a half.
        """

    private func makePanel() {
        panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        panel.title = "Look and Grab"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        text.font = .systemFont(ofSize: 15)
        text.widthAnchor.constraint(equalToConstant: 512).isActive = true
        buttons = [
            NSButton(title: "Turn On", target: self, action: #selector(toggle)),
            NSButton(title: "Teach My Look", target: self, action: #selector(learn)),
            NSButton(title: "Test Without Learning", target: self, action: #selector(testAgain)),
        ]
        let stack = NSStackView(views: [text, NSStackView(views: buttons)])
        stack.orientation = .vertical
        stack.spacing = 20
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        panel.contentView = stack
        panel.center()
    }

    @objc private func showPanel() {
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return true
    }
    /// It goes on in the menu bar. Teaching stops, and what was learned before stays.
    func windowWillClose(_ notification: Notification) {
        if case .live = mode { return }
        guard case .idle = mode else {
            if let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Memory.self, from: data) { memory = old }
            if memory.screens == nil { memory.screens = frames }
            return isLearned ? goLive() : rest(Self.teachingText)
        }
    }

    private func readScreens() {
        screens = NSScreen.screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        let all = Display.connected()
        displays = screens.compactMap { screen in all.first { $0.id == Self.number(screen) } }
        borders.forEach { $0.orderOut(nil) }
        borders = screens.map { Overlay($0.frame, fontSize: 40) }
        show.use(screens)
        paintBorders()
    }
    @objc private func screensChanged() {
        let old = frames
        readScreens()
        guard frames != old else { return }
        if wantsLive, isLearned { return goLive() }
        let waited = wantsLive
        rest("Your screens have changed, so it has to learn how you look at them. If you connect the same ones again, it goes on by itself.")
        wantsLive = waited
    }

    @objc private func screenLocked() {
        isLocked = true
        show.clear()
        keeper.stop()
        guard case .live = mode else { return }
        eye.stop()
        hideAll()
    }
    @objc private func screenUnlocked() {
        isLocked = false
        show.clear()
        guard case .live = mode else { return }
        goLive()
        if style != .regular { enter(saying: "Welcome back.") }
        placeBoard()
    }

    // MARK: On and off

    private func rest(_ message: String) {
        mode = .idle
        wantsLive = false
        eye.stop()
        style = .regular
        keeper.stop()
        paintBorders()
        hideAll()
        text.stringValue = message
        showState()
    }
    private func hideAll() {
        held = nil
        closing = nil
        target = nil
        knob = Knob()
        volumeBefore = nil
        stretch = Stretch()
        scroller.stop()
        canScroll = false
        onOff = OnOff()
        presence = Presence()
        spotlight = Spotlight()
        show.clear()
        sounds.hush()
        ([dot, ghost, note] + borders).forEach { $0?.orderOut(nil) }
    }

    private func goLive() {
        guard isLearned, displays.count == screens.count else { return rest(Self.teachingText) }
        hideAll()
        current = nil
        recent = []
        mode = .live
        wantsLive = true
        let isAllowed = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": !Self.isChecking] as CFDictionary)
        text.stringValue = isAllowed ? Self.help
            : "To move windows, it needs your permission: turn on Look and Grab in System Settings > Privacy & Security > Accessibility. Then it works at once.\n\n" + Self.help
        showState()
        overview.watch()
        if !Self.isChecking, !isLocked, let problem = eye.start() { rest(problem) }
    }
    @objc private func toggle() {
        switch mode {
        case .live: rest("It is off, and so is the camera.")
        case .idle: goLive()
        case .learn, .test, .mark: break
        }
    }

    private func showState() {
        if let view = panel.contentView { panel.setContentSize(NSSize(width: 560, height: view.fittingSize.height)) }
        var isLive = false, isIdle = false
        if case .live = mode { isLive = true }
        if case .idle = mode { isIdle = true }
        buttons[0].title = isLive ? "Turn Off" : "Turn On"
        buttons[0].isEnabled = (isLive || isIdle) && isLearned
        buttons[1].isEnabled = isLive || isIdle
        buttons[2].isEnabled = (isLive || isIdle) && isLearned
        showIcon()
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, _ isEnabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = isEnabled
            menu.addItem(item)
        }
        add(isLive ? "Turn Off (\u{2303}\u{2325}\u{2318}L)" : "Turn On (\u{2303}\u{2325}\u{2318}L)", #selector(toggle), buttons[0].isEnabled)
        add("Undo Last Change (\u{2303}\u{2325}\u{2318}Z)", #selector(undo), !undos.isEmpty)
        menu.addItem(.separator())
        for one in Style.allCases {
            let item = NSMenuItem(title: "\(one.rawValue) Mode", action: #selector(chooseStyle), keyEquivalent: "")
            item.target = self
            item.representedObject = one.rawValue
            item.state = one == style ? .on : .off
            item.isEnabled = isLive
            menu.addItem(item)
        }
        if style == .ironMan {
            let item = NSMenuItem(title: "Board", action: nil, keyEquivalent: ""), places = NSMenu()
            places.autoenablesItems = false
            for (index, title) in ["Emptiest Screen"].enumerated().map({ (-1 - $0.offset, $0.element) }) + screens.indices.map({ ($0, name($0)) }) + [(-2, "Off")] {
                let one = NSMenuItem(title: title, action: #selector(chooseBoard), keyEquivalent: "")
                one.target = self
                one.tag = index
                one.state = index == boardChoice ? .on : .off
                places.addItem(one)
            }
            item.submenu = places
            menu.addItem(item)
        }
        menu.addItem(.separator())
        add("How to Use It\u{2026}", #selector(showPanel))
        menu.addItem(.separator())
        add("Quit Look and Grab", #selector(quit))
        status.menu = menu
    }
    @objc private func chooseStyle(_ item: NSMenuItem) {
        if let one = (item.representedObject as? String).flatMap(Style.init) { use(one) }
    }

    // MARK: Styles

    private func use(_ new: Style) {
        guard case .live = mode, !isLocked else { return }
        write("style \(new.rawValue)")
        guard new != style || new == .regular else { return }
        style = new
        presence = Presence()
        spotlight = Spotlight()
        show.clear()
        sounds.hush()
        paintBorders()
        if new == .regular { tell("Regular mode") } else { enter(saying: new == .batman ? greeting() : "\(greeting()) All systems online.") }
        placeBoard()
        showState()
    }
    /// The number of a screen, -1 for the emptiest, or -2 for none.
    private var boardChoice: Int {
        get { UserDefaults.standard.object(forKey: "board") as? Int ?? -1 }
        set { UserDefaults.standard.set(newValue, forKey: "board") }
    }
    @objc private func chooseBoard(_ item: NSMenuItem) {
        boardChoice = item.tag
        placeBoard()
        showState()
    }
    private func placeBoard() {
        toSay = []
        guard style == .ironMan, case .live = mode, !isLocked else { return keeper.stop() }
        keeper.onNews = { [weak self] in self?.tellNews($0) }
        keeper.start(on: boardChoice == -2 ? nil : screens.indices.contains(boardChoice) ? screens[boardChoice] : BoardKeeper.emptiest(screens, not: current))
    }
    private func tellNews(_ news: [Agents.Session]) {
        // Who is away hears it on coming back.
        guard style == .ironMan, !presence.isAway else { return }
        toSay += news
        let hasStopped = news.contains { $0.state == .stopped }
        if hasStopped { show.play(style, .alert, at: place) }
        sounds.play(hasStopped ? .alert : .chime, volume: 0.5)
        if let words = sentence(news) { tell(words.replacingOccurrences(of: "A.I.", with: "AI")) }
        later(hasStopped ? 1.9 : 0.8) { $0.sayNews() }
    }
    private func sentence(_ all: [Agents.Session]) -> String? {
        Agents.sentence(.init(finished: all.filter { $0.state == .finished }.map(\.project), stopped: all.filter { $0.state == .stopped }.map(\.project)))
    }
    private func sayNews() {
        guard !toSay.isEmpty else { return }
        // Not into a dictation, or into a talk.
        if voice.isSomebodySpeaking || draft != nil { return later(3) { $0.sayNews() } }
        if let words = sentence(toSay) { sounds.speak(words, as: style) }
        toSay = []
    }
    private var place: CGPoint {
        let frame = (current.map { screens[$0] } ?? NSScreen.main ?? screens[0]).frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }
    private func enter(saying words: String) {
        guard show.isPossible else { return say("This Mac cannot draw the effects") }
        show.play(style, .enter, at: place)
        if style == .ironMan {
            sounds.play(.power)
        } else {
            sounds.play(.sweep, volume: 0.35)
            // With the wave.
            later(1.05) { $0.sounds.play(.boom) }
        }
        later(2.6) { $0.sounds.speak(words, as: $0.style) }
    }
    /// Unless the style changed in between.
    private func later(_ seconds: Double, _ action: @escaping (LookAndGrab) -> Void) {
        let now = style
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.style == now, !self.isLocked, !self.presence.isAway else { return }
            action(self)
        }
    }

    /// What Batman does with each image.
    private func dress(_ sight: Eye.Sight) {
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
        switch presence.see(isFace: sight.look != nil, isHand: sight.isHandSeen, idle: idle, at: sight.time) {
        case .left:
            leftOn = Date().addingTimeInterval(-Presence.pause)
            write("walked away")
            show.light(nil)
            show.play(style, .away, at: place)
            sounds.play(style == .ironMan ? .down : .sweep, volume: 0.3)
        case .back:
            write("came back")
            wakeUp(isQuick: idle < 0.4)
        case nil: break
        }
        guard !presence.isAway, style == .batman else { return }
        // The pointer counts too: somebody can work on a screen without looking up.
        var screen = sight.time - lookedAt < 0.5 ? current : nil
        if idle < 0.4, CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown) < 0.4 {
            screen = screens.firstIndex { $0.frame.contains(NSEvent.mouseLocation) } ?? screen
        }
        if spotlight.look(at: screen, time: sight.time) { show.light(spotlight.screen) }
    }
    private func wakeUp(isQuick: Bool) {
        let left = leftOn
        show.play(style, .wake, at: place)
        sounds.play(style == .ironMan ? .power : .boom, volume: isQuick ? 0.4 : 0.7)
        let agents = agents
        DispatchQueue.global(qos: .userInitiated).async {
            let news = Agents.sentence(agents.news(since: left))
            DispatchQueue.main.async { MainActor.assumeIsolated {
                var words = ["Welcome back."]
                if let time = spoken(minutes: Date().timeIntervalSince(left)) { words.append("You were gone \(time).") }
                if let news { words.append(news) }
                self.later(1.2) { $0.sounds.speak(words.joined(separator: " "), as: $0.style) }
            } }
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Teaching

    /// The middle of each quarter of a screen.
    private static let quarters = [(0.2, 0.2), (0.8, 0.2), (0.8, 0.8), (0.2, 0.8)]

    @objc private func learn() {
        memory = Memory()
        memory.screens = frames
        isReused = false
        order = screens.indices.flatMap { screen in Self.quarters.map { (screen, $0.0, $0.1) } }
        begin(.learn(0))
    }
    @objc private func testAgain() {
        isReused = true
        beginTest()
    }
    private func beginTest() {
        // Every quarter of every screen once, never the same screen twice in a row.
        let all: [Place] = screens.indices.flatMap { screen in Self.quarters.map { (screen, $0.0, $0.1) } }
        repeat { order = all.shuffled() }
            while screens.count > 2 && zip(order, order.dropFirst()).contains { $0.screen == $1.screen }
        tries = []
        begin(.test(0))
    }
    private func begin(_ next: Mode) {
        hideAll()
        go(next)
        showState()
        text.stringValue = "Look at each dot until it moves on. To stop, close this window."
        if let problem = eye.start() { rest(problem) }
    }

    private func go(_ next: Mode) {
        mode = next
        stepStart = nil
        recent = []
        switch next {
        case .learn(let step): showDot(order[step], "Look here", .systemOrange)
        case .test(let step): showDot(order[step], "Look here", .systemBlue)
        case .idle, .mark, .live: break
        }
    }

    private func showDot(_ place: Place, _ message: String, _ color: NSColor) {
        let area = screens[place.screen].frame
        dot.setFrameOrigin(NSPoint(
            x: area.minX + place.x * area.width - 120, y: area.maxY - place.y * area.height - 120))
        dot.paint(color.withAlphaComponent(0.95), radius: 120)
        dot.label.stringValue = message
        dot.orderFrontRegardless()
    }

    private func see(_ sight: Eye.Sight) {
        if let look = sight.look, !blinks.isBlinking(look, at: sight.time) { recent.append((sight.time, look)) }
        recent.removeAll { $0.time < sight.time - 0.5 }
        let start = stepStart ?? sight.time
        stepStart = start
        let elapsed = sight.time - start
        let steady = steadyLook()
        switch mode {
        case .idle, .mark: break
        case .learn(let step):
            // It waits for as long as it takes.
            if elapsed > 6, sight.look == nil { showDot(order[step], "I can't see\nyour face", .systemRed) }
            guard elapsed >= 1.3, let steady else { return }
            let place = order[step]
            memory.model.spots.append(Spot(screen: place.screen, x: place.x, y: place.y, look: steady))
            NSSound(named: "Tink")?.play()
            if step + 1 < order.count { return go(.learn(step + 1)) }
            // Kept only once the test is over.
            beginTest()
        case .test(let step):
            // Not seeing the face counts as wrong, but only after a while.
            guard elapsed >= 1.2, steady != nil || elapsed >= 8 else { return }
            let place = order[step], seen = steady.flatMap { memory.model.gaze($0) }
            tries.append(.init(
                screen: place.screen, x: place.x, y: place.y, seenScreen: seen?.screen, seenX: seen?.x, seenY: seen?.y,
                look: steady, images: recent.map(\.look), seconds: elapsed))
            // Marks it before going on.
            let isRight = seen?.screen == place.screen
            showDot(place, isRight ? "✓" : "✗ saw\n" + (seen.map { name($0.screen) } ?? "nothing"), isRight ? .systemGreen : .systemRed)
            NSSound(named: isRight ? "Tink" : "Basso")?.play()
            mode = .mark
            DispatchQueue.main.asyncAfter(deadline: .now() + (isRight ? 0.4 : 1)) { [weak self] in
                guard let self, case .mark = self.mode else { return }
                if step + 1 < self.order.count { self.go(.test(step + 1)) } else { self.finish() }
            }
        case .live: if !isLocked { act(sight) }
        }
    }

    /// The middle of the last half second, if the head was still.
    private func steadyLook() -> Look? {
        guard recent.count >= 8 else { return nil }
        let yaws = recent.map(\.look.yaw), pitches = recent.map(\.look.pitch)
        guard yaws.max()! - yaws.min()! < 0.12, pitches.max()! - pitches.min()! < 0.15 else { return nil }
        return .middle(recent.map(\.look))
    }

    private func remember() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(memory).write(to: file)
    }

    private func finish() {
        let right = tries.filter(\.isRight)
        let sides = right.filter { ($0.seenX! > 0.5) == ($0.x > 0.5) }.count
        let heights = right.filter { ($0.seenY! > 0.5) == ($0.y > 0.5) }.count
        // Only what it can tell four times out of five is used.
        memory.knowsSides = !right.isEmpty && Double(sides) >= 0.8 * Double(right.count)
        memory.knowsHeights = !right.isEmpty && Double(heights) >= 0.8 * Double(right.count)
        remember()
        let report = Report(
            date: Date(), reusedOldLearning: isReused, learned: memory.model.spots,
            screens: frames, tries: tries)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(report).write(to: folder.appendingPathComponent("parts-\(Int(Date().timeIntervalSince1970)).json"))
        NSSound(named: "Glass")?.play()
        let list = screens.indices.map { screen in
            "\(name(screen)): \(right.filter { $0.screen == screen }.count) of \(tries.filter { $0.screen == screen }.count)"
        }
        rest("""
            Right screen: \(right.count) of \(tries.count)\(isReused ? ", without learning again" : "")
            Left or right half: \(sides) of \(right.count)
            Top or bottom half: \(heights) of \(right.count)

            \(list.joined(separator: "\n"))

            Now press Turn On.
            """)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Live

    private func act(_ sight: Eye.Sight) {
        // The latest moments only, so that it feels immediate.
        let latest = recent.filter { $0.time >= sight.time - 0.2 }
        if !latest.isEmpty, let gaze = memory.model.gaze(.middle(latest.map(\.look)), current: current) {
            if gaze.screen != current { part = Part() }
            part.follow(gaze)
            current = gaze.screen
            lookedAt = sight.time
        }
        if sight.isHandSeen { handSeenAt = sight.time }
        sight.notes.forEach { write($0) }
        now = sight.time
        // Nobody should grab a window that the board covers.
        if style == .ironMan, onOff.isOn, let current { keeper.giveWay(on: screens[current], for: 4) }
        for event in sight.events {
            if case .palm(let length) = event {
                if time(since: lookedAt) < 1, onOff.see(length, at: now) { showOnOff() }
            } else if onOff.isOn || Self.isChecking || event == .lock || (event == .thumbUp && draft != nil) {
                // Speaking can take longer than the motions stay on.
                handle(event, at: now)
            }
        }
        if let step = sight.scroll, canScroll, onOff.isOn {
            scroller.push(step)
            onOff.act(at: now)
        }
        if onOff.rest(at: now, isHolding: held != nil) { showOnOff() }
        // While the fingers open or the hand is out of sight, the place stays as it was.
        if let hold = sight.hold, held != nil { follow(hold, at: sight.time) }
        if held != nil, volumeBefore == nil, !stretch.isOn, sight.isSteady, let current, target == nil || target! != (current, part) {
            target = (current, part)
            showTarget()
        }
        showBorder(isHandSeen: sight.time - handSeenAt < 0.6)
        if style != .regular { dress(sight) }
    }

    private func time(since moment: Double) -> Double { now - moment }

    private func showOnOff() {
        forgetClosing()
        canScroll = false
        if !onOff.isOn { scroller.stop() }
        write(onOff.isOn ? "motions on" : "motions off")
        if style != .regular {
            if onOff.isOn { sounds.play(style == .ironMan ? .lock : .ping, volume: 0.35) }
        } else {
            let sound = NSSound(named: onOff.isOn ? "Blow" : "Bottle")
            sound?.volume = 0.5
            sound?.play()
        }
        tell(onOff.isOn ? "Motions on" : "Motions off")
        showIcon()
    }
    /// Filled while motions count, and crossed out while the camera is off.
    private func showIcon() {
        var isLive = false
        if case .live = mode { isLive = true }
        status.button?.image = NSImage(
            systemSymbolName: !isLive ? "eye.slash" : onOff.isOn ? "eye.fill" : "eye", accessibilityDescription: "Look and Grab")
    }

    /// Turning the hand changes the volume, and moving it with two fingers on changes the size.
    private func follow(_ hold: Hold, at time: Double) {
        if isWithTwo, volumeBefore == nil {
            guard let target else { return }
            let old = stretch.size
            stretch.update(hold, part: target.part, halfHeight: memory.knowsHeights, at: time)
            if stretch.size != old { showTarget() }
        } else if let held, let turn = hold.turn, volumeBefore != nil || target.map({ $0.screen == held.source }) ?? false {
            guard let change = knob.update(turn, at: time) else { return }
            guard let before = volumeBefore ?? Volume.level else {
                self.held = nil
                ghost.orderOut(nil)
                return say("The volume of this speaker cannot be changed from the Mac")
            }
            volumeBefore = before
            let level = min(max(before + change, 0), 1)
            Volume.set(level)
            // From now on the hand holds the volume, not the window.
            ghost.orderOut(nil)
            tell("Volume \(Int((level * 100).rounded()))%")
        }
    }

    /// The screen that is looked at, only while there is a hand to use it.
    private func showBorder(isHandSeen: Bool) {
        for (index, border) in borders.enumerated() {
            if index == current, isHandSeen || held != nil, onOff.isOn || Self.isChecking {
                if !border.isVisible { border.orderFrontRegardless() }
            } else if border.isVisible {
                border.orderOut(nil)
            }
        }
    }

    private func handle(_ event: HandEvent, at time: Double) {
        // Wherever the user looks, and also with the hands in front of the face.
        if event == .lock {
            guard style != .regular, show.isPossible else { return lock() }
            show.play(style, .cut, at: place)
            sounds.play(style == .ironMan ? .down : .cut)
            // The black is there first. It locks whatever happens to the picture.
            DispatchQueue.main.asyncAfter(deadline: .now() + (style == .ironMan ? 0.6 : 0.3)) { self.lock() }
            return
        }
        if event == .scroll { canScroll = false }
        // Without a face in the picture it is not known which screen is meant. What is held can still be let go.
        if case .letGo = event {} else {
            guard let current, time - lookedAt < 1 else { return record(event, "no face") }
            _ = current
        }
        if overview.isOpen {
            switch event {
            case .up, .down, .slide, .letGo: break
            default: return record(event, "all windows are shown")
            }
        }
        switch event {
        case .grab:
            forgetClosing()
            guard let window = find() else { return record(event, "no window") }
            held = (window, current!, time)
            knob = Knob()
            volumeBefore = nil
            stretch = Stretch()
            isWithTwo = false
            target = nil
            NSSound(named: "Pop")?.play()
        case .withTwo:
            guard held != nil, volumeBefore == nil else { return }
            isWithTwo = true
            showTarget()
        case .letGo:
            letGo(at: time)
        case .snap:
            guard let window = find(), let frame = window.frame else { return record(event, "no window") }
            closing = window
            show(frame, "Snap again to close\n\(window.appName)", .systemRed)
            NSSound(named: "Tink")?.play()
            let id = window.id
            DispatchQueue.main.asyncAfter(deadline: .now() + FingerSnapThresholds.pairTime) { [weak self] in
                guard let self, let closing = self.closing, closing.id == id else { return }
                self.forgetClosing()
            }
        case .secondSnap:
            guard let window = closing else { return record(event, "nothing to close") }
            forgetClosing()
            NSSound(named: "Glass")?.play()
            worker.async {
                let message = CloseRequest(window: window).perform()
                // Said only if it went wrong. An application may still ask about unsaved changes.
                if message.contains("no close button") { DispatchQueue.main.async { self.say(message) } }
            }
        case .slide(let direction):
            forgetClosing()
            let display = displays[current!]
            if overview.isOpen {
                worker.async { _ = SpaceSwitch(side: SpaceSide(for: direction), display: display, system: SystemSpaces()).run() }
                break
            }
            guard slidesWaiting < 2 else { return record(event, "still busy") }
            slidesWaiting += 1
            worker.async {
                let problem = Slide(direction: direction, display: display).perform()
                DispatchQueue.main.async {
                    self.slidesWaiting -= 1
                    if let problem { self.say(problem) }
                }
            }
        case .up:
            forgetClosing()
            // It is a toggle, so this would close it.
            guard !overview.isOpen else { return record(event, "already shown") }
            showAll()
        case .down:
            forgetClosing()
            if overview.isOpen {
                showAll()
                break
            }
            guard let window = find() else { return record(event, "no window") }
            guard !window.window.isFullScreen else {
                say("Pop your fist open first: a full screen window cannot be minimized")
                return record(event, "full screen")
            }
            change(window) { try window.window.setMinimised(true) }
        case .point:
            forgetClosing()
            draft = nil
            guard let window = find() else { return record(event, "no window") }
            guard let real = window.window as? AXWindow else { return }
            NSSound(named: "Tink")?.play()
            worker.async {
                let result = Result { try TextBox.dictate(in: real) }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let draft):
                        self.draft = draft
                        self.flash(draft.frame, draft.keptWords ? "Old text kept. Speak, then thumbs up to send" : "Speak, then thumbs up to send", .systemBlue)
                    case .failure(let error): self.say(TextBox.message(error, app: window.appName))
                    }
                }
            }
        case .thumbUp:
            // Only for what was just spoken, so that a thumbs up at any other time does nothing.
            guard let draft, Date().timeIntervalSince(draft.began) < 600 else { return record(event, "nothing spoken") }
            self.draft = nil
            worker.async {
                let result = Result { try TextBox.send(draft) }
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        NSSound(named: "Glass")?.play()
                        self.flash(draft.frame, "Sent", .systemGreen)
                    case .failure(let error):
                        // It can be tried again.
                        if self.draft == nil { self.draft = draft }
                        self.say(TextBox.message(error, app: ""))
                    }
                }
            }
        case .pop:
            forgetClosing()
            guard let window = find() else { return record(event, "no window") }
            change(window) { try toggleFullScreen(window) }
        case .scroll:
            forgetClosing()
            guard let window = find(), let frame = window.frame else { return record(event, "no window") }
            // macOS scrolls what is under the pointer.
            if let pointer = CGEvent(source: nil)?.location, !frame.contains(pointer) {
                CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
                CGAssociateMouseAndMouseCursorPosition(1)
            }
            canScroll = true
        case .lock, .palm: break
        }
        record(event, nil)
    }

    private func lock() {
        guard LockScreen.lock() else {
            show.end()
            say("The Mac could not be locked")
            return record(.lock, "failed")
        }
        // If macOS did not say that it is locked, the screens must not stay black.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.show.scene?.kind == .cut { self.show.end() } }
        record(.lock, nil)
    }

    private func showAll() {
        overview.toggle { [weak self] in self?.say("Mission Control did not open") }
    }

    /// Does something to a window that can be undone.
    private func change(_ window: GrabbedWindow, _ action: @escaping () throws -> Void) {
        NSSound(named: "Glass")?.play()
        worker.async {
            let undo = try? Undo(window)
            do {
                try action()
                DispatchQueue.main.async {
                    if let undo { self.undos = self.undos.suffix(19) + [undo] }
                    self.showState()
                }
            } catch {
                DispatchQueue.main.async { self.say(MoveMessage.failure(error)) }
            }
        }
    }

    private func forgetClosing() {
        guard closing != nil else { return }
        closing = nil
        ghost.orderOut(nil)
    }

    private var zone: SnapZone? { part.zone(knowsSides: memory.knowsSides, knowsHeights: memory.knowsHeights) }

    private func find() -> GrabbedWindow? {
        let display = displays[current!]
        do {
            return try GrabbedWindow.lookedAt(zone?.frame(in: display.visibleFrame), on: display)
        } catch {
            say(MoveMessage.failure(error))
            return nil
        }
    }

    /// Where the window goes if the hand lets go now. Nil if it stays.
    private func destination() -> (display: Display, frame: CGRect, zone: SnapZone?)? {
        guard let held, let target, volumeBefore == nil else { return nil }
        let display = displays[target.screen]
        if isWithTwo {
            if let size = stretch.size, var part = stretch.anchor {
                if !memory.knowsHeights { part.isLow = false }
                let zone = part.zone(knowsSides: true, knowsHeights: memory.knowsHeights)
                return (display, Stretch.frame(size, at: part, in: display.visibleFrame), zone)
            }
            let zone = target.part.zone(knowsSides: memory.knowsSides, knowsHeights: memory.knowsHeights) ?? .whole
            return (display, zone.frame(in: display.visibleFrame), zone)
        }
        guard target.screen != held.source else { return nil }
        let source = displays[held.source].visibleFrame
        let frame = held.window.window.isFullScreen ? display.visibleFrame
            : held.window.frame.map { mapWindowFrame($0, from: source, to: display.visibleFrame) } ?? display.visibleFrame
        return (display, frame, nil)
    }

    private func showTarget() {
        guard let held else { return }
        if isWithTwo, let size = stretch.size, let place = destination() {
            func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }
            show(place.frame, "\(percent(size.width))% wide\n\(percent(size.height))% tall", .systemGreen)
        } else if let place = destination() {
            show(place.frame, "\(held.window.appName)\nLet go to drop it here", .systemGreen)
        } else if let frame = held.window.frame {
            show(frame, "Got \(held.window.appName)\nLook where it should go", .systemGreen)
        }
    }

    private func letGo(at time: Double) {
        guard let held else { return }
        let place = destination()
        self.held = nil
        volumeBefore = nil
        stretch = Stretch()
        target = nil
        ghost.orderOut(nil)
        // Two fingers can also move it within its screen, so a touch by mistake must not.
        guard let place, place.zone == nil || time - held.since >= 0.35 else { return }
        if style != .regular {
            let height = NSScreen.screens[0].frame.height, frame = flipVertically(place.frame, mainDisplayHeight: height)
            let before = held.window.frame.map { flipVertically($0, mainDisplayHeight: height).middle }
            show.play(style, .ping, at: frame.middle, from: before, size: frame.size)
            sounds.play(style == .ironMan ? .throwing : .ping, volume: 0.5)
            if let screen = screens.first(where: { $0.frame.contains(frame.middle) }) { keeper.giveWay(on: screen) }
        } else {
            NSSound(named: "Glass")?.play()
        }
        let displays = displays
        worker.async {
            let undo = try? Undo(held.window)
            do {
                if let zone = place.zone {
                    _ = try WindowPlacement(
                        kind: .snap(zone), window: held.window, display: place.display, frame: place.frame).perform()
                } else {
                    _ = try held.window.move(to: place.display, displays: displays)
                }
                DispatchQueue.main.async {
                    if let undo { self.undos = self.undos.suffix(19) + [undo] }
                    self.showState()
                }
            } catch {
                DispatchQueue.main.async { self.say(MoveMessage.failure(error)) }
            }
        }
    }

    @objc private func undo() {
        guard let last = undos.popLast() else { return NSSound.beep() }
        showState()
        worker.async {
            do { try last.perform() } catch { DispatchQueue.main.async { self.say(MoveMessage.failure(error)) } }
        }
    }

    // MARK: Showing

    /// `frame` has its origin at the top left of the main screen, as windows do.
    private func show(_ frame: CGRect, _ message: String, _ color: NSColor) {
        let color = color == .systemRed || style == .regular ? color : style == .batman ? Show.amber : Armor.ice
        guard let main = NSScreen.screens.first else { return }
        ghost.paint(color.withAlphaComponent(0.3), radius: 14, border: color, width: 6)
        ghost.label.stringValue = message
        let frame = flipVertically(frame, mainDisplayHeight: main.frame.height)
        guard ghost.isVisible else {
            ghost.setFrame(frame, display: true)
            return ghost.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            ghost.animator().setFrame(frame, display: true)
        }
    }

    /// Shows where the words will go, for a moment.
    private func flash(_ frame: CGRect, _ message: String, _ color: NSColor) {
        guard held == nil, closing == nil else { return }
        show(frame, message, color)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.held == nil, self.closing == nil else { return }
            self.ghost.orderOut(nil)
        }
    }

    /// For a few seconds, where the user looks.
    private func say(_ message: String) {
        NSSound(named: "Basso")?.play()
        tell(message)
    }
    private func tell(_ message: String) {
        let area = (current.map { screens[$0] } ?? NSScreen.screens[0]).visibleFrame
        note.setFrameOrigin(NSPoint(x: area.midX - 380, y: area.minY + 80))
        note.paint(NSColor.black.withAlphaComponent(0.8), radius: 18)
        note.label.stringValue = message
        note.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.note.label.stringValue == message else { return }
            self.note.orderOut(nil)
        }
    }

    /// What the hand did and when, to find out later why something went wrong. No names of apps or windows.
    private func record(_ event: HandEvent, _ problem: String?) {
        if problem == nil { onOff.act(at: now) }
        write("\(event) \(current.map(name) ?? "-") \(problem ?? "ok")")
    }
    private func write(_ message: String) {
        guard !Self.isChecking else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        let file = folder.appendingPathComponent("events.txt")
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            // Starts over once it is large.
            if let size = try? handle.seekToEnd(), size > 1_000_000 { try? handle.truncate(atOffset: 0) }
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }
}

extension CGRect { var middle: CGPoint { CGPoint(x: midX, y: midY) } }

/// Two shortcuts that work everywhere. Carbon needs no permission for them.
final class HotKeys {
    enum Key: UInt32 { case undo = 1, toggle }
    private let onPress: (Key) -> Void

    init(onPress: @escaping (Key) -> Void) {
        self.onPress = onPress
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context, GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, let key = Key(rawValue: id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().onPress(key)
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
        for (key, code) in [(Key.undo, kVK_ANSI_Z), (.toggle, kVK_ANSI_L)] {
            var reference: EventHotKeyRef?
            RegisterEventHotKey(
                UInt32(code), UInt32(controlKey | optionKey | cmdKey),
                EventHotKeyID(signature: 0x4C4F_4F4B, id: key.rawValue), GetApplicationEventTarget(), 0, &reference)
        }
    }
}

if CommandLine.arguments.contains("--check-sound") {
    checkSound(CommandLine.arguments.last!)
} else if CommandLine.arguments.contains("--check") {
    check(CommandLine.arguments.last!)
} else if CommandLine.arguments.contains("--check-show") {
    MainActor.assumeIsolated { checkShow(CommandLine.arguments.last!) }
} else if CommandLine.arguments.contains("--check-board") {
    MainActor.assumeIsolated { checkBoard(CommandLine.arguments.last!) }
} else if CommandLine.arguments.contains("--check-load") {
    MainActor.assumeIsolated { checkLoad() }
} else if CommandLine.arguments.contains("--check-windows") {
    MainActor.assumeIsolated { checkWindows() }
} else {
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { LookAndGrab() }
    app.delegate = delegate
    // In the menu bar only.
    app.setActivationPolicy(.accessory)
    app.run()
}
