import Foundation

/// Saves and clears the user's OpenAI key.
///
/// ## What this deliberately cannot do
///
/// There is **no read accessor**. Nothing here can hand a key back to the UI,
/// because the UI has no legitimate reason to hold one: it needs to know whether
/// a key exists, not what it says. `APIKeyProvider` reads the file when a request
/// is actually being made, and that is the only place a key is ever in memory.
///
/// That is a structural guarantee rather than a convention — a future view
/// cannot accidentally display a secret it has no way to obtain.
enum APIKeyStore {

    enum Status: Equatable {
        case notConfigured
        case configured(source: String)

        var isConfigured: Bool { self != .notConfigured }

        /// Safe to show anywhere. Never contains any part of the key.
        var summary: String {
            switch self {
            case .notConfigured: "Not connected"
            case .configured: "Connected"
            }
        }
    }

    static func status(for provider: AIProvider) -> Status {
        guard APIKeyProvider.isConfigured(provider) else { return .notConfigured }
        return .configured(source: APIKeyProvider.sourceDescription(for: provider))
    }

    /// Writes the key to the provider's file, readable only by this user.
    ///
    /// `0600` before the bytes land, not after: a key that is briefly
    /// world-readable has briefly leaked.
    static func save(_ key: String, for provider: AIProvider) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.empty }

        let url = APIKeyProvider.keyFileURL(for: provider)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Create with restrictive permissions, then write.
        FileManager.default.createFile(
            atPath: url.path, contents: nil,
            attributes: [.posixPermissions: 0o600])
        try Data(trimmed.utf8).write(to: url, options: .atomic)
        // `.atomic` replaces via a temporary file, which can reset the mode.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: url.path)

        // Length only. The key itself is never logged, at any level.
        Log.app.info("API key stored (\(trimmed.count, privacy: .public) characters)")
    }

    static func remove(for provider: AIProvider) throws {
        let url = APIKeyProvider.keyFileURL(for: provider)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
        Log.app.info("API key removed")
    }

    enum StoreError: LocalizedError {
        case empty

        var errorDescription: String? {
            switch self {
            case .empty: "That doesn't look like a key."
            }
        }
    }
}
