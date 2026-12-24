import AppKit
import ApplicationServices

/// Why a window on a display is not one that a swipe goes through.
enum WindowExclusion: Equatable {
    /// The menu bar, the Dock, the desktop and overlays are not on layer 0.
    case layer(Int)
    case ownWindow
    /// The Dock or the Stage Manager strip.
    case partOfMacOS
    case centreElsewhere
    /// No window of its application could be matched to it.
    case noApplicationWindow
    case minimised
    case notStandard
    case fullScreen
    /// macOS lists it, but not as being on screen.
    case offScreen
    case invisible
    /// The search ended before this one, or never began.
    case notExamined(String)

    /// For looking through captures.
    var name: String {
        switch self {
        case .layer: return "layer"
        case .ownWindow: return "ownWindow"
        case .partOfMacOS: return "partOfMacOS"
        case .centreElsewhere: return "centreElsewhere"
        case .noApplicationWindow: return "noApplicationWindow"
        case .minimised: return "minimised"
        case .notStandard: return "notStandard"
        case .fullScreen: return "fullScreen"
        case .offScreen: return "offScreen"
        case .invisible: return "invisible"
        case .notExamined: return "notExamined"
        }
    }

    var reason: String {
        switch self {
        case .layer(let layer): return "it is on layer \(layer), and ordinary windows are on layer 0"
        case .ownWindow: return "it belongs to Fling"
        case .partOfMacOS: return "it is a part of the Dock or of Stage Manager"
        case .centreElsewhere: return "its centre is not on this display"
        case .noApplicationWindow: return "no window of its application could be matched to it"
        case .minimised: return "it is minimised"
        case .notStandard: return "its application does not call it a standard window"
        case .fullScreen: return "it is in full screen, and then a swipe is for the Space beside it"
        case .offScreen:
            return "macOS does not list it as on screen: it is hidden, minimised, set aside or on another desktop"
        case .invisible: return "it is completely transparent"
        case .notExamined(let reason): return reason
        }
    }
}

/// A window from the system's list that was looked up, and what came of it.
struct ExaminedWindow {
    let listed: ListedWindow
    let found: ApplicationWindow?
    /// Nil for an ordinary window.
    let exclusion: WindowExclusion?
    /// Set aside in the Stage Manager strip.
    var isOffStage = false
    /// Where it comes when a swipe goes through the windows, if not simply by its number.
    var remembered: WindowOrder.Place?

    var place: WindowOrder.Place { remembered ?? WindowOrder.Place(number: listed.id) }
    /// An ordinary window that is not in the strip.
    var isOnStage: Bool { exclusion == nil && !isOffStage }
}

/// A window as macOS reports it, including those the app has no use for.
struct ReportedWindow: Equatable {
    let id: UInt32
    let processID: pid_t
    let owner: String?
    /// Only given to apps with Screen Recording permission, which Fling does not ask for.
    var title: String?
    let frame: CGRect
    var layer = 0
    var alpha = 1.0
    var isOnScreen = true
}

extension ReportedWindow {
    /// From an entry of `CGWindowListCopyWindowInfo`.
    init?(_ entry: [String: Any]) {
        func number(_ key: CFString) -> NSNumber? { entry[key as String] as? NSNumber }
        guard let id = number(kCGWindowNumber)?.uint32Value,
              let processID = number(kCGWindowOwnerPID)?.int32Value,
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        self.init(
            id: id, processID: processID, owner: entry[kCGWindowOwnerName as String] as? String,
            title: entry[kCGWindowName as String] as? String, frame: frame,
            layer: number(kCGWindowLayer)?.intValue ?? 0,
            alpha: number(kCGWindowAlpha)?.doubleValue ?? 1,
            isOnScreen: number(kCGWindowIsOnscreen)?.boolValue ?? false)
    }
}

/// Notes the calls made to other applications during one piece of work, for a test recording. Without a
/// trace, which is always so unless a test is being recorded, nothing is noted.
final class WindowTrace: @unchecked Sendable {
    struct Call {
        let time: TimeInterval
        let name: String
        let app: String?
        let result: String
        /// The number behind `result`, if the call has one.
        let code: Int32?
        let isFailure: Bool
    }

    struct Contents {
        var calls: [Call] = []
        /// The system's list as the work got it. Nil if it did not ask.
        var reported: [ReportedWindow]?
        var examined: [ExaminedWindow] = []
        /// By window number: what the application said instead.
        var mismatches: [UInt32: String] = [:]
        var chosen: (id: UInt32?, app: String)?
        /// What a swipe on a display showing a full-screen app did.
        var space: SpaceSwitch.Report?
        /// Whether a spread asked its window to enter or to leave full screen. Nil if it asked for nothing.
        var fullScreenRequest: Bool?
    }

    /// The one that follows the work on this thread.
    @TaskLocal static var current: WindowTrace?

    private let now: () -> TimeInterval
    private let lock = NSLock()
    private var noted = Contents()

    init(now: @escaping () -> TimeInterval) { self.now = now }

    var time: TimeInterval { now() }

    /// May be read while the work is still going on.
    var contents: Contents { lock.withLock { noted } }

    func follow<Output>(_ work: () throws -> Output) rethrows -> Output {
        try Self.$current.withValue(self, operation: work)
    }

    func note(_ change: (inout Contents) -> Void) { lock.withLock { change(&noted) } }

    func note(_ name: String, app: String?, result: String, code: Int32? = nil, isFailure: Bool) {
        let call = Call(
            time: now(), name: name, app: app, result: result, code: code, isFailure: isFailure)
        note { $0.calls.append(call) }
    }

    /// Passes `result` on.
    @discardableResult
    static func note(_ name: String, app: NSRunningApplication?, _ result: AXError) -> AXError {
        current?.note(name, app: app?.localizedName, result)
        return result
    }

    func note(_ name: String, app: String?, _ result: AXError) {
        note(
            name, app: app, result: result.name, code: result.rawValue, isFailure: result != .success)
    }
}

extension AXError {
    var name: String {
        switch self {
        case .success: return "success"
        case .failure: return "failure"
        case .illegalArgument: return "illegalArgument"
        case .invalidUIElement: return "invalidUIElement"
        case .invalidUIElementObserver: return "invalidUIElementObserver"
        case .cannotComplete: return "cannotComplete"
        case .attributeUnsupported: return "attributeUnsupported"
        case .actionUnsupported: return "actionUnsupported"
        case .notificationUnsupported: return "notificationUnsupported"
        case .notImplemented: return "notImplemented"
        case .notificationAlreadyRegistered: return "notificationAlreadyRegistered"
        case .notificationNotRegistered: return "notificationNotRegistered"
        case .apiDisabled: return "apiDisabled"
        case .noValue: return "noValue"
        case .parameterizedAttributeUnsupported: return "parameterizedAttributeUnsupported"
        case .notEnoughPrecision: return "notEnoughPrecision"
        @unknown default: return "error"
        }
    }
}
