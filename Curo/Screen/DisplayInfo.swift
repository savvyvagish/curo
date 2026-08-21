import CoreGraphics
import Foundation

/// A connected display and its geometry.
///
/// ## Coordinate system
///
/// `bounds` is expressed in **global CoreGraphics points**: the origin is the
/// top-left corner of the primary display and Y increases *downward*. This is
/// the space `CGDisplayBounds` and ScreenCaptureKit use, and it is the space a
/// captured image maps into most directly.
///
/// It is deliberately *not* the AppKit space that `NSScreen.frame` and
/// `NSEvent.mouseLocation` use, where the origin is the primary display's
/// bottom-left corner and Y increases upward. Converting between the two is
/// `CoordinateMapper`'s job; mixing them silently is the single most common way
/// multi-display code goes wrong.
///
/// Nothing here is hardcoded — every value is read from the running system, so
/// arbitrary resolutions, scale factors and display arrangements are supported.
struct DisplayInfo: Identifiable, Equatable, Sendable {

    /// The `CGDirectDisplayID`, stable while the display stays connected.
    let id: CGDirectDisplayID

    /// The display's name as macOS reports it, for diagnostics only.
    let name: String

    /// Bounds in global CoreGraphics points (top-left origin, Y down).
    ///
    /// The origin may be negative: a display positioned above or to the left of
    /// the primary one has a negative Y or X respectively.
    let bounds: CGRect

    /// Backing scale factor — 2.0 on a typical Retina panel, 1.0 on a
    /// non-Retina one. Read from the display rather than assumed, because a
    /// setup can mix scale factors across displays.
    let scaleFactor: CGFloat

    /// Where this display sits in the global coordinate space.
    var globalOrigin: CGPoint { bounds.origin }

    /// Size in points — the logical size the user's UI is laid out in.
    var pointSize: CGSize { bounds.size }

    /// Size in pixels, which is what a full-resolution capture should produce.
    ///
    /// This is the display's *nominal* pixel size. A capture records the size it
    /// actually received rather than trusting this, because a capture may be
    /// configured at a different resolution.
    var pixelWidth: Int { Int((bounds.width * scaleFactor).rounded()) }
    var pixelHeight: Int { Int((bounds.height * scaleFactor).rounded()) }

    /// The primary display is the one at the global origin — the display macOS
    /// measures every other display's position against.
    var isPrimary: Bool { bounds.origin == .zero }
}

extension DisplayInfo: CustomStringConvertible {
    /// Geometry only. Never include anything derived from screen *contents*.
    var description: String {
        "\(name) [id \(id)] \(Int(bounds.width))×\(Int(bounds.height))pt "
            + "@\(scaleFactor)x = \(pixelWidth)×\(pixelHeight)px "
            + "origin (\(Int(bounds.origin.x)), \(Int(bounds.origin.y)))"
    }
}
