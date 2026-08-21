import Foundation

/// The vision providers Curo can use.
///
/// Exists so provider choice is data rather than a type scattered through the
/// app: the composition root picks a case, everything else keeps talking to
/// `AIClient`. Adding a third provider means a case and an adapter, nothing more.
enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case gemini
    case openAI

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini: "Gemini"
        case .openAI: "OpenAI"
        }
    }

    /// Environment variable holding this provider's key.
    var apiKeyEnvironmentVariable: String {
        switch self {
        case .gemini: "GEMINI_API_KEY"
        case .openAI: "OPENAI_API_KEY"
        }
    }

    /// Per-provider key file, so configuring one provider never requires the
    /// other. Curo only ever reads the file for the provider in use.
    var apiKeyFilename: String {
        switch self {
        case .gemini: "gemini-api-key"
        case .openAI: "openai-api-key"
        }
    }

    /// Overrides the model without a rebuild.
    var modelEnvironmentVariable: String {
        switch self {
        case .gemini: "CURO_GEMINI_MODEL"
        case .openAI: "CURO_OPENAI_MODEL"
        }
    }

    /// Largest request Curo will assemble for this provider.
    ///
    /// These genuinely differ — Gemini caps inline requests at 20MB while
    /// OpenAI accepts far more — which is exactly why the shared encoder must
    /// not carry one provider's number.
    var maximumRequestBytes: Int {
        switch self {
        case .gemini: 20 * 1_024 * 1_024
        case .openAI: 512 * 1_024 * 1_024
        }
    }
}
