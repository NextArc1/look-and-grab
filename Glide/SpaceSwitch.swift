import CoreGraphics
import Foundation

/// Which of the Spaces beside the one being shown.
public enum SpaceSide: String, CaseIterable, Sendable {
    case left, right

    /// As with three fingers on a trackpad: what is shown leaves the way the hand goes, and the Space on the
    /// other side comes in.
    init(for swipe: SwipeDirection) { self = swipe == .previous ? .right : .left }
}

/// How an attempt to show another Space ended.
public enum SpaceOutcome: String, CaseIterable, Sendable {
    /// The keys were posted. Whether macOS then changed the Space is not known: at the last one it does not.
    case posted
    case shortcutsDisabled
    /// The shortcut is set to something other than keys, such as a mouse button.
    case shortcutUnusable
    case pointerUnknown
    case pointerNotMoved
    case keysNotPosted
}

/// The keys of a Mission Control shortcut.
struct SpaceShortcut: Equatable {
    enum Setting: Equatable {
        case on(SpaceShortcut)
        case off
        case unusable
    }

    let keyCode: UInt16
    /// As in `CGEventFlags`.
    let modifiers: UInt64

    /// Control and the arrow key. Arrow keys count as pressed together with Fn.
    static func standard(_ side: SpaceSide) -> SpaceShortcut {
        SpaceShortcut(
            keyCode: side == .left ? 123 : 124,
            modifiers: CGEventFlags([.maskControl, .maskSecondaryFn]).rawValue)
    }

    /// The numbers macOS gives "Move left a space" and "Move right a space".
    static func number(_ side: SpaceSide) -> Int { side == .left ? 79 : 81 }

    /// `saved` is `AppleSymbolicHotKeys` from the preferences com.apple.symbolichotkeys. macOS saves only what was
    /// changed, and often without the keys if those are the usual ones.
    static func setting(_ side: SpaceSide, in saved: Any?) -> Setting {
        // Some tools write numbers as text.
        func integer(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init) }
        guard let entry = (saved as? [String: Any])?[String(number(side))] as? [String: Any] else {
            return .on(standard(side))
        }
        if integer(entry["enabled"]) == 0 { return .off }
        guard let value = entry["value"] as? [String: Any] else { return .on(standard(side)) }
        // A character, a key code (65535 for none) and the modifiers.
        guard value["type"] as? String == "standard", let parameters = value["parameters"] as? [Any],
              parameters.count == 3, let key = integer(parameters[1]), (0..<256).contains(key),
              let modifiers = integer(parameters[2]), modifiers >= 0 else { return .unusable }
        return .on(SpaceShortcut(keyCode: UInt16(key), modifiers: UInt64(modifiers)))
    }
}

/// The pointer, the keys and the shortcut settings, separated out so they can be faked in tests.
protocol SpaceSystem {
    /// In the same coordinates as displays. Nil if it cannot be found out.
    var pointer: CGPoint? { get }
    /// Returns whether macOS accepted it.
    func movePointer(to point: CGPoint) -> Bool
    func setting(_ side: SpaceSide) -> SpaceShortcut.Setting
    /// Returns whether the key events could be made. macOS does not say what became of them.
    func post(_ shortcut: SpaceShortcut) -> Bool
    func wait(_ seconds: TimeInterval)
}

/// One attempt to show the Space beside the one a display is showing.
///
/// There is no public API for this, so it presses the Mission Control shortcut. macOS applies that to the display
/// with the pointer.
struct SpaceSwitch {
    /// For a test recording.
    struct Report: Equatable {
        let side: SpaceSide
        var pointerMoved = false
        /// Nil if it was not moved.
        var pointerReturned: Bool?
        var outcome = SpaceOutcome.posted
    }

    /// Lets macOS notice the pointer before the keys come.
    static let arrivalTime: TimeInterval = 0.05
    /// macOS looks where the pointer is only when it handles the keys, so it cannot go back at once.
    static let triggerTime: TimeInterval = 0.25

    let side: SpaceSide
    let display: Display
    let system: SpaceSystem

    /// Blocks for a moment if the pointer has to be moved.
    func run() -> Report {
        var report = Report(side: side)
        report.outcome = attempt(&report)
        WindowTrace.current?.note { $0.space = report }
        return report
    }

    private func attempt(_ report: inout Report) -> SpaceOutcome {
        let shortcut: SpaceShortcut
        switch system.setting(side) {
        case .off: return .shortcutsDisabled
        case .unusable: return .shortcutUnusable
        case .on(let keys): shortcut = keys
        }
        guard let start = system.pointer else { return .pointerUnknown }
        if display.frame.contains(start) { return post(shortcut) }

        // Away from the edges, where the menu bar and the Dock would come out.
        guard move(to: display.frame.centre) else { return .pointerNotMoved }
        report.pointerMoved = true
        system.wait(Self.arrivalTime)
        // The keys must never reach another display.
        let hasArrived = system.pointer.map(display.frame.contains) ?? false
        let outcome = hasArrived ? post(shortcut) : .pointerNotMoved
        if outcome == .posted { system.wait(Self.triggerTime) }
        report.pointerReturned = move(to: start)
        return outcome
    }

    private func move(to point: CGPoint) -> Bool {
        note("move pointer to (\(Int(point.x)), \(Int(point.y)))", system.movePointer(to: point))
    }

    private func post(_ shortcut: SpaceShortcut) -> SpaceOutcome {
        let name = "press key \(shortcut.keyCode) with modifiers 0x\(String(shortcut.modifiers, radix: 16))"
        return note(name, system.post(shortcut)) ? .posted : .keysNotPosted
    }

    private func note(_ name: String, _ worked: Bool) -> Bool {
        WindowTrace.current?.note(name, app: nil, result: worked ? "accepted" : "failed", isFailure: !worked)
        return worked
    }
}

/// The real ones. Posting keys needs the Accessibility permission that finding windows needs too.
struct SystemSpaces: SpaceSystem {
    var pointer: CGPoint? { CGEvent(source: nil)?.location }

    func movePointer(to point: CGPoint) -> Bool {
        guard CGWarpMouseCursorPosition(point) == .success else { return false }
        // Otherwise the mouse is ignored for a quarter of a second after a jump.
        CGAssociateMouseAndMouseCursorPosition(1)
        return true
    }

    func setting(_ side: SpaceSide) -> SpaceShortcut.Setting {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        return SpaceShortcut.setting(
            side, in: CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain))
    }

    func post(_ shortcut: SpaceShortcut) -> Bool {
        let events = Self.events(for: shortcut)
        events.forEach { $0.post(tap: .cghidEventTap) }
        return !events.isEmpty
    }

    /// Pressing and letting go. Empty if macOS does not make them.
    static func events(for shortcut: SpaceShortcut) -> [CGEvent] {
        let source = CGEventSource(stateID: .hidSystemState)
        let events = [true, false].compactMap {
            CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: $0)
        }
        guard events.count == 2 else { return [] }
        var flags = CGEventFlags(rawValue: shortcut.modifiers)
        // As a real arrow key has it.
        if (123...126).contains(shortcut.keyCode) { flags.insert(.maskNumericPad) }
        // Set outright, so that a modifier the user happens to hold does not make it another shortcut.
        events.forEach { $0.flags = flags }
        return events
    }

    func wait(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}

/// A made-up pointer and keyboard for replays and tests. It notes what is done and changes nothing.
final class SimulatedSpaces: SpaceSystem {
    enum Action: Equatable {
        case movePointer(CGPoint)
        case post(SpaceShortcut)
    }

    private(set) var actions: [Action] = []
    var pointer: CGPoint?
    var settings: [SpaceSide: SpaceShortcut.Setting] = [:]
    var letsPointerMove = true, makesKeys = true

    init(pointer: CGPoint?) { self.pointer = pointer }

    func movePointer(to point: CGPoint) -> Bool {
        guard letsPointerMove else { return false }
        actions.append(.movePointer(point))
        pointer = point
        return true
    }
    func setting(_ side: SpaceSide) -> SpaceShortcut.Setting { settings[side] ?? .on(.standard(side)) }
    func post(_ shortcut: SpaceShortcut) -> Bool {
        guard makesKeys else { return false }
        actions.append(.post(shortcut))
        return true
    }
    func wait(_ seconds: TimeInterval) {}
}
