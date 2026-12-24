import Foundation

public enum EdgeSnapping: String, CaseIterable, Sendable {
    case on, off
    public var title: String { rawValue.capitalized }
}

/// A part of a display that a window can be made to fill.
public enum SnapZone: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, topLeft, topRight, bottomLeft, bottomRight, whole

    public var title: String {
        switch self {
        case .leftHalf: return "left half"
        case .rightHalf: return "right half"
        case .topLeft: return "top left quarter"
        case .topRight: return "top right quarter"
        case .bottomLeft: return "bottom left quarter"
        case .bottomRight: return "bottom right quarter"
        case .whole: return "whole screen"
        }
    }

    /// Whole points, and halves that meet without a gap.
    public func frame(in area: CGRect) -> CGRect {
        let middleX = (area.minX + area.width / 2).rounded(), middleY = (area.minY + area.height / 2).rounded()
        let isLeft = [.leftHalf, .topLeft, .bottomLeft].contains(self)
        let isRight = [.rightHalf, .topRight, .bottomRight].contains(self)
        let isTop = [.topLeft, .topRight].contains(self), isBottom = [.bottomLeft, .bottomRight].contains(self)
        let minX = isRight ? middleX : area.minX, maxX = isLeft ? middleX : area.maxX
        let minY = isBottom ? middleY : area.minY, maxY = isTop ? middleY : area.maxY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The zone for a point held near an edge or in a corner of `frame`. `edge` and `corner` are shares of its width
    /// and height. Nil in the middle, and along the bottom edge between the corners.
    static func at(_ point: CGPoint, in frame: CGRect, edge: Double, corner: Double) -> SnapZone? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        // The hand can point past the arrangement, or into a gap in it.
        let x = min(max((point.x - frame.minX) / frame.width, 0), 1)
        let y = min(max((point.y - frame.minY) / frame.height, 0), 1)
        if x <= edge { return y <= corner ? .topLeft : y >= 1 - corner ? .bottomLeft : .leftHalf }
        if x >= 1 - edge { return y <= corner ? .topRight : y >= 1 - corner ? .bottomRight : .rightHalf }
        return y <= edge ? .whole : nil
    }
}

/// Every number that decides where a carried window snaps.
public enum SnapThresholds {
    /// How close to an edge the hand has to point, as a share of the display's width or height.
    public static let edge = 0.15
    /// The same to stay in a zone, so that it does not flutter.
    public static let edgeToStay = 0.2
    /// How far from the top or bottom a corner reaches along the side.
    public static let corner = 0.25
    /// How long the hand points there before letting go snaps the window.
    public static let holdTime: TimeInterval = 0.25
    /// Opening the fingers moves the hand a little. Leaving the zone so shortly before does not count.
    public static let releaseTime: TimeInterval = 0.12
    /// How far the hand has to have moved since the grab, as a share of the display's width, so that a pinch that
    /// begins near an edge and ends there does nothing.
    public static let travel = 0.15
}

/// Follows a carry and says where letting go would snap the window.
struct SnapTracker {
    private var start: CGPoint?
    private var hasTravelled = false
    private var candidate: (zone: SnapZone, display: DisplayID, since: TimeInterval)?
    private(set) var active: (zone: SnapZone, display: Display, latest: TimeInterval)?

    mutating func follow(_ point: CGPoint, on display: Display?, at time: TimeInterval) {
        let start = self.start ?? point
        self.start = start
        guard let display else { return leave(at: time) }
        if hypot(point.x - start.x, point.y - start.y) >= SnapThresholds.travel * display.frame.width {
            hasTravelled = true
        }
        let isStaying = candidate?.display == display.id
        let zone = SnapZone.at(point, in: display.frame, edge: SnapThresholds.edge, corner: SnapThresholds.corner)
            ?? (isStaying ? SnapZone.at(
                point, in: display.frame, edge: SnapThresholds.edgeToStay, corner: SnapThresholds.corner) : nil)
        guard hasTravelled, let zone else { return leave(at: time) }
        if candidate?.zone != zone || !isStaying { candidate = (zone, display.id, time) }
        if let candidate, time - candidate.since >= SnapThresholds.holdTime - 1e-6 {
            active = (zone, display, time)
        } else {
            forgetOld(at: time)
        }
    }

    private mutating func leave(at time: TimeInterval) {
        candidate = nil
        forgetOld(at: time)
    }

    private mutating func forgetOld(at time: TimeInterval) {
        if let active, time - active.latest > SnapThresholds.releaseTime { self.active = nil }
    }
}

/// Every number that decides how two hands resize a window.
public enum ResizeThresholds {
    /// How much further apart the hands have to go, as a share of the image, to add a whole display's width...
    public static let acrossForDisplay = 0.4
    /// ...or height.
    public static let downForDisplay = 0.5
    /// Changes smaller than this share of the image do nothing.
    public static let slack = 0.02
    /// The smallest window to ask for, in points. Applications can insist on more.
    public static let smallest = CGSize(width: 320, height: 200)
    /// Opening the fingers moves the hands a little, so the size from this long before counts.
    public static let releaseTime: TimeInterval = 0.1
    /// How much of the way to the latest size each image goes.
    public static let smoothing = 0.4
}

/// Turns the distance between two pinching hands into the frame of a window, which keeps its centre.
struct TwoHandResize {
    let window: GrabbedWindow
    let display: Display
    private let original: CGRect
    private let start: (x: Double, y: Double)
    private var size: CGSize
    private var history: [(time: TimeInterval, frame: CGRect)]

    /// Nil if the size of the window is not known.
    init?(window: GrabbedWindow, hands: (HandPosition, HandPosition), at time: TimeInterval) {
        guard let frame = window.frame else { return nil }
        self.window = window
        display = window.display
        original = frame
        start = Self.apart(hands)
        size = frame.size
        history = [(time, frame)]
    }

    private static func apart(_ hands: (HandPosition, HandPosition)) -> (x: Double, y: Double) {
        (abs(hands.0.x - hands.1.x), abs(hands.0.y - hands.1.y))
    }

    mutating func follow(_ hands: (HandPosition, HandPosition), at time: TimeInterval) {
        func beyondSlack(_ change: Double) -> Double {
            change.sign == .minus
                ? min(change + ResizeThresholds.slack, 0) : max(change - ResizeThresholds.slack, 0)
        }
        let now = Self.apart(hands), area = display.visibleFrame
        func length(_ original: Double, _ change: Double, _ share: Double, _ whole: Double, _ least: Double) -> Double {
            // A window that is smaller than the least to begin with is not made larger for it.
            min(max(original + beyondSlack(change) / share * whole, min(least, original)), max(whole, 1))
        }
        let wanted = CGSize(
            width: length(
                original.width, now.x - start.x, ResizeThresholds.acrossForDisplay, area.width,
                ResizeThresholds.smallest.width),
            height: length(
                original.height, now.y - start.y, ResizeThresholds.downForDisplay, area.height,
                ResizeThresholds.smallest.height))
        size.width += (wanted.width - size.width) * ResizeThresholds.smoothing
        size.height += (wanted.height - size.height) * ResizeThresholds.smoothing
        history.append((time, frame(size)))
        while history.count > 1, history[1].time <= time - ResizeThresholds.releaseTime { history.removeFirst() }
    }

    /// Around the centre of the window, but inside the display.
    private func frame(_ size: CGSize) -> CGRect {
        let area = display.visibleFrame
        let width = size.width.rounded(), height = size.height.rounded()
        return CGRect(
            x: max(area.minX, min((original.midX - width / 2).rounded(), area.maxX - width)),
            y: max(area.minY, min((original.midY - height / 2).rounded(), area.maxY - height)),
            width: width, height: height)
    }

    var latest: CGRect { history.last!.frame }
    /// What letting go makes of the window. Nil if that is nothing.
    var result: CGRect? {
        let frame = history[0].frame
        return abs(frame.width - original.width) < 4 && abs(frame.height - original.height) < 4 ? nil : frame
    }
}

/// A window is to be given a new size and place.
public struct WindowPlacement {
    public enum Kind: Equatable, Sendable {
        case snap(SnapZone)
        case resize
    }

    public let kind: Kind
    public let window: GrabbedWindow
    public let display: Display
    public let frame: CGRect

    /// Such as "Snap Safari to the left half of DELL".
    public var title: String {
        switch kind {
        case .snap(let zone): return "Snap \(window.appName) to the \(zone.title) of \(display.name)"
        case .resize: return "Resize \(window.appName) on \(display.name)"
        }
    }

    /// May be called on any thread. Returns what it did, for the menu.
    public func perform() throws -> String { try perform(clock: SystemClock()) }

    func perform(clock: MoveClock) throws -> String {
        let target = window.window
        if target.isFullScreen {
            guard case .snap = kind else {
                throw MoveError.cannotMove("it is in full screen, which has no size to change")
            }
            guard target.isFullScreenSettable else { throw MoveError.fullScreenNotSettable }
            guard MoveSequence(window: target, clock: clock).leaveFullScreen() else {
                throw MoveError.fullScreenExitTimedOut
            }
            clock.wait(MoveSequence.settleTime)
        }
        guard target.isPositionSettable else { throw MoveError.cannotMove("its application does not allow it") }
        guard target.isSizeSettable else { throw MoveError.cannotMove("its application does not let it be resized") }

        // As in `WindowMover.place`: macOS can limit the size while the window is still somewhere else.
        try? target.setSize(frame.size)
        try target.setPosition(frame.origin)
        try target.setSize(frame.size)

        // An application can insist on a larger window. Keep that against the edge it was meant for.
        let arrived = try target.frame()
        if arrived.size != frame.size {
            let area = display.visibleFrame
            var x = frame.minX, y = frame.minY
            switch kind {
            case .resize:
                x = frame.midX - arrived.width / 2
                y = frame.midY - arrived.height / 2
            case .snap(let zone):
                if [.rightHalf, .topRight, .bottomRight].contains(zone) { x = frame.maxX - arrived.width }
                if [.bottomLeft, .bottomRight].contains(zone) { y = frame.maxY - arrived.height }
            }
            // If it is too big for the display, its top-left corner shows.
            let place = CGPoint(
                x: max(area.minX, min(x.rounded(), area.maxX - arrived.width)),
                y: max(area.minY, min(y.rounded(), area.maxY - arrived.height)))
            if place != arrived.origin { try target.setPosition(place) }
        }
        target.bringForward()
        switch kind {
        case .snap(let zone): return "Snapped \(window.appName) to the \(zone.title) of \(display.name)"
        case .resize:
            return "Resized \(window.appName) to \(Int(arrived.width)) × \(Int(arrived.height))"
        }
    }
}
