import AppKit

/// The window Curo's chat overlay lives in.
///
/// This type owns window *behaviour* only — no layout, no content, no
/// application state. Later phases add a second, non-interactive window for
/// visual guidance; keeping behaviour here rather than in a view is what lets
/// that window be a sibling instead of a rewrite.
final class OverlayPanel: NSPanel {

    /// Invoked when the user presses Escape.
    var onCancel: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            // Non-activating so the application underneath is not disturbed;
            // borderless because Curo draws its own surface.
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        configure()
    }

    private func configure() {
        // Above ordinary windows but below system UI, so Curo layers onto the
        // user's application without competing with menus or alerts.
        level = .floating

        // Curo must be reachable wherever the user is working, including inside
        // another application's fullscreen space.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        isOpaque = false
        backgroundColor = .clear
        // Curo draws its own shadow in SwiftUI. An AppKit window shadow is
        // derived from the rendered alpha and cached, so it would need
        // invalidating on every frame of the orb↔bar morph — and would lag a
        // frame behind it regardless.
        hasShadow = false
        isMovableByWindowBackground = false

        // Surviving deactivation matters: dismissal reactivates the previous
        // application, and an auto-hiding panel would vanish mid-animation.
        hidesOnDeactivate = false

        // Show and hide are animated explicitly by OverlayController; AppKit's
        // own window animation would fight it.
        animationBehavior = .none
    }

    /// The overlay exists to be typed into, so unlike a passive HUD it must be
    /// allowed to take key focus.
    override var canBecomeKey: Bool { true }

    /// It is never the main window — the user's own application keeps that role.
    override var canBecomeMain: Bool { false }

    /// Escape reaches here along the responder chain from the text field's field
    /// editor.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
