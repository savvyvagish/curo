import AppKit

/// Owns the overlay window's lifecycle, placement and motion.
///
/// Nothing above this type knows a window exists, and this type knows nothing
/// about what Curo is for — it is handed an opaque content view. That symmetry
/// is what lets a full-screen guidance overlay be added alongside it later
/// without either side changing.
final class OverlayController: NSObject, NSWindowDelegate {

    private let content: NSView
    private let onDismiss: () -> Void

    /// Called instead of `onDismiss` when the panel merely loses focus. Losing
    /// focus is not Escape: the user may simply be looking at the app they
    /// asked about while Curo thinks. `nil` treats it as a dismissal.
    var onResignKey: (() -> Void)?

    private var panel: OverlayPanel?

    /// The application that was in front when Curo opened, so focus returns
    /// exactly where it came from rather than wherever macOS would otherwise
    /// send it.
    private var previouslyActiveApp: NSRunningApplication?

    /// Guards the dismissal path. Ordering the panel out and reactivating the
    /// previous application both resign key, which would otherwise re-enter
    /// `windowDidResignKey` and recurse.
    private var isDismissing = false

    /// - Parameters:
    ///   - content: The overlay's content view. Its `fittingSize` determines the
    ///     panel's height, so it must size itself.
    ///   - onDismiss: Called when the window layer decides Curo should close —
    ///     Escape, or the user clicking into another application. The controller
    ///     reports the intent rather than acting on it, so that application
    ///     state stays the single source of truth.
    init(content: NSView, onDismiss: @escaping () -> Void) {
        self.content = content
        self.onDismiss = onDismiss
        super.init()
    }

    // MARK: - Visibility

    func show() {
        guard let screen = targetScreen() else {
            Log.overlay.error("No screen available; cannot show overlay")
            return
        }

        let panel = existingOrNewPanel()

        // Cancel any dismissal still in flight. The pending completion handler
        // checks this flag, so clearing it here stops a fade-out that has
        // already been overtaken from ordering the panel back out underneath us.
        isDismissing = false

        // Nothing to do only when the panel is fully on screen. A panel that is
        // visible but part-way through fading out still needs re-showing.
        guard !panel.isVisible || panel.alphaValue < 1 else { return }

        // Remember where focus came from so it can be handed back. Skipped when
        // a dismissal is being interrupted, because the original application is
        // already captured, and when Curo is somehow already frontmost, which
        // would otherwise make dismissal reactivate Curo itself.
        if previouslyActiveApp == nil {
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previouslyActiveApp = frontmost
            }
        }

        let size = measuredSize()
        panel.setContentSize(size)
        let destination = origin(for: size, on: screen)

        // Start low and transparent so the overlay reads as arriving rather than
        // blinking into place.
        panel.setFrameOrigin(NSPoint(x: destination.x, y: destination.y - CuroTheme.Metrics.entryRise))
        panel.alphaValue = 0

        // An accessory application has no Dock presence, so activating costs the
        // user nothing visually but is what allows the panel to take key focus
        // and therefore keystrokes.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = CuroTheme.Motion.showDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrameOrigin(destination)
            panel.animator().alphaValue = 1
        }

        Log.overlay.info(
            "Shown on \(screen.localizedName, privacy: .public) at \(NSStringFromPoint(destination), privacy: .public) size \(NSStringFromSize(size), privacy: .public)"
        )
    }

    func hide() {
        guard let panel, panel.isVisible, !isDismissing else { return }
        isDismissing = true

        NSAnimationContext.runAnimationGroup { context in
            context.duration = CuroTheme.Motion.hideDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            // AppKit runs completion handlers on the main queue, but types them
            // as nonisolated. Asserting the isolation keeps the teardown in the
            // same turn of the run loop, so the panel is never left invisible
            // but still ordered in.
            MainActor.assumeIsolated {
                // A `show()` arriving mid-fade clears the flag to claim the
                // panel back; this dismissal has been overtaken and must not
                // tear down a panel that is on its way in again.
                guard let self, self.isDismissing else { return }
                panel.orderOut(nil)
                self.previouslyActiveApp?.activate()
                self.previouslyActiveApp = nil
                self.isDismissing = false
                Log.overlay.info("Hidden")
            }
        }
    }

    /// Re-measures the content and grows or shrinks the panel to match.
    ///
    /// The top edge is held still so the overlay expands downward: anchoring the
    /// origin instead would make the whole panel jump up the screen the moment
    /// an answer arrived, pulling the input out from under the user's eye.
    func resizeToFitContent() {
        guard let panel, panel.isVisible else { return }

        let size = measuredSize()
        guard size != panel.frame.size else { return }

        let topEdge = panel.frame.maxY
        let frame = NSRect(
            x: panel.frame.minX,
            y: topEdge - size.height,
            width: size.width,
            height: size.height
        )

        NSAnimationContext.runAnimationGroup { context in
            context.duration = CuroTheme.Motion.resizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    // MARK: - NSWindowDelegate

    /// Clicking into another application dismisses Curo, the way Spotlight
    /// behaves. Reported as intent so application state stays authoritative.
    func windowDidResignKey(_ notification: Notification) {
        guard !isDismissing else { return }
        (onResignKey ?? onDismiss)()
    }

    // MARK: - Construction

    private func existingOrNewPanel() -> OverlayPanel {
        if let panel { return panel }

        let panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: measuredSize()))
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.onDismiss() }
        panel.contentView = makeBackdrop()
        self.panel = panel
        return panel
    }

    /// A transparent container. The blurred surface lives *inside* the content
    /// now (see `CommandBackdrop`), because it changes shape: the panel is sized
    /// to the widest state once and the surface morphs within it, so the window
    /// never resizes mid-animation.
    private func makeBackdrop() -> NSView {
        let container = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    // MARK: - Geometry

    /// The content view fixes its own width, so its fitting height is exact and
    /// there is no panel size to drift out of step with the design.
    private func measuredSize() -> NSSize {
        NSSize(
            width: CuroTheme.Metrics.panelWidth,
            height: max(content.fittingSize.height, 1)
        )
    }

    /// The screen under the pointer.
    ///
    /// Reading the pointer's location is not the same as moving it — Curo never
    /// controls the cursor — and it is the most reliable signal for which
    /// display the user is actually working on.
    private func targetScreen() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
    }

    private func origin(for size: NSSize, on screen: NSScreen) -> NSPoint {
        let visible = screen.visibleFrame
        let x = visible.midX - size.width / 2
        // Measured downward from the top edge, so the overlay keeps its position
        // relative to the menu bar regardless of screen height.
        let y = visible.maxY - (visible.height * CuroTheme.Metrics.verticalPositionRatio) - size.height
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}
