import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Gemini emits `[ymin, xmin, ymax, xmax]` normalised 0–1000 — Y first, and not
/// 0–1. Both differences are easy to miss and produce targets that are subtly,
/// confidently wrong, so the conversion is pinned here.
///
/// These assertions are unchanged from Phase 2 apart from the call site moving
/// into the Gemini adapter: the decoding behaviour itself must not drift.
@Suite("ScreenTarget")
struct ScreenTargetTests {

    private func target(_ box: [Int]) -> ScreenTarget? {
        GeminiTargetDecoder.decode(box: box, label: "Test", semanticDescription: "Test element")
    }

    @Test("Gemini's Y-first box becomes an x-first normalised rect")
    func reordersAxes() throws {
        // ymin 100, xmin 200, ymax 300, xmax 600 — deliberately asymmetric so a
        // swapped axis cannot pass by coincidence.
        let result = try #require(target([100, 200, 300, 600]))

        #expect(abs(result.normalizedBounds.minX - 0.2) < 0.0001)
        #expect(abs(result.normalizedBounds.minY - 0.1) < 0.0001)
        #expect(abs(result.normalizedBounds.width - 0.4) < 0.0001)
        #expect(abs(result.normalizedBounds.height - 0.2) < 0.0001)
    }

    @Test("A top-right element stays in the top right")
    func topRightStaysTopRight() throws {
        // The Gmail profile picture case: high X, low Y.
        let result = try #require(target([20, 900, 90, 980]))

        #expect(result.normalizedBounds.midX > 0.9, "should be near the right edge")
        #expect(result.normalizedBounds.midY < 0.1, "should be near the top edge")
    }

    @Test("The full range maps to the whole image")
    func fullRange() throws {
        let result = try #require(target([0, 0, 1000, 1000]))
        #expect(result.normalizedBounds == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test("Malformed boxes produce no target rather than a wrong one")
    func rejectsMalformed() {
        #expect(target([]) == nil)
        #expect(target([1, 2, 3]) == nil)
        #expect(target([1, 2, 3, 4, 5]) == nil)
        // Inverted: max below min.
        #expect(target([500, 500, 100, 100]) == nil)
        // Zero area.
        #expect(target([100, 100, 100, 100]) == nil)
    }

    @Test("Slight overhang is clamped, not rejected")
    func clampsOverhang() throws {
        let result = try #require(target([-5, -5, 1005, 1005]))
        #expect(result.normalizedBounds == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test("Normalised bounds scale to the model image's pixels")
    func toImagePixels() throws {
        let result = try #require(target([100, 200, 300, 600]))
        let imageSize = CGSize(width: 2940, height: 1912)

        let frame = result.imagePixelFrame(in: imageSize)
        #expect(abs(frame.minX - 588) < 0.01)      // 0.2 × 2940
        #expect(abs(frame.minY - 191.2) < 0.01)    // 0.1 × 1912
        #expect(abs(frame.width - 1176) < 0.01)    // 0.4 × 2940
        #expect(abs(frame.height - 382.4) < 0.01)  // 0.2 × 1912

        let centre = result.imagePixelCentre(in: imageSize)
        #expect(abs(centre.x - 1176) < 0.01)
        #expect(abs(centre.y - 382.4) < 0.01)
    }

    @Test("A target maps all the way through to global display coordinates")
    func fullCoordinateChain() throws {
        // Gemini box → normalised → image pixels → Phase 1 mapper → global.
        // The display is Retina and offset, so a missing scale or a forgotten
        // origin would both show up here.
        let display = CGRect(x: -1920, y: 0, width: 1470, height: 956)
        let imageSize = CGSize(width: 2940, height: 1912) // 2x
        let mapper = CoordinateMapper(
            displayBounds: display,
            imagePixelSize: imageSize,
            primaryDisplayHeight: 956
        )

        // Dead centre of the image.
        let result = try #require(target([450, 450, 550, 550]))
        let centrePixel = result.imagePixelCentre(in: imageSize)
        #expect(abs(centrePixel.x - 1470) < 0.01)
        #expect(abs(centrePixel.y - 956) < 0.01)

        let global = mapper.globalPoint(fromImagePixel: centrePixel)
        // Centre of a display whose origin is x = -1920: -1920 + 735.
        #expect(abs(global.x - (-1185)) < 0.01)
        #expect(abs(global.y - 478) < 0.01)
    }

    @Test("An identity image transform round-trips unchanged")
    func identityTransform() {
        let transform = ImageTransform.identity
        #expect(transform.isIdentity)

        let point = CGPoint(x: 123, y: 456)
        #expect(transform.screenshotPixel(fromModelPoint: point) == point)
        #expect(transform.modelPoint(fromScreenshotPixel: point) == point)
    }

    @Test("A resized image transform converts model coordinates back to the screenshot")
    func resizedTransform() {
        // Half-size model image: a point at model (100, 50) is screenshot (200, 100).
        let transform = ImageTransform(scale: CGSize(width: 0.5, height: 0.5))
        #expect(!transform.isIdentity)

        let back = transform.screenshotPixel(fromModelPoint: CGPoint(x: 100, y: 50))
        #expect(back == CGPoint(x: 200, y: 100))

        let rect = transform.screenshotRect(
            fromModelRect: CGRect(x: 10, y: 20, width: 30, height: 40)
        )
        #expect(rect == CGRect(x: 20, y: 40, width: 60, height: 80))
    }
}

@Suite("ScreenAnalysis")
struct ScreenAnalysisTests {

    private func analysis(
        taskState: ScreenAnalysis.TaskState,
        confidence: Double,
        hasTarget: Bool
    ) -> ScreenAnalysis {
        let target = hasTarget
            ? GeminiTargetDecoder.decode(box: [10, 10, 100, 100], label: "L", semanticDescription: "D")
            : nil
        return ScreenAnalysis(
            taskState: taskState,
            screenSummary: "A screen.",
            goalInterpretation: "A goal.",
            nextStep: ScreenAnalysis.NextStep(instruction: "Do the thing.", target: target),
            confidence: confidence,
            message: nil,
            modelIdentifier: "test-model",
            duration: 0.1
        )
    }

    @Test("Confident, targeted guidance is actionable")
    func actionable() {
        #expect(analysis(taskState: .needsAction, confidence: 0.9, hasTarget: true)
            .isActionable(threshold: 0.6))
    }

    @Test("Low confidence is not presented as direction")
    func lowConfidenceIsNotActionable() {
        #expect(!analysis(taskState: .needsAction, confidence: 0.3, hasTarget: true)
            .isActionable(threshold: 0.6))
    }

    @Test("A step without a located target is not actionable")
    func missingTargetIsNotActionable() {
        #expect(!analysis(taskState: .needsAction, confidence: 0.99, hasTarget: false)
            .isActionable(threshold: 0.6))
    }

    @Test("target_not_visible is never actionable, however confident")
    func targetNotVisibleIsNotActionable() {
        #expect(!analysis(taskState: .blocked, confidence: 1.0, hasTarget: true)
            .isActionable(threshold: 0.6))
    }

    @Test("The threshold is configurable")
    func thresholdIsConfigurable() {
        let result = analysis(taskState: .needsAction, confidence: 0.5, hasTarget: true)
        #expect(!result.isActionable(threshold: 0.6))
        #expect(result.isActionable(threshold: 0.4))
    }
}

@Suite("ConversationContext")
struct ConversationContextTests {

    @Test("Turns accumulate in order")
    func accumulates() {
        let context = ConversationContext(goal: "Change my Gmail account")
            .appending(screenSummary: "Inbox", instruction: "Click profile")
            .appending(screenSummary: "Account menu", instruction: "Choose account")

        #expect(context.turns.count == 2)
        #expect(context.goal == "Change my Gmail account")
        #expect(context.promptSummary?.contains("Inbox") == true)
        #expect(context.promptSummary?.contains("Account menu") == true)
    }

    @Test("History is bounded so token cost cannot grow without limit")
    func boundedHistory() {
        var context = ConversationContext(goal: "A goal")
        for index in 0..<20 {
            context = context.appending(screenSummary: "Screen \(index)", instruction: nil)
        }

        #expect(context.turns.count == ConversationContext.maxTurns)
        // The oldest are dropped, the newest kept.
        #expect(context.turns.last?.screenSummary == "Screen 19")
        #expect(context.promptSummary?.contains("Screen 0") == false)
    }

    @Test("A fresh context contributes nothing to the prompt")
    func emptyContext() {
        #expect(ConversationContext(goal: "A goal").promptSummary == nil)
    }
}
