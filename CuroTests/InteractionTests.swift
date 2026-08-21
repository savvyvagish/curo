import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Interaction semantics: the step model now says *how* to interact, not just
/// *what* with. These tests exercise the neutral model and the OpenAI adapter
/// that feeds it.
@Suite("Interaction semantics")
struct InteractionTests {

    private func target(_ label: String) -> ScreenTarget {
        ScreenTarget(
            label: label,
            semanticDescription: "the \(label)",
            normalizedBounds: CGRect(x: 0.1, y: 0.1, width: 0.05, height: 0.03)
        )
    }

    /// Decodes through the real OpenAI payload type, so these cover the wire
    /// format and the adapter's resolution rather than just the enum.
    private func decodeStep(
        instruction: String,
        interaction: String?
    ) throws -> ScreenAnalysis.NextStep {
        let interactionJSON = interaction.map { "\"\($0)\"" } ?? "null"
        let json = """
        {
          "task_state": "needs_action",
          "screen_summary": "A screen.",
          "goal_interpretation": "A goal.",
          "next_step": {
            "instruction": "\(instruction)",
            "interaction": \(interactionJSON),
            "target": {
              "label": "T", "semantic_description": "D",
              "x": 0.1, "y": 0.1, "width": 0.05, "height": 0.03
            }
          },
          "confidence": 0.9,
          "message": null
        }
        """
        let payload = try JSONDecoder().decode(
            OpenAIWire.SchemaPayload.self, from: Data(json.utf8)
        )
        let step = try #require(payload.nextStep)
        return ScreenAnalysis.NextStep(
            instruction: step.instruction,
            interaction: Interaction.resolve(
                rawValue: step.interaction, instruction: step.instruction
            ),
            target: step.target.flatMap {
                OpenAITargetDecoder.decode(
                    x: $0.x, y: $0.y, width: $0.width, height: $0.height,
                    label: $0.label, semanticDescription: $0.semanticDescription
                )
            }
        )
    }

    // MARK: - The five interactions

    @Test("Click — a button")
    func click() throws {
        let step = try decodeStep(
            instruction: "Click the Sign in button.", interaction: "click"
        )
        #expect(step.interaction == .click)
        #expect(step.target != nil)
    }

    @Test("Drag — a fill handle, destination carried in the instruction")
    func drag() throws {
        let step = try decodeStep(
            instruction: "Drag the fill handle from A1 down to A20.", interaction: "drag"
        )
        #expect(step.interaction == .drag)
        #expect(step.target != nil)
        // B1 carries no end coordinate on purpose: the destination is prose.
        #expect(step.instruction.contains("A20"))
    }

    @Test("Type — a text field")
    func type() throws {
        let step = try decodeStep(
            instruction: "Type your name into the name field.", interaction: "type"
        )
        #expect(step.interaction == .type)
    }

    @Test("Select — an account option")
    func select() throws {
        let step = try decodeStep(
            instruction: "Select the account you want to use.", interaction: "select"
        )
        #expect(step.interaction == .select)
    }

    @Test("Inspect — read a state indicator without changing it")
    func inspect() throws {
        let step = try decodeStep(
            instruction: "Check whether dark mode is enabled here.", interaction: "inspect"
        )
        #expect(step.interaction == .inspect)
    }

    // MARK: - Compatibility and robustness

    @Test("A response with no interaction still decodes, as a click")
    func missingInteractionDefaultsToClick() throws {
        // Gemini emits no such field, and so did every response before B1.
        let step = try decodeStep(
            instruction: "Open the account menu.", interaction: nil
        )
        #expect(step.interaction == .click)
        #expect(ScreenAnalysis.NextStep(instruction: "x", target: nil).interaction == .click)
        #expect(Interaction.default == .click)
    }

    @Test("An unknown interaction does not crash or throw")
    func unknownInteractionIsSafe() throws {
        let step = try decodeStep(
            instruction: "Click the Save button.", interaction: "teleport"
        )
        // The whole response survives; only the interaction falls back.
        #expect(step.interaction == .click)
        #expect(step.target != nil)
    }

    @Test("An unknown interaction is surfaced rather than swallowed")
    func unknownInteractionIsReported() {
        var seen: [String] = []
        let resolved = Interaction.resolve(
            rawValue: "swipe",
            instruction: "Click the Save button.",
            unrecognised: { seen.append($0) }
        )
        #expect(resolved == .click)
        #expect(seen == ["swipe"], "diagnostics must see the value the provider sent")
    }

    @Test("An unknown value falls back to the instruction's verb, not blindly to click")
    func unknownFallsBackToInstructionVerb() {
        // The response says drag in words; flattening that to click would tell
        // the user to do the wrong physical thing.
        #expect(Interaction.resolve(
            rawValue: "drag-and-drop",
            instruction: "Drag the fill handle from A1 down to A20."
        ) == .drag)

        #expect(Interaction.resolve(
            rawValue: "???",
            instruction: "Type your email address here."
        ) == .type)
    }

    @Test("A valid explicit value always beats the instruction's verb")
    func explicitValueWins() {
        // Inference is a fallback, never an override.
        #expect(Interaction.resolve(
            rawValue: "inspect",
            instruction: "Click the thing."
        ) == .inspect)
    }

    @Test("Inference reads the leading verb only")
    func inferenceIsNarrow() {
        // "drag" appears, but the action is a click.
        #expect(Interaction.inferred(from: "Click Save, then the drag handle appears") == .click)
        #expect(Interaction.inferred(from: "Scroll down a bit") == nil)
        #expect(Interaction.resolve(rawValue: nil, instruction: "Scroll down a bit") == .click)
    }

    @Test("Values are normalised for case and whitespace")
    func normalisesRawValues() {
        #expect(Interaction.resolve(rawValue: "  DRAG ", instruction: "x") == .drag)
    }

    @Test("Wire values match the schema's own spelling")
    func wireValues() {
        #expect(Interaction.allCases.map(\.rawValue)
            == ["click", "drag", "type", "select", "inspect"])
    }
}

/// The schema and prompt must actually ask for the field, or the model has no
/// way to answer.
@Suite("Interaction contract")
struct InteractionContractTests {

    @Test("The OpenAI schema declares interaction as a required enum")
    func schemaDeclaresInteraction() throws {
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let nextStep = try #require(properties["next_step"] as? [String: Any])
        let stepProperties = try #require(nextStep["properties"] as? [String: Any])
        let interaction = try #require(stepProperties["interaction"] as? [String: Any])

        #expect(interaction["type"] as? String == "string")
        #expect(interaction["enum"] as? [String] == Interaction.allCases.map(\.rawValue))

        // Strict mode requires every property to be listed.
        let required = try #require(nextStep["required"] as? [String])
        #expect(required.contains("interaction"))
    }

    @Test("The prompt explains all five interactions")
    func promptExplainsInteractions() {
        let instruction = OpenAIPrompt.systemInstruction
        #expect(instruction.contains("IDENTIFY THE INTERACTION TYPE"))
        for interaction in Interaction.allCases {
            #expect(instruction.contains("- \(interaction.rawValue):"),
                    "no explanation for \(interaction.rawValue)")
        }
    }

    @Test("The prompt forbids inventing an interaction for efficiency's sake")
    func promptForbidsInventedInteractions() {
        let instruction = OpenAIPrompt.systemInstruction
        #expect(instruction.contains("DO NOT INVENT AN INTERACTION"))
        #expect(instruction.contains("Never choose drag merely because"))
        // Efficiency is explicitly last in the ordering.
        #expect(instruction.contains("and only then efficiency"))
    }

    @Test("An informational goal is answered by pointing, not by claiming completion")
    func informationalGoalsUseInspect() {
        // Measured: "check whether dark mode is enabled" came back `completed`
        // with no message — the user asked a question and got nothing. The
        // completion-first rules are strong enough that `inspect` was
        // unreachable without this carve-out.
        let instruction = OpenAIPrompt.systemInstruction
        #expect(instruction.contains("A GOAL THAT ASKS A QUESTION IS ANSWERED BY POINTING"))
        #expect(instruction.contains("The user \ncannot see what you see")
            || instruction.contains("The user cannot see what you see"))
        // And the carve-out must not swallow genuine completion.
        #expect(instruction.contains("Reserve \ncompleted for a goal that asked for a CHANGE")
            || instruction.contains("Reserve completed for a goal that asked for a CHANGE"))
    }

    @Test("Choosing among options is select, activating a control is click")
    func selectVersusClick() {
        // Measured: an account chooser produced `click`, because the hand does
        // click. The distinction that matters is whether the interface is
        // offering a choice or a single control.
        let instruction = OpenAIPrompt.systemInstruction
        #expect(instruction.contains("offering a choice between options, not a single control"))
        #expect(instruction.contains("account chooser"))
    }

    @Test("A drag step still works with the destination left in prose")
    func dragWithoutDestinationStillDescribesIt() {
        // B1's shape, which B2 keeps working: `endTarget` defaults to nil, so a
        // provider that supplies only a start — or a destination that failed
        // validation — still yields usable guidance from the instruction alone.
        let step = ScreenAnalysis.NextStep(
            instruction: "Drag the fill handle from A1 down to A20.",
            interaction: .drag,
            target: ScreenTarget(
                label: "A1 fill handle", semanticDescription: "small square",
                normalizedBounds: CGRect(x: 0.11, y: 0.23, width: 0.004, height: 0.006)
            )
        )
        #expect(step.target != nil)
        #expect(step.endTarget == nil, "must default to absent, not to a guess")
        #expect(step.instruction.contains("A20"))
        // instruction, interaction, target, endTarget, expectedEffect.
        #expect(Mirror(reflecting: step).children.count == 5)
    }
}

/// How the interaction reaches the user.
@Suite("Interaction presentation")
struct InteractionPresentationTests {

    private func presentation(_ interaction: Interaction) throws -> GuidancePresentation {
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
            taskState: .needsAction,
            screenSummary: "A sheet.", goalInterpretation: "Fill the column.",
            nextStep: ScreenAnalysis.NextStep(
                instruction: "Drag the fill handle from A1 down to A20.",
                interaction: interaction,
                target: ScreenTarget(
                    label: "A1 fill handle", semanticDescription: "small blue square",
                    normalizedBounds: CGRect(x: 0.11, y: 0.23, width: 0.01, height: 0.01)
                )
            ),
            confidence: 0.95, message: nil, modelIdentifier: "test", duration: 1
        )
        return try #require(
            GuidancePresentation.make(
                analysis: analysis, capture: capture,
                mapper: capture.coordinateMapper(primaryDisplayHeight: 956),
                cursorGlobalPoint: nil
            )
        )
    }

    @Test("The interaction survives the trip to the overlay")
    func presentationCarriesInteraction() throws {
        #expect(try presentation(.drag).interaction == .drag)
        #expect(try presentation(.click).interaction == .click)
    }

    @Test("Every interaction has copy for the bubble and for VoiceOver")
    func everyCaseHasCopy() {
        for interaction in Interaction.allCases {
            #expect(!interaction.affordanceLabel.isEmpty)
            #expect(!interaction.accessibilityVerb.isEmpty)
        }
        #expect(Interaction.drag.affordanceLabel == "Drag")
        #expect(Interaction.inspect.accessibilityVerb == "Look at")
    }

    @Test("Guidance still renders identically for a plain click")
    func clickAddsNoNoise() throws {
        // §11: if the bubble is cleaner without a badge, the instruction wins.
        // Click is the common case and its instruction already says "Click", so
        // nothing is added to it.
        let presentation = try presentation(.click)
        #expect(presentation.interaction == .click)
        #expect(presentation.targetLabel == "A1 fill handle")
    }
}
