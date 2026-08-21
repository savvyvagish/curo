#if DEBUG
import Foundation

// Debug-only conformances. Declared as extensions rather than on the types so
// the diagnostics capability is visibly optional, and so release builds carry
// neither the protocol nor the stored properties behind it.

extension GeminiClient: AIDiagnosticsProviding {}
extension OpenAIClient: AIDiagnosticsProviding {}
#endif
