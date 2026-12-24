import AppKit
import ApplicationServices

/// A window as the window server lists it.
struct ListedWindow: Equatable {
    let id: UInt32
    let processID: pid_t
    let frame: CGRect
    /// 0 for ordinary windows. The menu bar, Dock, desktop and overlays are on other layers.
    var layer = 0
    /// The name of its process.
    var owner: String?
}

/// What the application says about one of its windows.
struct ApplicationWindow {
    let appName: String
    /// A standard window, as opposed to a palette, tooltip or toolbar.
    var isStandard = true
    var isMinimised = false
    let window: FullScreenWindow
    /// Where the application says it is, if that was asked. For a window in the Stage Manager strip, that is
    /// its place on stage.
    var frame: CGRect?
    /// The same each time the same window is found.
    var identity: AnyHashable?
}

/// Where windows are looked up, separated out so they can be faked in tests.
protocol WindowListing {
    /// The windows on screen, from front to back.
    func windows() throws -> [ListedWindow]
    /// Nil if no application has such a window, as for parts of macOS itself.
    func applicationWindow(for window: ListedWindow) -> ApplicationWindow?
    /// The same for several windows, given from front to back, never finding one window twice.
    func applicationWindows(for windows: [ListedWindow]) -> [ApplicationWindow?]
    func focusedWindow() throws -> (appName: String, window: FullScreenWindow)
    /// Every window that an application lists itself, wherever it is.
    func ownWindows(of processID: pid_t) -> [ApplicationWindow]
    /// Nil if windows always come in the order of their numbers.
    var windowOrder: WindowOrder? { get }

    // Only for test recordings:
    /// Whether windows can be looked up at all.
    var isPermitted: Bool { get }
    /// Every window macOS knows of. First those on screen, from front to back.
    func reportedWindows() -> [ReportedWindow]
}

extension WindowListing {
    func ownWindows(of processID: pid_t) -> [ApplicationWindow] { [] }
    var windowOrder: WindowOrder? { nil }
    var isPermitted: Bool { true }
    func reportedWindows() -> [ReportedWindow] { [] }

    func applicationWindows(for windows: [ListedWindow]) -> [ApplicationWindow?] {
        windows.map(applicationWindow)
    }

    func focusedWindow() throws -> (appName: String, window: FullScreenWindow) {
        throw MoveError.noFocusedWindow
    }
}

/// The window a pinch took hold of.
public struct GrabbedWindow {
    public let appName: String
    let window: FullScreenWindow
    /// The display it was grabbed on.
    let display: Display
    /// Its number in the system's list, if it was found there.
    var id: UInt32?
    /// Where it was when it was grabbed, if that is known.
    var frame: CGRect?

    /// Moves the window one display over from the one it was grabbed on, and brings it forward. May be
    /// called on any thread. Blocks for a second or two if the window is in full screen.
    public func move(_ direction: Direction, displays: [Display]) throws -> MoveOutcome {
        try move(direction, displays: displays, clock: SystemClock())
    }

    func move(
        _ direction: Direction, displays: [Display], clock: MoveClock
    ) throws -> MoveOutcome {
        try MoveSequence(window: window, clock: clock)
            .run(direction, from: display, displays: displays)
    }

    /// Moves the window to `target`, however far away that is, and brings it forward. May be called on
    /// any thread. Blocks for a second or two if the window is in full screen.
    public func move(to target: Display, displays: [Display]) throws -> MoveOutcome {
        try move(to: target, displays: displays, clock: SystemClock())
    }

    func move(to target: Display, displays: [Display], clock: MoveClock) throws -> MoveOutcome {
        try MoveSequence(window: window, clock: clock).run(to: target, displays: displays)
    }

    /// The focused window of the application in front.
    static func focused(
        in listing: WindowListing, displays: [Display]
    ) throws -> GrabbedWindow {
        let (appName, window) = try listing.focusedWindow()
        let frame = try window.frame()
        return GrabbedWindow(
            appName: appName, window: window,
            display: try WindowMover.display(showing: frame, among: displays), frame: frame)
    }

    /// Whether `listed` is on `display` and could be an ordinary window. Its application has the last word.
    static func isCandidate(
        _ listed: ListedWindow, on display: Display, ownProcessID: pid_t
    ) -> Bool {
        exclusion(
            layer: listed.layer, processID: listed.processID, frame: listed.frame, on: display,
            ownProcessID: ownProcessID) == nil
    }

    /// Why a window with these properties could not be an ordinary window on `display`.
    static func exclusion(
        layer: Int, processID: pid_t, frame: CGRect, on display: Display, ownProcessID: pid_t
    ) -> WindowExclusion? {
        if layer != 0 { return .layer(layer) }
        if processID == ownProcessID { return .ownWindow }
        return display.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) ? nil : .centreElsewhere
    }

    /// The frontmost ordinary window whose centre is on `display`.
    static func front(
        on display: Display, in listing: WindowListing,
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) throws -> GrabbedWindow {
        var front: GrabbedWindow?
        func note(
            _ listed: ListedWindow, _ found: ApplicationWindow?, _ exclusion: WindowExclusion?
        ) {
            WindowTrace.current?.note {
                $0.examined.append(ExaminedWindow(listed: listed, found: found, exclusion: exclusion))
            }
        }
        for listed in try listing.windows() {
            guard isCandidate(listed, on: display, ownProcessID: ownProcessID) else { continue }
            // Once there is a front window, only a full-screen one can still take its place. Asking
            // applications is slow, so pass over windows that are too narrow to be that.
            if front != nil, listed.frame.width < display.frame.width - 1 { continue }
            guard let found = listing.applicationWindow(for: listed), !found.isMinimised else {
                note(listed, nil, .noApplicationWindow)
                continue
            }
            let isFullScreen = found.window.isFullScreen
            guard found.isStandard || isFullScreen else {
                note(listed, found, .notStandard)
                continue
            }
            // Unlike a swipe, a grab also takes hold of a window in full screen.
            note(listed, found, nil)
            let grabbed = GrabbedWindow(
                appName: found.appName, window: found.window, display: display, id: listed.id,
                frame: listed.frame)
            if isFullScreen { return grabbed }
            if front == nil { front = grabbed }
        }
        guard let front else { throw MoveError.noWindow(on: display.name) }
        return front
    }
}

/// The real windows. Needs Accessibility permission, but not Screen Recording: that is only for
/// window titles and contents, which are not read.
struct SystemWindows: WindowListing {
    /// An application that does not respond must not hold up the camera preview for long.
    private static let timeout: Float = 0.25
    private static let order = WindowOrder()

    var windowOrder: WindowOrder? { Self.order }

    func windows() throws -> [ListedWindow] {
        guard AXIsProcessTrusted() else { throw MoveError.accessibilityNotGranted }
        let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let entries = list as? [[String: Any]] ?? []
        WindowTrace.current?.note { $0.reported = entries.compactMap(ReportedWindow.init) }
        return entries.compactMap(ListedWindow.init)
    }

    func applicationWindow(for listed: ListedWindow) -> ApplicationWindow? {
        var used: [AXUIElement] = []
        return applicationWindow(for: listed, except: &used)
    }

    func applicationWindows(for windows: [ListedWindow]) -> [ApplicationWindow?] {
        var used: [AXUIElement] = []
        return windows.map { applicationWindow(for: $0, except: &used) }
    }

    /// Passes over the windows in `used` and adds the one it finds.
    private func applicationWindow(
        for listed: ListedWindow, except used: inout [AXUIElement]
    ) -> ApplicationWindow? {
        let trace = WindowTrace.current
        func explain(_ reason: @autoclosure () -> String) {
            guard let trace else { return }
            let text = reason()
            trace.note { $0.mismatches[listed.id] = text }
        }
        guard let app = NSRunningApplication(processIdentifier: listed.processID),
              app.activationPolicy != .prohibited else {
            explain("its process is a part of macOS or a helper, not an application")
            return nil
        }
        let (result, listedElements) = Self.elements(of: app)
        guard let elements = listedElements else {
            explain("its application did not list its windows: \(result.name) (\(result.rawValue))")
            return nil
        }
        // What the application's own windows were like, for a test recording.
        var others: [String] = []

        // There is no public way from one kind of window to the other except by their frames. Of
        // several with the same frame, applications list the front one first.
        for element in elements where !used.contains(where: { CFEqual($0, element) }) {
            AXUIElementSetMessagingTimeout(element, Self.timeout)
            // Zero goes back to the usual timeout, for the move.
            defer { AXUIElementSetMessagingTimeout(element, 0) }
            let window = AXWindow(element: element, app: app)
            guard window.attribute(kAXRoleAttribute) as? String == kAXWindowRole else {
                if trace != nil { others.append("one that is not a window") }
                continue
            }
            let place = try? window.frame()
            guard let frame = place, Self.isSame(frame, listed.frame) else {
                if trace != nil { others.append(place.map(Self.describe) ?? "one of unknown position") }
                continue
            }
            let isMinimised = window.attribute(kAXMinimizedAttribute) as? Bool ?? false
            if isMinimised {
                if trace != nil { others.append("\(Self.describe(frame)) but minimised") }
                continue
            }
            used.append(element)
            return ApplicationWindow(
                appName: app.localizedName ?? "the window",
                isStandard: window.attribute(kAXSubroleAttribute) as? String
                    == kAXStandardWindowSubrole,
                isMinimised: isMinimised, window: window, frame: frame, identity: element)
        }
        explain("""
            its application lists \(elements.count) windows, none of them free and at \
            \(Self.describe(listed.frame)): \(others.isEmpty ? "all taken" : others.joined(separator: "; "))
            """)
        return nil
    }

    /// The windows an application lists, or nil if it does not answer.
    private static func elements(of app: NSRunningApplication) -> (AXError, [AXUIElement]?) {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, timeout)
        var value: CFTypeRef?
        let result = WindowTrace.note("read AXWindows", app: app, AXUIElementCopyAttributeValue(
            appElement, kAXWindowsAttribute as CFString, &value))
        return (result, result == .success ? value as? [AXUIElement] : nil)
    }

    func ownWindows(of processID: pid_t) -> [ApplicationWindow] {
        guard let app = NSRunningApplication(processIdentifier: processID),
              app.activationPolicy != .prohibited else { return [] }
        return (Self.elements(of: app).1 ?? []).compactMap { element in
            AXUIElementSetMessagingTimeout(element, Self.timeout)
            defer { AXUIElementSetMessagingTimeout(element, 0) }
            let window = AXWindow(element: element, app: app)
            guard window.attribute(kAXRoleAttribute) as? String == kAXWindowRole else { return nil }
            return ApplicationWindow(
                appName: app.localizedName ?? "the window",
                isStandard: window.attribute(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                isMinimised: window.attribute(kAXMinimizedAttribute) as? Bool ?? false,
                window: window, frame: try? window.frame(), identity: element)
        }
    }

    private static func describe(_ frame: CGRect) -> String {
        "(\(Int(frame.minX)), \(Int(frame.minY))) \(Int(frame.width)) × \(Int(frame.height))"
    }

    // MARK: For test recordings

    var isPermitted: Bool { AXIsProcessTrusted() }

    func reportedWindows() -> [ReportedWindow] {
        func list(_ options: CGWindowListOption) -> [ReportedWindow] {
            let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
            return (list as? [[String: Any]] ?? []).compactMap(ReportedWindow.init)
        }
        // Only the first list is known to be in order.
        let shown = list(.optionOnScreenOnly)
        let known = Set(shown.map(\.id))
        return shown + list(.optionAll).filter { !known.contains($0.id) }
    }

    func focusedWindow() throws -> (appName: String, window: FullScreenWindow) {
        guard AXIsProcessTrusted() else { throw MoveError.accessibilityNotGranted }
        let app = WindowMover.frontmostOtherApp()
        return (
            app?.localizedName ?? "the window",
            try AXWindow.focused(in: app, timeout: Self.timeout))
    }

    static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}

extension ListedWindow {
    /// From an entry of `CGWindowListCopyWindowInfo`. Nil if it is incomplete or invisible.
    init?(_ entry: [String: Any]) {
        func number(_ key: CFString) -> NSNumber? { entry[key as String] as? NSNumber }
        guard let id = number(kCGWindowNumber)?.uint32Value,
              let processID = number(kCGWindowOwnerPID)?.int32Value,
              let layer = number(kCGWindowLayer)?.intValue,
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              number(kCGWindowAlpha)?.doubleValue ?? 1 > 0 else { return nil }
        self.init(
            id: id, processID: processID, frame: frame, layer: layer,
            owner: entry[kCGWindowOwnerName as String] as? String)
    }
}
