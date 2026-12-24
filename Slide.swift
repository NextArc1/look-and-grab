import AppKit

/// The desktop and the full screen windows of one screen, side by side as in Mission Control.
struct SpaceRow: Equatable {
    /// For each one, whether it is a full screen window.
    let areFull: [Bool]
    let current: Int
}

/// Where the row is looked up, separated out so it can be faked in checks.
protocol SpaceRows {
    /// Nil if it cannot be found out.
    func row(on display: Display) -> SpaceRow?
}

/// macOS has no public way to ask for this, so it uses the private one that window managers use. It only reads.
struct SystemSpaceRows: SpaceRows {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let calls: (connection: Connection, copy: Copy)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(library, "CGSMainConnectionID"),
              let copy = dlsym(library, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copy, to: Copy.self))
    }()

    func row(on display: Display) -> SpaceRow? {
        guard let calls = Self.calls, let list = calls.copy(calls.connection())?.takeRetainedValue() as? [[String: Any]],
              let uuid = CGDisplayCreateUUIDFromDisplayID(display.id)?.takeRetainedValue() else { return nil }
        let name = CFUUIDCreateString(nil, uuid) as String
        // Without separate Spaces for each display, there is only one row, called Main.
        guard let entry = list.first(where: { $0["Display Identifier"] as? String == name })
                ?? list.first(where: { $0["Display Identifier"] as? String == "Main" }),
              let spaces = entry["Spaces"] as? [[String: Any]],
              let shown = (entry["Current Space"] as? [String: Any])?["id64"] as? NSNumber,
              let current = spaces.firstIndex(where: { $0["id64"] as? NSNumber == shown }) else { return nil }
        return SpaceRow(areFull: spaces.map { ($0["type"] as? NSNumber)?.intValue == 4 }, current: current)
    }
}

extension SwipeChoices {
    /// The next window without starting over at the end. Nil if this was the last one.
    func following(_ direction: SwipeDirection) -> ExaminedWindow? {
        let ring = self.ring
        // As in `next`: those on stage are all shown already.
        let needsStage = ring.contains(where: \.isOffStage)
        let isWanted = { (window: ExaminedWindow) in !needsStage || window.isOffStage }
        guard let front, let place = ring.firstIndex(where: { $0.listed.id == front.listed.id }) else {
            return direction == .next ? ring.first(where: isWanted) : ring.last(where: isWanted)
        }
        return direction == .next ? ring[(place + 1)...].first(where: isWanted) : ring[..<place].last(where: isWanted)
    }
}

/// A slide goes through all there is on a screen: each ordinary window, then each full screen one, and round again.
struct Slide {
    let direction: SwipeDirection
    let display: Display
    var listing: WindowListing = SystemWindows()
    var spaces: SpaceSystem = SystemSpaces()
    var rows: SpaceRows = SystemSpaceRows()
    var clock: MoveClock = SystemClock()
    var ownProcessID = ProcessInfo.processInfo.processIdentifier

    /// How long macOS may take to show another Space.
    static let patience: TimeInterval = 2

    /// Blocks until it is done. Returns what to tell the user if it went wrong.
    func perform() -> String? {
        let choices: SwipeChoices
        do {
            choices = try SwipeChoices(on: display, in: listing, ownProcessID: ownProcessID)
        } catch {
            return problem(with: .failed(error as? MoveError ?? .noWindow(on: display.name)))
        }
        if !choices.showsFullScreen, choices.ring.count > 1, let window = choices.following(direction) {
            return raise(window)
        }
        guard let row = rows.row(on: display) else {
            return problem(with: TargetedSwipe(direction: direction, display: display).perform(
                listing: listing, spaces: spaces, ownProcessID: ownProcessID))
        }
        guard row.areFull.count > 1 else {
            // Only this desktop, so round again.
            guard choices.ring.count > 1 else { return "No other window here" }
            return raise(choices.next(direction))
        }

        let side = SpaceSide(for: direction)
        let beside = row.current + (side == .right ? 1 : -1)
        // Past the last one, all the way back to the first.
        let isBeside = row.areFull.indices.contains(beside)
        let way: SpaceSide = isBeside ? side : (side == .right ? .left : .right)
        let steps = isBeside ? 1 : row.areFull.count - 1
        for step in 1...steps {
            let report = SpaceSwitch(side: way, display: display, system: spaces).run()
            guard report.outcome == .posted else {
                return problem(with: .space(way, report.outcome, on: display.name))
            }
            let wanted = row.current + (way == .right ? step : -step)
            guard wait(until: { rows.row(on: display)?.current == wanted }) else {
                return "The next full screen window could not be shown"
            }
        }
        let end = isBeside ? beside : (way == .right ? row.areFull.count - 1 : 0)
        guard !row.areFull[end] else { return nil }

        // On a desktop it goes on with the window at this end, or some would never have their turn.
        var arrived: SwipeChoices?
        _ = wait {
            arrived = try? SwipeChoices(on: display, in: listing, ownProcessID: ownProcessID)
            return arrived?.showsFullScreen == false
        }
        guard let arrived, !arrived.showsFullScreen, arrived.ring.count > 1,
              let entry = direction == .next ? arrived.ring.first : arrived.ring.last,
              entry.listed.id != arrived.front?.listed.id else { return nil }
        return raise(entry)
    }

    private func raise(_ window: ExaminedWindow) -> String? {
        guard let found = window.found else { return "No other window here" }
        do { try found.window.raise() } catch { return "\(found.appName) did not come forward" }
        return nil
    }

    private func wait(until condition: () -> Bool) -> Bool {
        let deadline = clock.now + Self.patience
        while !condition() {
            guard clock.now < deadline else { return false }
            clock.wait(0.05)
        }
        return true
    }
}
