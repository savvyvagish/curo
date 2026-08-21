#if DEBUG
import AppKit

/// Development-only marker drawn at a target's screen position.
///
/// Purely diagnostic: it exists to check whether the coordinate chain lands
/// where it claims. It is **not** the Phase 3 pointer, has no animation, and
/// carries no product behaviour.
///
/// ## It cannot interact with anything
///
/// `ignoresMouseEvents = true` means every click, scroll and hover passes
/// straight through to the application underneath. The window never becomes key,
/// never activates Curo, and nothing here reads or writes the cursor position.
/// Curo still does not touch the mouse.
final class TargetMarkerWindow {

    private var window: NSWindow?

    /// Shows a rectangle around `globalRect` with a crosshair at its centre.
    ///
    /// - Parameters:
    ///   - globalRect: the target in **global CoreGraphics** points (top-left
    ///     origin, Y down) — the space `CoordinateMapper` produces.
    ///   - mapper: converts to AppKit's bottom-left-origin space for window
    ///     placement. Using the same mapper the product uses is the point: a bug
    ///     in it shows up here rather than being bypassed.
    func show(globalRect: CGRect, mapper: CoordinateMapper, label: String) {
        hide()

        // The marker is inset outward so the outline surrounds the target
        // rather than covering its edges.
        let padding: CGFloat = 24
        let appKitRect = mapper.appKitRect(fromGlobal: globalRect).insetBy(dx: -padding, dy: -padding)

        let panel = NSPanel(
            contentRect: appKitRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver          // above ordinary windows, including the app being inspected
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true     // click-through: cannot intercept input
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let view = MarkerView(frame: NSRect(origin: .zero, size: appKitRect.size))
        view.padding = padding
        view.label = label
        panel.contentView = view

        // orderFront, never makeKey: focus stays exactly where the user left it.
        panel.orderFront(nil)
        window = panel
    }

    func hide() {
        window?.orderOut(nil)
        window = nil
    }

    /// Draws the outline, a centre crosshair and a label.
    private final class MarkerView: NSView {
        var padding: CGFloat = 24
        var label: String = ""

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }

            let target = bounds.insetBy(dx: padding, dy: padding)

            // Target outline.
            context.setStrokeColor(NSColor.systemRed.cgColor)
            context.setLineWidth(2)
            context.stroke(target)

            // Crosshair through the centre, extending past the box so the exact
            // centre point is unambiguous even on a busy background.
            let centre = CGPoint(x: target.midX, y: target.midY)
            context.setLineWidth(1)
            context.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.9).cgColor)
            context.beginPath()
            context.move(to: CGPoint(x: bounds.minX, y: centre.y))
            context.addLine(to: CGPoint(x: bounds.maxX, y: centre.y))
            context.move(to: CGPoint(x: centre.x, y: bounds.minY))
            context.addLine(to: CGPoint(x: centre.x, y: bounds.maxY))
            context.strokePath()

            // A dot at the exact centre — the point a later phase would aim at.
            context.setFillColor(NSColor.systemRed.cgColor)
            context.fillEllipse(in: CGRect(x: centre.x - 3, y: centre.y - 3, width: 6, height: 6))

            guard !label.isEmpty else { return }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white,
                .backgroundColor: NSColor.systemRed,
            ]
            let text = " \(label) " as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(x: target.minX, y: min(target.maxY + 4, bounds.maxY - size.height)),
                withAttributes: attributes
            )
        }
    }
}
#endif
