import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Robustness: the screen is authoritative, so a plan that no longer matches it
/// has to be rebuilt rather than followed.
@Suite("Recovery and re-planning")
struct RecoveryTests {

    /// Decodes through the real payload type so the wire contract is covered too.
    private func decode(
        taskState: String,
        previousOutcome: String?,
        instruction: String? = "Click Continue.",
        confidence: Double = 0.9
    ) throws -> ScreenAnalysis {
        let outcomeJSON = previousOutcome.map { "\"\($0)\"" } ?? "null"
        let stepJSON = instruction.map {
            """
            {"instruction":"\($0)","interaction":"click",
             "target":{"label":"T","semantic_description":"D","x":0.4,"y":0.4,"width":0.1,"height":0.05},
             "end_target":null,"expected_effect":"Something should change."}
            """
        } ?? "null"

        let json = """
        {
          "task_state": "\(taskState)",
          "previous_outcome": \(outcomeJSON),
          "screen_summary": "A screen.",
          "goal_interpretation": "A goal.",
          "next_step": \(stepJSON),
          "confidence": \(confidence),
          "message": null
        }
        """
        let payload = try JSONDecoder().decode(
            OpenAIWire.SchemaPayload.self, from: Data(json.utf8)
        )
        return ScreenAnalysis(
            taskState: try #require(ScreenAnalysis.TaskState(rawValue: payload.taskState)),
            screenSummary: payload.screenSummary,
            goalInterpretation: payload.goalInterpretation,
            nextStep: payload.nextStep.map {
                ScreenAnalysis.NextStep(
                    instruction: $0.instruction,
                    interaction: Interaction.resolve(rawValue: $0.interaction, instruction: $0.instruction),
                    target: $0.target.flatMap {
                        OpenAITargetDecoder.decode(
                            x: $0.x, y: $0.y, width: $0.width, height: $0.height,
                            label: $0.label, semanticDescription: $0.semanticDescription
                        )
                    },
                    expectedEffect: $0.expectedEffect
                )
            },
            confidence: payload.confidence,
            message: payload.message,
            modelIdentifier: "test",
            duration: 1,
            previousOutcome: payload.previousOutcome
                .flatMap(ScreenAnalysis.PreviousOutcome.init(rawValue:))
        )
    }

    // MARK: - 1 & 2: expected vs re-planned

    @Test("A correct action reports as_expected and keeps going")
    func correctActionContinues() throws {
        let analysis = try decode(taskState: "needs_action", previousOutcome: "as_expected")
        #expect(analysis.previousOutcome == .asExpected)
        #expect(analysis.taskState == .needsAction)
        #expect(analysis.isActionable(threshold: 0.6))
    }

    @Test("A wrong click re-plans without becoming an error")
    func wrongClickReplans() throws {
        // The user landed in Settings instead. That is not a failure state — it
        // is an ordinary needs_action reached by a different route.
        let analysis = try decode(taskState: "needs_action", previousOutcome: "unexpected")
        #expect(analysis.previousOutcome == .unexpected)
        #expect(analysis.taskState == .needsAction, "re-planning is not an error state")
        #expect(!analysis.isTerminal)
        #expect(analysis.isActionable(threshold: 0.6), "guidance continues")
    }

    @Test("Re-planning does not restart the task")
    func replanningKeepsTheGoal() {
        // §5: the goal survives; only the route is rebuilt.
        var session = TaskSession(goal: "Move image.png to Pictures")
        session.recordStep(
            instruction: "Drag image.png to Pictures.", targetLabel: "image.png",
            interaction: .drag, expectedEffect: "It should appear in Pictures."
        )
        session.recordAction(.clickedElsewhere(CGPoint(x: 5, y: 5)))
        session.recordStep(
            instruction: "Click Downloads in the sidebar.", targetLabel: "Downloads",
            interaction: .click, expectedEffect: "Downloads should open."
        )

        #expect(session.goal == "Move image.png to Pictures")
        #expect(session.stepNumber == 2, "the session continued rather than resetting")
    }

    // MARK: - 3, 6, 7, 8: outcome does not dictate task state

    @Test("A modal is a normal next step, not a failure")
    func modalIsHandledAsGuidance() throws {
        // The click worked and produced the dialog: as_expected, still needs_action.
        let analysis = try decode(
            taskState: "needs_action", previousOutcome: "as_expected",
            instruction: "Click Allow in the permission dialog."
        )
        #expect(analysis.previousOutcome == .asExpected)
        #expect(analysis.nextStep?.instruction.contains("Allow") == true)
    }

    @Test("A disappearance can mean completion or a surprise — the state says which")
    func disappearanceIsInterpreted() throws {
        let finished = try decode(
            taskState: "completed", previousOutcome: "as_expected", instruction: nil
        )
        #expect(finished.isTerminal)
        #expect(finished.nextStep == nil)

        let surprise = try decode(taskState: "needs_action", previousOutcome: "unexpected")
        #expect(!surprise.isTerminal, "a vanished target is not automatically success")
    }

    @Test("A loading screen is uncertain, never a false failure")
    func loadingIsUncertain() throws {
        let analysis = try decode(
            taskState: "uncertain", previousOutcome: "as_expected", instruction: nil
        )
        #expect(analysis.taskState == .uncertain)
        // Uncertain is not terminal: the next user action still advances things.
        #expect(!analysis.isTerminal)
        #expect(!analysis.isActionable(threshold: 0.6))
    }

    // MARK: - 13, 14: blocked and uncertain

    @Test("Blocked and uncertain never produce a pointer")
    func noPointerWhenUnsure() throws {
        for state in ["blocked", "uncertain"] {
            let analysis = try decode(
                taskState: state, previousOutcome: "unexpected", confidence: 0.99
            )
            // Even at 0.99 confidence, a non-actionable state must not be
            // dressed up as guidance.
            #expect(!analysis.isActionable(threshold: 0.6), "\(state) must not point")
        }
    }

    @Test("High confidence alone never makes a state actionable")
    func confidenceIsNotEvidence() throws {
        let completed = try decode(
            taskState: "completed", previousOutcome: "as_expected", confidence: 0.99
        )
        #expect(!completed.isActionable(threshold: 0.6))
    }

    // MARK: - Decoding robustness

    @Test("A first analysis has no previous outcome")
    func firstAnalysisHasNoOutcome() throws {
        #expect(try decode(taskState: "needs_action", previousOutcome: nil)
            .previousOutcome == nil)
        // And a hand-built analysis still compiles without one.
        #expect(ScreenAnalysis(
            taskState: .needsAction, screenSummary: "", goalInterpretation: "",
            nextStep: nil, confidence: 0.5, message: nil,
            modelIdentifier: "t", duration: 0
        ).previousOutcome == nil)
    }

    @Test("An unrecognised outcome costs the note, not the response")
    func unknownOutcomeIsSafe() throws {
        let analysis = try decode(taskState: "needs_action", previousOutcome: "surprising")
        #expect(analysis.previousOutcome == nil)
        // The rest of the analysis survives intact.
        #expect(analysis.taskState == .needsAction)
        #expect(analysis.nextStep != nil)
    }

    @Test("Outcome is an observation, not a task state")
    func outcomeIsNotATaskState() {
        // §8: no new task states were added.
        #expect(ScreenAnalysis.PreviousOutcome(rawValue: "blocked") == nil)
        #expect(ScreenAnalysis.PreviousOutcome(rawValue: "as_expected") == .asExpected)
        #expect(ScreenAnalysis.PreviousOutcome(rawValue: "unexpected") == .unexpected)
    }
}

/// §28 items 9, 10, 12 — the loop's existing protections, under recovery.
@Suite("Recovery safety")
struct RecoverySafetyTests {

    @Test("A cancelled task's context cannot reach a new one")
    func cancellationIsolatesTasks() {
        var abandoned = TaskSession(goal: "Move image.png to Pictures")
        abandoned.recordStep(
            instruction: "Drag it.", targetLabel: "image.png",
            interaction: .drag, expectedEffect: "It should move."
        )
        abandoned.recordAction(.clickedTarget)

        let fresh = TaskSession(goal: "Move image.png to Pictures")
        #expect(abandoned.id != fresh.id)
        // Identical goal, but no inherited expectation to verify against.
        #expect(fresh.recentContext() == nil)
    }

    @Test("One physical interaction cannot become two analyses")
    func doubleClickIsDebounced() {
        // §18: the existing debounce covers a double-click without any
        // gesture-recognition machinery.
        #expect(ClickObserver.debounceInterval >= 0.25)
        #expect(ClickObserver.debounceInterval <= 1.0)
    }

    @Test("A drag still advances on release, so recovery sees the finished gesture")
    func dragAdvancesOnRelease() {
        #expect(ClickObserver.Trigger.release.mask == .leftMouseUp)
        #expect(ClickObserver.Trigger.press.mask == .leftMouseDown)
    }

    @Test("Context stays compact as a task recovers repeatedly")
    func contextStaysCompact() throws {
        // §21: the model needs the task's state, not its biography.
        var session = TaskSession(goal: "Long recovery")
        for index in 1...8 {
            session.recordStep(
                instruction: "Step \(index)", targetLabel: "T\(index)",
                interaction: .click, expectedEffect: "Effect \(index)"
            )
            session.recordAction(.clickedElsewhere(CGPoint(x: 1, y: 1)))
        }
        let context = try #require(session.recentContext())
        #expect(context.contains("Step 8"))
        #expect(!context.contains("Step 6"), "only the last two steps are carried")
        // One expectation only — the one being verified.
        #expect(context.components(separatedBy: "Expected effect:").count - 1 == 1)
    }
}

/// The prompt rules that make recovery happen.
@Suite("Recovery prompt")
struct RecoveryPromptTests {

    private var instruction: String { OpenAIPrompt.systemInstruction }

    @Test("The screenshot is stated to outrank the plan")
    func screenshotIsAuthoritative() {
        #expect(instruction.contains("THE SCREENSHOT IS AUTHORITATIVE"))
        #expect(instruction.contains("It is not a \nrecord of what they did")
            || instruction.contains("It is not a record of what they did"))
        #expect(instruction.contains("Never assume they followed it"))
    }

    @Test("The goal survives re-planning")
    func goalSurvivesReplanning() {
        #expect(instruction.contains("The goal never changes"))
        #expect(instruction.contains("do not tell them the task has \nrestarted")
            || instruction.contains("do not tell them the task has restarted"))
    }

    @Test("Recovery is not announced as a problem")
    func recoveryIsNotAnError() {
        // §30: no alarming copy, and no blaming the user.
        #expect(instruction.contains("NEVER announce a problem"))
        #expect(instruction.contains("expected state not found"))
        #expect(instruction.contains("same calm \nvoice") || instruction.contains("same calm voice"))
    }

    @Test("A blocking dialog is handled before the original target")
    func dialogTakesPriority() {
        #expect(instruction.contains("A DIALOG IN THE WAY COMES FIRST"))
        #expect(instruction.contains("never at a button the dialog is covering"))
    }

    @Test("A settling screen is not called a failure")
    func loadingIsNotFailure() {
        #expect(instruction.contains("WHEN THE SCREEN IS STILL SETTLING"))
        #expect(instruction.contains("do not call it a failure"))
    }

    @Test("Unexpected is distinguished from blocked")
    func unexpectedIsNotBlocked() {
        #expect(instruction.contains("UNEXPECTED IS NOT BLOCKED"))
        #expect(instruction.contains("Reserve blocked for that"))
    }

    @Test("Confidence is not treated as evidence")
    func confidenceIsNotEvidence() {
        #expect(instruction.contains("CERTAINTY COMES FROM THE SCREEN, NOT FROM YOU"))
        #expect(instruction.contains("A high confidence number is not evidence"))
        // §24: no plausible-neighbour targets.
        #expect(instruction.contains("do not settle \nfor a plausible neighbour")
            || instruction.contains("do not settle for a plausible neighbour"))
    }

    @Test("Recovery examples cover misclick, modal, failure, navigation and loading")
    func recoveryExamples() {
        #expect(instruction.contains("WORKED EXAMPLES OF RECOVERY"))
        #expect(instruction.contains("the Settings page is open"))
        #expect(instruction.contains("permission dialog is asking"))
        #expect(instruction.contains("the Network pane is showing"))
        #expect(instruction.contains("Saving…"))
        #expect(instruction.contains("do NOT tell them they made a mistake"))
    }

    @Test("The schema asks for the outcome as a nullable enum")
    func schemaDeclaresPreviousOutcome() throws {
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let outcome = try #require(properties["previous_outcome"] as? [String: Any])

        #expect((outcome["type"] as? [String])?.contains("null") == true)
        // JSON null must be permitted, not the literal string "null".
        let values = try #require(outcome["enum"] as? [Any])
        #expect(values.compactMap { $0 as? String } == ["as_expected", "unexpected"])
        #expect(values.count == 3)
        #expect(values.last is NSNull)
        #expect((json?["required"] as? [String])?.contains("previous_outcome") == true)
    }

    @Test("task_state stayed a plain non-nullable enum")
    func taskStateUnchanged() throws {
        // The nullable option must not have leaked into the state that drives
        // the loop.
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let state = try #require(properties["task_state"] as? [String: Any])
        #expect(state["type"] as? String == "string")
        #expect((state["enum"] as? [String])?.contains("null") == false)
    }
}
