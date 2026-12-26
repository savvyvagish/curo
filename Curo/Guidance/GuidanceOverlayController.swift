import AppKit
import SwiftUI

/// Owns the guidance overlay window's lifecycle and placement.
///
/// One window, reused across guidance sessions and moved to whichever display
/// the target is on. Recreating it per session — or per animation frame — would
/// be wasteful and would flicker.
///
/// ## Display selection
///
/// The window is placed on the display named in the presentation, found by
/// matching `CGDirectDisplayID`, never by assuming the main screen. On a
/// multi-display setup the guidance therefore appears on the display the target
/// is actually on, including displays at negative global coordinates.
final class GuidanceOverlayController {

    private var panel: GuidanceOverlayPanel?
    private var hostingView: NSHostingView<GuidanceOverlayView>?

    /// Shows guidance for `presentation`, moving the window to the right display.
    ///
    /// - Parameter mode: whether Curo is pointing at something or acknowledging
    ///   that the user has acted. The window and its hosting view are reused
    ///   across both, so switching modes is an update to a view already on
    ///   screen rather than anything new appearing.
    func present(
        _ presentation: GuidancePresentation,
        mode: GuidanceOverlayView.Mode = .guiding,
        showDebugCrosshair: Bool
    ) {
        guard let screen = Self.screen(for: presentation.displayID) else {
            Log.guidance.error(
                "No NSScreen matches display \(presentation.displayID, privacy: .public); cannot show guidance"
            )
            return
        }

        let rootView = GuidanceOverlayView(
            presentation: presentation,
            mode: mode,
            showDebugCrosshair: showDebugCrosshair
        )

        if let panel, let hostingView {
            // Reuse: just move and re-root.
            panel.setFrame(screen.frame, display: false)
            hostingView.rootView = rootView
            panel.orderFront(nil)
        } else {
            let panel = GuidanceOverlayPanel(screenFrame: screen.frame)
            let hosting = NSHostingView(rootView: rootView)
            panel.contentView = hosting
            // orderFront, never makeKey: the user's focus must not move.
            panel.orderFront(nil)
            self.panel = panel
            self.hostingView = hosting
        }

        Log.guidance.info(
            """
            Guidance shown on display \(presentation.displayID, privacy: .public) \
            mode \(String(describing: mode), privacy: .public) \
            target \(NSStringFromRect(presentation.targetGlobalFrame), privacy: .public)
            """
        )
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        hostingView = nil
        panel = nil
        Log.guidance.info("Guidance dismissed")
    }

    /// The `NSScreen` whose display ID matches, so guidance lands on the display
    /// the target belongs to rather than wherever the app happens to be.
    private static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == displayID
        }
    }
}
