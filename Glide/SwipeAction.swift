import Foundation

/// A swipe, and the display it is for.
public struct TargetedSwipe {
    public let direction: SwipeDirection
    /// Nil if no display was targeted.
    public let display: Display?
}

/// What a swipe came to. Displays are given by name.
public enum SwipeResult: Equatable, Sendable {
    case raised(SwipeDirection, on: String)
    /// This and the next two are only for where Spaces cannot be switched, as when looking through a recording.
    case onlyOneWindow(on: String)
    case noWindow(on: String)
    /// The display is showing a full-screen app, which has no other windows to change to.
    case fullScreenShown(on: String)
    /// The display is showing a full-screen app or has no two windows to change between, so the Space beside it was
    /// asked for.
    case space(SpaceSide, SpaceOutcome, on: String)
    /// The application did not let its window be brought forward.
    case refused(app: String, on: String)
    case failed(MoveError)
}

/// The windows on a display, as a swipe sees them.
struct SwipeChoices {
    /// From front to back.
    private(set) var examined: [ExaminedWindow] = []

    /// A swipe has seen enough once there is a full-screen window. `pastFullScreen` looks at the rest too.
    init(
        on display: Display, in listing: WindowListing, ownProcessID: pid_t,
        pastFullScreen: Bool = false
    ) throws {
        let all = try listing.windows()
        let here = all.filter {
            GrabbedWindow.isCandidate($0, on: display, ownProcessID: ownProcessID)
        }
        func isPartOfMacOS(_ window: ListedWindow) -> Bool {
            window.owner.map(StageStrip.systemOwners.contains) ?? false
        }
        var matches = listing.applicationWindows(for: here.filter { !isPartOfMacOS($0) }).makeIterator()
        for listed in here {
            if isPartOfMacOS(listed) {
                examined.append(ExaminedWindow(listed: listed, found: nil, exclusion: .partOfMacOS))
                continue
            }
            let found = matches.next() ?? nil
            let exclusion = Self.exclusion(of: found)
            examined.append(ExaminedWindow(listed: listed, found: found, exclusion: exclusion))
            // Then a swipe is about Spaces, whatever else there is.
            if exclusion == .fullScreen, !pastFullScreen { return }
        }
        addSetAside(among: all, on: display, in: listing)
    }

    /// Turns windows that could not be matched into candidates if they are in the Stage Manager strip.
    private mutating func addSetAside(
        among all: [ListedWindow], on display: Display, in listing: WindowListing
    ) {
        let setAside = StageStrip.setAside(
            examined.filter { $0.exclusion == .noApplicationWindow }.map(\.listed), among: all, on: display,
            used: Set(examined.compactMap { $0.found?.identity }), in: listing)
        // Without any, the numbers alone give the order.
        guard !setAside.isEmpty else { return }
        examined = examined.map { window in
            var window = window
            if let found = setAside[window.listed.id] {
                window = ExaminedWindow(listed: window.listed, found: found, exclusion: nil, isOffStage: true)
            }
            if window.exclusion == nil, let identity = window.found?.identity {
                window.remembered = listing.windowOrder?.place(of: identity, number: window.listed.id)
            }
            return window
        }
    }

    private static func exclusion(of found: ApplicationWindow?) -> WindowExclusion? {
        guard let found else { return .noApplicationWindow }
        if found.isMinimised { return .minimised }
        if found.window.isFullScreen { return .fullScreen }
        return found.isStandard ? nil : .notStandard
    }

    var showsFullScreen: Bool { examined.contains { $0.exclusion == .fullScreen } }
    /// The ordinary windows, on stage and set aside, in an order that stays the same whichever is in front.
    var ring: [ExaminedWindow] {
        examined.filter { $0.exclusion == nil }.sorted { $0.place < $1.place }
    }
    /// Nil if none is on stage.
    var front: ExaminedWindow? { examined.first(where: \.isOnStage) }

    /// The one to bring forward, of at least two in `ring`. If any are set aside, it is one of those, because
    /// the others are on stage together with the front window already.
    func next(_ direction: SwipeDirection) -> ExaminedWindow {
        let ring = self.ring
        let needsStage = ring.contains(where: \.isOffStage)
        let step = direction == .next ? 1 : ring.count - 1
        // With an empty stage, begin at the first one, or for the other direction at the last.
        var position = ring.firstIndex { $0.listed.id == front?.listed.id }
            ?? (direction == .next ? ring.count - 1 : 0)
        repeat {
            position = (position + step) % ring.count
        } while needsStage && !ring[position].isOffStage
        return ring[position]
    }
}

extension TargetedSwipe {
    /// Brings the next or previous window forward. On a display showing a full-screen app, or with fewer than two
    /// windows to choose from, asks for the Space beside it instead. May be called on any thread.
    public func perform() -> SwipeResult { perform(listing: SystemWindows(), spaces: SystemSpaces()) }

    /// Without `spaces`, nothing happens where a Space would be asked for.
    func perform(
        listing: WindowListing, spaces: SpaceSystem? = nil,
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> SwipeResult {
        guard let display else { return .failed(.noTarget) }
        let choices: SwipeChoices
        do {
            choices = try SwipeChoices(on: display, in: listing, ownProcessID: ownProcessID)
        } catch {
            return .failed(error as? MoveError ?? .noWindow(on: display.name))
        }
        WindowTrace.current?.note { $0.examined = choices.examined }
        let count = choices.ring.count
        // With nothing to change to here, a swipe is for the Space beside this one.
        if let spaces, choices.showsFullScreen || count < 2 {
            let report = SpaceSwitch(side: SpaceSide(for: direction), display: display, system: spaces).run()
            return .space(report.side, report.outcome, on: display.name)
        }

        guard !choices.showsFullScreen else { return .fullScreenShown(on: display.name) }
        guard count > 0 else { return .noWindow(on: display.name) }
        guard count > 1 else { return .onlyOneWindow(on: display.name) }
        let next = choices.next(direction)
        guard let chosen = next.found else { return .noWindow(on: display.name) }
        WindowTrace.current?.note { $0.chosen = (next.listed.id, chosen.appName) }
        // For a window that was set aside, Stage Manager itself then sends the others to the strip.
        do {
            try chosen.window.raise()
        } catch {
            return .refused(app: chosen.appName, on: display.name)
        }
        return .raised(direction, on: display.name)
    }
}
