import AppKit

/// A connected display, in Accessibility coordinates (top-left origin).
public struct Display: Equatable, Sendable {
    public let id: DisplayID
    public let frame: CGRect
    /// The frame minus the menu bar and Dock.
    public let visibleFrame: CGRect
    public let isMain: Bool
    /// The name shown in System Settings, such as "DELL U2720Q".
    public let name: String

    /// Without a name, as in a layout file, the display is called after its id.
    public init(
        id: DisplayID, frame: CGRect, visibleFrame: CGRect, isMain: Bool, name: String? = nil
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
        self.name = name ?? "Display \(id)"
    }

    var displayFrame: DisplayFrame { DisplayFrame(id: id, frame: frame) }

    /// One line of `glide displays` output.
    public var summary: String {
        "id=\(id)"
            + " frame=(x: \(Int(frame.minX)), y: \(Int(frame.minY)),"
            + " width: \(Int(frame.width)), height: \(Int(frame.height)))"
            + (isMain ? " main" : "")
    }

    /// One line of the app's display list.
    public var menuTitle: String {
        "\(name): \(Int(frame.width)) × \(Int(frame.height))"
            + " at (\(Int(frame.minX)), \(Int(frame.minY)))"
            + (isMain ? " (main)" : "")
    }

    /// The displays connected right now. Empty when the session has none, such as over SSH.
    public static func connected() -> [Display] {
        // Ask Core Graphics first so AppKit is never started in a session without displays.
        var activeCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &activeCount) == .success, activeCount > 0 else {
            return []
        }
        let screens = NSScreen.screens
        // The first screen holds the global origin. NSScreen.main is something else: the screen
        // with keyboard focus.
        guard let mainHeight = screens.first?.frame.height else { return [] }
        let numberKey = NSDeviceDescriptionKey("NSScreenNumber")
        return screens.enumerated().compactMap { index, screen in
            guard let number = screen.deviceDescription[numberKey] as? NSNumber else { return nil }
            return Display(
                id: number.uint32Value,
                frame: flipVertically(screen.frame, mainDisplayHeight: mainHeight),
                visibleFrame: flipVertically(screen.visibleFrame, mainDisplayHeight: mainHeight),
                isMain: index == 0,
                name: screen.localizedName)
        }
    }
}
