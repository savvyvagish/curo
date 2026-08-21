import AppKit

/// The transparent window Curo's guidance is drawn in.
///
/// ## It cannot touch the user's input
///
/// This is the architectural guarantee that keeps Curo a guide rather than an
/// automation tool:
///
/// - `ignoresMouseEvents = true` — every click, scroll and hover passes straight
///   through to the application underneath. The overlay is unclickable by
///   construction, not by careful event handling that could be got wrong.
/// - `canBecomeKey` / `canBecomeMain` are `false` — it never takes keyboard
///   focus, so typing continues to go wherever the user was typing.
/// - It is only ever `orderFront`ed, never made key, so the frontmost
///   application does not change when guidance appears.
///
/// Nothing in this file reads or writes the system cursor.
final class GuidanceOverlayPanel: NSPanel {

    init(screenFrame: NSRect) {
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // Above ordinary and fullscreen windows: guidance has to be visible over
        // whatever the user is actually working in, which is the whole point.
        level = .screenSaver

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false

        // The guarantee that makes this visual-only.
        ignoresMouseEvents = true

        // Follow the user across Spaces, and never appear in window cycling.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]

        // Curo drives its own fades; AppKit's would fight them.
        animationBehavior = .none

        // Surviving app deactivation matters: the user is meant to go and click
        // something in *another* application while this is on screen.
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
