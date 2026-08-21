import CoreGraphics
import Testing

@testable import Curo

/// Coordinate conversion is the part of the screen layer most likely to be
/// subtly wrong, and the part where being wrong is invisible until Curo points
/// at the wrong place on someone else's monitor arrangement.
///
/// These deliberately do **not** rely on the development Mac's own display
/// setup: every configuration is constructed by hand, so arrangements this
/// machine does not have are still covered.
@Suite("CoordinateMapper")
struct CoordinateMapperTests {

    // Representative geometries. A 2x Retina laptop, a 1x external, and a
    // fractional-scale display, none of which are assumed to be present.
    private static let retinaLaptop = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private static let retinaPixels = CGSize(width: 3456, height: 2234)

    // MARK: - Retina scaling

    @Test("Image pixels convert to display points at the display's real scale")
    func retinaScaling() {
        let mapper = CoordinateMapper(
            displayBounds: Self.retinaLaptop,
            imagePixelSize: Self.retinaPixels,
            primaryDisplayHeight: Self.retinaLaptop.height
        )

        #expect(mapper.pixelsPerPoint.width == 2.0)
        #expect(mapper.pixelsPerPoint.height == 2.0)

        // The far corner in pixels must be the far corner in points, not twice it.
        let bottomRight = mapper.displayLocalPoint(
            fromImagePixel: CGPoint(x: 3456, y: 2234)
        )
        #expect(bottomRight.x == 1728)
        #expect(bottomRight.y == 1117)
    }

    @Test("A non-Retina display maps 1:1")
    func nonRetinaScaling() {
        let bounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 1920, height: 1080),
            primaryDisplayHeight: bounds.height
        )

        #expect(mapper.pixelsPerPoint.width == 1.0)
        let point = mapper.displayLocalPoint(fromImagePixel: CGPoint(x: 960, y: 540))
        #expect(point == CGPoint(x: 960, y: 540))
    }

    @Test("Scale is taken from the actual image, not the display's nominal size")
    func resizedCaptureStillMapsCorrectly() {
        // A capture delivered at half the display's native pixel size: the
        // mapper must follow the image it was given rather than assume 2x.
        let mapper = CoordinateMapper(
            displayBounds: Self.retinaLaptop,
            imagePixelSize: CGSize(width: 1728, height: 1117),
            primaryDisplayHeight: Self.retinaLaptop.height
        )

        #expect(mapper.pixelsPerPoint.width == 1.0)
        let bottomRight = mapper.displayLocalPoint(fromImagePixel: CGPoint(x: 1728, y: 1117))
        #expect(bottomRight.x == 1728)
        #expect(bottomRight.y == 1117)
    }

    @Test("A fractional scale factor maps without drift")
    func fractionalScaling() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 2268, height: 1473), // 1.5x
            primaryDisplayHeight: bounds.height
        )

        #expect(abs(mapper.pixelsPerPoint.width - 1.5) < 0.0001)
        let centre = mapper.displayLocalPoint(fromImagePixel: CGPoint(x: 1134, y: 736.5))
        #expect(abs(centre.x - 756) < 0.0001)
        #expect(abs(centre.y - 491) < 0.0001)
    }

    // MARK: - Y-axis direction

    @Test("The image's top-left is the top of the screen in AppKit space")
    func topLeftMapsToScreenTop() {
        let mapper = CoordinateMapper(
            displayBounds: Self.retinaLaptop,
            imagePixelSize: Self.retinaPixels,
            primaryDisplayHeight: Self.retinaLaptop.height
        )

        // CG space counts down from the top, so the image origin is CG y = 0.
        let globalTopLeft = mapper.globalPoint(fromImagePixel: .zero)
        #expect(globalTopLeft == CGPoint(x: 0, y: 0))

        // AppKit counts up from the bottom, so the same point is at full height.
        let appKitTopLeft = mapper.appKitPoint(fromImagePixel: .zero)
        #expect(appKitTopLeft == CGPoint(x: 0, y: 1117))
    }

    @Test("The image's bottom edge is AppKit y = 0 on the primary display")
    func bottomLeftMapsToScreenBottom() {
        let mapper = CoordinateMapper(
            displayBounds: Self.retinaLaptop,
            imagePixelSize: Self.retinaPixels,
            primaryDisplayHeight: Self.retinaLaptop.height
        )

        let appKit = mapper.appKitPoint(fromImagePixel: CGPoint(x: 0, y: 2234))
        #expect(appKit == CGPoint(x: 0, y: 0))
    }

    // MARK: - Negative origins

    @Test("A display left of the primary has a negative X origin")
    func displayToTheLeft() {
        let bounds = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 1920, height: 1080),
            primaryDisplayHeight: 1117
        )

        // The image's top-left sits 1920pt left of the primary's top-left.
        let global = mapper.globalPoint(fromImagePixel: .zero)
        #expect(global == CGPoint(x: -1920, y: 0))

        // Its own centre is still its own centre in display-local terms.
        let local = mapper.displayLocalPoint(fromImagePixel: CGPoint(x: 960, y: 540))
        #expect(local == CGPoint(x: 960, y: 540))
    }

    @Test("A display above the primary has a negative Y origin")
    func displayAbove() {
        // Stacked vertically: this display's bottom edge touches the primary's top.
        let bounds = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 3840, height: 2160), // 2x
            primaryDisplayHeight: 1117
        )

        let globalTop = mapper.globalPoint(fromImagePixel: .zero)
        #expect(globalTop == CGPoint(x: 0, y: -1080))

        // In AppKit the display sits entirely above the primary, so its top is
        // higher than the primary's full height.
        let appKitTop = mapper.appKitPoint(fromImagePixel: .zero)
        #expect(appKitTop == CGPoint(x: 0, y: 1117 + 1080))

        // Its bottom edge meets the primary's top edge exactly.
        let appKitBottom = mapper.appKitPoint(fromImagePixel: CGPoint(x: 0, y: 2160))
        #expect(appKitBottom == CGPoint(x: 0, y: 1117))
    }

    @Test("A display below the primary has a positive Y origin")
    func displayBelow() {
        let bounds = CGRect(x: 0, y: 1117, width: 1920, height: 1080)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 1920, height: 1080),
            primaryDisplayHeight: 1117
        )

        // Below the primary means negative AppKit Y — the axis runs upward.
        let appKitTop = mapper.appKitPoint(fromImagePixel: .zero)
        #expect(appKitTop == CGPoint(x: 0, y: 0))

        let appKitBottom = mapper.appKitPoint(fromImagePixel: CGPoint(x: 0, y: 1080))
        #expect(appKitBottom == CGPoint(x: 0, y: -1080))
    }

    @Test("A display up and to the left has both origins negative")
    func displayAboveAndLeft() {
        let bounds = CGRect(x: -2560, y: -1440, width: 2560, height: 1440)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 2560, height: 1440),
            primaryDisplayHeight: 1117
        )

        let global = mapper.globalPoint(fromImagePixel: CGPoint(x: 100, y: 100))
        #expect(global == CGPoint(x: -2460, y: -1340))

        let appKit = mapper.appKitPoint(fromImagePixel: CGPoint(x: 100, y: 100))
        #expect(appKit == CGPoint(x: -2460, y: 1117 + 1340))
    }

    // MARK: - Round trips

    @Test("Every corner survives a round trip through global coordinates")
    func roundTripThroughGlobal() {
        let configurations: [(CGRect, CGSize)] = [
            (Self.retinaLaptop, Self.retinaPixels),
            (CGRect(x: -1920, y: 0, width: 1920, height: 1080), CGSize(width: 1920, height: 1080)),
            (CGRect(x: 0, y: -1440, width: 2560, height: 1440), CGSize(width: 5120, height: 2880)),
            (CGRect(x: 1728, y: 300, width: 1920, height: 1080), CGSize(width: 1920, height: 1080)),
        ]

        for (bounds, pixels) in configurations {
            let mapper = CoordinateMapper(
                displayBounds: bounds,
                imagePixelSize: pixels,
                primaryDisplayHeight: 1117
            )

            let corners = [
                CGPoint.zero,
                CGPoint(x: pixels.width, y: 0),
                CGPoint(x: 0, y: pixels.height),
                CGPoint(x: pixels.width, y: pixels.height),
                CGPoint(x: pixels.width / 2, y: pixels.height / 2),
            ]

            for corner in corners {
                let global = mapper.globalPoint(fromImagePixel: corner)
                let back = mapper.imagePixel(fromGlobal: global)
                #expect(abs(back.x - corner.x) < 0.0001, "x round trip for \(bounds)")
                #expect(abs(back.y - corner.y) < 0.0001, "y round trip for \(bounds)")

                let appKit = mapper.appKitPoint(fromImagePixel: corner)
                let backFromAppKit = mapper.imagePixel(fromAppKit: appKit)
                #expect(abs(backFromAppKit.x - corner.x) < 0.0001, "x AppKit round trip")
                #expect(abs(backFromAppKit.y - corner.y) < 0.0001, "y AppKit round trip")
            }
        }
    }

    // MARK: - Rects

    @Test("Rect conversion accounts for the origin corner changing")
    func rectFlipUsesTheFarEdge() {
        let mapper = CoordinateMapper(
            displayBounds: Self.retinaLaptop,
            imagePixelSize: Self.retinaPixels,
            primaryDisplayHeight: Self.retinaLaptop.height
        )

        // A 100pt box at the very top-left of the primary display.
        let cgRect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let appKitRect = mapper.appKitRect(fromGlobal: cgRect)

        // Flipping the origin alone would put it at y = 1117, a full box height
        // too high; the bottom edge is what lands at 1117 - 100.
        #expect(appKitRect == CGRect(x: 0, y: 1017, width: 100, height: 100))
        #expect(mapper.globalRect(fromAppKit: appKitRect) == cgRect)
    }

    @Test("Rect round trips survive non-integer coordinates")
    func rectRoundTripWithRealisticValues() {
        // The integer case above is exact, which hides how the Y flip behaves on
        // real model output: a normalised box scaled by an odd pixel size gives
        // values that cannot be represented exactly. The flip subtracts in a
        // different order each direction, so the result lands an ULP or two away
        // — correct, but not bit-identical. Asserting `==` on values like these
        // would fail for reasons that have nothing to do with correctness.
        let mapper = CoordinateMapper(
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            imagePixelSize: CGSize(width: 2940, height: 1912),
            primaryDisplayHeight: 956
        )

        let awkward = CGRect(x: 72.03, y: 80.9732, width: 21.021, height: 23.9956)
        let appKit = mapper.appKitRect(fromGlobal: awkward)
        let back = mapper.globalRect(fromAppKit: appKit)

        let delta = max(
            abs(back.minX - awkward.minX), abs(back.minY - awkward.minY),
            abs(back.width - awkward.width), abs(back.height - awkward.height)
        )
        // Sub-nanometre in screen terms: ~1e-14 points is far below one pixel.
        #expect(delta < 1e-9, "round trip drifted by \(delta) points")
    }

    // MARK: - Containment

    @Test("Containment is judged in global coordinates")
    func containment() {
        let bounds = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let mapper = CoordinateMapper(
            displayBounds: bounds,
            imagePixelSize: CGSize(width: 1920, height: 1080),
            primaryDisplayHeight: 1117
        )

        #expect(mapper.containsGlobalPoint(CGPoint(x: -1000, y: 500)))
        #expect(!mapper.containsGlobalPoint(CGPoint(x: 500, y: 500)))
    }

    // MARK: - Degenerate input

    @Test("A zero-sized display does not divide by zero")
    func zeroSizedDisplayIsSafe() {
        let mapper = CoordinateMapper(
            displayBounds: .zero,
            imagePixelSize: .zero,
            primaryDisplayHeight: 0
        )

        #expect(mapper.pixelsPerPoint == CGSize(width: 1, height: 1))
        #expect(mapper.displayLocalPoint(fromImagePixel: CGPoint(x: 10, y: 10)) == CGPoint(x: 10, y: 10))
    }
}
