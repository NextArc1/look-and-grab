import AppKit
import ApplicationServices

public enum MoveError: Error, Equatable {
    case accessibilityNotGranted
    case noFocusedWindow
    case noDisplay(Direction)
    case cannotMove(String)
    /// The window is in full screen and its application does not let other apps change that.
    case fullScreenNotSettable
    /// The window was asked to leave full screen but did not do so in time.
    case fullScreenExitTimedOut
    /// A grab began while no display was targeted.
    case noTarget
    /// The targeted display, given by name, shows no window that can be grabbed.
    case noWindow(on: String)
}

/// The window operations the mover needs, separated from AXUIElement so they can be faked in tests.
protocol MovableWindow {
    var isFullScreen: Bool { get }
    var isPositionSettable: Bool { get }
    var isSizeSettable: Bool { get }
    func frame() throws -> CGRect
    func setPosition(_ position: CGPoint) throws
    func setSize(_ size: CGSize) throws
}

public enum WindowMover {
    /// The frontmost application, never Fling itself.
    public static func frontmostOtherApp() -> NSRunningApplication? {
        let workspace = NSWorkspace.shared
        // An app without a Dock icon never owns the menu bar, so the second is never this app.
        return [workspace.frontmostApplication, workspace.menuBarOwningApplication]
            .compactMap { $0 }
            .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }

    /// Moves the frontmost application's focused window to the neighbouring display and brings it
    /// forward. Blocks for a second or two if the window is in full screen.
    public static func moveFocusedWindow(_ direction: Direction) throws -> MoveOutcome {
        try moveFocusedWindow(
            of: NSWorkspace.shared.frontmostApplication, direction, displays: Display.connected())
    }

    /// The same for the focused window of `app`. May be called on any thread; `displays` is passed in
    /// because it has to be read on the main thread.
    public static func moveFocusedWindow(
        of app: NSRunningApplication?, _ direction: Direction, displays: [Display]
    ) throws -> MoveOutcome {
        guard AXIsProcessTrusted() else { throw MoveError.accessibilityNotGranted }
        let window = try AXWindow.focused(in: app)
        WindowTrace.current?.note { $0.chosen = (nil, app?.localizedName ?? "the window") }
        return try MoveSequence(window: window, clock: SystemClock())
            .run(direction, displays: displays)
    }

    /// Moves a window that is not in full screen, without bringing it forward. The direction counts
    /// from `source`, or if that is nil, from the display showing the window.
    @discardableResult
    static func move(
        _ window: MovableWindow, _ direction: Direction, from source: Display? = nil,
        displays: [Display], clock: MoveClock = SystemClock()
    ) throws -> Display {
        if window.isFullScreen {
            throw MoveError.cannotMove("it is in full screen")
        }
        try requirePositionSettable(window)
        let target = try neighbouringDisplay(
            of: window, direction, from: source, displays: displays)
        try place(window, on: target, displays: displays, clock: clock)
        return target
    }

    private static func requirePositionSettable(_ window: MovableWindow) throws {
        guard window.isPositionSettable else {
            throw MoveError.cannotMove("its application does not allow it")
        }
    }

    /// The display showing `frame`.
    static func display(showing frame: CGRect, among displays: [Display]) throws -> Display {
        let id = displayContaining(frame, among: displays.map(\.displayFrame))
        guard let display = displays.first(where: { $0.id == id }) else {
            throw MoveError.cannotMove("it is not on any display")
        }
        return display
    }

    /// The display next to `source`, or if that is nil, to the one `window` is on.
    static func neighbouringDisplay(
        of window: MovableWindow, _ direction: Direction, from source: Display? = nil,
        displays: [Display]
    ) throws -> Display {
        let source = try source ?? display(showing: window.frame(), among: displays)
        let id = neighbour(of: source.id, in: direction, among: displays.map(\.displayFrame))
        guard let target = displays.first(where: { $0.id == id }) else {
            throw MoveError.noDisplay(direction)
        }
        return target
    }

    /// Puts `window` on `target`, keeping its relative position, and checks that it got there.
    static func place(
        _ window: MovableWindow, on target: Display, displays: [Display], clock: MoveClock
    ) throws {
        try requirePositionSettable(window)
        let original = try window.frame()
        let source = try display(showing: original, among: displays)
        let frames = displays.map(\.displayFrame)
        let wanted = mapWindowFrame(original, from: source.visibleFrame, to: target.visibleFrame)
        let resizable = window.isSizeSettable

        // Shrink first so the window fits when it arrives, then set the size again because macOS
        // may limit it while the window is still on, or crossing from, the source display.
        // A refused resize is not fatal: the window is still moved.
        if resizable && wanted.size != original.size { try? window.setSize(wanted.size) }
        try window.setPosition(wanted.origin)
        if resizable { try? window.setSize(wanted.size) }

        // Applications can accept a move and ignore it, or apply it slightly later.
        var arrived = try window.frame()
        var attempts = 0
        while displayContaining(arrived, among: frames) != target.id {
            attempts += 1
            guard attempts <= 10 else {
                throw MoveError.cannotMove("its application ignored the move")
            }
            clock.wait(0.05)
            arrived = try window.frame()
        }

        // An application's minimum size can leave the window bigger than asked. Pull it back
        // inside; if it is simply too big, favour its top-left corner so the title bar shows.
        let area = target.visibleFrame
        let inside = CGPoint(
            x: max(area.minX, min(arrived.minX, area.maxX - arrived.width)),
            y: max(area.minY, min(arrived.minY, area.maxY - arrived.height)))
        if inside != arrived.origin { try window.setPosition(inside) }
    }
}

/// A window reached through the Accessibility API.
struct AXWindow: FullScreenWindow {
    let element: AXUIElement
    let app: NSRunningApplication

    /// `timeout` limits how long to wait for an application that does not respond. It does not apply to
    /// what is done with the window later.
    static func focused(in app: NSRunningApplication?, timeout: Float? = nil) throws -> AXWindow {
        guard let app else { throw MoveError.noFocusedWindow }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        if let timeout { AXUIElementSetMessagingTimeout(appElement, timeout) }
        var value: CFTypeRef?
        let result = WindowTrace.note("read AXFocusedWindow", app: app, AXUIElementCopyAttributeValue(
            appElement, kAXFocusedWindowAttribute as CFString, &value))
        switch result {
        case .success: break
        case .apiDisabled: throw MoveError.accessibilityNotGranted
        case .cannotComplete: throw MoveError.cannotMove("its application is not responding")
        default: throw MoveError.noFocusedWindow
        }
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            throw MoveError.noFocusedWindow
        }
        let window = AXWindow(element: value as! AXUIElement, app: app)
        // Finder can report the desktop itself as its focused window.
        guard window.attribute(kAXRoleAttribute) as? String == kAXWindowRole else {
            throw MoveError.noFocusedWindow
        }
        return window
    }

    // No public constant exists for this attribute.
    private static let fullScreenAttribute = "AXFullScreen"

    var isFullScreen: Bool { fullScreenState ?? false }
    var fullScreenState: Bool? { attribute(Self.fullScreenAttribute) as? Bool }
    var isFullScreenSettable: Bool { isSettable(Self.fullScreenAttribute) }
    func close() throws {
        guard let button = attribute(kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID(),
              AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success else {
            throw MoveError.cannotMove("it has no close button")
        }
    }

    var isPositionSettable: Bool { isSettable(kAXPositionAttribute) }
    var isSizeSettable: Bool { isSettable(kAXSizeAttribute) }

    func frame() throws -> CGRect {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = axValue(kAXPositionAttribute),
              let extent = axValue(kAXSizeAttribute),
              AXValueGetValue(position, .cgPoint, &origin),
              AXValueGetValue(extent, .cgSize, &size) else {
            throw MoveError.cannotMove("its position could not be read")
        }
        return CGRect(origin: origin, size: size)
    }

    func setPosition(_ position: CGPoint) throws {
        var position = position
        try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &position))
    }

    func setSize(_ size: CGSize) throws {
        var size = size
        try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size))
    }

    func setFullScreen(_ fullScreen: Bool) throws {
        try set(Self.fullScreenAttribute, fullScreen as CFBoolean)
    }

    func setMinimised(_ minimised: Bool) throws {
        try set(kAXMinimizedAttribute, minimised as CFBoolean)
    }

    func bringForward() {
        // Choose the window first: activating the application then shows the Space it is on.
        // Each step is best effort, as applications differ in which of them they support.
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        note("perform AXRaise", AXUIElementPerformAction(element, kAXRaiseAction as CFString))
        note("set AXMain", AXUIElementSetAttributeValue(
            element, kAXMainAttribute as CFString, kCFBooleanTrue))
        note("set AXFocusedWindow", AXUIElementSetAttributeValue(
            appElement, kAXFocusedWindowAttribute as CFString, element))
        let isActivated = app.activate()
        WindowTrace.current?.note(
            "activate application", app: app.localizedName,
            result: isActivated ? "accepted" : "declined", isFailure: !isActivated)
        // Since macOS 14 a background app's request to activate another can be declined; this is
        // the Accessibility equivalent.
        note("set AXFrontmost", AXUIElementSetAttributeValue(
            appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue))
    }

    @discardableResult
    private func note(_ call: String, _ result: AXError) -> AXError {
        WindowTrace.note(call, app: app, result)
    }

    var details: WindowDetails {
        WindowDetails(
            title: attribute(kAXTitleAttribute) as? String,
            role: attribute(kAXRoleAttribute) as? String,
            subrole: attribute(kAXSubroleAttribute) as? String)
    }

    func raise() throws {
        guard note("perform AXRaise", AXUIElementPerformAction(
            element, kAXRaiseAction as CFString)) == .success else {
            throw MoveError.cannotMove("its application refused the change")
        }
        bringForward()
    }

    func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard note("read \(name)", AXUIElementCopyAttributeValue(
            element, name as CFString, &value)) == .success else {
            return nil
        }
        return value
    }

    private func axValue(_ name: String) -> AXValue? {
        guard let value = attribute(name), CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        return (value as! AXValue)
    }

    private func isSettable(_ name: String) -> Bool {
        var settable = DarwinBoolean(false)
        return note("may set \(name)", AXUIElementIsAttributeSettable(
            element, name as CFString, &settable)) == .success
            && settable.boolValue
    }

    private func set(_ name: String, _ value: CFTypeRef?) throws {
        guard let value,
              note("set \(name)", AXUIElementSetAttributeValue(
                element, name as CFString, value)) == .success else {
            throw MoveError.cannotMove("its application refused the change")
        }
    }
}
