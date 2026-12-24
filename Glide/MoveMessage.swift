/// Describes the result of a move in plain English, for the app's menu.
public enum MoveMessage {
    public static func success(
        app: String, direction: Direction, display: String,
        fullScreen: MoveOutcome.FullScreen = .notUsed
    ) -> String {
        describe("Moved \(app) \(direction.rawValue) to \(display)", fullScreen)
    }

    public static func success(
        app: String, display: String, fullScreen: MoveOutcome.FullScreen = .notUsed
    ) -> String {
        describe("Moved \(app) to \(display)", fullScreen)
    }

    private static func describe(
        _ moved: String, _ fullScreen: MoveOutcome.FullScreen
    ) -> String {
        switch fullScreen {
        case .notUsed: return moved
        case .kept: return moved + " and kept it full screen"
        case .lost: return moved + ", but could not restore full screen"
        }
    }

    public static func failure(_ error: Error) -> String {
        switch error {
        case MoveError.accessibilityNotGranted: return "Accessibility permission needed"
        case MoveError.noFocusedWindow: return "No focused window"
        case MoveError.noDisplay(.left): return "No screen to the left"
        case MoveError.noDisplay(.right): return "No screen to the right"
        case MoveError.noDisplay(.up): return "No screen above"
        case MoveError.noDisplay(.down): return "No screen below"
        case MoveError.cannotMove(let reason): return "The window cannot be moved: \(reason)"
        case MoveError.fullScreenNotSettable:
            return "Not moved: could not leave full screen, its application does not allow it"
        case MoveError.fullScreenExitTimedOut:
            return "Not moved: could not leave full screen in time"
        case MoveError.noTarget: return "No screen was targeted"
        case MoveError.noWindow(let display): return "No window to move on \(display)"
        default: return "The window could not be moved"
        }
    }
}
