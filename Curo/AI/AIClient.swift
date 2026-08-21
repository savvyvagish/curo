import Foundation

/// What Curo needs from a vision model, stated without reference to any provider.
///
/// Everything above this protocol — the overlay, app state, the future guidance
/// layer — depends only on `ScreenAnalysis`. Gemini is simply the first
/// implementation; a different model, a local model, or a server-side proxy that
/// keeps the credential off the client can be substituted by conforming a new
/// type, with no change above.
///
/// That last case matters. A distributed macOS app cannot keep an API key secret
/// from a determined user, so a shipping Curo would route these calls through a
/// backend. This abstraction is what makes that a swap rather than a rewrite.
protocol AIClient: Sendable {

    /// A short identifier for the model in use, for diagnostics.
    var modelIdentifier: String { get }

    /// Interprets the user's goal against what is currently on screen.
    ///
    /// - Parameters:
    ///   - goal: the user's own words, e.g. "Change my Gmail account".
    ///   - screen: a capture from the Phase 1 perception layer, carrying the
    ///     display geometry its pixels are meaningful in.
    ///   - context: prior turns of the same task, if any.
    /// - Returns: a structured reading of the screen.
    /// - Throws: `AIError`. Cancellation surfaces as `AIError.cancelled`.
    func analyzeScreen(
        goal: String,
        screen: CapturedScreen,
        context: ConversationContext?
    ) async throws -> ScreenAnalysis
}
