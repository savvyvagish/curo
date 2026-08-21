import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Bubble placement must never cover the target and never leave the display.
/// Both are pure geometry, so every edge case is testable without a screen —
/// including the display arrangements this machine does not have.
@Suite("Bubble placement")
struct BubblePlacementTests {

    private let display = CGSize(width: 1470, height: 956)
    private let bubble = CGSize(width: 300, height: 80)

    private func place(_ target: CGRect, display: CGSize? = nil) -> BubblePlacement.Result {
        BubblePlacement.place(
            targetFrame: target,
            bubbleSize: bubble,
            displaySize: display ?? self.display
        )
    }

    @Test("A centred target puts the bubble above it")
    func centredPrefersAbove() {
        let result = place(CGRect(x: 700, y: 450, width: 120, height: 40))
        #expect(result.side == .above)
        #expect(result.frame.maxY <= 450)
    }

    @Test("A target near the top pushes the bubble below")
    func topFlipsBelow() {
        // No room above: the bubble would run off the top edge.
        let result = place(CGRect(x: 700, y: 10, width: 120, height: 40))
        #expect(result.side == .below)
        #expect(result.frame.minY >= 50)
    }

    @Test("A target near the bottom keeps the bubble above")
    func bottomStaysAbove() {
        let result = place(CGRect(x: 700, y: 900, width: 120, height: 40))
        #expect(result.side == .above)
        #expect(result.frame.maxY <= 900)
    }

    @Test("A tall target with no vertical room goes to a side")
    func noVerticalRoomGoesSideways() {
        // Spans almost the full height, so neither above nor below fits.
        let result = place(CGRect(x: 700, y: 20, width: 120, height: 900))
        #expect(result.side == .leftOf || result.side == .rightOf)
    }

    @Test("A tall target hard against the left edge goes right")
    func tallAtLeftEdgeGoesRight() {
        let result = place(CGRect(x: 4, y: 20, width: 120, height: 900))
        #expect(result.side == .rightOf)
        #expect(result.frame.minX >= 124)
    }

    @Test("The bubble never leaves the display, wherever the target is")
    func alwaysOnScreen() {
        let corners = [
            CGRect(x: 0, y: 0, width: 60, height: 30),                    // top-left
            CGRect(x: 1410, y: 0, width: 60, height: 30),                 // top-right
            CGRect(x: 0, y: 926, width: 60, height: 30),                  // bottom-left
            CGRect(x: 1410, y: 926, width: 60, height: 30),               // bottom-right
            CGRect(x: 735, y: 478, width: 2, height: 2),                  // tiny, centred
            CGRect(x: 20, y: 20, width: 1430, height: 916),               // nearly full screen
        ]

        for target in corners {
            let frame = place(target).frame
            #expect(frame.minX >= 0, "ran off the left for \(target)")
            #expect(frame.minY >= 0, "ran off the top for \(target)")
            #expect(frame.maxX <= display.width, "ran off the right for \(target)")
            #expect(frame.maxY <= display.height, "ran off the bottom for \(target)")
        }
    }

    @Test("The bubble does not cover the target when there is room to avoid it")
    func doesNotCoverTarget() {
        let targets = [
            CGRect(x: 700, y: 450, width: 120, height: 40),
            CGRect(x: 700, y: 10, width: 120, height: 40),
            CGRect(x: 700, y: 900, width: 120, height: 40),
            CGRect(x: 10, y: 450, width: 120, height: 40),
            CGRect(x: 1340, y: 450, width: 120, height: 40),
        ]
        for target in targets {
            #expect(!place(target).frame.intersects(target), "overlapped \(target)")
        }
    }

    @Test("A small display still gets a placement inside it")
    func smallDisplay() {
        let small = CGSize(width: 800, height: 600)
        let frame = place(CGRect(x: 350, y: 280, width: 100, height: 40), display: small).frame
        #expect(frame.minX >= 0 && frame.minY >= 0)
        #expect(frame.maxX <= small.width && frame.maxY <= small.height)
    }
}

/// Presentation geometry: the model's normalised box has to become a
/// display-local frame correctly on every display arrangement, not just one at
/// the origin.
@Suite("Guidance presentation")
struct GuidancePresentationTests {

    private func presentation(
        displayBounds: CGRect,
        scale: CGFloat,
        normalized: CGRect,
        cursor: CGPoint? = nil
    ) throws -> GuidancePresentation {
        let display = DisplayInfo(
            id: 1, name: "Test", bounds: displayBounds, scaleFactor: scale
        )
        let pixelSize = CGSize(
            width: displayBounds.width * scale,
            height: displayBounds.height * scale
        )
        let context = try #require(
            CGContext(
                data: nil, width: Int(pixelSize.width), height: Int(pixelSize.height),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            )
        )
        let capture = CapturedScreen(
            image: try #require(context.makeImage()), display: display, capturedAt: Date()
        )
        let mapper = capture.coordinateMapper(primaryDisplayHeight: 956)
        let target = ScreenTarget(
            label: "Sign in", semanticDescription: "the sign in button",
            normalizedBounds: normalized
        )
        let analysis = ScreenAnalysis(
            taskState: .needsAction,
            screenSummary: "A page.",
            goalInterpretation: "Log in.",
            nextStep: ScreenAnalysis.NextStep(instruction: "Click Sign in.", target: target),
            confidence: 0.95, message: nil, modelIdentifier: "test", duration: 1
        )
        return try #require(
            GuidancePresentation.make(
                analysis: analysis, capture: capture, mapper: mapper, cursorGlobalPoint: cursor
            )
        )
    }

    @Test("A Retina display maps the box to display-local points")
    func retinaMapping() throws {
        let result = try presentation(
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            scale: 2,
            normalized: CGRect(x: 0.5, y: 0.25, width: 0.1, height: 0.05)
        )
        // Display-local points are the normalised fraction of the POINT size,
        // not the pixel size — a missing Retina divide would double these.
        #expect(abs(result.targetFrame.minX - 735) < 0.01)
        #expect(abs(result.targetFrame.minY - 239) < 0.01)
        #expect(abs(result.targetFrame.width - 147) < 0.01)
    }

    @Test("A display at a negative origin still produces local frames from zero")
    func negativeOriginDisplay() throws {
        let result = try presentation(
            displayBounds: CGRect(x: -1920, y: -1080, width: 1920, height: 1080),
            scale: 1,
            normalized: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1)
        )
        // Local frames are relative to the display, so they stay positive even
        // though the display itself sits at negative global coordinates.
        #expect(abs(result.targetFrame.minX - 960) < 0.01)
        #expect(abs(result.targetFrame.minY - 540) < 0.01)

        // The global frame keeps the negative offset.
        #expect(abs(result.targetGlobalFrame.minX - (-960)) < 0.01)
        #expect(abs(result.targetGlobalFrame.minY - (-540)) < 0.01)
    }

    @Test("The pointer rests off the target, not on it")
    func pointerAvoidsTarget() throws {
        let result = try presentation(
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            scale: 2,
            normalized: CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.05)
        )
        #expect(!result.targetFrame.contains(result.pointerRestPoint))
    }

    @Test("The pointer flips above a target at the bottom edge")
    func pointerFlipsAtBottom() {
        let target = CGRect(x: 700, y: 930, width: 120, height: 20)
        let rest = GuidancePresentation.pointerRest(
            for: target, in: CGSize(width: 1470, height: 956)
        )
        #expect(rest.y < target.minY, "should sit above a target pinned to the bottom")
    }

    @Test("The pointer starts from the cursor when the cursor is on that display")
    func startsFromCursorOnSameDisplay() throws {
        let result = try presentation(
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            scale: 2,
            normalized: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.05),
            cursor: CGPoint(x: 200, y: 300)
        )
        #expect(result.pointerStartPoint == CGPoint(x: 200, y: 300))
    }

    @Test("A cursor on another display does not drag the start point off-screen")
    func ignoresCursorOnOtherDisplay() throws {
        let result = try presentation(
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            scale: 2,
            normalized: CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.05),
            // Far away, on a display that is not this one.
            cursor: CGPoint(x: -900, y: -400)
        )
        #expect(result.pointerStartPoint.x >= 0)
        #expect(result.pointerStartPoint.y >= 0)
        #expect(result.pointerStartPoint.y <= 956)
    }

    @Test("No target means no guidance rather than a guessed position")
    func noTargetNoGuidance() throws {
        let display = DisplayInfo(
            id: 1, name: "Test",
            bounds: CGRect(x: 0, y: 0, width: 1470, height: 956), scaleFactor: 2
        )
        let context = try #require(
            CGContext(data: nil, width: 2940, height: 1912, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        )
        let capture = CapturedScreen(
            image: try #require(context.makeImage()), display: display, capturedAt: Date()
        )
        let analysis = ScreenAnalysis(
            taskState: .blocked,
            screenSummary: "A page.", goalInterpretation: "Log in.",
            nextStep: nil, confidence: 0.9,
            message: "Not visible.", modelIdentifier: "test", duration: 1
        )
        #expect(
            GuidancePresentation.make(
                analysis: analysis, capture: capture,
                mapper: capture.coordinateMapper(primaryDisplayHeight: 956),
                cursorGlobalPoint: nil
            ) == nil
        )
    }
}

/// The state machine must not allow contradictory combinations.
@Suite("Guidance state")
struct GuidanceSessionTests {

    private func makePresentation() -> GuidancePresentation {
        GuidancePresentation(
            displayID: 1,
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            targetFrame: CGRect(x: 100, y: 100, width: 80, height: 30),
            pointerRestPoint: CGPoint(x: 120, y: 150),
            pointerStartPoint: CGPoint(x: 300, y: 400),
            instruction: "Click Sign in.",
            interaction: .click,
            targetLabel: "Sign in",
            targetGlobalFrame: CGRect(x: 100, y: 100, width: 80, height: 30),
            // Click guidance has one anchor; a destination would be meaningless.
            endTargetFrame: nil,
            endTargetGlobalFrame: nil
        )
    }

    @Test("Starts idle and becomes active on presentation")
    func lifecycle() {
        let session = GuidanceSession()
        #expect(session.state == .idle)
        #expect(!session.state.isActive)

        session.present(makePresentation())
        #expect(session.state.isActive)
        #expect(session.state.presentation != nil)

        session.dismiss()
        #expect(session.state == .idle)
        #expect(session.state.presentation == nil)
    }

    @Test("Dismissing when idle is a no-op, not a spurious transition")
    func dismissWhenIdle() {
        let session = GuidanceSession()
        var changes = 0
        session.onStateChange = { _ in changes += 1 }
        session.dismiss()
        #expect(changes == 0)
    }

    @Test("Analysing keeps the presentation so the bubble does not move")
    func analysingRetainsPresentation() {
        let session = GuidanceSession()
        session.present(makePresentation())
        session.beginAnalysing()

        // The overlay stays anchored to the same target: only the pointer
        // withdraws and the text changes.
        #expect(session.state == .analysing(makePresentation()))
        #expect(session.state.presentation?.targetLabel == "Sign in")
        #expect(session.state.isActive)
    }

    @Test("Analysing with nothing on screen is a no-op")
    func analysingWhenIdle() {
        let session = GuidanceSession()
        var changes = 0
        session.onStateChange = { _ in changes += 1 }
        session.beginAnalysing()
        #expect(session.state == .idle)
        #expect(changes == 0, "there is no guidance to reinterpret")
    }

    @Test("A second click while already analysing does not re-present")
    func analysingIsIdempotent() {
        let session = GuidanceSession()
        session.present(makePresentation())

        var changes = 0
        session.onStateChange = { _ in changes += 1 }
        session.beginAnalysing()
        session.beginAnalysing()

        // Both the click and the follow-up `.analysing` task state route here,
        // so this must not redraw the overlay twice.
        #expect(changes == 1)
    }

    @Test("New guidance replaces the analysing state")
    func guidanceFollowsAnalysing() {
        let session = GuidanceSession()
        session.present(makePresentation())
        session.beginAnalysing()
        session.present(makePresentation())
        #expect(session.state == .guiding(makePresentation()))
    }

    @Test("A new target replaces the old one")
    func replacesTarget() {
        let session = GuidanceSession()
        session.present(makePresentation())

        var second = makePresentation()
        second = GuidancePresentation(
            displayID: 2, displayBounds: second.displayBounds,
            targetFrame: CGRect(x: 500, y: 500, width: 40, height: 40),
            pointerRestPoint: second.pointerRestPoint,
            pointerStartPoint: second.pointerStartPoint,
            instruction: "Click Continue.", interaction: .click, targetLabel: "Continue",
            targetGlobalFrame: second.targetGlobalFrame,
            endTargetFrame: nil, endTargetGlobalFrame: nil
        )
        session.present(second)

        #expect(session.state.presentation?.targetLabel == "Continue")
        #expect(session.state.presentation?.displayID == 2)
    }
}
