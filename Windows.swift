import Foundation

extension GrabbedWindow {
    /// The front window in the part of the display that is looked at, or if there is none, or no part is given, the
    /// front one of the display. A window in full screen is the only one there is.
    static func lookedAt(
        _ part: CGRect?, on display: Display, in listing: WindowListing = SystemWindows(),
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) throws -> GrabbedWindow {
        var front: GrabbedWindow?, chosen: GrabbedWindow?
        for listed in try listing.windows() where isCandidate(listed, on: display, ownProcessID: ownProcessID) {
            let isWide = listed.frame.width >= display.frame.width - 1
            let covers = part.map { part -> Bool in
                let shared = part.intersection(listed.frame)
                return !shared.isNull && shared.width * shared.height >= 0.15 * part.width * part.height
            } ?? true
            // Asking applications is slow.
            guard isWide || (chosen == nil && (covers || front == nil)),
                  let found = listing.applicationWindow(for: listed), !found.isMinimised else { continue }
            let isFull = found.window.isFullScreen
            guard found.isStandard || isFull else { continue }
            let window = GrabbedWindow(
                appName: found.appName, window: found.window, display: display, id: listed.id, frame: listed.frame)
            if isFull { return window }
            if front == nil { front = window }
            if chosen == nil, covers { chosen = window }
        }
        guard let window = chosen ?? front else { throw MoveError.noWindow(on: display.name) }
        return window
    }
}

/// How a window was before it was moved.
struct Undo {
    let window: GrabbedWindow
    private let frame: CGRect
    private let wasFullScreen: Bool

    init(_ window: GrabbedWindow) throws {
        self.window = window
        frame = try window.window.frame()
        wasFullScreen = window.window.isFullScreen
    }

    func perform(clock: MoveClock = SystemClock()) throws {
        let target = window.window, sequence = MoveSequence(window: target, clock: clock)
        try? target.setMinimised(false)
        if target.isFullScreen {
            guard sequence.leaveFullScreen() else { throw MoveError.fullScreenExitTimedOut }
            clock.wait(MoveSequence.settleTime)
        }
        // macOS can limit the size while the window is still somewhere else.
        try? target.setSize(frame.size)
        try target.setPosition(frame.origin)
        try? target.setSize(frame.size)
        if wasFullScreen { _ = sequence.enterFullScreen() }
        target.bringForward()
    }
}

/// Makes a window full screen, or as it was before.
func toggleFullScreen(_ window: GrabbedWindow, clock: MoveClock = SystemClock()) throws {
    guard window.window.isFullScreenSettable else { throw MoveError.fullScreenNotSettable }
    let sequence = MoveSequence(window: window.window, clock: clock)
    let isFull = window.window.isFullScreen
    guard isFull ? sequence.leaveFullScreen() : sequence.enterFullScreen() else {
        throw isFull ? MoveError.fullScreenExitTimedOut : MoveError.cannotMove("it did not go to full screen")
    }
    window.window.bringForward()
}

extension Part {
    /// The part of a display that is looked at, as far as that can be told. Nil if it cannot.
    func zone(knowsSides: Bool, knowsHeights: Bool) -> SnapZone? {
        guard knowsSides else { return nil }
        guard knowsHeights else { return isRight ? .rightHalf : .leftHalf }
        return isLow ? (isRight ? .bottomRight : .bottomLeft) : (isRight ? .topRight : .topLeft)
    }
}

/// What to tell the user about a slide. Nil if it went well.
func problem(with result: SwipeResult) -> String? {
    switch result {
    case .raised, .space(_, .posted, _): return nil
    case .space(_, .shortcutsDisabled, _), .space(_, .shortcutUnusable, _):
        return "Turn on \u{201C}Move left/right a space\u{201D} in\nSystem Settings > Keyboard > Keyboard Shortcuts > Mission Control"
    case .space: return "The next full screen window could not be shown"
    case .refused(let app, _): return "\(app) did not come forward"
    case .failed(let error): return MoveMessage.failure(error)
    case .onlyOneWindow, .noWindow, .fullScreenShown: return "No other window here"
    }
}
