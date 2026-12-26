import Foundation

/// A short speculative plan for the human, not a batch of executable actions.
/// Every step must be rebound to fresh AX data after a verified transition.
struct GuidanceContinuation: Decodable {
    let role: String
    let name: String
    let windowTitle: String
    let url: String?
    let instruction: String
    let interaction: String
    let expectedRole: String
    let expectedName: String
    let expectedEffect: String

    static let schema = JSONSchema.object(properties: [
        "role": .string(), "name": .string(), "windowTitle": .string(), "url": .string(nullable: true),
        "instruction": .string(), "interaction": .stringEnum(values: ["click", "type"]),
        "expectedRole": .string(), "expectedName": .string(), "expectedEffect": .string()
    ], required: ["role", "name", "windowTitle", "url", "instruction", "interaction", "expectedRole", "expectedName", "expectedEffect"], additionalProperties: false)
}

struct GuidancePlanCache {
    private(set) var steps: [GuidanceContinuation] = []
    private var goal = ""
    private var pid: Int32 = 0
    private var application = ""
    private var origin: String?
    private var expires = 0.0
    private var confidence = 0.0

    mutating func install(_ plan: SemanticPlan, goal: String, state: ComputerState, now: Double) {
        clear()
        guard plan.state == "needs_action", plan.confidence >= 0.85,
              state.accessibilityAvailable, !state.truncated, !state.busy else { return }
        steps = Array((plan.continuations ?? []).prefix(3))
        self.goal = goal; pid = state.processID; application = state.application
        origin = state.url.flatMap { URL(string: $0)?.host }
        expires = now + 120; confidence = plan.confidence
    }

    func resolve(goal: String, state: ComputerState, display: DisplayInfo, now: Double) -> (GuidanceContinuation, ScreenAnalysis)? {
        guard goal == self.goal, now < expires, state.processID == pid, state.application == application,
              state.accessibilityAvailable, !state.truncated, !state.busy, let next = steps.first,
              state.windowTitle == next.windowTitle,
              next.url.map({ state.url == $0 }) ?? (state.url.flatMap { URL(string: $0)?.host } == origin),
              !next.name.isEmpty, !next.instruction.isEmpty, !next.expectedName.isEmpty,
              !next.expectedEffect.isEmpty,
              let kind = Interaction(rawValue: next.interaction), [.click, .type].contains(kind) else { return nil }
        let candidates = state.elements.filter { $0.role == next.role && $0.name == next.name }
        guard candidates.count == 1, let candidate = candidates.first, candidate.enabled,
              let target = SemanticActionResolver.target(id: candidate.id, in: state, display: display) else { return nil }
        return (next, ScreenAnalysis(taskState: .needsAction, screenSummary: "Verified planned transition",
            goalInterpretation: goal, nextStep: .init(instruction: next.instruction, interaction: kind,
                target: target, expectedEffect: next.expectedEffect), confidence: confidence,
            message: nil, modelIdentifier: "local-plan", duration: 0, previousOutcome: .asExpected))
    }
    mutating func consume() { if !steps.isEmpty { steps.removeFirst() } }
    mutating func clear() { steps = []; goal = ""; pid = 0; application = ""; origin = nil; expires = 0; confidence = 0 }
}
