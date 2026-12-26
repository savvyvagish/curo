import CoreGraphics
import Foundation

/// One screenshot, together with everything needed to interpret it.
///
/// The invariant this type exists to enforce: **an image never travels without
/// the geometry that gives its pixels meaning.** A bare `CGImage` cannot answer
/// "which display did this come from, and where on screen is pixel (x, y)?", and
/// a later phase handing such an image to a vision model would have no honest
/// way to turn a result back into a screen location.
///
/// Screen content is sensitive. Instances are held in memory only for as long as
/// the current operation needs them: nothing here writes to disk, and nothing
/// derived from pixel data is ever logged.
struct CapturedScreen {

    /// The captured pixels.
    let image: CGImage

    /// The display this was captured from, including its global geometry.
    let display: DisplayInfo

    /// When the capture was taken. Later phases need this to reason about
    /// whether a capture still reflects the screen.
    let capturedAt: Date

    /// Invalidated by pause or screen unavailability; never serialized.
    let privacyGeneration: UUID?

    init(image: CGImage, display: DisplayInfo, capturedAt: Date, privacyGeneration: UUID? = nil) {
        self.privacyGeneration = privacyGeneration
        self.image = image
        self.display = display
        self.capturedAt = capturedAt
    }

    /// Dimensions of the image that actually arrived.
    ///
    /// Read from the image rather than computed from the display's scale
    /// factor, so that a capture delivered at an unexpected size is described
    /// truthfully instead of being mapped with a wrong assumption.
    var pixelWidth: Int { image.width }
    var pixelHeight: Int { image.height }
    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }

    /// The scale actually achieved, which may differ from
    /// `display.scaleFactor` if the capture was resized.
    var effectiveScale: CGSize {
        guard display.bounds.width > 0, display.bounds.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        return CGSize(
            width: CGFloat(pixelWidth) / display.bounds.width,
            height: CGFloat(pixelHeight) / display.bounds.height
        )
    }

    /// True when the capture came back at exactly the display's native pixel
    /// size. Worth surfacing in diagnostics: a false here means every coordinate
    /// derived from this image depends on the resize being handled correctly.
    var isNativeResolution: Bool {
        pixelWidth == display.pixelWidth && pixelHeight == display.pixelHeight
    }

    /// A mapper for turning this image's pixels into screen coordinates.
    ///
    /// - Parameter primaryDisplayHeight: height in points of the display at the
    ///   global origin, needed only for the AppKit conversions.
    func coordinateMapper(primaryDisplayHeight: CGFloat) -> CoordinateMapper {
        CoordinateMapper(
            displayBounds: display.bounds,
            imagePixelSize: pixelSize,
            primaryDisplayHeight: primaryDisplayHeight
        )
    }
}
