import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Provider selection and per-provider configuration.
@Suite("Provider selection")
struct ProviderSelectionTests {

    @Test("Selecting a provider yields that provider's client")
    func selectionYieldsCorrectClient() {
        let store = AIProviderStore(provider: .gemini)
        #expect(store.currentClient() is GeminiClient)

        store.provider = .openAI
        #expect(store.currentClient() is OpenAIClient)

        store.provider = .gemini
        #expect(store.currentClient() is GeminiClient)
    }

    @Test("A specific provider's client can be fetched regardless of selection")
    func clientForSpecificProvider() {
        // The benchmark needs both at once, whichever is selected.
        let store = AIProviderStore(provider: .gemini)
        #expect(store.client(for: .openAI) is OpenAIClient)
        #expect(store.client(for: .gemini) is GeminiClient)
        #expect(store.provider == .gemini, "fetching must not change the selection")
    }

    @Test("Clients are memoised per provider")
    func clientsAreReused() {
        let store = AIProviderStore(provider: .gemini)
        let first = store.client(for: .gemini)
        let second = store.client(for: .gemini)
        #expect(first as AnyObject === second as AnyObject)
    }

    @Test("Each provider has its own key and model configuration")
    func providerConfigurationIsDistinct() {
        #expect(AIProvider.gemini.apiKeyEnvironmentVariable == "GEMINI_API_KEY")
        #expect(AIProvider.openAI.apiKeyEnvironmentVariable == "OPENAI_API_KEY")
        #expect(AIProvider.gemini.apiKeyFilename == "gemini-api-key")
        #expect(AIProvider.openAI.apiKeyFilename == "openai-api-key")
        #expect(AIProvider.gemini.modelEnvironmentVariable == "CURO_GEMINI_MODEL")
        #expect(AIProvider.openAI.modelEnvironmentVariable == "CURO_OPENAI_MODEL")
    }

    @Test("Request limits are provider-specific, not Gemini's number for both")
    func requestLimitsDiffer() {
        #expect(AIProvider.gemini.maximumRequestBytes == 20 * 1_024 * 1_024)
        #expect(AIProvider.openAI.maximumRequestBytes == 512 * 1_024 * 1_024)
        #expect(AIProvider.openAI.maximumRequestBytes > AIProvider.gemini.maximumRequestBytes)
    }

    @Test("Key file paths are per-provider, so configuring one is enough")
    func keyPathsAreSeparate() {
        let gemini = APIKeyProvider.keyFileURL(for: .gemini).path
        let openAI = APIKeyProvider.keyFileURL(for: .openAI).path
        #expect(gemini != openAI)
        #expect(gemini.hasSuffix("gemini-api-key"))
        #expect(openAI.hasSuffix("openai-api-key"))
    }

    @Test("Model resolution prefers an explicit value over the default")
    func modelResolution() {
        let explicit = APIKeyProvider.model(for: .openAI, explicit: "custom-model", default: "fallback")
        #expect(explicit == "custom-model")

        let fallback = APIKeyProvider.model(for: .openAI, explicit: nil, default: "fallback")
        // No override is set in the test environment, so the default wins.
        #expect(fallback == "fallback")
    }

    @Test("Each client reports its own default model")
    func defaultModels() {
        #expect(GeminiClient().modelIdentifier == GeminiClient.defaultModel)
        #expect(OpenAIClient().modelIdentifier == OpenAIClient.defaultModel)
        #expect(GeminiClient.defaultModel != OpenAIClient.defaultModel)
    }
}

/// Both decoders normalise into the *same* contract from *different* inputs.
@Suite("Provider coordinate decoding")
struct ProviderDecoderTests {

    /// The same element, expressed in each provider's own convention.
    /// Left 20%, top 10%, right 60%, bottom 30%.
    private let expectedX = 0.2, expectedY = 0.1, expectedW = 0.4, expectedH = 0.2

    @Test("Gemini's Y-first 0-1000 box decodes to Curo's contract")
    func geminiDecoder() throws {
        // [ymin, xmin, ymax, xmax] = [100, 200, 300, 600]
        let target = try #require(
            GeminiTargetDecoder.decode(box: [100, 200, 300, 600], label: "L", semanticDescription: "D")
        )
        #expect(abs(target.normalizedBounds.minX - expectedX) < 0.0001)
        #expect(abs(target.normalizedBounds.minY - expectedY) < 0.0001)
        #expect(abs(target.normalizedBounds.width - expectedW) < 0.0001)
        #expect(abs(target.normalizedBounds.height - expectedH) < 0.0001)
    }

    @Test("OpenAI's x/y/width/height fractions decode to the same contract")
    func openAIDecoder() throws {
        let target = try #require(
            OpenAITargetDecoder.decode(
                x: 0.2, y: 0.1, width: 0.4, height: 0.2,
                label: "L", semanticDescription: "D"
            )
        )
        #expect(abs(target.normalizedBounds.minX - expectedX) < 0.0001)
        #expect(abs(target.normalizedBounds.minY - expectedY) < 0.0001)
        #expect(abs(target.normalizedBounds.width - expectedW) < 0.0001)
        #expect(abs(target.normalizedBounds.height - expectedH) < 0.0001)
    }

    @Test("Both providers describing the same element produce identical bounds")
    func decodersAgree() throws {
        let fromGemini = try #require(
            GeminiTargetDecoder.decode(box: [100, 200, 300, 600], label: "L", semanticDescription: "D")
        )
        let fromOpenAI = try #require(
            OpenAITargetDecoder.decode(
                x: 0.2, y: 0.1, width: 0.4, height: 0.2,
                label: "L", semanticDescription: "D"
            )
        )
        // This is the whole point of the contract: downstream code cannot tell
        // which provider produced a target.
        #expect(abs(fromGemini.normalizedBounds.minX - fromOpenAI.normalizedBounds.minX) < 0.0001)
        #expect(abs(fromGemini.normalizedBounds.minY - fromOpenAI.normalizedBounds.minY) < 0.0001)
        #expect(abs(fromGemini.normalizedBounds.width - fromOpenAI.normalizedBounds.width) < 0.0001)
        #expect(abs(fromGemini.normalizedBounds.height - fromOpenAI.normalizedBounds.height) < 0.0001)
    }

    @Test("OpenAI malformed boxes yield no target rather than a wrong one")
    func openAIRejectsMalformed() {
        // Zero area.
        #expect(OpenAITargetDecoder.decode(
            x: 0.5, y: 0.5, width: 0, height: 0, label: "L", semanticDescription: "D") == nil)
        // Negative size.
        #expect(OpenAITargetDecoder.decode(
            x: 0.5, y: 0.5, width: -0.2, height: 0.1, label: "L", semanticDescription: "D") == nil)
        // Entirely outside the image.
        #expect(OpenAITargetDecoder.decode(
            x: 2.0, y: 2.0, width: 0.5, height: 0.5, label: "L", semanticDescription: "D") == nil)
        // Non-finite.
        #expect(OpenAITargetDecoder.decode(
            x: .nan, y: 0.1, width: 0.2, height: 0.2, label: "L", semanticDescription: "D") == nil)
    }

    @Test("Gemini malformed boxes still yield no target — behaviour preserved")
    func geminiRejectsMalformed() {
        #expect(GeminiTargetDecoder.decode(box: [], label: "L", semanticDescription: "D") == nil)
        #expect(GeminiTargetDecoder.decode(box: [1, 2, 3], label: "L", semanticDescription: "D") == nil)
        #expect(GeminiTargetDecoder.decode(box: [500, 500, 100, 100], label: "L", semanticDescription: "D") == nil)
    }

    @Test("Overhanging boxes are clamped for both providers")
    func clamping() throws {
        let gemini = try #require(
            GeminiTargetDecoder.decode(box: [-5, -5, 1005, 1005], label: "L", semanticDescription: "D")
        )
        #expect(gemini.normalizedBounds == CGRect(x: 0, y: 0, width: 1, height: 1))

        let openAI = try #require(
            OpenAITargetDecoder.decode(
                x: -0.1, y: -0.1, width: 1.3, height: 1.3, label: "L", semanticDescription: "D")
        )
        #expect(openAI.normalizedBounds == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test("OpenAI can carry a per-target confidence")
    func perTargetConfidence() throws {
        let target = try #require(
            OpenAITargetDecoder.decode(
                x: 0.1, y: 0.1, width: 0.2, height: 0.2,
                label: "L", semanticDescription: "D", confidence: 0.75
            )
        )
        #expect(target.confidence == 0.75)
    }
}

/// Shared error text must not name a vendor.
@Suite("Provider-neutral errors")
struct AIErrorNeutralityTests {

    private var allErrors: [AIError] {
        [
            .missingAPIKey(provider: "TestProvider"),
            .networkUnavailable,
            .authenticationFailed,
            .rateLimited(retryAfter: 30),
            .rateLimited(retryAfter: nil),
            .modelUnavailable(model: "some-model"),
            .requestFailed(status: 500, diagnostic: "internal"),
            .invalidResponse(diagnostic: "bad shape"),
            .schemaParsingFailed(diagnostic: "missing field"),
            .captureUnavailable(diagnostic: "no display"),
            .cancelled,
        ]
    }

    @Test("No shared error message names a provider")
    func messagesAreNeutral() {
        for error in allErrors {
            let text = [error.errorDescription, error.recoverySuggestion]
                .compactMap { $0 }
                .joined(separator: " ")
            #expect(!text.contains("Gemini"), "leaked 'Gemini': \(text)")
            #expect(!text.contains("OpenAI"), "leaked 'OpenAI': \(text)")
            #expect(!text.contains("CURO_GEMINI"), "leaked a Gemini env var: \(text)")
        }
    }

    @Test("Every error explains itself")
    func everyErrorHasAMessage() {
        for error in allErrors {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    @Test("The one place a provider is named is where the caller supplies it")
    func missingKeyNamesTheSelectedProvider() {
        let error = AIError.missingAPIKey(provider: AIProvider.openAI.displayName)
        #expect(error.errorDescription?.contains("OpenAI") == true)
    }

    @Test("Developer diagnostics stay off the primary message")
    func diagnosticsAreSeparate() {
        let error = AIError.requestFailed(status: 500, diagnostic: "upstream exploded")
        #expect(error.diagnostic == "upstream exploded")
        #expect(error.errorDescription?.contains("upstream exploded") == false)
    }
}
