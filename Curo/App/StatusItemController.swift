import AppKit

/// Curo's presence in the menu bar — the only permanently visible part of the
/// application.
///
/// ## Two menus, not one
///
/// The menu changes with what Curo is doing. Idle, it offers a way in and a way
/// to configure. Mid-task it offers the one thing that matters — stopping —
/// because a user who opens this menu while being guided almost certainly wants
/// out, and making them read past three other items to find it would be a small
/// daily insult.
///
/// Nothing technical appears here. Model names, token counts and latencies live
/// in Diagnostics, which is a development build's concern.
final class StatusItemController {

    private let statusItem: NSStatusItem
    private let onOpen: () -> Void
    private let onCancelTask: () -> Void
    private let onTogglePause: () -> Void
    private let onShowSettings: () -> Void
    private let onShowDiagnostics: (() -> Void)?
    private let shortcutDisplay: String?

    /// Whether a task is currently being guided.
    private var isGuiding = false

    /// Whether the user has told Curo to stop looking.
    private var isPaused = false

    /// - Parameters:
    ///   - shortcutDisplay: The shortcut that actually registered, so the menu
    ///     never advertises a binding that failed to bind.
    ///   - onShowDiagnostics: Development-only. Nil in release builds, where the
    ///     item is absent entirely.
    init(
        shortcutDisplay: String?,
        onOpen: @escaping () -> Void,
        onCancelTask: @escaping () -> Void,
        onTogglePause: @escaping () -> Void,
        onShowSettings: @escaping () -> Void,
        onShowDiagnostics: (() -> Void)? = nil
    ) {
        self.shortcutDisplay = shortcutDisplay
        self.onOpen = onOpen
        self.onCancelTask = onCancelTask
        self.onTogglePause = onTogglePause
        self.onShowSettings = onShowSettings
        self.onShowDiagnostics = onShowDiagnostics
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        statusItem.button?.image = Self.menuBarImage()
        statusItem.button?.setAccessibilityLabel("Curo")
        rebuildMenu()
        Log.statusItem.info("Menu bar item installed")
    }

    /// Switches the menu between its idle and guiding forms.
    func setGuiding(_ guiding: Bool) {
        guard guiding != isGuiding else { return }
        isGuiding = guiding
        rebuildMenu()
    }

    /// Reflects the pause switch in the menu *and* in the icon.
    ///
    /// The icon matters more than the menu item: paused is a state the user
    /// chose and may forget, and a Curo that silently does nothing when
    /// summoned would look broken rather than paused.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        statusItem.button?.appearsDisabled = paused
        statusItem.button?.setAccessibilityLabel(paused ? "Curo — paused" : "Curo")
        rebuildMenu()
    }

    /// The Curo mark's silhouette, drawn as a template image.
    ///
    /// Templating makes macOS ignore the artwork's colour and paint the shape in
    /// the menu bar's own foreground tint — white on a dark menu bar, black on a
    /// light one — which is how every system icon behaves. Only the alpha
    /// channel survives, so the mark keeps its outline and loses its gradient.
    ///
    /// The asset is copied before being modified: `NSImage(named:)` returns a
    /// shared, cached instance, so resizing or templating it in place would
    /// affect the same object the overlay draws in full colour.
    private static func menuBarImage() -> NSImage? {
        guard let mark = NSImage(named: "CuroMark")?.copy() as? NSImage else {
            // Only reachable before Scripts/make-app-icon.sh has been run.
            return NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "Curo")
        }

        mark.size = NSSize(
            width: CuroTheme.Metrics.menuBarIconSize,
            height: CuroTheme.Metrics.menuBarIconSize
        )
        mark.isTemplate = true
        mark.accessibilityDescription = "Curo"
        return mark
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        if isPaused {
            // Nothing else is offered while paused, because nothing else is
            // possible: no capture, no requests, no guidance. Presenting the
            // usual menu would imply otherwise.
            let status = NSMenuItem(title: "Curo is paused", action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)

            let resume = NSMenuItem(
                title: "Resume Curo", action: #selector(togglePause), keyEquivalent: "")
            resume.target = self
            menu.addItem(resume)
        } else if isGuiding {
            // A status line, not a command: disabled so it reads as state.
            let status = NSMenuItem(title: "Curo is guiding…", action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)

            let cancel = NSMenuItem(
                title: "Stop Guiding", action: #selector(cancelTask), keyEquivalent: "")
            cancel.target = self
            menu.addItem(cancel)
        } else {
            // The shortcut is written into the title rather than set as a key
            // equivalent: macOS renders a Space key equivalent as blank, which
            // would leave the binding invisible.
            let title = shortcutDisplay.map { "Ask Curo    \($0)" } ?? "Ask Curo"
            let open = NSMenuItem(title: title, action: #selector(openCuro), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
        }

        if !isPaused {
            menu.addItem(.separator())
            // Plainly worded, and deliberately near the top: the point of a
            // pause control is that it can be found without hunting.
            let pauseItem = NSMenuItem(
                title: "Pause Curo", action: #selector(togglePause), keyEquivalent: "")
            pauseItem.target = self
            pauseItem.toolTip = "Curo stops capturing your screen and stops sending anything to OpenAI."
            menu.addItem(pauseItem)
        }

        menu.addItem(.separator())

        let settings = NSMenuItem(
            title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        if onShowDiagnostics != nil {
            let diagnostics = NSMenuItem(
                title: "Diagnostics…", action: #selector(showDiagnostics), keyEquivalent: "")
            diagnostics.target = self
            menu.addItem(diagnostics)
        }

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Curo", action: #selector(quitCuro), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    @objc private func openCuro() { onOpen() }
    @objc private func cancelTask() { onCancelTask() }
    @objc private func togglePause() { onTogglePause() }
    @objc private func showSettings() { onShowSettings() }
    @objc private func showDiagnostics() { onShowDiagnostics?() }
    @objc private func quitCuro() { NSApp.terminate(nil) }
}
