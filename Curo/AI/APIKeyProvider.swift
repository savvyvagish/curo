import Foundation

/// Finds an API key for a given provider, for local development.
///
/// Two sources, in order, per provider:
///
/// 1. The provider's environment variable — works when Curo runs from Xcode
///    (scheme environment variables) or from a terminal.
/// 2. `~/.config/curo/<provider>-api-key` — a single-line file.
///
/// The file fallback is not redundant. A menu bar app launched by Finder,
/// Spotlight or `open` is started by **launchd, not your shell**, so it inherits
/// none of your exported variables. Without the file, the environment variable
/// would appear to work under Xcode and mysteriously fail for the real app.
///
/// Only the selected provider's key is ever needed; configuring one provider
/// never requires configuring the other.
///
/// Keys are never logged, never written into an error message, and never placed
/// in a view. Only presence and source are ever reported.
enum APIKeyProvider {

    static func keyFileURL(for provider: AIProvider) -> URL {
        URL.homeDirectory
            .appending(path: ".config/curo/\(provider.apiKeyFilename)", directoryHint: .notDirectory)
    }

    /// The key for `provider`, or `nil` if none is configured.
    static func key(for provider: AIProvider) -> String? {
        if let fromEnvironment = ProcessInfo.processInfo.environment[provider.apiKeyEnvironmentVariable],
           !fromEnvironment.trimmed.isEmpty {
            return fromEnvironment.trimmed
        }

        guard let contents = try? String(contentsOf: keyFileURL(for: provider), encoding: .utf8) else {
            return nil
        }
        let trimmed = contents.trimmed
        return trimmed.isEmpty ? nil : trimmed
    }

    static func isConfigured(_ provider: AIProvider) -> Bool { key(for: provider) != nil }

    /// Where the key was found, for diagnostics. Never includes the key itself.
    static func sourceDescription(for provider: AIProvider) -> String {
        if let value = ProcessInfo.processInfo.environment[provider.apiKeyEnvironmentVariable],
           !value.trimmed.isEmpty {
            return "environment (\(provider.apiKeyEnvironmentVariable))"
        }
        if isConfigured(provider) {
            return "file (~/.config/curo/\(provider.apiKeyFilename))"
        }
        return "not configured"
    }

    /// Resolves the model for a provider: explicit argument, then environment
    /// override, then the adapter's default.
    static func model(for provider: AIProvider, explicit: String?, default defaultModel: String) -> String {
        explicit
            ?? ProcessInfo.processInfo.environment[provider.modelEnvironmentVariable]
            ?? defaultModel
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
