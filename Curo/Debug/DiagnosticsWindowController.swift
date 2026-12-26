#if DEBUG
import AppKit
import SwiftUI

/// Hosts the development-only diagnostics window.
///
/// An ordinary titled window rather than an `OverlayPanel`: this is a developer
/// tool the user should be able to move, resize and leave open, which is the
/// opposite of what Curo's overlay is for. Keeping it separate also means the
/// overlay's window behaviour stays untouched by Phase 1.
final class DiagnosticsWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private let model: ScreenDiagnosticsModel

    init(model: ScreenDiagnosticsModel) {
        self.model = model
        super.init()
    }

    /// Closing the window drops the screenshot it was showing.
    ///
    /// §17: this is the one place in Curo that deliberately holds a screen image
    /// beyond a single request, in order to display it. A developer window left
    /// closed for an hour should not still have the user's screen in memory —
    /// the tool is developer-only, but the pixels are the user's either way.
    func windowWillClose(_ notification: Notification) {
        clearSensitiveData()
    }

    func clearSensitiveData() {
        model.clearSensitiveData()
        // Drop SwiftUI's local goal fields and preview values as well.
        window?.contentView = nil
        window?.orderOut(nil)
        window = nil
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Curo Screen Diagnostics"
        window.contentView = NSHostingView(rootView: ScreenDiagnosticsView(model: model))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
#endif
