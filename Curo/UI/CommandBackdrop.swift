import AppKit
import SwiftUI

/// The Liquid Glass surface behind Curo's command bar and its notices.
///
/// ## Why AppKit glass rather than SwiftUI's `glassEffect`
///
/// The panel is transparent and borderless, so the surface has to sample the
/// *screen* behind the window, not the window's own (empty) content.
/// `NSGlassEffectView` is composited by the window server the same way the
/// system's own floating panels are, which is what makes the bar read as part
/// of macOS rather than as a slab drawn on top of it.
///
/// ## Why the radius is fixed
///
/// The orb↔bar morph is a width change on one capsule. Glass takes a corner
/// radius directly, and at half the height that radius is correct at every
/// width between a circle and the full bar, so nothing is redrawn per frame.
struct CommandBackdrop: NSViewRepresentable {

    /// Half the height at every width, so the shape is a circle when the surface
    /// has collapsed to the orb and a bar when it has opened.
    var cornerRadius: CGFloat = CuroTheme.Command.cornerRadius

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        if view.cornerRadius != cornerRadius {
            view.cornerRadius = cornerRadius
        }
    }
}
