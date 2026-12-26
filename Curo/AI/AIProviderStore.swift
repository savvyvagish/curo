import Foundation

/// Holds the selected provider and vends its client.
///
/// Owned by the composition root — there is no global here. Everything else
/// still depends on `AIClient`; this type only decides *which* conforming
/// instance is in play, and is the single place a new provider is registered.
///
/// Clients are memoised per provider so switching back and forth in the debug
/// panel does not rebuild them, and so the benchmark can hold both at once.
@Observable
final class AIProviderStore {

    var provider: AIProvider {
        didSet {
            guard provider != oldValue else { return }
            Log.ai.info("Provider switched to \(self.provider.rawValue, privacy: .public)")
        }
    }

    @ObservationIgnored
    private var clients: [AIProvider: any AIClient] = [:]

    private let pause: PauseController

    init(provider: AIProvider = .gemini, pause: PauseController = PauseController()) {
        self.pause = pause
        self.provider = provider
    }

    /// The client for the currently selected provider.
    func currentClient() -> any AIClient { client(for: provider) }

    /// The client for a specific provider — used by the benchmark, which needs
    /// both simultaneously regardless of what is selected.
    func client(for provider: AIProvider) -> any AIClient {
        if let existing = clients[provider] { return existing }

        let created: any AIClient = switch provider {
        case .gemini: GeminiClient(pause: pause)
        case .openAI: OpenAIClient(pause: pause)
        }
        clients[provider] = created
        return created
    }

    /// Whether a provider can actually be used right now. The debug UI shows
    /// this so an unconfigured provider is obvious before a request is spent.
    func isConfigured(_ provider: AIProvider) -> Bool {
        APIKeyProvider.isConfigured(provider)
    }
}
