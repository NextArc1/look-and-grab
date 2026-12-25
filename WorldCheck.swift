import AppKit
import MetalKit

// Pictures of the newer modes in files, without showing anything on a screen.

/// Writes down what a power asks for.
@MainActor private final class CheckHost: Host {
    let screens = NSScreen.screens
    var looked: Int? = 0
    var boardScreen: NSScreen? { screens.last }
    var asked: [String] = []
    private func note(_ text: String) { asked.append(text); print("  asks the app:", text) }
    func tell(_ message: String) { note("tell \(message)") }
    func speak(_ words: String) { note("speak \(words)") }
    func sound(_ name: String, volume: Float) { note("sound \(name)") }
    func effect(_ kind: Scene.Kind, at origin: CGPoint?, from: CGPoint?, size: CGSize) { note("effect \(kind)") }
    func shade(_ amounts: [Double], over seconds: Double) { note("shade \(amounts)") }
    func clearScreen(_ index: Int, then: ((Int) -> Void)?) { note("clear screen \(index)"); then?(3) }
    func camera(_ taker: ((CVPixelBuffer, FacePlace?) -> Void)?) {
        guard let taker else { return }
        let (image, face) = Mask.dummy(Mask.photo)
        taker(image, face)
    }
    func refresh() {}
}

func exampleContent() -> Board.Content {
    let now = Date()
    var content = Board.Content(knowsCalendar: true, processor: 0.44, memory: 0.68, now: now)
    content.sessions = [
        .init(id: "a1", title: "Fix the login screen", project: "shop", state: .working, date: now, left: 1300, progress: 0.35, doing: "Edits LoginView.swift"),
        .init(id: "b2", title: "Photos for the front page", project: "site", state: .working, date: now, helpers: 3, left: 280, progress: 0.8, doing: "Sub-agent: Find sharper pictures"),
        .init(id: "e5", title: "Move the database to the new server", project: "billing", state: .working, date: now.addingTimeInterval(-60), isWaiting: true, progress: 0.9),
        .init(id: "c3", title: "Invoices as PDF files with the new logo", project: "billing", state: .finished, date: now.addingTimeInterval(-240), progress: 1),
        .init(id: "d4", title: "Faster search", project: "shop", state: .stopped, date: now.addingTimeInterval(-4000), progress: 0.5),
    ]
    content.events = [.init(title: "Call with the studio", start: now.addingTimeInterval(3000)), .init(title: "Dentist", start: now.addingTimeInterval(9000))]
    return content
}

/// `<Mode name> <folder> [scene@seconds ...]`. Scenes: enter wake away ping done alert cut act, back, work (the back with windows on it), panel.
/// Add `+word` to call the power's `pretend` first: `panel+running@4`.
@MainActor func checkWorld(_ arguments: [String]) {
    guard arguments.count >= 2, let style = Style.allCases.first(where: { $0.rawValue.lowercased().replacingOccurrences(of: " ", with: "") == arguments[0].lowercased().replacingOccurrences(of: " ", with: "") }),
          let world = World.of(style), let painter = WorldPainter.of(world) else { print("no such mode, or it cannot be drawn"); exit(1) }
    let folder = arguments[1], host = CheckHost(), frames = NSScreen.screens.map(\.frame)
    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    var asks = Array(arguments.dropFirst(2))
    if asks.contains("sounds") || asks.isEmpty {
        for (name, make) in world.sounds.sorted(by: { $0.key < $1.key }) {
            let began = CACurrentMediaTime(), samples = make(), peak = samples.map(abs).max() ?? 0
            let power = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
            print(String(format: "sound %@: %.1f s, peak %.2f, power %.3f, made in %.2f s", name, Double(samples.count) / Tone.rate, peak, power, CACurrentMediaTime() - began))
            precondition(!samples.contains { !$0.isFinite }, "\(name) is not a sound")
            try? Sounds.file(samples).write(to: URL(fileURLWithPath: "\(folder)/\(name).wav"))
        }
        asks.removeAll { $0 == "sounds" }
        if asks.isEmpty, arguments.count > 2 { exit(0) }
    }
    if asks.isEmpty {
        asks = [0.08, 0.2, 0.35, 0.5, 0.65, 0.8, 0.95].map { String(format: "enter@%.2f", $0 * world.enter) }
            + ["back@20", "work@20", "panel@20", "away@3", "away@15", "away@40"] + [0.15, 0.5].map { String(format: "wake@%.2f", $0 * world.wake) }
            + [0.2, 0.5].map { String(format: "done@%.2f", $0 * world.done) } + [String(format: "alert@%.2f", 0.35 * world.alert), String(format: "ping@%.2f", 0.35 * world.ping), String(format: "act@%.2f", 0.4 * world.act), "cut@0.4"]
    }
    for ask in asks {
        let parts = ask.split(separator: "@"), names = parts[0].split(separator: "+").map(String.init), time = parts.count > 1 ? Double(parts[1]) ?? 1 : 1
        let state = WorldState(world, host)
        state.content = exampleContent()
        state.looked = 0
        state.power.start()
        state.power.update(state.content)
        names.dropFirst().forEach(state.power.pretend)
        let kinds: [String: Scene.Kind] = ["enter": .enter, "wake": .wake, "away": .away, "ping": .ping, "done": .done, "alert": .alert, "cut": .cut, "act": .act]
        func shot(_ place: Place, _ size: CGSize, _ scale: CGFloat, _ all: WorldUniforms, _ marks: [SIMD4<Float>], windows: [SIMD4<Float>] = [], screen: Int) -> (CGImage, Double) {
            let pixels = CGSize(width: size.width * scale, height: size.height * scale)
            let canvas = world.write != nil && world.writes.contains(place) ? Canvas(painter.device, place: place, size: size, scale: scale, screen: screen) : nil
            canvas.map(state.write)
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(pixels.width), height: Int(pixels.height), mipmapped: false)
            form.usage = [.renderTarget, .shaderRead]
            form.storageMode = .shared
            let texture = painter.device.makeTexture(descriptor: form)!, pass = MTLRenderPassDescriptor(), part = place == .show && names[0] == "enter" ? world.enterDetail : 1, layers = WorldPainter.Layers(painter.device, CGSize(width: pixels.width * part, height: pixels.height * part))!
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            var costs: [Double] = []
            for _ in 0..<4 {
                painter.draw(place, all, windows: windows, marks: marks, textures: (canvas.map { [$0.texture] } ?? []) + state.power.textures(place, painter.device), layers: layers, to: pass, wait: true)
                costs.append(painter.cost)
            }
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            let context = CGContext(data: nil, width: texture.width, height: texture.height, bitsPerComponent: 8, bytesPerRow: texture.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
            texture.getBytes(context.data!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            return (context.makeImage()!, costs.min()!)
        }
        let file = "\(folder)/\(parts[0])-\(String(format: "%05.2f", time))"
        if names[0] == "panel" {
            let frame = CGRect(x: 0, y: 0, width: world.usesCamera ? 1728 : 1920, height: world.usesCamera ? 1117 : 1080)
            let all = state.uniforms(frame: frame, scale: 1, screen: 0, frames: [frame], time: time, clock: 1000 + time)
            let (image, cost) = shot(.panel, frame.size, 1, all, state.marks(.panel, frame.size), screen: 0)
            save(image, file + ".png")
            print(String(format: "%@: %.2f ms on the graphics chip", ask, cost * 1000))
            continue
        }
        // Made-up windows, so that nothing of the real ones gets into a picture.
        let fakes: [[CGRect]] = frames.enumerated().map { index, frame in
            let w = frame.width, h = frame.height
            return index % 3 == 1 ? [CGRect(x: w * 0.06, y: h * 0.10, width: w * 0.52, height: h * 0.74), CGRect(x: w * 0.5, y: h * 0.2, width: w * 0.42, height: h * 0.66)] : index % 3 == 2 ? [] : [CGRect(x: w * 0.12, y: h * 0.14, width: w * 0.62, height: h * 0.7)]
        }
        let windows = zip(frames, fakes).flatMap { frame, all in all.map { SIMD4(Float(frame.minX + $0.midX), Float(frame.minY + $0.midY), Float($0.width / 2), Float($0.height / 2)) } }
        let whole = frames.reduce(frames[0]) { $0.union($1) }, part = 0.34
        let wall = CGContext(data: nil, width: Int(whole.width * part), height: Int(whole.height * part), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        wall.interpolationQuality = .high
        var most = 0.0
        for (index, frame) in frames.enumerated() {
            let context = CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let area = CGRect(origin: .zero, size: frame.size), kind = kinds[names[0]]
            // Before the back is uncovered, the user's own wallpaper is there.
            context.setFillColor(red: 0.30, green: 0.34, blue: 0.42, alpha: 1)
            context.fill(area)
            if kind != .enter || time >= world.opens {
                let clock = kind == .enter ? time - world.opens : 30 + time
                let all = state.uniforms(frame: frame, scale: 1, screen: index, frames: frames, time: clock, clock: 1000 + time)
                let (image, cost) = shot(.back, frame.size, 1, all, state.marks(.back, frame.size), screen: index)
                context.draw(image, in: area)
                if kind == nil { most = max(most, cost) }
            }
            if names[0] != "back" {
                for (number, window) in fakes[index].enumerated() {
                    context.saveGState()
                    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 40, color: CGColor(gray: 0, alpha: 0.5))
                    let isDark = number == 1
                    context.setFillColor(gray: isDark ? 0.13 : 0.97, alpha: 1)
                    context.addPath(CGPath(roundedRect: window, cornerWidth: 12, cornerHeight: 12, transform: nil))
                    context.fillPath()
                    context.restoreGState()
                    context.setFillColor(gray: isDark ? 0.6 : 0.35, alpha: 1)
                    for line in 0..<Int(window.height / 26) - 3 where line % 7 != 5 {
                        context.fill(CGRect(x: window.minX + 40, y: window.maxY - 70 - CGFloat(line) * 26, width: (window.width - 80) * (0.45 + 0.5 * abs(sin(CGFloat(line) * 2.3))), height: 7))
                    }
                }
            }
            if let kind {
                let origin = frames[0], to = frames.count > 1 ? frames[1] : frames[0]
                let scene = Scene(style: style, kind: kind, began: 1000, origin: kind == .ping ? CGPoint(x: to.midX - 100, y: to.midY) : CGPoint(x: origin.midX, y: origin.midY),
                                  reach: farthest(from: CGPoint(x: origin.midX, y: origin.midY), in: frames), from: kind == .ping ? CGPoint(x: origin.midX, y: origin.midY) : nil, size: kind == .ping ? CGSize(width: 900, height: 620) : .zero, ends: 0...1)
                let (all, marks) = state.scene(scene, frames: frames, screen: index, at: 1000 + time)
                let (image, cost) = shot(.show, frame.size, 1, all, marks, windows: kind == .away || kind == .cut ? [] : windows, screen: index)
                context.draw(image, in: area)
                most = max(most, cost)
            }
            let image = context.makeImage()!
            if index == 0 || ProcessInfo.processInfo.environment["EACH"] != nil { save(image, index == 0 ? file + ".png" : file + "-\(index).png") }
            wall.draw(image, in: CGRect(x: (frame.minX - whole.minX) * part, y: (frame.minY - whole.minY) * part, width: frame.width * part, height: frame.height * part))
        }
        save(wall.makeImage()!, file + "-all.png")
        print(String(format: "%@: %.2f ms on the graphics chip for the slowest screen", ask, most * 1000))
    }
    exit(0)
}

/// Iron Man's other screens, on the real ones without showing them.
@MainActor func checkWalls() {
    func used() -> Double { var usage = rusage(); getrusage(RUSAGE_SELF, &usage); return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 }
    func run(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }, walls = Walls(), away = AwayWork()
    var content = exampleContent()
    func second() { content.now = Date(); WorkPanel.note(content); walls.update(content); away.update(content) }
    func cost(_ name: String) { let before = used(); for _ in 0..<5 { second(); run(1) }; print(String(format: "%@: %.1f%% of one core", name, (used() - before) / 5 * 100)) }
    (walls.isInvisible, away.isInvisible) = (true, true)
    walls.start(screens, first: screens.first, content: content)
    run(1)
    precondition(walls.moving == screens.count || ProcessInfo.processInfo.isLowPowerModeEnabled)
    cost("behind windows")
    walls.isMoving = false
    run(0.3)
    precondition(walls.moving == 0, "still")
    walls.isMoving = true
    run(0.3)
    precondition(walls.moving == screens.count || ProcessInfo.processInfo.isLowPowerModeEnabled)
    walls.isResting = true
    away.start(screens, first: screens.first, left: Date(), content: content, after: 0)
    run(1)
    precondition(walls.moving == 0, "covered")
    cost("away")
    var seen = Set(away.shown), changes = 0
    for _ in 0..<(AwayWork.pause * 8) {
        let before = away.shown
        second()
        precondition(Set(away.shown).count == away.shown.count, "never the same twice")
        changes += before == away.shown ? 0 : 1
        seen.formUnion(away.shown)
        run(0.02)
    }
    print("\(screens.count) screens, \(changes) changes, \(seen.count) of \(WorkPanel.Part.allCases.count) seen")
    precondition(screens.count < 2 || seen.count == WorkPanel.Part.allCases.count)
    away.stop()
    walls.stop()
    run(1)
    precondition(away.shown.isEmpty && !walls.isOn)
    print("walls passed")
    exit(0)
}

/// Runs a mode on the real screens without showing it, and prints what it costs.
@MainActor func checkWorldLoad(_ name: String) {
    _ = NSApplication.shared
    if name.lowercased().replacingOccurrences(of: " ", with: "") == "ironman" { checkWalls() }
    guard let style = Style.allCases.first(where: { $0.rawValue.lowercased().replacingOccurrences(of: " ", with: "") == name.lowercased().replacingOccurrences(of: " ", with: "") }), let world = World.of(style) else { print("no such mode"); exit(1) }
    func used() -> Double { var usage = rusage(); getrusage(RUSAGE_SELF, &usage); return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 }
    func run(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    let host = CheckHost(), screens = NSScreen.screens, many = Double(screens.count)
    let start = CACurrentMediaTime()
    precondition(WorldPainter.of(world) != nil, "it cannot be drawn")
    print(String(format: "%@: shader ready in %.2f s", style.rawValue, CACurrentMediaTime() - start))
    let state = WorldState(world, host), show = Show()
    state.content = exampleContent()
    state.power.start()
    show.isInvisible = true
    show.use(screens)
    show.world = state
    for (kind, seconds) in [(Scene.Kind.enter, world.enter), (.away, 4)] {
        let count = show.count, before = used()
        show.play(style, kind, at: CGPoint(x: screens[0].frame.midX, y: screens[0].frame.midY))
        run(seconds)
        print(String(format: "%@: %.0f pictures a second on each screen, %.0f%% of one core", "\(kind)", Double(show.count - count) / seconds / many, (used() - before) / seconds * 100))
        precondition(show.count > count, "nothing was drawn")
        show.clear()
    }
    let back = WorldBack()
    back.isInvisible = true
    back.use(screens)
    back.start(state)
    run(1)
    var count = back.count, before = used()
    run(4)
    print(String(format: "behind windows: %.0f pictures a second on each screen, %.0f%% of one core", Double(back.count - count) / 4 / many, (used() - before) / 4 * 100))
    precondition(back.count > count || world.backRate == 0, "nothing was drawn")
    back.isMoving = false
    run(0.5)
    (count, before) = (back.count, used())
    run(3)
    print(String(format: "behind windows, still: %d pictures, %.1f%% of one core", back.count - count, (used() - before) / 3 * 100))
    precondition(back.count == count, "it should rest")
    back.off()
    let screen = screens.last!, panel = WorldPanel(state, frame: screen.frame, scale: screen.backingScaleFactor)!, sheet = Overlay(screen.frame, fontSize: 10)
    sheet.contentView = panel.view
    sheet.alphaValue = 0
    sheet.orderFrontRegardless()
    let feed = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { state.content.now = Date(); state.power.update(state.content); panel.update(state.content) } }
    panel.update(state.content)
    panel.run(true)
    run(1)
    (count, before) = (panel.count, used())
    run(4)
    print(String(format: "live screen: %.0f pictures a second, %.0f%% of one core", Double(panel.count - count) / 4, (used() - before) / 4 * 100))
    precondition(panel.count > count)
    feed.invalidate()
    panel.run(false)
    state.power.stop()
    exit(0)
}

/// For the rules only.
@MainActor final class SilentHost: Host {
    let screens = NSScreen.screens
    var looked: Int? { 0 }
    var boardScreen: NSScreen? { nil }
    func tell(_ message: String) {}
    func speak(_ words: String) {}
    func sound(_ name: String, volume: Float) {}
    func effect(_ kind: Scene.Kind, at origin: CGPoint?, from: CGPoint?, size: CGSize) {}
    func shade(_ amounts: [Double], over seconds: Double) {}
    func clearScreen(_ index: Int, then: ((Int) -> Void)?) {}
    func camera(_ taker: ((CVPixelBuffer, FacePlace?) -> Void)?) {}
    func refresh() {}
    func phrases(of world: World) -> [String] { withExtendedLifetime(self) { world.power(self).commands.flatMap(\.heard) } }
}
