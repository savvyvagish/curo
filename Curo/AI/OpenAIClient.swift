import CoreGraphics
import Foundation

/// Curo's OpenAI implementation of `AIClient`.
///
/// Uses the **Responses API** (`POST /v1/responses`), which OpenAI recommends
/// for new projects over Chat Completions. Structured output goes through
/// `text.format` with `strict: true`, so the reply is schema-constrained rather
/// than merely requested.
///
/// No SDK: one JSON POST over `URLSession`, matching the Gemini adapter and
/// keeping the project dependency-free.
///
/// ## Privacy
///
/// Identical guarantees to the Gemini adapter: a screenshot is transmitted only
/// inside a user-triggered request, only to this endpoint, and is released when
/// the request finishes. Nothing is written to disk. Logs carry sizes, timings
/// and status — never image bytes, never screen content, never the API key.
final class OpenAIClient: AIClient, @unchecked Sendable {

    /// Default model.
    ///
    /// `gpt-5.6-luna` is the cost-optimised tier that still supports image input
    /// and structured outputs. Two reasons it is the default rather than a
    /// stronger sibling: Curo's user is waiting at an overlay, so latency
    /// matters; and it is the tier-comparable counterpart to Gemini's Flash
    /// model, which makes the benchmark a fair fight rather than a
    /// price-bracket mismatch. `CURO_OPENAI_MODEL` switches to `gpt-5.6-terra`
    /// or `gpt-5.6-sol` when more capability is worth the cost.
    static let defaultModel = "gpt-5.6-luna"

    /// Image detail level.
    ///
    /// `auto` resolves to `original` on GPT-5.6, preserving the screenshot's
    /// dimensions. OpenAI's guidance is that this setting is the one that
    /// "excels at… small-object detection", which is precisely what locating a
    /// toolbar button demands. `low` would downscale to 512×512 and cost less,
    /// but Curo's stated priority is localisation accuracy first — a cheaper
    /// request that points at the wrong control is worth nothing.
    static let imageDetail = "auto"

    private static let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    /// Groups Curo's requests for prompt caching.
    ///
    /// Constant and content-free on purpose. It exists only so OpenAI routes
    /// requests that share Curo's system instruction to the same cache; it must
    /// never encode a goal, a screen, or anything about the user. Bump the
    /// suffix when the instruction changes materially, so a stale prefix is not
    /// being matched against a new one.
    static let promptCacheKey = "curo-screen-analysis-v1"

    /// Ceiling for one attempt. Generous against a slow analysis, short enough
    /// that a hung request does not leave Curo looking frozen.
    static let requestTimeout: TimeInterval = 45

    let modelIdentifier: String

    /// How hard the model deliberates. Resolved once at construction from
    /// `OpenAIReasoningEffort`, never spelled out at the call site.
    let reasoningEffort: OpenAIReasoningEffort

    private let session: URLSession
    private let pause: PauseController

    #if DEBUG
    private(set) nonisolated(unsafe) var lastRawResponseJSON: String?
    private(set) nonisolated(unsafe) var lastUsage: AIUsage?
    #endif

    init(
        model: String? = nil,
        reasoningEffort: OpenAIReasoningEffort? = nil,
        session: URLSession = AIURLSession.makeEphemeral(), pause: PauseController = PauseController()
    ) {
        self.modelIdentifier = APIKeyProvider.model(
            for: .openAI, explicit: model, default: Self.defaultModel
        )
        self.reasoningEffort = OpenAIReasoningEffort.resolved(explicit: reasoningEffort)
        self.session = session
        self.pause = pause
    }

    // MARK: - AIClient

    func analyzeScreen(
        goal: String,
        screen: CapturedScreen,
        context: ConversationContext?
    ) async throws -> ScreenAnalysis {
        let generation = screen.privacyGeneration ?? pause.generation
        try pause.checkAccess(generation: generation)
        guard let apiKey = APIKeyProvider.key(for: .openAI) else {
            throw AIError.missingAPIKey(provider: AIProvider.openAI.displayName)
        }

        let payload = try LatencyMetrics.shared.measure(.encoding) { try ScreenEncoder.encode(
            screen,
            maximumBytes: AIProvider.openAI.maximumRequestBytes
        ) }
        let started = Date()

        Log.ai.info(
            """
            Analysing screen with \(self.modelIdentifier, privacy: .public): \
            image \(Int(payload.pixelSize.width), privacy: .public)×\
            \(Int(payload.pixelSize.height), privacy: .public)px, \
            \(payload.byteCount / 1024, privacy: .public)KB, detail \(Self.imageDetail, privacy: .public), \
            reasoning \(self.reasoningEffort.rawValue, privacy: .public)
            """
        )

        let request = try LatencyMetrics.shared.measure(.serialization) {
            try makeURLRequest(apiKey: apiKey, goal: goal, payload: payload, context: context)
        }

        let (data, _) = try await send(request, generation: generation)

        let decoded = try LatencyMetrics.shared.measure(.decoding) {
            try decodeAnalysis(from: data, duration: Date().timeIntervalSince(started))
        }

        #if DEBUG
        RequestMetrics.shared.record(
            RequestRecord(
                model: modelIdentifier,
                reasoningEffort: reasoningEffort.rawValue,
                totalSeconds: decoded.duration,
                inputTokens: lastUsage?.inputTokens,
                cachedInputTokens: lastUsage?.cachedInputTokens,
                outputTokens: lastUsage?.outputTokens,
                reasoningTokens: lastUsage?.reasoningTokens
            )
        )
        #endif

        Log.ai.info(
            """
            Analysis complete: task \(decoded.taskState.rawValue, privacy: .public), \
            interaction \(decoded.nextStep?.interaction.rawValue ?? "—", privacy: .public), \
            confidence \(String(format: "%.2f", decoded.confidence), privacy: .public), \
            target \(decoded.nextStep?.target != nil ? "yes" : "no", privacy: .public), \
            \(String(format: "%.0f", decoded.duration * 1000), privacy: .public)ms
            """
        )

        return decoded
    }

    // MARK: - Sending

    /// Text-only semantic reasoning over a current, bounded Accessibility tree.
    /// Shares transport, credentials, cancellation and store:false with vision.
    func planUI(goal: String, state: ComputerState, context: ConversationContext?,
                verification: String, generation: UUID) async throws -> SemanticPlan {
        try pause.checkAccess(generation: generation)
        guard let apiKey = APIKeyProvider.key(for: .openAI) else {
            throw AIError.missingAPIKey(provider: AIProvider.openAI.displayName)
        }
        let serializationStart = LatencyMetrics.now
        let body = OpenAIWire.Request(model: modelIdentifier,
            instructions: SemanticPlan.instructions,
            input: [.init(role: "user", content: [
                .text("Original user goal: \(goal)"),
                .text("Current UI data: \(try state.promptData())"),
                .text("Previous action history: \(context?.promptSummary ?? "None")"),
                .text("Local verification: \(verification)")
            ])],
            text: .init(format: .init(name: "semantic_guidance", schema: SemanticPlan.schema)),
            reasoning: .init(effort: reasoningEffort.rawValue),
            promptCacheKey: "curo-semantic-guidance-v2")
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = Self.requestTimeout
        request.httpBody = try JSONEncoder().encode(body)
        LatencyMetrics.shared.record(.serialization, since: serializationStart)
        let (data, _) = try await send(request, generation: generation)
        let decodingStart = LatencyMetrics.now
        defer { LatencyMetrics.shared.record(.decoding, since: decodingStart) }
        let envelope = try JSONDecoder().decode(OpenAIWire.Response.self, from: data)
        guard let json = envelope.jsonText else { throw AIError.invalidResponse(diagnostic: "missing semantic plan") }
        // No raw semantic JSON is retained by diagnostics.
        return try JSONDecoder().decode(SemanticPlan.self, from: Data(json.utf8))
    }

    /// Sends the request, retrying **at most once** and only for failures that a
    /// second attempt could plausibly fix.
    ///
    /// ## Why one, and why only these
    ///
    /// Every retry is another full-resolution screenshot uploaded and another
    /// inference paid for, and it delays the user by seconds while they sit
    /// looking at a stale screen. Retrying an authentication failure or a
    /// malformed request re-buys a certain failure; retrying a rate limit
    /// without respecting `Retry-After` makes the rate limit worse.
    ///
    /// So the list is deliberately short: a dropped connection, a timeout, and
    /// the transient 5xx family. Everything else — including cancellation —
    /// surfaces immediately.
    ///
    /// A retry re-sends the *same* request. It cannot produce a second guided
    /// action, because the analysis it feeds is the same analysis.
    private func send(_ request: URLRequest, generation: UUID) async throws -> (Data, HTTPURLResponse) {
        var lastError: AIError?

        for attempt in 1...2 {
            try pause.checkAccess(generation: generation)
            let networkStart = LatencyMetrics.now
            defer { LatencyMetrics.shared.record(.network, since: networkStart) }
            if attempt > 1 { LatencyMetrics.shared.record(.retry, since: LatencyMetrics.now) }

            do {
                let (data, response) = try await pause.withAccess(generation: generation) { [session] in
                    try await session.data(for: request)
                }
                guard let http = response as? HTTPURLResponse else {
                    throw AIError.invalidResponse(diagnostic: "the response was not HTTP")
                }

                if (200..<300).contains(http.statusCode) {
                    try pause.checkAccess(generation: generation)
                    return (data, http)
                }

                let failure = mapFailure(status: http.statusCode, body: data, headers: http)
                guard attempt == 1, Self.isWorthRetrying(status: http.statusCode) else {
                    throw failure
                }
                lastError = failure
            } catch let error as AIError {
                throw error
            } catch is CancellationError {
                throw AIError.cancelled
            } catch let error as URLError {
                if error.code == .cancelled { throw AIError.cancelled }
                Log.ai.error("Network failure: \(error.code.rawValue, privacy: .public)")
                guard attempt == 1, Self.isWorthRetrying(error) else {
                    throw AIError.networkUnavailable
                }
                lastError = .networkUnavailable
            }

            Log.ai.notice("Retrying the analysis once after a transient failure")
        }

        throw lastError ?? AIError.networkUnavailable
    }

    /// 5xx only. A 4xx means Curo asked for something wrong, and asking again
    /// unchanged will be wrong again; 429 is excluded because retrying a rate
    /// limit immediately is what caused it.
    private static func isWorthRetrying(status: Int) -> Bool {
        (500..<600).contains(status)
    }

    private static func isWorthRetrying(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost,
             .dnsLookupFailed, .notConnectedToInternet:
            true
        default:
            false
        }
    }

    // MARK: - Request

    private func makeURLRequest(
        apiKey: String,
        goal: String,
        payload: ModelImagePayload,
        context: ConversationContext?
    ) throws -> URLRequest {
        var content: [OpenAIWire.ContentItem] = [
            .image(
                dataURI: "data:\(payload.mimeType);base64,\(payload.base64Data)",
                detail: Self.imageDetail
            ),
            .text(OpenAIPrompt.userTurn(goal: goal, payload: payload)),
        ]

        if let history = context?.promptSummary {
            content.append(.text(OpenAIPrompt.contextTurn(history: history)))
        }

        let body = OpenAIWire.Request(
            model: modelIdentifier,
            instructions: OpenAIPrompt.systemInstruction,
            input: [OpenAIWire.Message(role: "user", content: content)],
            text: OpenAIWire.TextConfig(
                format: OpenAIWire.TextConfig.Format(
                    name: OpenAIScreenAnalysisSchema.name,
                    schema: OpenAIScreenAnalysisSchema.schema
                )
            ),
            reasoning: OpenAIWire.Request.ReasoningConfig(
                effort: reasoningEffort.rawValue
            ),
            promptCacheKey: Self.promptCacheKey
        )

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        // Measured analyses land between 2.5s and 5.5s, so 45s is far beyond any
        // healthy request while still failing in a length of time a person will
        // sit through. The previous 60s left Curo apparently stuck for a full
        // minute; with one retry the worst case is now bounded at ~90s rather
        // than being unbounded across attempts.
        request.timeoutInterval = Self.requestTimeout

        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw AIError.invalidResponse(diagnostic: "the request could not be encoded")
        }
        return request
    }

    // MARK: - Response

    private func decodeAnalysis(from data: Data, duration: TimeInterval) throws -> ScreenAnalysis {
        let envelope: OpenAIWire.Response
        do {
            envelope = try JSONDecoder().decode(OpenAIWire.Response.self, from: data)
        } catch {
            throw AIError.invalidResponse(diagnostic: "the response envelope could not be read")
        }

        guard let json = envelope.jsonText, let jsonData = json.data(using: .utf8) else {
            throw AIError.invalidResponse(diagnostic: "the response contained no model output")
        }

        #if DEBUG
        lastRawResponseJSON = ResponseDiagnostics.redacted(json)
        lastUsage = envelope.usage.map {
            AIUsage(
                inputTokens: $0.inputTokens,
                outputTokens: $0.outputTokens,
                totalTokens: $0.totalTokens,
                reasoningTokens: $0.outputTokensDetails?.reasoningTokens,
                cachedInputTokens: $0.inputTokensDetails?.cachedTokens
            )
        }
        #endif

        let payload: OpenAIWire.SchemaPayload
        do {
            payload = try JSONDecoder().decode(OpenAIWire.SchemaPayload.self, from: jsonData)
        } catch {
            throw AIError.schemaParsingFailed(diagnostic: "\(error)")
        }

        guard let taskState = ScreenAnalysis.TaskState(rawValue: payload.taskState) else {
            throw AIError.schemaParsingFailed(diagnostic: "unknown task_state '\(payload.taskState)'")
        }

        return ScreenAnalysis(
            taskState: taskState,
            screenSummary: payload.screenSummary,
            goalInterpretation: payload.goalInterpretation,
            nextStep: payload.nextStep.map { step in
                ScreenAnalysis.NextStep(
                    instruction: step.instruction,
                    // Never throws: an unknown value falls back to the
                    // instruction's verb, then to `.click`, and is logged rather
                    // than discarded so it can be seen in diagnostics.
                    interaction: Interaction.resolve(
                        rawValue: step.interaction,
                        instruction: step.instruction,
                        unrecognised: { _ in
                            Log.ai.error(
                                "Unrecognised interaction; fell back"
                            )
                            #if DEBUG
                            InteractionMetrics.shared.recordUnrecognised("[redacted]")
                            #endif
                        }
                    ),
                    // A malformed box becomes no target rather than a wrong one.
                    target: step.target.flatMap(Self.decodeAnchor),
                    // Same decoder, same validation: a destination is an anchor
                    // like any other, and a malformed one becomes no destination
                    // rather than a path drawn to nowhere.
                    endTarget: step.endTarget.flatMap(Self.decodeAnchor),
                    // An empty string is the same as none: it would add a blank
                    // line to the next prompt and claim an expectation exists.
                    expectedEffect: step.expectedEffect
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .flatMap { $0.isEmpty ? nil : $0 }
                )
            },
            confidence: payload.confidence,
            message: payload.message?.isEmpty == false ? payload.message : nil,
            modelIdentifier: envelope.model ?? modelIdentifier,
            duration: duration,
            // An unrecognised value simply means no observation, never a failed
            // response — this field is a note, not a result.
            previousOutcome: payload.previousOutcome
                .flatMap(ScreenAnalysis.PreviousOutcome.init(rawValue:))
        )
    }

    /// Both anchors go through this, so start and destination can never be
    /// validated differently.
    private static func decodeAnchor(_ anchor: OpenAIWire.SchemaPayload.Target) -> ScreenTarget? {
        OpenAITargetDecoder.decode(
            x: anchor.x,
            y: anchor.y,
            width: anchor.width,
            height: anchor.height,
            label: anchor.label,
            semanticDescription: anchor.semanticDescription
        )
    }

    private func mapFailure(status: Int, body: Data, headers: HTTPURLResponse) -> AIError {
        let envelope = try? JSONDecoder().decode(OpenAIWire.ErrorEnvelope.self, from: body)
        let diagnostic = envelope?.error?.message ?? "no further detail was provided"

        // Never log the body verbatim — it can echo request content back.
        Log.ai.error("OpenAI request failed with HTTP \(status, privacy: .public)")

        switch status {
        case 401, 403:
            return .authenticationFailed
        case 404:
            return .modelUnavailable(model: modelIdentifier)
        case 400 where diagnostic.localizedCaseInsensitiveContains("model"):
            return .modelUnavailable(model: modelIdentifier)
        case 429:
            let retryAfter = headers.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            return .rateLimited(retryAfter: retryAfter)
        default:
            return .requestFailed(status: status, diagnostic: diagnostic)
        }
    }
}
