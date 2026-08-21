import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Geometry derived by `DisplayInfo` and `CapturedScreen`, tested against
/// hand-built configurations so no assertion depends on the development Mac.
@Suite("Display geometry")
struct DisplayGeometryTests {

    private func display(
        bounds: CGRect,
        scale: CGFloat,
        id: CGDirectDisplayID = 1
    ) -> DisplayInfo {
        DisplayInfo(id: id, name: "Test Display", bounds: bounds, scaleFactor: scale)
    }

    @Test("Pixel size is points multiplied by the display's own scale")
    func pixelSizeFollowsScale() {
        let retina = display(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2)
        #expect(retina.pixelWidth == 3456)
        #expect(retina.pixelHeight == 2234)

        let standard = display(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 1)
        #expect(standard.pixelWidth == 1920)
        #expect(standard.pixelHeight == 1080)
    }

    @Test("Only the display at the global origin is primary")
    func primaryDetection() {
        #expect(display(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2).isPrimary)
        #expect(!display(bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080), scale: 1).isPrimary)
        #expect(!display(bounds: CGRect(x: 0, y: -1080, width: 1920, height: 1080), scale: 1).isPrimary)
    }

    @Test("Global origin is exposed straight from the bounds, negatives included")
    func globalOrigin() {
        let above = display(bounds: CGRect(x: 0, y: -1080, width: 1920, height: 1080), scale: 1)
        #expect(above.globalOrigin == CGPoint(x: 0, y: -1080))

        let left = display(bounds: CGRect(x: -2560, y: 0, width: 2560, height: 1440), scale: 2)
        #expect(left.globalOrigin == CGPoint(x: -2560, y: 0))
    }

    @Test("Mixed scale factors across displays are each reported correctly")
    func mixedScaleFactors() {
        let retina = display(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2, id: 1)
        let external = display(bounds: CGRect(x: 1728, y: 0, width: 2560, height: 1440), scale: 1, id: 2)

        // The point of the test: one display's scale must not be applied to another.
        #expect(retina.pixelWidth == 3456)
        #expect(external.pixelWidth == 2560)
    }

    @Test("Effective scale is measured from the image, not assumed")
    func effectiveScaleFromImage() throws {
        let info = display(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2)

        let native = try makeCapture(width: 3456, height: 2234, display: info)
        #expect(native.effectiveScale.width == 2.0)
        #expect(native.isNativeResolution)

        // A capture that came back smaller than the display's native pixels must
        // report the scale it actually has, and must not claim to be native.
        let resized = try makeCapture(width: 1728, height: 1117, display: info)
        #expect(resized.effectiveScale.width == 1.0)
        #expect(!resized.isNativeResolution)
    }

    @Test("A capture's mapper matches the capture's real dimensions")
    func mapperMatchesCapture() throws {
        let info = display(bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080), scale: 1)
        let capture = try makeCapture(width: 1920, height: 1080, display: info)
        let mapper = capture.coordinateMapper(primaryDisplayHeight: 1117)

        #expect(mapper.displayBounds == info.bounds)
        #expect(mapper.imagePixelSize == CGSize(width: 1920, height: 1080))
        #expect(mapper.globalPoint(fromImagePixel: .zero) == CGPoint(x: -1920, y: 0))
    }

    /// A blank in-memory image of an exact size. Only its dimensions matter.
    private func makeCapture(width: Int, height: Int, display: DisplayInfo) throws -> CapturedScreen {
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            )
        )
        let image = try #require(context.makeImage())
        return CapturedScreen(image: image, display: display, capturedAt: Date())
    }
}
