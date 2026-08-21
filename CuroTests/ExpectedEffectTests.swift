import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Task state verification: the next screen has to be readable as the previous
/// action's consequence, not as an unfamiliar screen.
@Suite("Expected effect")
struct ExpectedEffectTests {

    private func decodeStep(expectedEffect: String?) throws -> ScreenAnalysis.NextStep {
        let effectJSON = expectedEffect.map { "\"\($0)\"" } ?? "null"
        let json = """
        {
          "task_state": "needs_action",
          "screen_summary": "Downloads is open.",
          "goal_interpretation": "Move the file.",
          "next_step": {
            "instruction": "Drag image.png from Downloads to Pictures.",
            "interaction": "drag",
            "target": {"label":"image.png","semantic_description":"file row","x":0.2,"y":0.3,"width":0.1,"height":0.03},
            "end_target": {"label":"Pictures","semantic_description":"sidebar folder","x":0.05,"y":0.5,"width":0.08,"height":0.03},
            "expected_effect": \(effectJSON)
          },
          "confidence": 0.93, "message": null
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
            },
            endTarget: step.endTarget.flatMap {
                OpenAITargetDecoder.decode(
                    x: $0.x, y: $0.y, width: $0.width, height: $0.height,
                    label: $0.label, semanticDescription: $0.semanticDescription
                )
            },
            expectedEffect: step.expectedEffect
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    @Test("A drag decodes with its expected effect alongside both anchors")
    func dragCarriesExpectedEffect() throws {
        let step = try decodeStep(
            expectedEffect: "image.png should leave Downloads and appear in Pictures."
        )
        #expect(step.interaction == .drag)
        #expect(step.target?.label == "image.png")
        #expect(step.endTarget?.label == "Pictures")
        #expect(step.expectedEffect?.contains("leave Downloads") == true)
    }

    @Test("A missing expected effect decodes as absent, not as a crash")
    func missingExpectedEffect() throws {
        #expect(try decodeStep(expectedEffect: nil).expectedEffect == nil)
        // Backward compatibility: a step built without one still works.
        #expect(ScreenAnalysis.NextStep(instruction: "Click Sign in.", target: nil)
            .expectedEffect == nil)
    }

    @Test("A blank expected effect is treated as none")
    func blankExpectedEffectIsNone() throws {
        // Otherwise the next prompt gets a labelled field with nothing after it,
        // implying an expectation that was never stated.
        #expect(try decodeStep(expectedEffect: "   ").expectedEffect == nil)
    }

    @Test("A click can carry an expected effect too")
    func clickCarriesExpectedEffect() {
        let step = ScreenAnalysis.NextStep(
            instruction: "Click your profile picture.",
            interaction: .click,
            target: ScreenTarget(
                label: "Profile picture", semanticDescription: "avatar",
                normalizedBounds: CGRect(x: 0.9, y: 0.05, width: 0.03, height: 0.03)
            ),
            expectedEffect: "The account menu should open."
        )
        #expect(step.interaction == .click)
        #expect(step.endTarget == nil)
        #expect(step.expectedEffect == "The account menu should open.")
    }
}

/// What the next request actually says about the last action.
@Suite("Previous action context")
struct PreviousActionContextTests {

    private func movedFileSession() -> TaskSession {
        var session = TaskSession(goal: "Move image.png from Downloads to Pictures")
        session.recordStep(
            instruction: "Drag image.png from Downloads to Pictures.",
            targetLabel: "image.png",
            interaction: .drag,
            expectedEffect: "image.png should leave Downloads and appear in Pictures."
        )
        session.recordAction(.clickedTarget)
        return session
    }

    @Test("The last action is described in full, with its expectation")
    func lastActionIsFullyDescribed() throws {
        let context = try #require(movedFileSession().recentContext())
        #expect(context.contains("The action the user has just taken:"))
        #expect(context.contains("Previous instruction: Drag image.png"))
        #expect(context.contains("Previous interaction: drag"))
        #expect(context.contains("Expected effect: image.png should leave Downloads"))
        #expect(context.contains("What was observed:"))
    }

    @Test("The framing names the screenshot as the action's result")
    func framingAsksTheVerificationQuestion() throws {
        let context = try #require(movedFileSession().recentContext())
        let turn = OpenAIPrompt.contextTurn(history: context)
        // Without this framing the model reads history as background and goes
        // straight back to hunting for something to click.
        #expect(turn.contains("the screen AFTER that action"))
        #expect(turn.contains("produced its expected effect"))
    }

    @Test("A step with no expectation omits the line rather than emitting a blank")
    func noExpectationOmitsLine() throws {
        var session = TaskSession(goal: "Open settings")
        session.recordStep(instruction: "Click Settings.", targetLabel: "Settings", interaction: .click)
        session.recordAction(.clickedTarget)

        let context = try #require(session.recentContext())
        #expect(context.contains("Previous instruction: Click Settings."))
        #expect(!context.contains("Expected effect:"))
    }

    @Test("Earlier steps stay one-liners; only the latest is expanded")
    func onlyLatestStepIsExpanded() throws {
        var session = TaskSession(goal: "Change account")
        session.recordStep(
            instruction: "Click your profile picture.", targetLabel: "Avatar",
            interaction: .click, expectedEffect: "The account menu should open."
        )
        session.recordAction(.clickedTarget)
        session.recordStep(
            instruction: "Choose the other account.", targetLabel: "Account row",
            interaction: .select, expectedEffect: "The mailbox should reload as that account."
        )
        session.recordAction(.clickedTarget)

        let context = try #require(session.recentContext())
        #expect(context.contains("Earlier steps:"))
        #expect(context.contains("Previous instruction: Choose the other account."))
        // The older expectation is not repeated — it is background, not the
        // thing being verified.
        #expect(!context.contains("The account menu should open."))
    }

    @Test("A user who acted elsewhere is reported as such")
    func actingElsewhereIsReported() throws {
        var session = TaskSession(goal: "Change account")
        session.recordStep(
            instruction: "Click your profile picture.", targetLabel: "Avatar",
            interaction: .click, expectedEffect: "The account menu should open."
        )
        session.recordAction(.clickedElsewhere(CGPoint(x: 10, y: 20)))

        let context = try #require(session.recentContext())
        #expect(context.contains("somewhere other than the target"))
    }

    @Test("A step the user has not acted on yet contributes nothing")
    func pendingStepGivesNoContext() {
        var session = TaskSession(goal: "Move a file")
        session.recordStep(
            instruction: "Drag it.", targetLabel: "file",
            interaction: .drag, expectedEffect: "It should move."
        )
        // No action recorded: there is no consequence to verify.
        #expect(session.recentContext() == nil)
    }

    @Test("Context stays bounded as a task runs long")
    func contextRemainsBounded() throws {
        var session = TaskSession(goal: "Long task")
        for index in 1...10 {
            session.recordStep(
                instruction: "Step \(index)", targetLabel: "T\(index)",
                interaction: .click, expectedEffect: "Effect \(index)"
            )
            session.recordAction(.clickedTarget)
        }
        let context = try #require(session.recentContext(limit: 3))
        // Only the newest expectation is carried, and older steps are summarised.
        #expect(context.contains("Expected effect: Effect 10"))
        #expect(!context.contains("Effect 9"))
        #expect(!context.contains("Step 1:"))
    }

    @Test("The goal never drifts to the latest instruction")
    func goalIsStillStable() {
        var session = movedFileSession()
        session.recordStep(
            instruction: "Open Pictures.", targetLabel: "Pictures",
            interaction: .click, expectedEffect: "Pictures should open."
        )
        #expect(session.goal == "Move image.png from Downloads to Pictures")
    }
}

/// The prompt rules that make consequence reasoning happen at all.
@Suite("Consequence reasoning prompt")
struct ConsequencePromptTests {

    private var instruction: String { OpenAIPrompt.systemInstruction }

    @Test("The screen is framed as the previous action's consequence")
    func screenIsAConsequence() {
        #expect(instruction.contains("THIS SCREEN IS THE CONSEQUENCE OF WHAT THE USER JUST DID"))
        // Verification comes before choosing a new target.
        #expect(instruction.contains("BEFORE \ndeciding that another action is needed")
            || instruction.contains("BEFORE deciding that another action is needed"))
    }

    @Test("A disappearance is not treated as failure")
    func disappearanceIsNotFailure() {
        // The exact bug: a file gone from Downloads read as "task incomplete".
        #expect(instruction.contains("DO NOT TREAT A DISAPPEARANCE AS FAILURE"))
        #expect(instruction.contains("Never send the user hunting for something they"))
        #expect(instruction.contains("do not assume a visible object must still exist"))
    }

    @Test("Both positive and negative evidence are named")
    func weighsBothEvidenceKinds() {
        #expect(instruction.contains("POSITIVE:"))
        #expect(instruction.contains("NEGATIVE:"))
        #expect(instruction.contains("Look for positive evidence"))
    }

    @Test("An expectation is a hypothesis, not proof of success")
    func expectationIsNotProof() {
        #expect(instruction.contains("AN EXPECTED EFFECT IS A HYPOTHESIS, NOT A VERDICT"))
        // The half-succeeded case must not report completion.
        #expect(instruction.contains("that is NOT completion"))
    }

    @Test("An unexpected screen drops the hypothesis and re-plans")
    func unexpectedScreenRePlans() {
        #expect(instruction.contains("drop the hypothesis"))
        #expect(instruction.contains("current screen is authoritative"))
    }

    @Test("The consequence examples cover success, partial and failure")
    func consequenceExamples() {
        #expect(instruction.contains("WORKED EXAMPLES OF ACTION CONSEQUENCES"))
        #expect(instruction.contains("Do NOT tell them to search Downloads"))
        // F is the half-done case, G the outright failure.
        #expect(instruction.contains("report uncertain and say"))
        #expect(instruction.contains("the effect did not occur"))
    }

    @Test("Verification sits in the decision order before target selection")
    func decisionOrderPlacement() throws {
        let verify = try #require(instruction.range(of: "did its expected effect happen?"))
        let chooseTarget = try #require(instruction.range(of: "exactly ONE useful next action"))
        #expect(verify.lowerBound < chooseTarget.lowerBound)
    }

    @Test("The schema asks for an expected effect, nullably")
    func schemaDeclaresExpectedEffect() throws {
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let nextStep = try #require(properties["next_step"] as? [String: Any])
        let stepProperties = try #require(nextStep["properties"] as? [String: Any])
        let effect = try #require(stepProperties["expected_effect"] as? [String: Any])

        #expect((effect["type"] as? [String])?.contains("null") == true)
        #expect((nextStep["required"] as? [String])?.contains("expected_effect") == true)
        // It must mention disappearance, which is the case that was going wrong.
        #expect((effect["description"] as? String)?.contains("disappearance") == true)
    }

    @Test("No application is named in Swift")
    func noHardcodedApplicationLogic() {
        // §17: examples live in the prompt; nothing in code branches on an app,
        // a folder or a filename. A `Mirror` over the step model shows only
        // general fields.
        let step = ScreenAnalysis.NextStep(
            instruction: "Drag it.", interaction: .drag, target: nil,
            endTarget: nil, expectedEffect: "It should move."
        )
        let fields = Mirror(reflecting: step).children.compactMap(\.label)
        #expect(fields == ["instruction", "interaction", "target", "endTarget", "expectedEffect"])
    }
}

/// Session identity still governs everything, now that steps carry more state.
@Suite("Stale session protection with expectations")
struct StaleSessionTests {

    @Test("Each task keeps its own expectations")
    func expectationsDoNotLeakBetweenTasks() throws {
        var first = TaskSession(goal: "Move image.png to Pictures")
        first.recordStep(
            instruction: "Drag image.png.", targetLabel: "image.png",
            interaction: .drag, expectedEffect: "It should appear in Pictures."
        )
        first.recordAction(.clickedTarget)

        let second = TaskSession(goal: "Move image.png to Pictures")

        #expect(first.id != second.id)
        // A fresh task starts with no consequence to verify, even with an
        // identical goal — otherwise a cancelled task's expectation would be
        // checked against the new one's first screen.
        #expect(second.recentContext() == nil)
        #expect(try #require(first.recentContext()).contains("Expected effect:"))
    }

    @Test("Completion still comes only from an analysis")
    func completionStillOnlyFromTheModel() {
        // An expectation being met is something the MODEL concludes from the
        // screen. Nothing in Curo compares an expectation to anything.
        var session = TaskSession(goal: "Move a file")
        session.recordStep(
            instruction: "Drag it.", targetLabel: "file",
            interaction: .drag, expectedEffect: "It should leave the folder."
        )
        session.recordAction(.clickedTarget)

        // The session records what happened; it cannot express success.
        #expect(session.steps.last?.userAction == .clickedTarget)
        #expect(session.steps.last?.expectedEffect != nil)

        let analysis = ScreenAnalysis(
            taskState: .completed, screenSummary: "Pictures shows image.png.",
            goalInterpretation: "Move the file.", nextStep: nil,
            confidence: 0.95, message: "The file is now in Pictures.",
            modelIdentifier: "test", duration: 1
        )
        #expect(analysis.isTerminal)
        #expect(!analysis.isActionable(threshold: 0.6))
    }
}
