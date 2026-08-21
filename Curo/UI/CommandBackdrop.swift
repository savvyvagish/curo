import AppKit
import SwiftUI

/// The blurred surface behind Curo's command bar.
///
/// ## Why not `.regularMaterial`
///
/// SwiftUI's materials blur what is inside the window. Over a transparent panel
/// that is nothing, so the bar would come out as a flat grey slab floating above
/// the user's application rather than resting on it. Only `NSVisualEffectView`
/// with `.behindWindow` samples the screen underneath, which is the entire
/// reason the overlay reads as part of macOS.
///
/// ## Why the shape is a mask image rather than `clipShape`
///
/// A behind-window material is composited by the window server, outside the
/// layer tree, so SwiftUI clipping and `layer.cornerRadius` both slide off it —
/// the square corners keep painting material regardless. `maskImage` is the
/// supported way to shape it.
///
/// The mask is a stretchable pill: only the corners are drawn, and the
/// single-pixel centre stretches through cap insets. That is what makes the
/// morph possible — the corner radius never changes, so one image masks the
/// surface correctly at *every* width between a circle and the full bar, with no
/// per-frame redraw.
struct CommandBackdrop: NSViewRepresentable {

    /// Half the height at every width, so the shape is a circle when the surface
    /// has collapsed to the orb and a bar when it has opened.
    var cornerRadius: CGFloat = CuroTheme.Command.cornerRadius

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = Self.material
        view.blendingMode = .behindWindow
        // Stay blurred even while Curo is not key, so dismissal does not flash
        // to grey on the way out.
        view.state = .active
        view.maskImage = Self.pillMask(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        // Only ever rebuilt if the radius itself changes, which it does not
        // during a morph — the point of the stretchable mask.
        if view.maskImage?.capInsets.top != cornerRadius {
            view.maskImage = Self.pillMask(cornerRadius: cornerRadius)
        }
    }

    /// `.popover` is the system material for transient floating panels. It is far
    /// more responsive to what is behind it than `.hudWindow`, which is a
    /// deliberately heavy slab and turns muddy over light backgrounds.
    ///
    /// In debug builds it can be overridden without rebuilding, so candidates can
    /// be compared against real backgrounds:
    ///
    ///     defaults write com.curo.app overlayMaterial 5    # menu
    ///     defaults write com.curo.app overlayMaterial 13   # hudWindow
    ///     defaults delete com.curo.app overlayMaterial     # back to the default
    private static var material: NSVisualEffectView.Material {
        let fallback = NSVisualEffectView.Material.popover

        #if DEBUG
        guard UserDefaults.standard.object(forKey: "overlayMaterial") != nil,
              let override = NSVisualEffectView.Material(
                  rawValue: UserDefaults.standard.integer(forKey: "overlayMaterial"))
        else { return fallback }

        Log.overlay.info("Using overridden material \(override.rawValue, privacy: .public)")
        return override
        #else
        return fallback
        #endif
    }

    /// Circular corners rather than continuous: at a radius of exactly half the
    /// height the two are identical, and a continuous curve would only be wrong
    /// once the surface collapsed to a circle.
    private static func pillMask(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge))

        image.lockFocus()
        NSColor.black.setFill()
        NSBezierPath(
            roundedRect: NSRect(x: 0, y: 0, width: edge, height: edge),
            xRadius: cornerRadius,
            yRadius: cornerRadius
        ).fill()
        image.unlockFocus()

        image.capInsets = NSEdgeInsets(
            top: cornerRadius, left: cornerRadius,
            bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}
