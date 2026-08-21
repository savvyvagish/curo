import Foundation
import OSLog

/// Curo's logging categories.
///
/// Curo runs as a background agent with no console attached in normal use, so
/// the unified log is the only practical way to observe what it is doing:
///
///     log stream --predicate 'subsystem BEGINSWITH "com.curo"' --level info
///
/// Categories are coarse on purpose — roughly one per architectural layer — so
/// that a live stream stays readable rather than becoming a firehose.
///
/// Marked `nonisolated` because the project compiles with MainActor-by-default
/// isolation, and logging must remain callable from any context, including the
/// background services later phases will introduce.
nonisolated enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.curo.app"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let state = Logger(subsystem: subsystem, category: "state")
    static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    static let overlay = Logger(subsystem: subsystem, category: "overlay")
    static let statusItem = Logger(subsystem: subsystem, category: "statusitem")

    /// Screen perception: display geometry, capture timings, permission state.
    /// Never anything derived from the pixels themselves.
    static let screen = Logger(subsystem: subsystem, category: "screen")

    /// AI requests: model, sizes, timings, status. Never the API key, never the
    /// image bytes, never the screen content the model was shown or described.
    static let ai = Logger(subsystem: subsystem, category: "ai")

    /// Visual guidance: state transitions and target geometry only.
    static let guidance = Logger(subsystem: subsystem, category: "guidance")
}
