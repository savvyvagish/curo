import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Reasoning effort is the one request parameter that measurably moves Curo's
/// dominant latency cost, so its resolution order and its shipped default are
/// both worth pinning down.
@Suite("Reasoning effort")
struct ReasoningEffortTests {

    @Test("An explicit choice wins over everything else")
    func explicitWins() {
        #expect(OpenAIReasoningEffort.resolved(explicit: .low) == .low)
        #expect(OpenAIReasoningEffort.resolved(explicit: .medium) == .medium)
    }

    @Test("With nothing configured, Curo uses low")
    func defaultsToLow() {
        // Earned, not assumed. `low` was held back while it misreported
        // already-satisfied goals as `needs_action`; after the prompt gained an
        // explicit completion-first decision order it scored 10/10 on the probe
        // that exposed that failure, while staying ~25% faster.
        #expect(OpenAIReasoningEffort.standard == .low)
    }

    @Test("Effort values match the API's own spelling")
    func wireValues() {
        // Sent verbatim as `reasoning.effort`; a mismatch is a 400 at runtime.
        #expect(OpenAIReasoningEffort.low.rawValue == "low")
        #expect(OpenAIReasoningEffort.medium.rawValue == "medium")
        #expect(OpenAIReasoningEffort(rawValue: "minimal") == nil,
                "not supported by this model family")
    }

    @Test("An unrecognised override falls back rather than failing a request")
    func unknownOverrideFallsBack() {
        #expect(OpenAIReasoningEffort(rawValue: "extreme") == nil)
        // `resolved` maps that to `standard`, so a typo in the environment costs
        // a default rather than every request 400ing.
        #expect(OpenAIReasoningEffort.resolved(explicit: nil) == .standard)
    }

    @Test("The client carries an effort and defaults to the standard one")
    func clientResolvesEffort() {
        #expect(OpenAIClient(reasoningEffort: .low).reasoningEffort == .low)
        #expect(OpenAIClient().reasoningEffort == OpenAIReasoningEffort.standard)
    }

    @Test("The request always names an effort explicitly")
    func requestIsExplicit() throws {
        // Omitting the field is not neutral — OpenAI applies `medium`
        // server-side — so Curo must never rely on absence meaning anything.
        let config = OpenAIWire.Request.ReasoningConfig(effort: "low")
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(config)
        ) as? [String: Any]
        #expect(json?["effort"] as? String == "low")
    }
}

/// The completion-first scaffolding in the OpenAI prompt is load-bearing: it is
/// the only reason `low` is a safe default. These assert its substance survives,
/// so removing it fails a test rather than quietly reintroducing a loop that
/// will not terminate.
@Suite("Completion-first prompt")
struct CompletionPromptTests {

    private var instruction: String { OpenAIPrompt.systemInstruction }

    @Test("The decision order puts completion before target-finding")
    func decisionOrderExists() {
        #expect(instruction.contains("DECISION ORDER"))
        // The ordering is the mechanism: asking "already satisfied?" only after
        // hunting for a control is what produced the original failure.
        let satisfied = try! #require(instruction.range(of: "ALREADY SATISFIED"))
        let oneAction = try! #require(instruction.range(of: "exactly ONE useful next action"))
        #expect(satisfied.lowerBound < oneAction.lowerBound)
    }

    @Test("Satisfied means the screen shows the end state")
    func satisfiedMeansVisibleEndState() {
        // Measured: without this, `low` called a hidden-but-running application
        // "completed" in 2 of 5 trials, stranding the user one click short.
        #expect(instruction.contains("THIS SCREEN SHOWS THE END STATE"))
        #expect(instruction.contains("running but hidden"))
        #expect(instruction.contains("If reaching it still takes an action, it is"))
    }

    @Test("Completion is stated to outrank finding a target")
    func completionHasPriority() {
        #expect(instruction.contains("COMPLETION TAKES PRIORITY OVER FINDING ANOTHER TARGET"))
        // The specific misconception that caused the failure.
        #expect(instruction.contains("is NOT evidence that another action"))
    }

    @Test("Worked examples cover satisfied, unsatisfied and absent")
    func examplesCoverTheJudgement() {
        // A and D share a goal and differ only in the screen — the pair that
        // makes the judgement concrete rather than a rule to pattern-match.
        #expect(instruction.contains("already frontmost"))
        // Running is not the same as open in front of the user.
        #expect(instruction.contains("Running is not the same as open"))
        #expect(instruction.contains("already showing the Gmail inbox"))
        #expect(instruction.contains("visibly already dark"))
        #expect(instruction.contains("open on a different website"))
        #expect(instruction.contains("no login button exists"))
    }

    @Test("The examples are illustrations, not an application allowlist")
    func staysApplicationAgnostic() {
        #expect(instruction.contains("not a list of applications to memorise"))
        // The guarantee that matters is in the code, not the prose: nothing in
        // Curo decides completion from which application is frontmost. The
        // model is handed goal + screen + context and nothing else.
        #expect(!instruction.contains("if app =="))
    }

    @Test("The schema states that completed carries no target")
    func schemaForbidsTargetOnCompletion() throws {
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])

        let taskState = try #require(properties["task_state"] as? [String: Any])
        let stateDescription = try #require(taskState["description"] as? String)
        #expect(stateDescription.contains("next_step \nMUST be null")
            || stateDescription.contains("next_step MUST be null"))

        let nextStep = try #require(properties["next_step"] as? [String: Any])
        let stepDescription = try #require(nextStep["description"] as? String)
        #expect(stepDescription.contains("MUST be null"))

        // Still nullable, or a completed reply could not be expressed at all.
        let type = nextStep["type"] as? [String]
        #expect(type?.contains("null") == true)
    }

    @Test("Curo's own contract still refuses to act on a completed analysis")
    func completedIsNeverActionable() {
        // Belt and braces: even if a provider ignored every instruction above
        // and returned a target alongside `completed`, the coordinator would
        // not point at it.
        let target = ScreenTarget(
            label: "Dock icon", semanticDescription: "an icon",
            normalizedBounds: CGRect(x: 0.5, y: 0.9, width: 0.02, height: 0.03)
        )
        let analysis = ScreenAnalysis(
            taskState: .completed,
            screenSummary: "The application is already open.",
            goalInterpretation: "Open the application.",
            nextStep: ScreenAnalysis.NextStep(instruction: "Click it.", target: target),
            confidence: 0.99, message: nil, modelIdentifier: "test", duration: 1
        )
        #expect(!analysis.isActionable(threshold: 0.6))
        #expect(analysis.isTerminal)
    }
}

/// The efficiency scaffolding, and the two guards that had to be added after
/// measuring what it did on its own.
///
/// Pushing the model towards efficient strategies made it (a) chain a second
/// action onto the instruction and (b) instruct dragging a fill handle that was
/// not on screen. Both were measured, both were fixed by the guards below, and
/// both would come straight back if this prose were trimmed.
@Suite("Efficient action planning")
struct EfficiencyPromptTests {

    private var instruction: String { OpenAIPrompt.systemInstruction }

    @Test("Strategy is chosen before the target")
    func strategyPrecedesTarget() {
        #expect(instruction.contains("CHOOSE THE STRATEGY BEFORE YOU CHOOSE THE TARGET"))
        #expect(instruction.contains("ACTION EFFICIENCY"))
        // The target is downstream of the strategy, which is the whole reframing.
        #expect(instruction.contains("The target is the RESULT of a strategy"))
    }

    @Test("One step is one interaction, not one click")
    func oneActionIsNotOneClick() {
        #expect(instruction.contains("ONE ACTION IS NOT ONE CLICK"))
        #expect(instruction.contains("ONE action, not nineteen"))
    }

    @Test("A second action may not be appended to an instruction")
    func forbidsChainedActions() {
        // Measured: without this, 5 of 10 replies said "Press Enter, then select
        // A1 and drag its fill handle to A20" — two actions in one step.
        #expect(instruction.contains("ONE step means ONE action"))
        #expect(instruction.contains("Nothing after \"then\" should be an instruction"))
        // Rationale is still allowed, or the model loses the ability to explain
        // why a step helps.
        #expect(instruction.contains("may \nsay WHY an action helps")
            || instruction.contains("may say WHY an action helps"))
    }

    @Test("An efficient mechanism must be visible right now")
    func efficiencyRequiresVisibility() {
        // Measured: without this, the model instructed dragging A1's fill handle
        // on a screen where A1 was not selected and had no handle.
        #expect(instruction.contains("AN EFFICIENT STRATEGY STILL HAS TO BE AVAILABLE RIGHT NOW"))
        #expect(instruction.contains("has no fill handle to drag"))
        #expect(instruction.contains("sends the user to \nempty space")
            || instruction.contains("sends the user to empty space"))
    }

    @Test("Efficiency examples cover bulk, range and already-open cases")
    func efficiencyExamples() {
        #expect(instruction.contains("WORKED EXAMPLES OF EFFICIENT PLANNING"))
        #expect(instruction.contains("Drag the fill handle from A1 down to \nA20")
            || instruction.contains("Drag the fill handle from A1 down to A20"))
        #expect(instruction.contains("Never twenty \nindividual entries")
            || instruction.contains("Never twenty individual entries"))
        #expect(instruction.contains("Select All"))
        // Efficiency must not override the completion work that preceded it.
        #expect(instruction.contains("Efficiency never overrides completion"))
        // Examples must not reuse a benchmark goal verbatim: doing so taught
        // pattern-matching on the goal string instead of reading the screen.
        #expect(!instruction.contains("Goal \"Open Visual Studio Code\""))
    }

    @Test("Efficiency is bounded by user control, not just action count")
    func efficiencyIsBounded() {
        #expect(instruction.contains("Efficiency never justifies a step that is"))
        #expect(instruction.contains("under the user's control"))
    }

    @Test("A needs_action reply must carry a target")
    func needsActionRequiresTarget() throws {
        // Measured: one reply came back needs_action with a null target and 0.98
        // confidence. Curo would refuse to point at it and the task would
        // dead-end, so the schema now forbids it outright.
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let nextStep = try #require(properties["next_step"] as? [String: Any])
        let stepProperties = try #require(nextStep["properties"] as? [String: Any])
        let target = try #require(stepProperties["target"] as? [String: Any])
        let description = try #require(target["description"] as? String)

        #expect(description.contains("MUST NOT be null"))
        #expect(description.contains("blocked instead of needs_action"))
        // And the grab-first rule for drags.
        #expect(description.contains("grab \nFIRST") || description.contains("grab FIRST"))
    }

    @Test("The instruction field admits interactions beyond clicking")
    func instructionAdmitsInteractions() throws {
        let json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(OpenAIScreenAnalysisSchema.schema)
        ) as? [String: Any]
        let properties = try #require(json?["properties"] as? [String: Any])
        let nextStep = try #require(properties["next_step"] as? [String: Any])
        let stepProperties = try #require(nextStep["properties"] as? [String: Any])
        let instruction = try #require(stepProperties["instruction"] as? [String: Any])
        let description = try #require(instruction["description"] as? String)

        #expect(description.contains("Drag the fill handle"))
        #expect(description.contains("human INTERACTION"))
    }
}

/// Token accounting, which is how the effort experiment was measured.
@Suite("Usage reporting")
struct UsageReportingTests {

    @Test("Reasoning tokens are decoded from the output breakdown")
    func decodesReasoningTokens() throws {
        let json = """
        {"input_tokens":7821,"output_tokens":206,"total_tokens":8027,
         "output_tokens_details":{"reasoning_tokens":85}}
        """
        let usage = try JSONDecoder().decode(
            OpenAIWire.Usage.self, from: Data(json.utf8)
        )
        #expect(usage.outputTokensDetails?.reasoningTokens == 85)
    }

    @Test("A response without the breakdown still decodes")
    func toleratesMissingBreakdown() throws {
        // Gemini reports no such field, and OpenAI omits it on non-reasoning
        // responses; absence is information, not an error.
        let usage = try JSONDecoder().decode(
            OpenAIWire.Usage.self,
            from: Data(#"{"input_tokens":10,"output_tokens":2}"#.utf8)
        )
        #expect(usage.outputTokensDetails == nil)
        #expect(usage.inputTokens == 10)
    }

    @Test("Reasoning tokens appear in the human-readable summary")
    func summaryIncludesReasoning() {
        let usage = AIUsage(
            inputTokens: 100, outputTokens: 20, totalTokens: 120, reasoningTokens: 8
        )
        #expect(usage.summary.contains("reasoning 8"))
        // Still fine for a provider that reports no such thing.
        #expect(!AIUsage(inputTokens: 1, outputTokens: 1, totalTokens: 2)
            .summary.contains("reasoning"))
    }
}

/// The settle delay is a measured value, not a guess, so its envelope is worth
/// asserting.
@Suite("Settle delay")
struct SettleDelayTests {

    @Test("The settle delay covers the measured transition envelope")
    func coversMeasuredTransitions() {
        let coordinator = TaskCoordinator(
            captureService: ScreenCaptureService(displayManager: DisplayManager()),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager()
        )

        // Warm application transitions, sampled from a 60fps capture stream,
        // finished between 94ms and 166ms. The delay must clear that envelope
        // with margin, or Curo photographs the previous screen.
        #expect(coordinator.settleDelay >= .milliseconds(180))
        // And it must stay small enough to be worth paying on every step.
        #expect(coordinator.settleDelay <= .milliseconds(250))
    }
}
