import SwiftUI

/// Something Curo needs to tell the user, with the one thing they can do about it.
///
/// Curo has exactly one place it speaks from — the command overlay — so a task
/// that cannot continue says so there rather than in an alert. An alert would
/// demand dismissal for something the user did not initiate; the overlay is
/// already the surface they summoned, and Escape already closes it.
struct CuroNotice: Equatable {

    /// One sentence. What happened.
    let message: String

    /// One sentence. What to do about it. Optional, because "Stopped." needs no
    /// follow-up.
    let suggestion: String?

    let action: AIError.RecoveryAction?

    /// Whether Try Again should resume the task rather than ask for a new one.
    ///
    /// The distinction that makes Curo feel like it was paying attention: a step
    /// that failed leaves the goal intact, so the button continues it. Only a
    /// notice raised with no task behind it sends the user back to the input.
    let resumesTask: Bool

    init(
        message: String,
        suggestion: String?,
        action: AIError.RecoveryAction?,
        resumesTask: Bool = false
    ) {
        self.message = message
        self.suggestion = suggestion
        self.action = action
        self.resumesTask = resumesTask
    }

    /// A step that could not continue, with the task still live.
    ///
    /// The reason comes from the model and describes the *screen*, so it is
    /// shown as-is; the reassurance underneath is Curo's, and its job is to say
    /// that nothing has been lost.
    static func forBlocked(_ reason: String, canResume: Bool) -> CuroNotice {
        CuroNotice(
            message: reason.isEmpty ? "That didn't work." : reason,
            suggestion: canResume
                ? "Curo will pick up where you are now — no need to retype anything."
                : "Try again, or start a different task.",
            action: .retry,
            resumesTask: canResume)
    }

    /// A failure that had nothing to do with the user: a timeout, a dropped
    /// connection, a reply Curo could not read.
    static func forFailure(_ error: AIError, canResume: Bool) -> CuroNotice {
        // A recoverable failure keeps the task; a configuration problem sends
        // the user somewhere to fix it, and resuming would be pointless until
        // they have.
        let resumes = canResume && error.suggestedAction == .retry
        return CuroNotice(
            message: resumes ? "That didn't work. Let's try again."
                             : (error.errorDescription ?? "Something went wrong."),
            suggestion: resumes
                ? "Curo still has your task — it just needs another look at the screen."
                : error.recoverySuggestion,
            action: error.suggestedAction,
            resumesTask: resumes)
    }
}

/// The notice, rendered under the command bar.
///
/// Restrained on purpose: no icon shouting for attention, no red, no border.
/// A blocked task is an ordinary outcome of guiding someone through software
/// they are still learning, and dressing it as a fault would make Curo feel
/// fragile.
struct CuroNoticeView: View {

    let notice: CuroNotice
    let onAction: (AIError.RecoveryAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CuroTheme.Spacing.tight) {
            Text(notice.message)
                .font(CuroTheme.Typography.body)
                .foregroundStyle(CuroTheme.Palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)

            if let suggestion = notice.suggestion {
                Text(suggestion)
                    .font(CuroTheme.Typography.caption)
                    .foregroundStyle(CuroTheme.Palette.placeholderText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let action = notice.action {
                Button(action.title) { onAction(action) }
                    .buttonStyle(.link)
                    .font(CuroTheme.Typography.caption)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            [notice.message, notice.suggestion].compactMap { $0 }.joined(separator: " "))
    }
}
