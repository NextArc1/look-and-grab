import Foundation

public enum SnapToClose: String, CaseIterable, Sendable {
    case twice, once, off

    public var title: String {
        switch self {
        case .twice: return "Snap Twice"
        case .once: return "Snap Once"
        case .off: return "Off"
        }
    }
}

/// Every number that decides what is a snap of the fingers. Distances are in hand sizes.
public enum FingerSnapThresholds {
    /// The middle finger presses on the thumb: their tips are at most this far apart...
    public static let contact = 0.32
    /// ...and the index finger is further from the thumb than the middle one by this much, unlike in a pinch.
    public static let indexClearance = 0.12
    public static let contactTime: TimeInterval = 0.08
    /// From the end of the contact until the middle finger has struck the palm.
    public static let strikeTime: TimeInterval = 0.3
    /// How far the middle fingertip ends up from the thumb...
    public static let release = 0.45
    /// ...and how much closer to the wrist it gets. Opening the hand takes it further away instead.
    public static let strike = 0.25
    /// Swipes and spreads so soon after a snap are the hand coming out of it.
    public static let quietTime: TimeInterval = 0.7
    /// The second of two snaps comes within this time.
    public static let pairTime: TimeInterval = 2.5
}

/// Finds a snap: the middle finger presses on the thumb, slips off it and strikes the palm.
struct FingerSnapDetector {
    private var contact: (start: TimeInterval, latest: TimeInterval, reach: Double)?
    private var lastSnap = -TimeInterval.infinity

    /// The fingers are together as before a snap.
    var isReady: Bool { contact != nil }
    func isQuiet(at time: TimeInterval) -> Bool { time - lastSnap <= FingerSnapThresholds.quietTime }

    mutating func process(_ hand: Hand?, at time: TimeInterval, aspectRatio: Double) -> Bool {
        typealias Limits = FingerSnapThresholds
        if let contact, time - contact.latest > Limits.strikeTime { self.contact = nil }
        guard let hand, let middle = hand.middleTip,
              let size = PinchClassifier(hand: hand, aspectRatio: aspectRatio).handSize else { return false }
        func distance(_ a: HandPoint, _ b: HandPoint) -> Double? {
            let least = GestureThresholds.minimumConfidence
            guard a.confidence >= least, b.confidence >= least else { return nil }
            return hypot((a.x - b.x) * aspectRatio, a.y - b.y) / size
        }
        guard let gap = distance(hand.thumbTip, middle), let reach = distance(hand.wrist, middle) else { return false }
        if gap <= Limits.contact {
            guard let index = distance(hand.thumbTip, hand.indexTip), index >= gap + Limits.indexClearance else {
                contact = nil
                return false
            }
            contact = (contact?.start ?? time, time, max(reach, contact?.reach ?? 0))
            return false
        }
        guard let contact, gap >= Limits.release, contact.reach - reach >= Limits.strike,
              contact.latest - contact.start >= Limits.contactTime - 1e-6 else { return false }
        self.contact = nil
        lastSnap = time
        return true
    }
}

/// A window is to be closed, as with its red button.
public struct CloseRequest {
    let window: GrabbedWindow

    public var title: String { "Close \(window.appName)" }

    /// May be called on any thread. The application still asks about unsaved changes. Returns what to tell the user.
    public func perform() -> String {
        do {
            try window.window.close()
            return "Asked \(window.appName) to close its window"
        } catch {
            return "\(window.appName) has no close button to press"
        }
    }
}
