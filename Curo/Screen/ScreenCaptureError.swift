import CoreGraphics
import Foundation

/// Failures the screen-perception layer can report.
///
/// Every case is actionable: capture either succeeds with a complete
/// `CapturedScreen` or fails with a reason a caller can act on. Nothing here
/// ever resolves to an empty or placeholder image, because a blank screenshot
/// flowing into a later vision phase would be far worse than a thrown error.
enum ScreenCaptureError: LocalizedError, Equatable {

    /// Screen Recording permission has not been granted.
    case permissionDenied

    /// No display matched the request — typically a display that was
    /// disconnected between being listed and being captured.
    case displayUnavailable(CGDirectDisplayID)

    /// macOS has no displays to report at all.
    case noDisplaysFound

    /// ScreenCaptureKit accepted the request but returned no image.
    case captureFailed(underlying: String)

    /// The user has paused Curo. Not a failure — a refusal, and the one error
    /// here that means everything is working correctly.
    case paused

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Curo needs Screen Recording permission to see your screen."
        case .displayUnavailable(let id):
            "Display \(id) is no longer available."
        case .noDisplaysFound:
            "No displays were found."
        case .captureFailed(let underlying):
            "The screen capture did not complete: \(underlying)"
        case .paused:
            "Curo is paused."
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .permissionDenied:
            "Open System Settings › Privacy & Security › Screen Recording and enable Curo."
        case .displayUnavailable, .noDisplaysFound:
            "Check that the display is still connected, then try again."
        case .captureFailed:
            "Try again. If it keeps happening, restart Curo."
        case .paused:
            "Resume Curo from the menu bar to let it see your screen again."
        }
    }
}
