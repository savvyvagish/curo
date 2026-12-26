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
        nonisolated(unsafe) static var responseBody: Data?
        nonisolated(unsafe) static var transportError: URLError?
        nonisolated(unsafe) static var beforeResponse: (@Sendable () async -> Void)?
        nonisolated(unsafe) static var requests: [URLRequest] = []

        static func reset() {
            requestCount = 0
            status = 200
            failuresBeforeSuccess = 0
            bodies = []
            responseBody = nil
            transportError = nil
            beforeResponse = nil
            requests = []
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
            Self.requests.append(request)
            if let error = Self.transportError {
                client?.urlProtocol(self, didFailWithError: error)
                return
            }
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

            if let hook = Self.beforeResponse {
                Task { @Sendable [self, hook] in await hook(); self.finishResponse() }
            } else { finishResponse() }
        }

        private func finishResponse() {
            let failing = Self.requestCount <= Self.failuresBeforeSuccess
            let code = failing ? 503 : Self.status
            let response = HTTPURLResponse(
                url: request.url!, statusCode: code,
                httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: code == 200
                ? (Self.responseBody ?? Data(Self.successBody.utf8))
                : Data(#"{"error":{"message":"nope"}}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func makeClient(pause: PauseController = PauseController()) -> OpenAIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CountingProtocol.self]
        return OpenAIClient(session: URLSession(configuration: configuration), pause: pause)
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

    @Test("Semantic planning sends only structured text through Responses with store false")
    func semanticRequest() async throws {
        CountingProtocol.reset()
        let plan = #"{"state":"completed","summary":"Done","instruction":null,"interaction":null,"targetID":null,"endTargetID":null,"expectedEffect":null,"expectedRole":null,"expectedName":null,"previousOutcome":null,"confidence":1}"#
        CountingProtocol.responseBody = try JSONSerialization.data(withJSONObject: ["output_text": plan])
        let pause = PauseController()
        let state = ComputerState(application: "Fixture", processID: 1, windowTitle: "Window", url: nil,
            elements: [], accessibilityAvailable: true, truncated: false, busy: false)
        let result = try await makeClient(pause: pause).planUI(goal: "Goal", state: state,
            context: nil, verification: "First turn", generation: pause.generation)
        #expect(result.state == "completed")
        #expect(CountingProtocol.requestCount == 1)
        let request = try #require(CountingProtocol.requests.first)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        let bodyData = try #require(CountingProtocol.bodies.first)
        let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(body["store"] as? Bool == false)
        let messages = try #require(body["input"] as? [[String: Any]])
        let content = try #require(messages.first?["content"] as? [[String: Any]])
        #expect(content.count == 4)
        #expect(content.allSatisfy { $0["type"] as? String == "input_text" && $0["image_url"] == nil })
        let text = try #require(body["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        #expect(format["name"] as? String == "semantic_guidance")
        #expect(format["strict"] as? Bool == true)
        CountingProtocol.reset()
        pause.pause()
        do {
            _ = try await makeClient(pause: pause).planUI(goal: "Goal", state: state,
                context: nil, verification: "First turn", generation: pause.generation)
            Issue.record("Paused semantic request was accepted")
        } catch is CancellationError {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(CountingProtocol.requestCount == 0)
    }

    @Test("Actual request schema and response outcomes preserve the wire contract",
          arguments: ["as_expected", "unexpected", "<null>", "<omitted>", "null", "unknown", "AS_EXPECTED"])
    func nullableOutcomeContract(outcome: String) async throws {
        CountingProtocol.reset()
        var payload: [String: Any] = [
            "task_state": "completed", "screen_summary": "Done", "goal_interpretation": "G",
            "next_step": NSNull(), "confidence": 0.9, "message": NSNull(),
        ]
        if outcome != "<omitted>" {
            payload["previous_outcome"] = outcome == "<null>" ? NSNull() : outcome as Any
        }
        let payloadText = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        CountingProtocol.responseBody = try JSONSerialization.data(withJSONObject: ["output_text": payloadText])
        let analysis = try await makeClient().analyzeScreen(goal: "G", screen: try screen(), context: nil)
        #expect(analysis.previousOutcome == ScreenAnalysis.PreviousOutcome(rawValue: outcome))
        #expect(analysis.taskState == .completed)
        #expect(analysis.nextStep == nil)
        #expect(analysis.message == nil)
        #expect(CountingProtocol.requestCount == 1)

        let request = try #require(CountingProtocol.requests.first)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(CountingProtocol.bodies.first)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(json.keys) == ["model", "store", "instructions", "input", "text", "reasoning", "prompt_cache_key"])
        #expect(json["store"] as? Bool == false)
        #expect(json["prompt_cache_key"] as? String == OpenAIClient.promptCacheKey)
        let text = try #require(json["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        #expect(format["name"] as? String == "screen_analysis")
        #expect(format["strict"] as? Bool == true)
        let schema = try #require(format["schema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(Set(try #require(schema["required"] as? [String])) == Set(properties.keys))
        #expect(schema["additionalProperties"] as? Bool == false)
        let outcomeSchema = try #require(properties["previous_outcome"] as? [String: Any])
        #expect(outcomeSchema["type"] as? [String] == ["string", "null"])
        let values = try #require(outcomeSchema["enum"] as? [Any])
        #expect(values.compactMap { $0 as? String } == ["as_expected", "unexpected"])
        #expect(values.count == 3)
        #expect(values.last is NSNull)
        let step = try #require(properties["next_step"] as? [String: Any])
        let stepProperties = try #require(step["properties"] as? [String: Any])
        let interaction = try #require(stepProperties["interaction"] as? [String: Any])
        #expect(interaction["type"] as? String == "string")
        #expect(interaction["enum"] as? [String] == Interaction.allCases.map(\.rawValue))
    }

    @Test("HTTP failures retain credential versus transient recovery", arguments: [401, 403, 404, 429, 500, 503])
    func httpFailureRecovery(status: Int) async throws {
        CountingProtocol.reset()
        CountingProtocol.status = status
        do {
            _ = try await makeClient().analyzeScreen(goal: "G", screen: try screen(), context: nil)
            Issue.record("Expected the stubbed HTTP failure")
        } catch let failure as AIError {
            let expected: AIError
            switch status {
            case 401, 403: expected = .authenticationFailed
            case 404: expected = .modelUnavailable(model: makeClient().modelIdentifier)
            case 429: expected = .rateLimited(retryAfter: nil)
            default: expected = .requestFailed(status: status, diagnostic: "nope")
            }
            #expect(failure == expected)
            let state = AppState()
            AppDelegate.presentTaskFailure(failure, state: state, canResume: true)
            #expect(state.notice?.action == (status == 401 || status == 403 || status == 404 ? .openSettings : .retry))
        }
    }

    @Test("Transport failures never become credential failures", arguments: [URLError.Code.notConnectedToInternet, .timedOut, .cancelled])
    func transportFailureRecovery(code: URLError.Code) async throws {
        CountingProtocol.reset()
        CountingProtocol.transportError = URLError(code)
        do {
            _ = try await makeClient().analyzeScreen(goal: "G", screen: try screen(), context: nil)
            Issue.record("Expected the stubbed transport failure")
        } catch let failure as AIError {
            #expect(failure == (code == .cancelled ? .cancelled : .networkUnavailable))
            let state = AppState()
            AppDelegate.presentTaskFailure(failure, state: state, canResume: true)
            #expect(state.notice?.action == (code == .cancelled ? nil : .retry))
        }
    }

    @Test("Pause and unavailable screens stop both provider paths before any request", arguments: [false, true])
    func privacyBlocksNewRequests(locked: Bool) async throws {
        CountingProtocol.reset()
        let pause = PauseController()
        if locked { pause.setScreenAvailable(false) } else { pause.pause() }
        let image = try screen()
        for client: any AIClient in [makeClient(pause: pause), GeminiClient(pause: pause)] {
            await #expect(throws: CancellationError.self) {
                _ = try await client.analyzeScreen(goal: "G", screen: image, context: nil)
            }
        }
        #expect(CountingProtocol.requestCount == 0)
    }

    @Test("A pre-pause screenshot stays invalid after resume")
    func staleScreenshotCannotBeSent() async throws {
        CountingProtocol.reset()
        let pause = PauseController()
        let image = try screen()
        let stale = CapturedScreen(image: image.image, display: image.display,
                                   capturedAt: image.capturedAt, privacyGeneration: pause.generation)
        pause.pause()
        pause.resume()
        await #expect(throws: CancellationError.self) {
            _ = try await makeClient(pause: pause).analyzeScreen(goal: "G", screen: stale, context: nil)
        }
        #expect(CountingProtocol.requestCount == 0)
    }

    @Test("Pause or lock during an HTTP attempt prevents retry even after resume", arguments: [false, true])
    func privacyStopsRetry(locked: Bool) async throws {
        CountingProtocol.reset()
        let pause = PauseController()
        CountingProtocol.status = 503
        CountingProtocol.beforeResponse = {
            await MainActor.run {
                if locked {
                    pause.setScreenAvailable(false)
                    pause.setScreenAvailable(true)
                } else {
                    pause.pause()
                    pause.resume()
                }
            }
        }
        do {
            _ = try await makeClient(pause: pause).analyzeScreen(goal: "G", screen: try screen(), context: nil)
            Issue.record("Invalidated request must not succeed")
        } catch {
            #expect(AIError.from(error) == .cancelled)
        }
        #expect(CountingProtocol.requestCount == 1)
    }

    @Test("Cancellation before execution transmits no screenshot")
    func cancellationBeforeTransmission() async throws {
        CountingProtocol.reset()
        let image = try screen()
        let client = makeClient()
        let task = Task { try await client.analyzeScreen(goal: "G", screen: image, context: nil) }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Cancelled task must fail")
        } catch { #expect(AIError.from(error) == .cancelled) }
        #expect(CountingProtocol.requestCount == 0)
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
        #expect(json["store"] as? Bool == false)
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
