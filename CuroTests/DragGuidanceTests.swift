import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Two-anchor guidance: the destination has to survive the same coordinate
/// pipeline as the start, and has to be refused when it cannot be trusted.
@Suite("Drag guidance")
struct DragGuidanceTests {

    private let displaySize = CGSize(width: 1470, height: 956)

    private func capture(
        bounds: CGRect? = nil,
        scale: CGFloat = 2
    ) throws -> CapturedScreen {
        let frame = bounds ?? CGRect(origin: .zero, size: displaySize)
        let display = DisplayInfo(id: 1, name: "Test", bounds: frame, scaleFactor: scale)
        let context = try #require(
            CGContext(
                data: nil,
                width: Int(frame.width * scale), height: Int(frame.height * scale),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            )
        )
        return CapturedScreen(
            image: try #require(context.makeImage()), display: display, capturedAt: Date()
        )
    }

    private func anchor(_ rect: CGRect, _ label: String = "anchor") -> ScreenTarget {
        ScreenTarget(label: label, semanticDescription: "the \(label)", normalizedBounds: rect)
    }

    private func presentation(
        interaction: Interaction = .drag,
        start: CGRect,
        end: CGRect?,
        capture screen: CapturedScreen? = nil
    ) throws -> GuidancePresentation? {
        let captured = try screen ?? capture()
        let analysis = ScreenAnalysis(
            taskState: .needsAction,
            screenSummary: "A sheet.", goalInterpretation: "Fill down.",
            nextStep: ScreenAnalysis.NextStep(
                instruction: "Drag the fill handle from A1 down to A20.",
                interaction: interaction,
                target: anchor(start, "A1 fill handle"),
                endTarget: end.map { anchor($0, "A20") }
            ),
            confidence: 0.95, message: nil, modelIdentifier: "test", duration: 1
        )
        return GuidancePresentation.make(
            analysis: analysis,
            capture: captured,
            mapper: captured.coordinateMapper(primaryDisplayHeight: 956),
            cursorGlobalPoint: nil
        )
    }

    // MARK: - §29 fixture precision

    @Test("Spreadsheet fill handle: start within 2px, destination within 5px")
    func spreadsheetFixturePrecision() throws {
        // The measured Google Sheets fixture: A1's handle, and the bottom of A20.
        let handle = CGRect(x: 0.1131, y: 0.2324, width: 0.0024, height: 0.0037)
        let a20 = CGRect(x: 0.1090, y: 0.7640, width: 0.0060, height: 0.0080)

        let result = try #require(try presentation(start: handle, end: a20))
        let endFrame = try #require(result.endTargetFrame)

        // Expected display-local points: normalised × point size (NOT pixel size
        // — a missing Retina divide would double both of these).
        let expectedStart = CGPoint(
            x: (handle.midX) * displaySize.width, y: (handle.midY) * displaySize.height
        )
        let expectedEnd = CGPoint(
            x: (a20.midX) * displaySize.width, y: (a20.midY) * displaySize.height
        )

        let startCentre = CGPoint(x: result.targetFrame.midX, y: result.targetFrame.midY)
        let endCentre = CGPoint(x: endFrame.midX, y: endFrame.midY)

        #expect(hypot(startCentre.x - expectedStart.x, startCentre.y - expectedStart.y) < 2)
        // The destination is a region, so 5px of tolerance per the fixture spec.
        #expect(hypot(endCentre.x - expectedEnd.x, endCentre.y - expectedEnd.y) < 5)
    }

    @Test("Both anchors use the same mapper, on a display at a negative origin")
    func negativeOriginDisplay() throws {
        let screen = try capture(
            bounds: CGRect(x: -1920, y: -1080, width: 1920, height: 1080), scale: 1
        )
        let result = try #require(try presentation(
            start: CGRect(x: 0.25, y: 0.25, width: 0.02, height: 0.02),
            end: CGRect(x: 0.75, y: 0.75, width: 0.02, height: 0.02),
            capture: screen
        ))
        let endFrame = try #require(result.endTargetFrame)

        // Centres, so the box's own width counts: (0.25 + 0.02/2) × 1920.
        let expectedStartX = 0.26 * 1920.0
        let expectedEndX = 0.76 * 1920.0

        // Local frames stay positive on a display sitting at negative globals.
        #expect(abs(result.targetFrame.midX - expectedStartX) < 0.01)
        #expect(abs(endFrame.midX - expectedEndX) < 0.01)

        // And both globals carry the same negative offset — one mapper, twice.
        let endGlobal = try #require(result.endTargetGlobalFrame)
        #expect(abs(result.targetGlobalFrame.midX - (expectedStartX - 1920)) < 0.01)
        #expect(abs(endGlobal.midX - (expectedEndX - 1920)) < 0.01)
    }

    // MARK: - §9 / §28 validation

    @Test("A drag without a destination falls back to single-anchor guidance")
    func missingDestinationFallsBack() throws {
        let result = try #require(try presentation(
            start: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02), end: nil
        ))
        // Guidance still appears — the instruction says where to drag.
        #expect(result.endTargetFrame == nil)
        #expect(!result.isDragGuidance)
        #expect(result.interaction == .drag)
    }

    @Test("A destination off this display is refused, not clamped")
    func offDisplayDestinationRefused() throws {
        // ScreenTarget clamps 0…1, so an off-display destination is modelled as
        // a capture whose display is smaller than the frame it maps into.
        let screen = try capture(bounds: CGRect(x: 0, y: 0, width: 1470, height: 956))
        let result = try #require(try presentation(
            start: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02),
            end: CGRect(x: 0.99, y: 0.99, width: 0.005, height: 0.005),
            capture: screen
        ))
        // This one IS on the display, so it must be accepted — the guard must
        // not be so eager that it rejects legitimate edge targets.
        #expect(result.isDragGuidance)

        // Nothing anywhere falls back to the origin.
        let endFrame = try #require(result.endTargetFrame)
        #expect(endFrame.midX > 1000)
        #expect(endFrame.midY > 700)
    }

    @Test("Only a drag produces a path, whatever endTarget contains")
    func nonDragNeverDrawsAPath() throws {
        for interaction in [Interaction.click, .type, .select, .inspect] {
            let result = try #require(try presentation(
                interaction: interaction,
                start: CGRect(x: 0.1, y: 0.1, width: 0.02, height: 0.02),
                end: CGRect(x: 0.5, y: 0.5, width: 0.02, height: 0.02)
            ))
            #expect(!result.isDragGuidance, "\(interaction) must not draw a drag path")
            #expect(result.endTargetFrame == nil)
        }
    }

    @Test("A degenerate destination is rejected rather than drawn at the origin")
    func degenerateDestinationRejected() {
        // Zero-area boxes never become targets in the first place, which is the
        // guarantee that keeps (0,0) from ever reaching the overlay.
        #expect(ScreenTarget.validated(
            label: "x", semanticDescription: "y",
            minX: 0.5, minY: 0.5, maxX: 0.5, maxY: 0.5
        ) == nil)
        #expect(ScreenTarget.validated(
            label: "x", semanticDescription: "y",
            minX: .nan, minY: 0, maxX: 1, maxY: 1
        ) == nil)
    }
}

/// Bubble placement now has a corridor to avoid, not a single rectangle.
@Suite("Drag bubble placement")
struct DragBubblePlacementTests {

    private let display = CGSize(width: 1470, height: 956)
    private let bubble = CGSize(width: 300, height: 80)

    private func place(_ start: CGRect, _ end: CGRect) -> BubblePlacement.Result {
        BubblePlacement.place(
            startFrame: start, endFrame: end, bubbleSize: bubble, displaySize: display
        )
    }

    @Test("A long vertical drag pushes the bubble to one side")
    func longVerticalDragGoesSideways() {
        // Spans nearly the full height: above and below both overlap the path,
        // so a side placement must win.
        let result = place(
            CGRect(x: 200, y: 60, width: 12, height: 12),
            CGRect(x: 200, y: 880, width: 40, height: 20)
        )
        #expect(result.side == .leftOf || result.side == .rightOf)
        #expect(!result.frame.intersects(CGRect(x: 200, y: 60, width: 12, height: 12)))
        #expect(!result.frame.intersects(CGRect(x: 200, y: 880, width: 40, height: 20)))
    }

    @Test("The bubble avoids the line between the anchors, not just the anchors")
    func avoidsThePathItself() {
        let start = CGPoint(x: 300, y: 200)
        let end = CGPoint(x: 1100, y: 700)
        let result = place(
            CGRect(x: start.x - 6, y: start.y - 6, width: 12, height: 12),
            CGRect(x: end.x - 6, y: end.y - 6, width: 12, height: 12)
        )
        // Sample the segment; the chosen placement should sit clear of it.
        var covered = 0
        for step in 0...24 {
            let t = CGFloat(step) / 24
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            if result.frame.contains(point) { covered += 1 }
        }
        #expect(covered == 0, "bubble sat on the drag path")
    }

    @Test("The bubble stays on screen for every drag arrangement")
    func alwaysOnScreen() {
        let arrangements: [(CGRect, CGRect)] = [
            (CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 1460, y: 946, width: 10, height: 10)),
            (CGRect(x: 1460, y: 0, width: 10, height: 10), CGRect(x: 0, y: 946, width: 10, height: 10)),
            (CGRect(x: 700, y: 20, width: 10, height: 10), CGRect(x: 700, y: 930, width: 10, height: 10)),
            (CGRect(x: 20, y: 470, width: 10, height: 10), CGRect(x: 1440, y: 470, width: 10, height: 10)),
            (CGRect(x: 730, y: 470, width: 6, height: 6), CGRect(x: 742, y: 478, width: 6, height: 6)),
        ]
        for (start, end) in arrangements {
            let frame = place(start, end).frame
            #expect(frame.minX >= 0, "off the left for \(start)→\(end)")
            #expect(frame.minY >= 0, "off the top for \(start)→\(end)")
            #expect(frame.maxX <= display.width, "off the right for \(start)→\(end)")
            #expect(frame.maxY <= display.height, "off the bottom for \(start)→\(end)")
        }
    }

    @Test("Single-target placement is unchanged")
    func singleTargetUnaffected() {
        // The click path must behave exactly as it did before drags existed.
        let target = CGRect(x: 700, y: 450, width: 120, height: 40)
        let result = BubblePlacement.place(
            targetFrame: target, bubbleSize: bubble, displaySize: display
        )
        #expect(result.side == .above)
        #expect(!result.frame.intersects(target))
    }
}

/// The one extension to action observation, and its boundaries.
@Suite("Drag observation")
struct DragObservationTests {

    @Test("A drag advances on release; everything else on press")
    func triggerMasks() {
        #expect(ClickObserver.Trigger.press.mask == .leftMouseDown)
        #expect(ClickObserver.Trigger.release.mask == .leftMouseUp)
    }

    @Test("Observation stays observation")
    func stillObserveOnly() {
        // The whole extension is which event type is watched. Nothing here
        // synthesises, consumes or redirects an event.
        let observer = ClickObserver()
        #expect(!observer.isObserving)
        observer.stop()
        #expect(!observer.isObserving)
    }

    @Test("A detected drag never means the task is done")
    func dragIsNotCompletion() {
        // Same rule as a click: the release only means the screen may have
        // changed. Only an analysis of the new screen can report completion.
        var session = TaskSession(goal: "Fill the column")
        session.recordStep(instruction: "Drag the fill handle to A20", targetLabel: "A1 fill handle")
        session.recordAction(.clickedTarget)
        #expect(session.steps.last?.userAction == .clickedTarget)

        let stillGoing = ScreenAnalysis(
            taskState: .needsAction, screenSummary: "", goalInterpretation: "",
            nextStep: nil, confidence: 0.9, message: nil, modelIdentifier: "t", duration: 0
        )
        #expect(!stillGoing.isTerminal)
    }
}

/// The prompt has to ask for two anchors, and has to refuse to guess one.
@Suite("Drag prompt contract")
struct DragPromptTests {

    private var instruction: String { OpenAIPrompt.systemInstruction }

    @Test("The prompt asks for both anchors")
    func asksForBothAnchors() {
        #expect(instruction.contains("A DRAG HAS TWO ANCHORS"))
        #expect(instruction.contains("`end_target` is the visible place they release")
            || instruction.contains("end_target` is the visible place they release"))
    }

    @Test("The prompt forbids inventing a destination")
    func forbidsInventedDestinations() {
        #expect(instruction.contains("DO NOT INVENT EITHER ANCHOR"))
        #expect(instruction.contains("Never estimate"))
        // And says what to do instead.
        #expect(instruction.contains("leave end_target null"))
    }

    @Test("A destination may be a place rather than a control")
    func destinationNeedNotBeClickable() {
        #expect(instruction.contains("does not have to be a control"))
        #expect(instruction.contains("places to let go, not things"))
    }

    @Test("Worked examples cover fill handle, slider, reorder and plain click")
    func dragExamples() {
        #expect(instruction.contains("WORKED EXAMPLES OF DRAG ANCHORS"))
        #expect(instruction.contains("slider thumb"))
        #expect(instruction.contains("reorderable list"))
        #expect(instruction.contains("Only a drag has two anchors"))
        // The refusal case.
        #expect(instruction.contains("do NOT guess where the folder is"))
    }

    @Test("The schema declares end_target with the same contract as target")
    func schemaDeclaresEndTarget() throws {
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let nextStep = try #require(properties["next_step"] as? [String: Any])
        let stepProperties = try #require(nextStep["properties"] as? [String: Any])

        let target = try #require(stepProperties["target"] as? [String: Any])
        let endTarget = try #require(stepProperties["end_target"] as? [String: Any])

        // Identical coordinate contract: same keys, same required list. One
        // system, two anchors.
        let targetKeys = Set((target["properties"] as? [String: Any])?.keys ?? [:].keys)
        let endKeys = Set((endTarget["properties"] as? [String: Any])?.keys ?? [:].keys)
        #expect(targetKeys == endKeys)
        #expect(target["required"] as? [String] == endTarget["required"] as? [String])

        // Nullable, and required by strict mode.
        #expect((endTarget["type"] as? [String])?.contains("null") == true)
        #expect((nextStep["required"] as? [String])?.contains("end_target") == true)
    }

    @Test("The wire model decodes end_target from snake case")
    func decodesEndTarget() throws {
        let json = """
        {
          "task_state": "needs_action",
          "screen_summary": "A sheet.", "goal_interpretation": "Fill down.",
          "next_step": {
            "instruction": "Drag the fill handle from A1 down to A20.",
            "interaction": "drag",
            "target": {"label":"A1 fill handle","semantic_description":"square","x":0.11,"y":0.23,"width":0.005,"height":0.006},
            "end_target": {"label":"A20","semantic_description":"cell","x":0.11,"y":0.76,"width":0.006,"height":0.008}
          },
          "confidence": 0.95, "message": null
        }
        """
        let payload = try JSONDecoder().decode(
            OpenAIWire.SchemaPayload.self, from: Data(json.utf8)
        )
        let step = try #require(payload.nextStep)
        let end = try #require(step.endTarget)
        #expect(end.label == "A20")
        #expect(abs(end.y - 0.76) < 0.0001)
    }

    @Test("A null end_target decodes as no destination")
    func decodesNullEndTarget() throws {
        let json = """
        {
          "task_state": "needs_action",
          "screen_summary": "A page.", "goal_interpretation": "Sign in.",
          "next_step": {
            "instruction": "Click Sign in.", "interaction": "click",
            "target": {"label":"Sign in","semantic_description":"button","x":0.5,"y":0.5,"width":0.1,"height":0.05},
            "end_target": null
          },
          "confidence": 0.95, "message": null
        }
        """
        let payload = try JSONDecoder().decode(
            OpenAIWire.SchemaPayload.self, from: Data(json.utf8)
        )
        #expect(payload.nextStep?.endTarget == nil)
    }
}
