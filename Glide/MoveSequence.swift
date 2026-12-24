import Foundation

/// What a successful move did.
public struct MoveOutcome: Equatable, Sendable {
    public enum FullScreen: Sendable {
        /// The window was not in full screen.
        case notUsed
        /// The window was in full screen and is again, on its new display.
        case kept
        /// The window was in full screen and was moved, but could not be put back.
        case lost
    }

    public let display: Display
    public let fullScreen: FullScreen
}

/// The further window operations needed to move a full-screen window and to show the result.
protocol FullScreenWindow: MovableWindow {
    /// Nil when it cannot be read, such as while the application is busy with the animation.
    var fullScreenState: Bool? { get }
    var isFullScreenSettable: Bool { get }
    func setFullScreen(_ fullScreen: Bool) throws
    /// Makes this the focused window of the active application, so macOS shows the Space it is on.
    func bringForward()
    /// The same, but fails, changing nothing, if the application refuses.
    func raise() throws
    /// Presses its close button.
    func close() throws
    func setMinimised(_ minimised: Bool) throws
    /// Only for test recordings.
    var details: WindowDetails { get }
}

extension FullScreenWindow {
    func raise() throws { bringForward() }
    func close() throws { throw MoveError.cannotMove("it has no close button") }
    func setMinimised(_ minimised: Bool) throws { throw MoveError.cannotMove("it cannot be minimized") }
    var details: WindowDetails { WindowDetails() }
}

/// What an application calls its window. Nil for what it does not say.
struct WindowDetails: Equatable {
    var title: String?
    var role: String?
    var subrole: String?
}

/// Time, separated out so tests need not wait.
protocol MoveClock {
    /// Seconds from some fixed moment.
    var now: TimeInterval { get }
    func wait(_ seconds: TimeInterval)
}

struct SystemClock: MoveClock {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}

/// The whole of one move: out of full screen if necessary, across, back in, and forward.
struct MoveSequence {
    static let pollInterval: TimeInterval = 0.05
    static let fullScreenTimeout: TimeInterval = 3
    /// The attribute can change before the animation ends, and until then macOS may ignore or undo
    /// changes to the window.
    static let settleTime: TimeInterval = 0.7
    /// How often to repeat a request to enter full screen, in case it came during an animation.
    static let retryInterval: TimeInterval = 0.5

    let window: FullScreenWindow
    let clock: MoveClock

    /// The direction counts from `source`, or if that is nil, from the display showing the window.
    func run(
        _ direction: Direction, from source: Display? = nil, displays: [Display]
    ) throws -> MoveOutcome {
        guard window.isFullScreen else {
            let target = try WindowMover.move(
                window, direction, from: source, displays: displays, clock: clock)
            window.bringForward()
            return MoveOutcome(display: target, fullScreen: .notUsed)
        }

        // Chosen before anything changes: with no neighbour the window must be left alone, and
        // outside full screen the window can have a frame on some other display.
        let target = try WindowMover.neighbouringDisplay(
            of: window, direction, from: source, displays: displays)
        return try moveFullScreenWindow(to: target, displays: displays)
    }

    /// Moves the window to `target`, which need not be next to the display it is on.
    func run(to target: Display, displays: [Display]) throws -> MoveOutcome {
        guard window.isFullScreen else {
            try WindowMover.place(window, on: target, displays: displays, clock: clock)
            window.bringForward()
            return MoveOutcome(display: target, fullScreen: .notUsed)
        }
        return try moveFullScreenWindow(to: target, displays: displays)
    }

    private func moveFullScreenWindow(
        to target: Display, displays: [Display]
    ) throws -> MoveOutcome {
        guard window.isFullScreenSettable else { throw MoveError.fullScreenNotSettable }
        guard leaveFullScreen() else { throw MoveError.fullScreenExitTimedOut }
        clock.wait(Self.settleTime)

        do {
            try WindowMover.place(window, on: target, displays: displays, clock: clock)
        } catch {
            // Not moved, so put it back as it was.
            _ = enterFullScreen()
            throw error
        }

        let restored = enterFullScreen()
        window.bringForward()
        return MoveOutcome(display: target, fullScreen: restored ? .kept : .lost)
    }

    /// Returns whether it did so in time.
    func leaveFullScreen() -> Bool {
        // An error is not conclusive, since a busy application can report one and still comply.
        try? window.setFullScreen(false)
        return poll { window.fullScreenState == false }
    }

    /// Returns whether it did so in time.
    func enterFullScreen() -> Bool {
        try? window.setFullScreen(true)
        var lastRequest = clock.now
        return poll {
            if window.fullScreenState == true { return true }
            if clock.now - lastRequest >= Self.retryInterval {
                try? window.setFullScreen(true)
                lastRequest = clock.now
            }
            return false
        }
    }

    /// Checks `condition` until it holds, or returns false after the timeout.
    private func poll(until condition: () -> Bool) -> Bool {
        let deadline = clock.now + Self.fullScreenTimeout
        while !condition() {
            guard clock.now < deadline else { return false }
            clock.wait(Self.pollInterval)
        }
        return true
    }
}
