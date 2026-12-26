import Foundation

/// Token usage, when a provider reports it.
///
/// Provider-neutral and all-optional: the two APIs report different subsets, and
/// a field being absent is information rather than an error.
struct AIUsage: Equatable, Sendable {
    let inputTokens: Int?
    let outputTokens: Int?
    let totalTokens: Int?
    /// The share of `outputTokens` spent on internal reasoning, where the
    /// provider breaks it out. Curo surfaces it because reasoning tokens are
    /// generated serially and are therefore the clearest single predictor of how
    /// long a response took.
    var reasoningTokens: Int?

    /// The share of `inputTokens` served from the provider's prompt cache.
    ///
    /// Curo's constant system instruction is about half of every request's
    /// input, so whether it was cached is the difference between paying for it
    /// once and paying for it every time.
    var cachedInputTokens: Int?

    init(
        inputTokens: Int?,
        outputTokens: Int?,
        totalTokens: Int?,
        reasoningTokens: Int? = nil,
        cachedInputTokens: Int? = nil
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.reasoningTokens = reasoningTokens
        self.cachedInputTokens = cachedInputTokens
    }

    /// Fraction of input tokens that came from cache, when both are known.
    var cacheHitRate: Double? {
        guard let inputTokens, inputTokens > 0, let cachedInputTokens else { return nil }
        return Double(cachedInputTokens) / Double(inputTokens)
    }

    var summary: String {
        let parts = [
            inputTokens.map { "in \($0)" },
            cachedInputTokens.map { "cached \($0)" },
            outputTokens.map { "out \($0)" },
            reasoningTokens.map { "reasoning \($0)" },
            totalTokens.map { "total \($0)" },
        ].compactMap { $0 }
        return parts.isEmpty ? "not reported" : parts.joined(separator: " · ")
    }
}

/// Optional developer-facing detail a client may expose.
///
/// Deliberately **separate from `AIClient`**. Raw response bodies and token
/// counts are debugging concerns; putting them on the main protocol would force
/// every future provider — and any server-side proxy — to carry a capability
/// that has nothing to do with analysing a screen. Consumers that want the
/// detail conditionally cast for it, and work fine without it.
protocol AIDiagnosticsProviding {
    /// The last structured JSON, with screen text redacted.
    ///
    /// Describes the user's screen, so it is debug-only and must never be
    /// logged or persisted.
    var lastRawResponseJSON: String? { get }

    /// Token usage from the last request, when the provider reports it.
    var lastUsage: AIUsage? { get }
}

#if DEBUG
/// Retain useful schema/geometry diagnostics without retaining screen prose.
/// Unknown keys and arbitrary enum values are excluded as well as known text.
enum ResponseDiagnostics {
    static func redacted(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let fields: Set<String> = ["task_state", "previous_outcome", "screen_summary", "goal_interpretation",
            "next_step", "confidence", "message", "instruction", "interaction", "target", "end_target",
            "expected_effect", "label", "semantic_description", "x", "y", "width", "height", "box_2d"]
        let enums: [String: Set<String>] = [
            "task_state": ["needs_action", "completed", "blocked", "uncertain"],
            "previous_outcome": ["as_expected", "unexpected"],
            "interaction": ["click", "drag", "type", "select", "inspect"],
        ]
        func clean(_ value: Any, key: String) -> Any {
            if let text = value as? String { return enums[key]?.contains(text) == true ? text : "[redacted]" }
            if let dictionary = value as? [String: Any] {
                return Dictionary(uniqueKeysWithValues: dictionary.filter { fields.contains($0.key) }.map { ($0.key, clean($0.value, key: $0.key)) })
            }
            if let array = value as? [Any] { return array.map { clean($0, key: key) } }
            return value
        }
        guard let result = try? JSONSerialization.data(withJSONObject: clean(object, key: ""), options: [.sortedKeys]) else { return nil }
        return String(decoding: result, as: UTF8.self)
    }
}
#endif
