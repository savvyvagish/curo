import Foundation

/// Failures the AI layer can report.
///
/// **Provider-neutral by design.** These strings reach the user, and the user
/// does not care which vendor Curo happens to be talking to — they care what
/// went wrong and what to do about it. Naming a provider here would also mean
/// every message becomes a lie the moment the provider changes.
///
/// Adapters attach their own detail through `diagnostic`, which is for
/// developers and is never shown as the primary message. Nothing sensitive
/// belongs in it: no API key, no screen content.
enum AIError: LocalizedError, Equatable {

    /// No API key is configured for the selected provider.
    case missingAPIKey(provider: String)

    /// The provider host is unreachable.
    case networkUnavailable

    /// The provider rejected the credential.
    case authenticationFailed

    case rateLimited(retryAfter: TimeInterval?)

    /// The configured model is not available to this key.
    case modelUnavailable(model: String)

    /// A non-success status, with the provider's own explanation attached as a
    /// developer diagnostic.
    case requestFailed(status: Int, diagnostic: String)

    /// The response arrived but was not the expected shape.
    case invalidResponse(diagnostic: String)

    /// Valid JSON that did not satisfy the schema.
    case schemaParsingFailed(diagnostic: String)

    /// A screen capture could not be obtained.
    case captureUnavailable(diagnostic: String)

    /// Screen Recording access was refused by macOS.
    case screenRecordingPermissionDenied

    case unknownFailure

    case cancelled

    /// What the user is told.
    ///
    /// Written for someone who wants their task finished, not for whoever wrote
    /// the request. No status codes, no schemas, no "provider", no "inference" —
    /// every one of those tells the reader that something technical went wrong
    /// without telling them anything they can act on. The technical detail still
    /// exists, in `diagnostic`, where developers look.
    ///
    /// Each string answers one question: what happened? `recoverySuggestion`
    /// answers the other: what can I do about it?
    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            // Named from the associated value, never hardcoded: the one place a
            // vendor appears is where the caller supplied it, so switching
            // providers cannot leave Curo naming the wrong one.
            "Curo isn't connected to \(provider) yet."
        case .networkUnavailable:
            "Curo couldn't reach the internet."
        case .authenticationFailed:
            "Curo's key isn't working."
        case .rateLimited(let retryAfter):
            if let retryAfter {
                "Too many requests just now. Ready again in about \(Int(retryAfter))s."
            } else {
                "Too many requests just now."
            }
        case .modelUnavailable:
            "Curo can't use that setting."
        case .requestFailed, .invalidResponse, .schemaParsingFailed:
            // Three different internal causes, one thing the user can do about
            // any of them. Splitting them here would be describing Curo's
            // plumbing rather than their situation.
            "Curo couldn't read your screen."
        case .captureUnavailable, .screenRecordingPermissionDenied:
            "Curo can't see your screen yet."
        case .unknownFailure:
            "Something went wrong."
        case .cancelled:
            "Stopped."
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .missingAPIKey(let provider):
            "Add your \(provider) key in Settings to get started."
        case .authenticationFailed:
            "Check your key in Settings."
        case .modelUnavailable:
            "Check your key's access in Settings."
        case .networkUnavailable:
            "Check your connection and try again."
        case .screenRecordingPermissionDenied:
            "Allow screen access so Curo can guide you."
        case .rateLimited, .requestFailed, .invalidResponse, .schemaParsingFailed,
             .captureUnavailable, .unknownFailure:
            "Try again in a moment."
        case .cancelled:
            nil
        }
    }

    /// The action that would actually fix this, for a button beside the message.
    var suggestedAction: RecoveryAction? {
        switch self {
        case .missingAPIKey, .authenticationFailed, .modelUnavailable:
            .openSettings
        case .screenRecordingPermissionDenied:
            .openScreenRecordingSettings
        case .networkUnavailable, .rateLimited, .requestFailed,
             .invalidResponse, .schemaParsingFailed, .captureUnavailable, .unknownFailure:
            .retry
        case .cancelled:
            nil
        }
    }

    /// Preserve typed failures at the task boundary; never infer credentials or
    /// permissions from an arbitrary error's text.
    static func from(_ error: any Error) -> AIError {
        if let error = error as? AIError { return error }
        if error is CancellationError { return .cancelled }
        if let error = error as? URLError {
            return error.code == .cancelled ? .cancelled : .networkUnavailable
        }
        if let error = error as? ScreenCaptureError {
            switch error {
            case .permissionDenied: return .screenRecordingPermissionDenied
            case .paused: return .cancelled
            case .displayUnavailable, .noDisplaysFound, .captureFailed:
                return .captureUnavailable(diagnostic: error.errorDescription ?? "Capture unavailable")
            }
        }
        return .unknownFailure
    }

    /// What a recovery button should offer. Deliberately a small closed set —
    /// there are only so many things a person can usefully do.
    enum RecoveryAction: Equatable {
        case retry
        case openSettings
        case openScreenRecordingSettings

        var title: String {
            switch self {
            case .retry: "Try Again"
            case .openSettings: "Open Settings"
            case .openScreenRecordingSettings: "Open System Settings"
            }
        }
    }

    /// Developer-facing detail. Not shown as the primary message, and never
    /// contains a key or screen content.
    var diagnostic: String? {
        switch self {
        case .requestFailed(_, let diagnostic),
             .invalidResponse(let diagnostic),
             .schemaParsingFailed(let diagnostic),
             .captureUnavailable(let diagnostic):
            diagnostic
        default:
            nil
        }
    }
}
