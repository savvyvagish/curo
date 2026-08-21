import AppKit
import SwiftUI

/// Owns the settings window.
///
/// One window, reused. Re-created only if the user has closed it, so repeatedly
/// choosing Settings brings the same window forward rather than stacking copies.
final class SettingsWindowController {

    private var window: NSWindow?
    private let model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
    }

    func show() {
        // Anything granted in System Settings since the window was last open.
        model.refresh()

        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Curo Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window

        // Curo is an accessory app, so it must be activated explicitly or the
        // window would appear behind whatever the user was working in.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
