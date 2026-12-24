import Foundation

/// Finds the windows that Stage Manager has set aside in its strip.
///
/// There is no public API for this. In the owner's recordings, macOS lists such a window as on screen, under its
/// own number and application, but shrunk to its small picture in the strip. Stage Manager has a window of its own
/// in the same place. The application itself still gives the place the window has when it is on stage.
enum StageStrip {
    /// What the system's list calls the process that draws the strip.
    static let owner = "WindowManager"
    /// Processes whose windows are never ones to change to.
    static let systemOwners: Set<String> = [owner, "Dock"]

    /// Those of `windows`, none of which could be matched to its application, that are pictures in the strip,
    /// each with the window it stands for. `used` are the application windows already found on stage.
    static func setAside(
        _ windows: [ListedWindow], among all: [ListedWindow], on display: Display,
        used: Set<AnyHashable>, in listing: WindowListing
    ) -> [UInt32: ApplicationWindow] {
        let strip = all.filter { $0.owner == owner && $0.layer == 0 }
        let pictures = windows.filter { window in
            strip.contains { $0.frame.contains(window.frame.centre) }
        }
        var found: [UInt32: ApplicationWindow] = [:]
        for (processID, pictures) in Dictionary(grouping: pictures, by: \.processID) {
            let candidates = listing.ownWindows(of: processID).filter { window in
                guard window.isStandard, !window.isMinimised, let frame = window.frame,
                      display.frame.contains(frame.centre) else { return false }
                return !(window.identity.map(used.contains) ?? false) && !window.window.isFullScreen
            }
            found.merge(pair(pictures, with: candidates, order: listing.windowOrder)) { first, _ in first }
        }
        return found
    }

    /// Nothing says which picture belongs to which of several windows of one application. That does not matter
    /// for which window comes next, as long as each window keeps its place in the order.
    private static func pair(
        _ pictures: [ListedWindow], with windows: [ApplicationWindow], order: WindowOrder?
    ) -> [UInt32: ApplicationWindow] {
        var free = pictures.sorted { $0.id < $1.id }
        var found: [UInt32: ApplicationWindow] = [:]
        func take(_ index: Int, for window: ApplicationWindow) {
            let picture = free.remove(at: index)
            found[picture.id] = window
        }
        func isPicture(_ picture: ListedWindow, of window: ApplicationWindow) -> Bool {
            guard let frame = window.frame else { return false }
            return picture.frame.width <= frame.width && picture.frame.height <= frame.height
        }
        var unknown: [ApplicationWindow] = []
        for window in windows {
            let number = window.identity.flatMap { order?.knownPlace(of: $0)?.number }
            if let index = free.firstIndex(where: { $0.id == number && isPicture($0, of: window) }) {
                take(index, for: window)
            } else {
                unknown.append(window)
            }
        }
        for window in unknown {
            if let index = free.firstIndex(where: { isPicture($0, of: window) }) { take(index, for: window) }
        }
        return found
    }
}

/// Remembers where each window comes when a swipe goes through them. Applications list their windows in a
/// different order after one is raised, so for windows in the strip there has to be a memory.
final class WindowOrder: @unchecked Sendable {
    struct Place: Comparable {
        /// The window's number in the system's list, as far as it was known at first.
        let number: UInt32
        var turn = 0

        static func < (a: Place, b: Place) -> Bool { (a.number, a.turn) < (b.number, b.turn) }
    }

    /// Far more windows than anyone has open. Closed ones are not noticed, so this is when to forget them.
    static let limit = 1000

    private let lock = NSLock()
    private var places: [AnyHashable: Place] = [:]
    private var turns = 0

    func knownPlace(of window: AnyHashable) -> Place? { lock.withLock { places[window] } }

    /// The place it has, or if it has none yet, the one that `number` gives it from now on.
    func place(of window: AnyHashable, number: UInt32) -> Place {
        lock.withLock {
            if let place = places[window] { return place }
            if places.count >= Self.limit { places = [:] }
            turns += 1
            let place = Place(number: number, turn: turns)
            places[window] = place
            return place
        }
    }
}

extension CGRect {
    var centre: CGPoint { CGPoint(x: midX, y: midY) }
}
