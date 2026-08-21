import Foundation

/// How much internal reasoning OpenAI should spend before answering.
///
/// ## Why this is a knob at all
///
/// Profiling the closed loop put **~4.0s of a ~5.2s click-to-guidance cycle
/// inside OpenAI's own inference** — roughly 77% of the wait. Client work
/// (capture, encode, parse, render) totalled ~175ms, so there is essentially
/// nothing left to win locally. Reasoning effort is the one request-level
/// parameter that moves inference time without changing the model, the image, or
/// the loop's behaviour.
///
/// ## Why the values are exactly these two
///
/// `gpt-5.6-luna` accepts `none`, `low`, `medium`, `high`, `xhigh` and `max`
/// (notably **not** `minimal`, which belonged to GPT-5). Curo deliberately
/// exposes only the two the experiment is about. `high` and above buy accuracy
/// Curo does not need for "find this button" while costing the latency the whole
/// exercise is trying to remove, and `none` is a different question — whether a
/// non-reasoning pass can localise at all — worth asking separately rather than
/// smuggling in as a config value someone might set casually.
///
/// Sending nothing is *not* equivalent to a default here: OpenAI applies
/// `medium` server-side when the field is absent, which is what Curo was
/// silently getting before this type existed.
enum OpenAIReasoningEffort: String, CaseIterable, Sendable {

    /// Less internal deliberation before answering.
    case low

    /// OpenAI's server-side default, and what Curo used implicitly until the
    /// latency experiment made the choice explicit.
    case medium

    /// What Curo uses unless something overrides it.
    ///
    /// **`low`, and only because the reason not to was removed first.**
    ///
    /// `low` was always the faster arm — around 25% off total latency on
    /// distinct goals, which lands almost entirely in the inference stage that
    /// profiling showed dominates the loop. What disqualified it was terminal
    /// states: on a goal already satisfied it would return `needs_action` and
    /// point at a real, correctly located control rather than reporting
    /// `completed`, and Curo's loop only ends when a terminal state is reported.
    ///
    /// That was a prompt weakness, not a capability ceiling. Once
    /// `OpenAIPrompt` gained an explicit decision order — judge completion
    /// *before* looking for anything to click — and worked examples of the
    /// distinction, `low` went from 9/10 to **10/10** on the probe that exposed
    /// the failure, with zero invalid responses and no `completed` reply ever
    /// carrying a target. Localisation did not pay for it: on the smallest
    /// target measured, `low` centred its box 1.7px from true against `medium`'s
    /// 6.1px.
    ///
    /// The telling detail is that every pre-change failure spent **zero**
    /// reasoning tokens. Given the option to skip deliberation the model skipped
    /// the "is this already done?" step entirely; the decision order made that
    /// step non-optional, and zero-reasoning replies stopped appearing on this
    /// task altogether.
    static let standard: OpenAIReasoningEffort = .low

    /// Overrides the effort without a rebuild, for development and benchmarking.
    static let environmentVariable = "CURO_OPENAI_REASONING_EFFORT"

    var displayName: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        }
    }

    /// Resolves the effort: explicit argument, then environment override, then
    /// `standard`. An unrecognised environment value falls through to
    /// `standard` rather than failing a request at the API.
    static func resolved(explicit: OpenAIReasoningEffort? = nil) -> OpenAIReasoningEffort {
        if let explicit { return explicit }
        if let raw = ProcessInfo.processInfo.environment[environmentVariable],
           let parsed = OpenAIReasoningEffort(rawValue: raw.lowercased()) {
            return parsed
        }
        return standard
    }
}
