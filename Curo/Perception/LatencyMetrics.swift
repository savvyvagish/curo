import Foundation

/// Bounded, in-memory numeric telemetry. Never stores labels, goals, pixels,
/// credentials, response bodies or identifiers. Stages overlap; do not sum them.
final class LatencyMetrics {
    enum Stage: String, CaseIterable {
        case axRead, axIPC, stateBuild, stabilization, streamStart, capture
        case encoding, serialization, network, decoding, verification, localGuidance, analysis, retry, taskLifetime
    }
    struct Summary: Codable {
        let count: Int
        let averageMS: Double
        let p50MS: Double
        let p95MS: Double
    }
    static let shared = LatencyMetrics()
    private var samples: [Stage: [Double]] = [:]
    private var counts: [Stage: Int] = [:]
    private var totals: [Stage: Double] = [:]
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    func record(_ stage: Stage, since start: Double) {
        let ms = (Self.now - start) * 1000
        counts[stage, default: 0] += 1
        totals[stage, default: 0] += ms
        samples[stage, default: []].append(ms)
        if samples[stage, default: []].count > 256 { samples[stage]?.removeFirst() }
    }
    func measure<T>(_ stage: Stage, _ body: () throws -> T) rethrows -> T {
        let start = Self.now
        defer { record(stage, since: start) }
        return try body()
    }
    var summaries: [String: Summary] {
        var result: [String: Summary] = [:]
        for (stage, values) in samples {
            let sorted = values.sorted(), count = counts[stage, default: 0]
            result[stage.rawValue] = Summary(count: count, averageMS: totals[stage, default: 0] / Double(count),
                p50MS: sorted[Int(Double(sorted.count - 1) * 0.5)],
                p95MS: sorted[Int(ceil(Double(sorted.count - 1) * 0.95))])
        }
        return result
    }
    func reset() { samples.removeAll(); counts.removeAll(); totals.removeAll() }
    func reportIfEnabled() {
        guard ProcessInfo.processInfo.environment["CURO_PROFILE_LATENCY"] == "1" else { return }
        for (stage, summary) in summaries.sorted(by: { $0.key < $1.key }) {
            Log.guidance.info("Latency \(stage, privacy: .public): n=\(summary.count, privacy: .public) avg_ms=\(summary.averageMS, privacy: .public) p50_ms=\(summary.p50MS, privacy: .public) p95_ms=\(summary.p95MS, privacy: .public)")
        }
    }
}
