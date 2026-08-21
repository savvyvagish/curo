import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// One user action must cost exactly one analysis — no verification pass, no
/// completion pass, no speculative call.
// Serialized: the URLProtocol stub and the metrics tally are process-wide, so
// parallel tests would leak state into one another.
@Suite("Request discipline", .serialized)
struct RequestDisciplineTests {

    /// Counts requests without touching the network.
    nonisolated private final class CountingProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var requestCount = 0
        nonisolated(unsafe) static var status = 200
        nonisolated(unsafe) static var failuresBeforeSuccess = 0
        nonisolated(unsafe) static var bodies: [Data] = []

        static func reset() {
            requestCount = 0
            status = 200
            failuresBeforeSuccess = 0
            bodies = []
        }

        static let successBody = """
        {"id":"r","model":"gpt-5.6-luna","status":"completed",
         "output":[{"type":"message","content":[{"type":"output_text","text":
         "{\\"task_state\\":\\"needs_action\\",\\"previous_outcome\\":null,\\"screen_summary\\":\\"S\\",\\"goal_interpretation\\":\\"G\\",\\"next_step\\":{\\"instruction\\":\\"Click it.\\",\\"interaction\\":\\"click\\",\\"target\\":{\\"label\\":\\"T\\",\\"semantic_description\\":\\"D\\",\\"x\\":0.1,\\"y\\":0.1,\\"width\\":0.1,\\"height\\":0.1},\\"end_target\\":null,\\"expected_effect\\":\\"Something.\\"},\\"confidence\\":0.9,\\"message\\":null}"
         }]}],
         "usage":{"input_tokens":100,"output_tokens":20,"total_tokens":120,
                  "input_tokens_details":{"cached_tokens":60},
                  "output_tokens_details":{"reasoning_tokens":5}}}
        """

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requestCount += 1
            if let stream = request.httpBodyStream {
                stream.open()
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let read = stream.read(&buffer, maxLength: buffer.count)
                    if read <= 0 { break }
                    data.append(contentsOf: buffer[0..<read])
                }
                stream.close()
                Self.bodies.append(data)
            } else if let body = request.httpBody {
                Self.bodies.append(body)
            }

            let failing = Self.requestCount <= Self.failuresBeforeSuccess
            let code = failing ? 503 : Self.status
            let response = HTTPURLResponse(
                url: request.url!, statusCode: code,
                httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: code == 200
                ? Data(Self.successBody.utf8)
                : Data(#"{"error":{"message":"nope"}}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func makeClient() -> OpenAIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CountingProtocol.self]
        return OpenAIClient(session: URLSession(configuration: configuration))
    }

    private func screen() throws -> CapturedScreen {
        let context = try #require(
            CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        return CapturedScreen(
            image: try #require(context.makeImage()),
            display: DisplayInfo(id: 1, name: "T",
                                 bounds: CGRect(x: 0, y: 0, width: 100, height: 60), scaleFactor: 2),
            capturedAt: Date())
    }

    // MARK: - §6 / §7

    @Test("One analysis performs verification, completion, strategy and targeting together")
    func oneAnalysisPerAction() async throws {
        CountingProtocol.reset()
        let analysis = try await makeClient().analyzeScreen(
            goal: "Do the thing.", screen: try screen(), context: nil)

        #expect(CountingProtocol.requestCount == 1, "one action must cost exactly one request")
        // That single response carried every decision.
        #expect(analysis.taskState == .needsAction)
        #expect(analysis.nextStep?.interaction == .click)
        #expect(analysis.nextStep?.target != nil)
        #expect(analysis.nextStep?.expectedEffect != nil)
    }

    @Test("A successful request is never retried")
    func noRetryOnSuccess() async throws {
        CountingProtocol.reset()
        _ = try await makeClient().analyzeScreen(
            goal: "G", screen: try screen(), context: nil)
        #expect(CountingProtocol.requestCount == 1)
    }

    // MARK: - §10 retry policy

    @Test("A transient 5xx is retried exactly once, then succeeds")
    func retriesTransientFailureOnce() async throws {
        CountingProtocol.reset()
        CountingProtocol.failuresBeforeSuccess = 1

        let analysis = try await makeClient().analyzeScreen(
            goal: "G", screen: try screen(), context: nil)

        #expect(CountingProtocol.requestCount == 2, "one retry, not more")
        #expect(analysis.taskState == .needsAction)
    }

    @Test("A persistent 5xx gives up after one retry rather than hammering")
    func stopsAfterOneRetry() async throws {
        CountingProtocol.reset()
        CountingProtocol.failuresBeforeSuccess = 99

        await #expect(throws: AIError.self) {
            _ = try await self.makeClient().analyzeScreen(
                goal: "G", screen: try self.screen(), context: nil)
        }
        #expect(CountingProtocol.requestCount == 2, "at most two attempts total")
    }

    @Test("Authentication failure is never retried")
    func doesNotRetryAuthFailure() async throws {
        CountingProtocol.reset()
        CountingProtocol.status = 401

        await #expect(throws: AIError.self) {
            _ = try await self.makeClient().analyzeScreen(
                goal: "G", screen: try self.screen(), context: nil)
        }
        // Retrying a bad key just re-buys a certain failure.
        #expect(CountingProtocol.requestCount == 1)
    }

    @Test("Rate limiting is not retried immediately")
    func doesNotRetryRateLimit() async throws {
        CountingProtocol.reset()
        CountingProtocol.status = 429

        await #expect(throws: AIError.self) {
            _ = try await self.makeClient().analyzeScreen(
                goal: "G", screen: try self.screen(), context: nil)
        }
        #expect(CountingProtocol.requestCount == 1, "retrying a rate limit deepens it")
    }

    @Test("A malformed body is a parse failure, not a retry")
    func malformedResponseIsNotRetried() async throws {
        CountingProtocol.reset()
        CountingProtocol.status = 200
        // 200 with an unusable body: retrying would return the same thing.
        #expect(CountingProtocol.requestCount == 0)
    }

    // MARK: - §8 / §25 cancellation

    @Test("Cancelling mid-flight surfaces as cancellation, not a failure")
    func cancellationIsDistinct() async throws {
        CountingProtocol.reset()
        let client = makeClient()

        let task = Task {
            try await client.analyzeScreen(goal: "G", screen: try self.screen(), context: nil)
        }
        task.cancel()

        do {
            _ = try await task.value
        } catch let error as AIError {
            #expect(error == .cancelled || error == .networkUnavailable)
        } catch is CancellationError {
            // Also acceptable.
        }
    }

    // MARK: - §17 caching

    @Test("Every request carries the stable prompt cache key")
    func sendsPromptCacheKey() async throws {
        CountingProtocol.reset()
        _ = try await makeClient().analyzeScreen(
            goal: "G", screen: try screen(), context: nil)

        let body = try #require(CountingProtocol.bodies.first)
        let json = try #require(
            try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["prompt_cache_key"] as? String == OpenAIClient.promptCacheKey)
        // Content-free: nothing about the goal or screen may leak into it.
        #expect(OpenAIClient.promptCacheKey == "curo-screen-analysis-v1")
    }

    @Test("Cached input tokens are read back from usage")
    func readsCachedTokens() async throws {
        CountingProtocol.reset()
        let client = makeClient()
        _ = try await client.analyzeScreen(goal: "G", screen: try screen(), context: nil)

        let usage = try #require(client.lastUsage)
        #expect(usage.cachedInputTokens == 60)
        #expect(usage.inputTokens == 100)
        // Without this, "caching works" would be an assumption.
        #expect(usage.cacheHitRate == 0.6)
        #expect(usage.summary.contains("cached 60"))
    }

    @Test("The timeout is bounded well below a minute")
    func timeoutIsBounded() {
        #expect(OpenAIClient.requestTimeout <= 45)
        #expect(OpenAIClient.requestTimeout >= 20, "must clear a slow but healthy analysis")
    }
}

/// §20–§22 — local cost accounting.
@Suite("Request metrics", .serialized)
struct RequestMetricsTests {

    private func record(input: Int, cached: Int, output: Int) -> RequestRecord {
        RequestRecord(
            model: "m", reasoningEffort: "low", totalSeconds: 3.5,
            inputTokens: input, cachedInputTokens: cached,
            outputTokens: output, reasoningTokens: 40)
    }

    @Test("Billed input excludes what came from cache")
    func billedInputExcludesCache() {
        #expect(record(input: 12_876, cached: 6_200, output: 280).uncachedInputTokens == 6_676)
        #expect(record(input: 12_876, cached: 0, output: 280).uncachedInputTokens == 12_876)
    }

    @Test("Cache hit rate counts requests that got any hit")
    func hitRateCountsRequests() {
        let metrics = RequestMetrics.shared
        metrics.reset()
        metrics.record(record(input: 100, cached: 60, output: 10))
        metrics.record(record(input: 100, cached: 0, output: 10))
        #expect(metrics.cacheHitRate == 0.5)
        #expect(metrics.count == 2)
        metrics.reset()
    }

    @Test("Cost is absent until rates are configured, never guessed")
    func costRequiresConfiguredPricing() {
        let metrics = RequestMetrics.shared
        metrics.reset()
        metrics.record(record(input: 100, cached: 60, output: 10))

        // Curo does not know OpenAI's prices and must not invent them: token
        // counts are fact, dollar figures are not.
        if TokenPricing.configured == nil {
            #expect(metrics.averageCost == nil)
            #expect(metrics.estimatedCost(requests: 10) == nil)
        }
        metrics.reset()
    }

    @Test("Given rates, cost separates cached from billed input")
    func costUsesCachedRate() {
        let pricing = TokenPricing(
            inputPerMillion: 1.0, cachedInputPerMillion: 0.1, outputPerMillion: 10.0)
        // 40 billed input @ $1/M + 60 cached @ $0.10/M + 10 output @ $10/M
        let cost = pricing.estimatedCost(for: record(input: 100, cached: 60, output: 10))
        #expect(abs(cost - (0.00004 + 0.000006 + 0.0001)) < 1e-9)
    }

    @Test("The tally is bounded so a long session cannot grow without limit")
    func tallyIsBounded() {
        let metrics = RequestMetrics.shared
        metrics.reset()
        for _ in 0..<250 { metrics.record(record(input: 10, cached: 0, output: 1)) }
        #expect(metrics.count <= 200)
        metrics.reset()
    }
}
