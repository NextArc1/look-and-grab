import CoreGraphics

// Every rectangle in GlideCore uses the Accessibility / Quartz global coordinate space:
// the origin is the top-left corner of the main display and y grows DOWNWARD. Displays above or
// to the left of the main display therefore have negative coordinates.
// NSScreen's bottom-left rectangles are converted once, on the way in, by `flipVertically`.

public typealias DisplayID = UInt32

public enum Direction: String, CaseIterable, Sendable {
    case left, right, up, down
}

public struct DisplayFrame: Equatable, Sendable {
    public let id: DisplayID
    public let frame: CGRect

    public init(id: DisplayID, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// Returns the display neighbouring `sourceID` in `direction`, or nil if there is none.
///
/// A display qualifies when it lies entirely beyond the source's edge in that direction and
/// overlaps the source along the perpendicular axis; a purely diagonal display does not qualify.
/// Among those, the greatest perpendicular overlap wins, then the shortest distance.
public func neighbour(
    of sourceID: DisplayID,
    in direction: Direction,
    among displays: [DisplayFrame]
) -> DisplayID? {
    guard let source = displays.first(where: { $0.id == sourceID })?.frame else { return nil }

    var best: (id: DisplayID, overlap: CGFloat, distance: CGFloat)?
    for display in displays where display.id != sourceID {
        let frame = display.frame
        let distance: CGFloat
        switch direction {
        case .left: distance = source.minX - frame.maxX
        case .right: distance = frame.minX - source.maxX
        case .up: distance = source.minY - frame.maxY
        case .down: distance = frame.minY - source.maxY
        }

        let overlap: CGFloat
        switch direction {
        case .left, .right:
            overlap = min(source.maxY, frame.maxY) - max(source.minY, frame.minY)
        case .up, .down:
            overlap = min(source.maxX, frame.maxX) - max(source.minX, frame.minX)
        }

        guard distance >= 0, overlap > 0 else { continue }
        if let current = best,
           (current.overlap, -current.distance) >= (overlap, -distance) {
            continue
        }
        best = (display.id, overlap, distance)
    }
    return best?.id
}

/// Maps a window from one display's visible area to another's.
///
/// The size is kept where it fits and shrunk where it does not. Position is preserved as the
/// share of free space before the window, so a centred window stays centred and one against an
/// edge stays against it. The result always lies fully inside `target`.
public func mapWindowFrame(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
    func mapAxis(
        _ origin: CGFloat, _ length: CGFloat,
        sourceMin: CGFloat, sourceLength: CGFloat,
        targetMin: CGFloat, targetLength: CGFloat
    ) -> (origin: CGFloat, length: CGFloat) {
        let newLength = min(length, targetLength)
        let sourceSlack = sourceLength - length
        let targetSlack = targetLength - newLength
        let share = sourceSlack > 0 ? min(max((origin - sourceMin) / sourceSlack, 0), 1) : 0
        // Whole points keep windows crisp; the outer min keeps rounding from overshooting.
        let offset = min((share * targetSlack).rounded(), targetSlack)
        return (targetMin + offset, newLength)
    }

    let x = mapAxis(
        window.minX, window.width,
        sourceMin: source.minX, sourceLength: source.width,
        targetMin: target.minX, targetLength: target.width)
    let y = mapAxis(
        window.minY, window.height,
        sourceMin: source.minY, sourceLength: source.height,
        targetMin: target.minY, targetLength: target.height)
    return CGRect(x: x.origin, y: y.origin, width: x.length, height: y.length)
}

/// Converts a rectangle between NSScreen coordinates (bottom-left origin, y up) and
/// Accessibility coordinates (top-left origin, y down). The conversion is its own inverse.
/// `mainDisplayHeight` is the full height of the display that holds the global origin.
public func flipVertically(_ rect: CGRect, mainDisplayHeight: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: mainDisplayHeight - rect.maxY, width: rect.width, height: rect.height)
}

/// The display showing the largest part of `window`, or nil if it is on none of them.
public func displayContaining(_ window: CGRect, among displays: [DisplayFrame]) -> DisplayID? {
    var best: (id: DisplayID, area: CGFloat)?
    for display in displays {
        let shared = display.frame.intersection(window)
        guard !shared.isEmpty else { continue }
        let area = shared.width * shared.height
        if area > (best?.area ?? 0) { best = (display.id, area) }
    }
    return best?.id
}
