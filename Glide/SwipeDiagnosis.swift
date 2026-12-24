import Foundation

/// The movement that made a swipe.
public enum SwipeKind: Equatable, Sendable {
    /// All of the hand travelled sideways.
    case wholeHand
    /// The fingertips swept sideways while the palm stayed roughly in place.
    case flick
}

/// Whether a hand counts as open, and if not, the main reason.
public enum HandOpenness: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case thumbTooClose
        case fingersCurled
        /// Too little of the hand can be seen.
        case unclear
    }

    case open
    case notOpen(Reason)
}

/// Why a movement that looked like an attempt at a swipe was not counted.
public enum SwipeProblem: CaseIterable, Equatable, Sendable {
    case handNotOpen
    case tooSlow
    case tooShort
    case mostlyVertical
    case switchedOff
    case rearming
    case lostInMiddle
    case thumbTouch
    case pinchActive
    case closing
}

