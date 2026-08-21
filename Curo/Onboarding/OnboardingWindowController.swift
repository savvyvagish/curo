import AppKit
import SwiftUI

/// Presents the first-run flow, once.
final class OnboardingWindowController {

    private var window: NSWindow?
    private let model: OnboardingModel

    init(model: OnboardingModel) {
        self.model = model
        model.onFinish = { [weak self] in self?.close() }
    }

    func show() {
        model.refresh()

        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: OnboardingView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Welcome to Curo"
        // No minimise: this is a short sequence, not a document.
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        window?.close()
        window = nil
    }
}
