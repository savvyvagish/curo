import Foundation

/// Curo's semantic state.
///
/// Deliberately free of AppKit: it knows that Curo is open, not that a panel
/// exists. Transitions are announced through `onModeChange` and performed
/// elsewhere, which is what keeps the guidance states of later phases reasonable
/// to model without a screen attached.
@Observable
final class AppState {

    private(set) var mode: CuroMode = .idle

    /// The text currently in the input field.
    var draft: String = ""

    /// True from the instant Return is pressed until guidance appears or the
    /// task ends.
    ///
    /// Set synchronously in `submit()` — before the settle delay, before the
    /// capture, long before the network — so the overlay changes state in the
    /// same runloop turn as the keypress. Waiting for any of those would leave
    /// the user reading their own command back for several seconds.
    private(set) var isThinking = false

    /// Something Curo needs to say — a task that could not continue, or a
    /// failure. Cleared whenever the user starts typing again, because the
    /// notice describes the previous attempt.
    private(set) var notice: CuroNotice?

    /// Reissued on every open so the input can re-claim focus. A boolean would
    /// not change on the second open, and focus would be lost.
    private(set) var openToken = UUID()

    /// Set by `AppDelegate`. The state layer announces transitions; it does not
    /// carry them out.
    var onModeChange: ((CuroMode) -> Void)?

    /// Set by `AppDelegate`. Announces that the user asked for help with a goal;
    /// capturing the screen and calling the model happens elsewhere, so this
    /// type stays free of both AppKit and the AI layer.
    var onSubmitGoal: ((String) -> Void)?

    func openChat() {
        guard mode != .chatOpen else { return }
        openToken = UUID()
        setMode(.chatOpen)
    }

    /// Opens Curo to deliver a message about the task that just ended.
    ///
    /// Reuses the overlay rather than raising an alert: the user summoned this
    /// surface to start the task, so it is where they expect Curo to answer.
    func present(_ notice: CuroNotice) {
        self.notice = notice
        draft = ""
        isThinking = false
        if mode != .chatOpen {
            openToken = UUID()
            setMode(.chatOpen)
        }
    }

    func clearNotice() {
        notice = nil
    }

    /// Leaves the thinking state without closing Curo — used when a task ends
    /// with something to say rather than with guidance.
    func stopThinking() {
        isThinking = false
    }

    func closeChat() {
        guard mode != .idle else { return }
        // Curo always opens on a clean field, so dismissing discards the draft.
        draft = ""
        notice = nil
        isThinking = false
        setMode(.idle)
    }

    func toggleChat() {
        switch mode {
        case .idle: openChat()
        case .chatOpen: closeChat()
        }
    }

    /// Hands the user's goal to whoever is listening.
    ///
    /// The overlay deliberately stays open: the answer is shown in place, so
    /// dismissing is the user's decision rather than a side effect of asking.
    func submit() {
        let request = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        // A new goal supersedes whatever the last one ended with.
        notice = nil

        // The text goes now, not when the answer arrives.
        draft = ""
        isThinking = true

        // The goal is the user's own words: kept private in the log, with only
        // its length public so the flow can be verified without exposing content.
        Log.state.info("Submitted goal of \(request.count, privacy: .public) characters: \(request, privacy: .private)")

        onSubmitGoal?(request)
    }

    private func setMode(_ newMode: CuroMode) {
        mode = newMode
        Log.state.info("Mode → \(String(describing: newMode), privacy: .public)")
        onModeChange?(newMode)
    }
}
