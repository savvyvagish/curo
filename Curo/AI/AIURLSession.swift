import Foundation

/// The URL session every AI provider must use.
///
/// ## Why this type exists
///
/// `URLSession.shared` caches responses to disk. That is the right default for
/// an application fetching articles and images, and precisely the wrong one for
/// Curo: an OpenAI reply contains `screen_summary`, `instruction` and
/// `target_label`, which together are a written description of what was on the
/// user's screen. With the shared session, Foundation wrote every one of them to
/// `~/Library/Caches/<bundle id>/`, where they survived quitting and relaunching
/// the app.
///
/// Nothing in Curo asked for that. There is no `write(to:)` anywhere in the AI
/// layer, and no amount of reading the source would have revealed it — the
/// persistence came from the framework default. It was found by looking at the
/// disk while Curo was running, which is the reason that check is part of the
/// release routine and not a one-off.
///
/// ## What this configuration guarantees
///
/// - **No response cache**, in memory or on disk. A cached analysis is worthless
///   anyway: the whole point is that the screen has changed since last time.
/// - **No cookie or credential storage.** Curo authenticates with a header on
///   every request and has no session to keep.
/// - **Every request goes to the network**, so a reply can never be served from
///   a store that outlived the task that produced it.
enum AIURLSession {

    /// A session that persists nothing.
    static func makeEphemeral(timeout: TimeInterval = 30) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        // `.ephemeral` already keeps its caches in memory rather than on disk;
        // removing the cache entirely means there is not even a copy in RAM
        // outliving the request that fetched it.
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = timeout
        return URLSession(configuration: configuration)
    }

    /// Deletes anything a previous build left in the on-disk URL cache.
    ///
    /// One-time hygiene rather than ongoing behaviour: Curo no longer writes
    /// here, but an installation that ran an earlier build still has that
    /// directory full of screen descriptions, and shipping a fix that leaves the
    /// old data in place would fix the leak for new users only.
    ///
    /// Deliberately targeted at the URL cache rather than the whole Caches
    /// directory — deleting a directory macOS also uses would be a much larger
    /// promise than this needs to make.
    static func purgePersistedResponses() {
        URLCache.shared.removeAllCachedResponses()

        // Belt and braces: the AI clients no longer use `URLSession.shared`, but
        // replacing the process-wide cache with one that has no capacity means a
        // future call site that reaches for it by habit still cannot write a
        // response to disk. Curo has nothing worth caching — every request is
        // about a screen that has since changed.
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)

        guard let caches = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask).first,
            let bundleID = Bundle.main.bundleIdentifier
        else { return }

        let directory = caches.appending(path: bundleID, directoryHint: .isDirectory)
        var removed = 0
        for name in ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData"] {
            let url = directory.appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
                removed += 1
            } catch {
                // Never fatal: a cache Curo could not delete is a cache Curo has
                // stopped adding to, which is the important half.
                Log.ai.error("Could not purge a cached response file")
            }
        }
        if removed > 0 {
            Log.ai.info("Purged \(removed, privacy: .public) stale response cache file(s)")
        }
    }
}
