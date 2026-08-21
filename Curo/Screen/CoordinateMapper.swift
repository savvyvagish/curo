import CoreGraphics
import Foundation

/// Converts points between the coordinate spaces Curo has to reconcile.
///
/// There are four, and conflating any two of them produces guidance that points
/// at the wrong place — usually only on a second display, or only on a
/// non-Retina panel, which is exactly the kind of bug that survives to release.
///
/// ```
///  1. Image pixels          origin top-left of the captured image, Y down,
///                           unit = pixel. A 2x display yields an image twice
///                           the display's point size.
///
///  2. Display-local points  origin top-left of *this* display, Y down,
///                           unit = point.
///
///  3. Global CG points      origin top-left of the PRIMARY display, Y down.
///                           What CGDisplayBounds and ScreenCaptureKit report.
///                           Origins may be negative.
///
///  4. Global AppKit points  origin bottom-left of the PRIMARY display, Y UP.
///                           What NSScreen.frame, NSEvent.mouseLocation and
///                           window positioning use.
/// ```
///
/// The type is a pure value with no dependency on a live display, so every
/// arrangement — negative origins, mixed scale factors, stacked vertically or
/// horizontally — can be tested without the hardware attached.
struct CoordinateMapper: Equatable, Sendable {

    /// The captured display's bounds in global CoreGraphics points.
    let displayBounds: CGRect

    /// The size of the image actually captured, in pixels.
    let imagePixelSize: CGSize

    /// Height in points of the primary display — the display at the global
    /// origin. This is the pivot for flipping between CG and AppKit space, and
    /// it is *not* necessarily the height of the display being captured.
    let primaryDisplayHeight: CGFloat

    init(displayBounds: CGRect, imagePixelSize: CGSize, primaryDisplayHeight: CGFloat) {
        self.displayBounds = displayBounds
        self.imagePixelSize = imagePixelSize
        self.primaryDisplayHeight = primaryDisplayHeight
    }

    // MARK: - Scale

    /// Pixels per point, derived from the image that actually arrived rather
    /// than from the display's advertised scale factor.
    ///
    /// The two normally agree, but a capture configured at a different
    /// resolution would make the advertised factor a lie. X and Y are kept
    /// separate so a non-uniformly resized capture still maps correctly.
    var pixelsPerPoint: CGSize {
        guard displayBounds.width > 0, displayBounds.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        return CGSize(
            width: imagePixelSize.width / displayBounds.width,
            height: imagePixelSize.height / displayBounds.height
        )
    }

    // MARK: - Image pixels ↔ display-local points

    func displayLocalPoint(fromImagePixel pixel: CGPoint) -> CGPoint {
        let scale = pixelsPerPoint
        guard scale.width != 0, scale.height != 0 else { return .zero }
        return CGPoint(x: pixel.x / scale.width, y: pixel.y / scale.height)
    }

    func imagePixel(fromDisplayLocal point: CGPoint) -> CGPoint {
        let scale = pixelsPerPoint
        return CGPoint(x: point.x * scale.width, y: point.y * scale.height)
    }

    // MARK: - Display-local points ↔ global CG points

    /// Both spaces run Y downward, so this is a pure translation by the
    /// display's origin — no flip involved.
    func globalPoint(fromDisplayLocal point: CGPoint) -> CGPoint {
        CGPoint(x: displayBounds.minX + point.x, y: displayBounds.minY + point.y)
    }

    func displayLocalPoint(fromGlobal point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - displayBounds.minX, y: point.y - displayBounds.minY)
    }

    // MARK: - Global CG points ↔ global AppKit points

    /// Flips the Y axis about the primary display's height.
    ///
    /// X is unchanged: both spaces share the same horizontal origin and
    /// direction. Only Y differs, and it differs for *every* display, not just
    /// the primary one.
    func appKitPoint(fromGlobal point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    /// The flip is its own inverse, but both directions are named so call sites
    /// state which way they are going.
    func globalPoint(fromAppKit point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryDisplayHeight - point.y)
    }

    /// Rects need the rect's own height taken into account: flipping the origin
    /// alone would place the rect a full height away from where it belongs,
    /// because the origin corner changes from top-left to bottom-left.
    func appKitRect(fromGlobal rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryDisplayHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    func globalRect(fromAppKit rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryDisplayHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    // MARK: - Image pixels ↔ global spaces

    func globalPoint(fromImagePixel pixel: CGPoint) -> CGPoint {
        globalPoint(fromDisplayLocal: displayLocalPoint(fromImagePixel: pixel))
    }

    func imagePixel(fromGlobal point: CGPoint) -> CGPoint {
        imagePixel(fromDisplayLocal: displayLocalPoint(fromGlobal: point))
    }

    func appKitPoint(fromImagePixel pixel: CGPoint) -> CGPoint {
        appKitPoint(fromGlobal: globalPoint(fromImagePixel: pixel))
    }

    func imagePixel(fromAppKit point: CGPoint) -> CGPoint {
        imagePixel(fromGlobal: globalPoint(fromAppKit: point))
    }

    // MARK: - Queries

    /// Whether a global CG point falls on the display this mapper describes.
    func containsGlobalPoint(_ point: CGPoint) -> Bool {
        displayBounds.contains(point)
    }
}
