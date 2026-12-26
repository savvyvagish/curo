import CoreGraphics
import Foundation

/// Curo's Gemini implementation of `AIClient`.
///
/// Uses the **Interactions API** (`POST /v1beta/interactions`), which Google
/// now recommends for new development; `generateContent` is documented as legacy.
/// Structured output is enforced through `response_format.schema` so the reply is
/// decodable JSON rather than prose that has to be salvaged.
///
/// No third-party SDK: the request is one JSON POST over `URLSession`, which
/// keeps the project dependency-free and avoids pinning it to an SDK's release
/// cycle.
///
/// ## Privacy
///
/// A screenshot is transmitted only inside a request the user explicitly
/// triggered, only to this endpoint, and is released as soon as the request
/// completes. Nothing is written to disk. Logs record sizes, timings and status
/// — never image bytes, never the prompt's screen content, never the API key.
final class GeminiClient: AIClient, @unchecked Sendable {

    /// Default model.
    ///
    /// Chosen as the current stable Flash-tier multimodal model: Curo's user is
    /// waiting in front of an overlay, so latency matters as much as capability,
    /// and the Flash tier is the one Google positions for exactly that. It is
    /// overridable via `CURO_GEMINI_MODEL` so a different tier can be tried
    /// without a rebuild.
    static let defaultModel = "gemini-3.7-flash"

    private static let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!

    let modelIdentifier: String
    private let session: URLSession
    private let pause: PauseController

    #if DEBUG
    /// The last structured JSON body, kept only so the diagnostics window can
    /// show what the model actually returned.
    ///
    /// Debug builds only, and never logged: this text describes the user's
    /// screen, so it is exactly the kind of content that must not reach the
    /// unified log or a release binary.
    private(set) nonisolated(unsafe) var lastRawResponseJSON: String?
    private(set) nonisolated(unsafe) var lastUsage: AIUsage?
    #endif

    /// - Parameter session: defaults to a session that persists nothing. Never
    ///   `URLSession.shared`, whose on-disk cache would write model responses —
    ///   which describe the user's screen — into `~/Library/Caches`.
    init(model: String? = nil, session: URLSession = AIURLSession.makeEphemeral(), pause: PauseController = PauseController()) {
        self.modelIdentifier = APIKeyProvider.model(
            for: .gemini, explicit: model, default: Self.defaultModel
        )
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
        guard let apiKey = APIKeyProvider.key(for: .gemini) else {
            throw AIError.missingAPIKey(provider: AIProvider.gemini.displayName)
        }

        let payload = try ScreenEncoder.encode(screen, maximumBytes: AIProvider.gemini.maximumRequestBytes)
        let started = Date()

        Log.ai.info(
            """
            Analysing screen with \(self.modelIdentifier, privacy: .public): \
            image \(Int(payload.pixelSize.width), privacy: .public)×\
            \(Int(payload.pixelSize.height), privacy: .public)px, \
            \(payload.byteCount / 1024, privacy: .public)KB
            """
        )

        let request = try makeURLRequest(
            apiKey: apiKey,
            goal: goal,
            payload: payload,
            screen: screen,
            context: context
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await pause.withAccess(generation: generation) { [session] in
                try await session.data(for: request)
            }
        } catch is CancellationError {
            throw AIError.cancelled
        } catch let error as URLError {
            if error.code == .cancelled { throw AIError.cancelled }
            Log.ai.error("Network failure: \(error.code.rawValue, privacy: .public)")
            throw AIError.networkUnavailable
        }

        try Task.checkCancellation()

        guard let http = response as? HTTPURLResponse else {
            throw AIError.invalidResponse(diagnostic: "the response was not HTTP")
        }

        guard (200..<300).contains(http.statusCode) else {
            throw mapFailure(status: http.statusCode, body: data, headers: http)
        }

        let decoded = try decodeAnalysis(
            from: data,
            duration: Date().timeIntervalSince(started)
        )

        Log.ai.info(
            """
            Analysis complete: task \(decoded.taskState.rawValue, privacy: .public), \
            confidence \(String(format: "%.2f", decoded.confidence), privacy: .public), \
            target \(decoded.nextStep?.target != nil ? "yes" : "no", privacy: .public), \
            \(String(format: "%.0f", decoded.duration * 1000), privacy: .public)ms
            """
        )

        return decoded
    }

    // MARK: - Request construction

    private func makeURLRequest(
        apiKey: String,
        goal: String,
        payload: ModelImagePayload,
        screen: CapturedScreen,
        context: ConversationContext?
    ) throws -> URLRequest {
        // Image before text: the documented ordering for multimodal input, and
        // it lets the instruction refer to an image the model has already read.
        var input: [GeminiWire.InputItem] = [
            .image(base64: payload.base64Data, mimeType: payload.mimeType),
            .text(GeminiPrompt.userTurn(goal: goal, payload: payload, screen: screen, context: context)),
        ]

        if let history = context?.promptSummary {
            input.append(.text("Earlier in this task:\n\(history)"))
        }

        let body = GeminiWire.Request(
            model: modelIdentifier,
            systemInstruction: GeminiPrompt.systemInstruction,
            input: input,
            responseFormat: GeminiWire.ResponseFormat(schema: ScreenAnalysisSchema.schema)
        )

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Header rather than a query parameter: a key in a URL leaks into logs,
        // proxies and crash reports far too easily.
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.timeoutInterval = 60

        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw AIError.invalidResponse(diagnostic: "the request could not be encoded")
        }

        return request
    }

    // MARK: - Response handling

    private func decodeAnalysis(from data: Data, duration: TimeInterval) throws -> ScreenAnalysis {
        let envelope: GeminiWire.Response
        do {
            envelope = try JSONDecoder().decode(GeminiWire.Response.self, from: data)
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
                inputTokens: $0.totalInputTokens,
                outputTokens: $0.totalOutputTokens,
                totalTokens: $0.totalTokens
            )
        }
        #endif

        let payload: SchemaPayload
        do {
            payload = try JSONDecoder().decode(SchemaPayload.self, from: jsonData)
        } catch {
            // The schema should make this impossible; if it happens, say so
            // plainly rather than silently returning an empty analysis.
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
                    // A target survives only if the box is well-formed. A
                    // malformed box becomes no target rather than a wrong one.
                    target: step.target.flatMap { target in
                        GeminiTargetDecoder.decode(
                            box: target.box2d,
                            label: target.label,
                            semanticDescription: target.semanticDescription
                        )
                    }
                )
            },
            confidence: payload.confidence,
            message: payload.message?.isEmpty == false ? payload.message : nil,
            modelIdentifier: envelope.model ?? modelIdentifier,
            duration: duration
        )
    }

    private func mapFailure(status: Int, body: Data, headers: HTTPURLResponse) -> AIError {
        let envelope = try? JSONDecoder().decode(GeminiWire.ErrorEnvelope.self, from: body)
        let reason = envelope?.error?.message ?? "no further detail was provided"

        // Never log the body verbatim — it can echo request content back.
        Log.ai.error("Gemini request failed with HTTP \(status, privacy: .public)")

        switch status {
        case 400 where reason.localizedCaseInsensitiveContains("model"):
            return .modelUnavailable(model: modelIdentifier)
        case 401, 403:
            return .authenticationFailed
        case 404:
            return .modelUnavailable(model: modelIdentifier)
        case 429:
            let retryAfter = (headers.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init)
            return .rateLimited(retryAfter: retryAfter)
        default:
            return .requestFailed(status: status, diagnostic: reason)
        }
    }

    /// The JSON body the schema produces. Private because nothing outside this
    /// file should think in the model's field names.
    private struct SchemaPayload: Decodable {
        let taskState: String
        let screenSummary: String
        let goalInterpretation: String
        let nextStep: Step?
        let confidence: Double
        let message: String?

        struct Step: Decodable {
            let instruction: String
            let target: Target?
        }

        struct Target: Decodable {
            let label: String
            let semanticDescription: String
            let box2d: [Int]

            enum CodingKeys: String, CodingKey {
                case label
                case semanticDescription = "semantic_description"
                case box2d = "box_2d"
            }
        }

        enum CodingKeys: String, CodingKey {
            case confidence, message
            case taskState = "task_state"
            case screenSummary = "screen_summary"
            case goalInterpretation = "goal_interpretation"
            case nextStep = "next_step"
        }
    }
}
