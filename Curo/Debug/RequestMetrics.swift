#if DEBUG
import Foundation

/// What one analysis request cost, in time and tokens.
struct RequestRecord: Sendable {
    let model: String
    let reasoningEffort: String
    let totalSeconds: TimeInterval
    let inputTokens: Int?
    let cachedInputTokens: Int?
    let outputTokens: Int?
    let reasoningTokens: Int?

    /// Input tokens that were actually charged at full rate.
    var uncachedInputTokens: Int? {
        guard let inputTokens else { return nil }
        return inputTokens - (cachedInputTokens ?? 0)
    }
}

/// Token prices, in US dollars per million tokens.
///
/// **These are not known to Curo.** OpenAI's API returns usage but not pricing,
/// and pricing changes over time, so anything hardcoded here would go stale
/// silently and be quoted with false authority. The rates therefore default to
/// *unset*, and every cost figure Curo shows is absent until someone supplies
/// them from the current pricing page:
///
/// ```
/// CURO_PRICE_INPUT=1.25 CURO_PRICE_CACHED_INPUT=0.125 CURO_PRICE_OUTPUT=10.00
/// ```
///
/// Token counts are always shown regardless — they are measured fact, and they
/// are what actually scales with usage.
struct TokenPricing: Sendable {
    let inputPerMillion: Double
    let cachedInputPerMillion: Double
    let outputPerMillion: Double

    /// Reads rates from the environment, or `nil` when they are not configured.
    static var configured: TokenPricing? {
        let environment = ProcessInfo.processInfo.environment
        guard let input = environment["CURO_PRICE_INPUT"].flatMap(Double.init),
              let output = environment["CURO_PRICE_OUTPUT"].flatMap(Double.init)
        else { return nil }
        return TokenPricing(
            inputPerMillion: input,
            // Cached input is normally discounted; without a stated rate,
            // assume it is charged in full rather than flattering the estimate.
            cachedInputPerMillion: environment["CURO_PRICE_CACHED_INPUT"]
                .flatMap(Double.init) ?? input,
            outputPerMillion: output
        )
    }

    func estimatedCost(for record: RequestRecord) -> Double {
        let uncached = Double(record.uncachedInputTokens ?? 0) / 1_000_000 * inputPerMillion
        let cached = Double(record.cachedInputTokens ?? 0) / 1_000_000 * cachedInputPerMillion
        let output = Double(record.outputTokens ?? 0) / 1_000_000 * outputPerMillion
        return uncached + cached + output
    }
}

/// Development-only tally of what Curo's requests cost.
///
/// ## Privacy
///
/// `#if DEBUG` only, in memory only, for the life of the process. It holds
/// counts and durations — never a goal, an instruction, a screenshot, a target
/// label or an API key — and nothing here is written to disk or sent anywhere.
/// Its whole purpose is local engineering visibility.
final class RequestMetrics: @unchecked Sendable {

    static let shared = RequestMetrics()

    private let lock = NSLock()
    private var _records: [RequestRecord] = []

    /// Bounded so a long session cannot grow without limit.
    private static let maximumRecords = 200

    private init() {}

    func record(_ record: RequestRecord) {
        lock.lock(); defer { lock.unlock() }
        _records.append(record)
        if _records.count > Self.maximumRecords {
            _records.removeFirst(_records.count - Self.maximumRecords)
        }
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        _records.removeAll()
    }

    var records: [RequestRecord] {
        lock.lock(); defer { lock.unlock() }
        return _records
    }

    var last: RequestRecord? { records.last }
    var count: Int { records.count }

    private func mean(_ value: (RequestRecord) -> Int?) -> Double {
        let values = records.compactMap(value)
        guard !values.isEmpty else { return 0 }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    var averageSeconds: Double {
        let all = records.map(\.totalSeconds)
        guard !all.isEmpty else { return 0 }
        return all.reduce(0, +) / Double(all.count)
    }

    var averageInputTokens: Double { mean(\.inputTokens) }
    var averageCachedTokens: Double { mean(\.cachedInputTokens) }
    var averageOutputTokens: Double { mean(\.outputTokens) }
    var averageReasoningTokens: Double { mean(\.reasoningTokens) }

    /// Share of requests that got any cache hit at all — the number that says
    /// whether prompt caching is actually engaging.
    var cacheHitRate: Double {
        let all = records.compactMap(\.cachedInputTokens)
        guard !all.isEmpty else { return 0 }
        return Double(all.filter { $0 > 0 }.count) / Double(all.count)
    }

    /// Mean cost of one request, or `nil` when no pricing has been configured.
    var averageCost: Double? {
        guard let pricing = TokenPricing.configured, !records.isEmpty else { return nil }
        return records.map(pricing.estimatedCost).reduce(0, +) / Double(records.count)
    }

    /// §22's scenarios: what a task of each length costs, at the observed
    /// average. `nil` until pricing is configured.
    func estimatedCost(requests: Int) -> Double? {
        averageCost.map { $0 * Double(requests) }
    }
}
#endif
