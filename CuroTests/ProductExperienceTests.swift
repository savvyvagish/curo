import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import Curo

/// The states a user actually passes through, and the copy they read.
@Suite("Guidance lifecycle")
struct GuidanceLifecycleTests {

    private func presentation() -> GuidancePresentation {
        GuidancePresentation(
            displayID: 1,
            displayBounds: CGRect(x: 0, y: 0, width: 1470, height: 956),
            targetFrame: CGRect(x: 100, y: 100, width: 80, height: 30),
            pointerRestPoint: CGPoint(x: 120, y: 150),
            pointerStartPoint: CGPoint(x: 300, y: 400),
            instruction: "Click Sign in.",
            interaction: .click,
            targetLabel: "Sign in",
            targetGlobalFrame: CGRect(x: 100, y: 100, width: 80, height: 30),
            endTargetFrame: nil,
            endTargetGlobalFrame: nil)
    }

    @Test("A finished task says so before withdrawing")
    func completionIsAnnounced() {
        let session = GuidanceSession()
        session.present(presentation())

        #expect(session.complete(), "there was guidance on screen to finish")
        #expect(session.state == .completed(presentation()))
        // Still active: the overlay is showing "Done", not gone.
        #expect(session.state.isActive)
        #expect(session.state.presentation != nil)
    }

    @Test("A task that finishes with nothing on screen just ends")
    func completionWithoutGuidance() {
        let session = GuidanceSession()
        // Completed on the very first analysis — nothing was ever pointed at.
        #expect(session.complete() == false)
        #expect(session.state == .idle)
    }

    @Test("Dismissing after completion returns to idle")
    func dismissAfterCompletion() {
        let session = GuidanceSession()
        session.present(presentation())
        session.complete()
        session.dismiss()
        #expect(session.state == .idle)
        #expect(session.state.presentation == nil)
    }

    @Test("Every guidance state has a way back to idle")
    func everyStateCanEnd() {
        // §26: no state may be a dead end.
        for setUp in [
            { (s: GuidanceSession) in s.present(self.presentation()) },
            { (s: GuidanceSession) in s.present(self.presentation()); s.beginAnalysing() },
            { (s: GuidanceSession) in s.present(self.presentation()); s.complete() },
        ] {
            let session = GuidanceSession()
            setUp(session)
            #expect(session.state.isActive)
            session.dismiss()
            #expect(session.state == .idle)
        }
    }

    @Test("Only the guiding state shows a pointer and highlight")
    func onlyGuidingShowsTarget() {
        // Analysing withdraws them because the step is done; completed because
        // there are no steps left.
        #expect(GuidanceOverlayView.Mode.guiding.showsTarget)
        #expect(!GuidanceOverlayView.Mode.analysing.showsTarget)
        #expect(!GuidanceOverlayView.Mode.completed.showsTarget)
    }

    @Test("The completion message is one word")
    func completionCopyIsShort() {
        #expect(GuidanceOverlayView.completedMessage == "Done")
        #expect(GuidanceOverlayView.analysingMessage == "Looking at what changed…")
    }

    @Test("The dwell is long enough to read and short enough not to wait out")
    func completionDwellIsBrief() {
        #expect(CuroTheme.Motion.completionDwell >= .milliseconds(600))
        #expect(CuroTheme.Motion.completionDwell <= .milliseconds(1500))
    }
}

/// §13/§26/§43 — what the user reads when something goes wrong.
@Suite("User-facing copy")
struct UserFacingCopyTests {

    private let allErrors: [AIError] = [
        .missingAPIKey(provider: "OpenAI"),
        .networkUnavailable,
        .authenticationFailed,
        .rateLimited(retryAfter: nil),
        .rateLimited(retryAfter: 12),
        .modelUnavailable(model: "gpt-5.6-luna"),
        .requestFailed(status: 500, diagnostic: "upstream exploded"),
        .invalidResponse(diagnostic: "no output"),
        .schemaParsingFailed(diagnostic: "keyNotFound(task_state)"),
        .screenRecordingPermissionDenied,
        .captureUnavailable(diagnostic: "runtime failure"),
        .unknownFailure,
        .cancelled,
    ]

    /// Words that tell the reader they are using a prototype.
    private let jargon = [
        "AIClient", "ScreenAnalysis", "ScreenTarget", "JSON", "schema", "HTTP",
        "API request", "inference", "provider", "decode", "parse", "structured",
        "endpoint", "token", "payload", "nil", "OpenAIClient",
    ]

    @Test("No error message contains developer jargon")
    func messagesAreHumanReadable() {
        for error in allErrors {
            let text = ((error.errorDescription ?? "") + " "
                        + (error.recoverySuggestion ?? "")).lowercased()
            for term in jargon {
                #expect(!text.contains(term.lowercased()),
                        "\"\(term)\" leaked into: \(error.errorDescription ?? "")")
            }
        }
    }

    @Test("Every error says what happened and what to do")
    func everyErrorIsActionable() {
        for error in allErrors where error != .cancelled {
            #expect(error.errorDescription?.isEmpty == false, "no message for \(error)")
            #expect(error.recoverySuggestion?.isEmpty == false, "no suggestion for \(error)")
            #expect(error.suggestedAction != nil, "no action for \(error)")
        }
    }

    @Test("Cancellation is not dressed up as a failure")
    func cancellationIsQuiet() {
        // The user did this on purpose; it needs no explanation or button.
        #expect(AIError.cancelled.errorDescription == "Stopped.")
        #expect(AIError.cancelled.recoverySuggestion == nil)
        #expect(AIError.cancelled.suggestedAction == nil)
    }

    @Test("Internal read failures collapse into one thing the user can act on")
    func readFailuresShareOneMessage() {
        // Three different internal causes; the user's situation is identical.
        let messages = Set([
            AIError.requestFailed(status: 500, diagnostic: "x").errorDescription,
            AIError.invalidResponse(diagnostic: "x").errorDescription,
            AIError.schemaParsingFailed(diagnostic: "x").errorDescription,
        ].compactMap { $0 })
        #expect(messages.count == 1)
        #expect(messages.first == "Curo couldn't read your screen.")
    }

    @Test("Technical detail survives for developers")
    func diagnosticsRetainDetail() {
        // §38: jargon is fine here — this is not shown in the normal UI.
        #expect(AIError.requestFailed(status: 500, diagnostic: "upstream exploded")
            .diagnostic == "upstream exploded")
        #expect(AIError.schemaParsingFailed(diagnostic: "keyNotFound")
            .diagnostic == "keyNotFound")
    }

    @Test("Recovery actions offer only things a person can actually do")
    func recoveryActionsAreConcrete() {
        #expect(AIError.missingAPIKey(provider: "OpenAI").suggestedAction == .openSettings)
        #expect(AIError.screenRecordingPermissionDenied.suggestedAction == .openScreenRecordingSettings)
        #expect(AIError.networkUnavailable.suggestedAction == .retry)
        #expect(AIError.RecoveryAction.retry.title == "Try Again")
    }
}

/// §17–§21 — settings, and the guarantee that a key cannot be shown.
@Suite("Settings and key safety")
struct SettingsTests {

    @Test("A saved key can never be read back into the UI")
    func keyIsWriteOnly() {
        // The guarantee is structural: `APIKeyStore` exposes save, remove and
        // status — and no accessor that returns a key. A view therefore cannot
        // display one even by mistake.
        let status = APIKeyStore.status(for: .gemini)
        #expect(status.summary == "Not connected" || status.summary == "Connected")
        // The summary is the only string the UI gets, and it is a fixed word.
        #expect(!status.summary.contains("sk-"))
    }

    @Test("Status summaries never contain key material")
    func summariesAreSafe() {
        #expect(APIKeyStore.Status.notConfigured.summary == "Not connected")
        #expect(APIKeyStore.Status.configured(source: "file (~/.config/curo/x)").summary
                == "Connected")
        #expect(!APIKeyStore.Status.notConfigured.isConfigured)
        #expect(APIKeyStore.Status.configured(source: "x").isConfigured)
    }

    @Test("An empty key is refused with plain language")
    func emptyKeyRefused() {
        #expect(throws: APIKeyStore.StoreError.self) {
            try APIKeyStore.save("   ", for: .gemini)
        }
        #expect(APIKeyStore.StoreError.empty.errorDescription == "That doesn't look like a key.")
    }

    @Test("Appearance covers system, light and dark, defaulting to system")
    func appearanceOptions() {
        #expect(CuroAppearance.allCases.map(\.rawValue) == ["system", "light", "dark"])
        // System means "follow macOS", which AppKit expresses as no override.
        #expect(CuroAppearance.system.nsAppearance == nil)
        #expect(CuroAppearance.light.nsAppearance != nil)
        #expect(CuroAppearance.dark.nsAppearance != nil)
    }
}

/// §22–§24 — first run.
@Suite("Onboarding")
struct OnboardingTests {

    private func model() -> OnboardingModel {
        OnboardingModel(shortcutDisplay: "⌥ Space", provider: .gemini)
    }

    @Test("First run starts at welcome and ends at ready")
    func stepOrder() {
        #expect(OnboardingModel.Step.allCases == [.welcome, .permission, .key, .ready])
        #expect(model().step == .welcome)
    }

    @Test("Steps already satisfied are skipped rather than shown empty")
    func skipsSatisfiedSteps() {
        let model = model()
        model.advance()
        // With no key and (in CI) no screen access, the flow stops to ask.
        // Whatever the machine's state, it must never land before permission
        // or past ready.
        #expect(model.step >= .permission)
        #expect(model.step <= .ready)
    }

    @Test("The flow always terminates at ready")
    func alwaysReachesReady() {
        let model = model()
        for _ in 0..<6 { model.advance() }
        #expect(model.step == .ready)
    }

    @Test("Finishing is remembered so a returning user never sees it again")
    func completionIsPersisted() {
        // The one thing Curo persists about onboarding is that it happened.
        let key = "curo.onboarding.completed"
        let previous = UserDefaults.standard.bool(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }

        UserDefaults.standard.set(false, forKey: key)
        #expect(!OnboardingModel.hasCompleted)

        var finished = false
        let model = model()
        model.onFinish = { finished = true }
        model.finish()

        #expect(finished)
        #expect(OnboardingModel.hasCompleted)
    }

    @Test("The shortcut shown is the one that actually bound")
    func shortcutIsTheRealOne() {
        #expect(model().shortcutDisplay == "⌥ Space")
        // When nothing bound, the flow must not advertise a false binding.
        #expect(OnboardingModel(shortcutDisplay: nil, provider: .gemini)
            .shortcutDisplay == nil)
    }
}

/// §33 — the design system.
@Suite("Design tokens")
struct DesignTokenTests {

    @Test("Spacing and radius scales are short and ascending")
    func scalesAreOrdered() {
        #expect(CuroTheme.Spacing.tight < CuroTheme.Spacing.small)
        #expect(CuroTheme.Spacing.small < CuroTheme.Spacing.medium)
        #expect(CuroTheme.Spacing.medium < CuroTheme.Spacing.large)
        #expect(CuroTheme.Radius.small < CuroTheme.Radius.medium)
        #expect(CuroTheme.Radius.medium < CuroTheme.Radius.large)
    }

    @Test("Motion is short enough to feel instant")
    func motionIsBrief() {
        // §36: animation communicates, it does not decorate.
        #expect(CuroTheme.Motion.showDuration <= 0.2)
        #expect(CuroTheme.Motion.hideDuration <= 0.2)
        #expect(CuroTheme.Motion.resizeDuration <= 0.25)
    }

    @Test("The palette resolves through system colours, so appearances follow")
    func paletteIsSemantic() {
        // Light, dark and increased-contrast all come free from AppKit's own
        // semantic colours; hardcoded hex values would not track any of them.
        #expect(CuroTheme.Palette.accent == Color(nsColor: .controlAccentColor))
        #expect(CuroTheme.Palette.primaryText == Color(nsColor: .labelColor))
        #expect(CuroTheme.Palette.edge == Color(nsColor: .separatorColor))
    }
}

/// §26/§44 — Curo's one voice: the command overlay carries notices too.
@Suite("Notices")
struct NoticeTests {

    @Test("A blocked task explains itself rather than vanishing")
    func blockedProducesANotice() {
        let notice = CuroNotice.forBlocked("Curo can't find the Pictures folder.", canResume: true)
        #expect(notice.message == "Curo can't find the Pictures folder.")
        #expect(notice.suggestion?.isEmpty == false)
        #expect(notice.action == .retry)
    }

    @Test("A blocked task with no reason still says something useful")
    func blockedWithoutReason() {
        // Never an empty bubble: silence is the failure this replaced.
        #expect(CuroNotice.forBlocked("", canResume: true).message == "That didn't work.")
    }

    @Test("A failure carries the error's own plain-language message")
    func failureUsesErrorCopy() {
        let notice = CuroNotice.forFailure(.screenRecordingPermissionDenied, canResume: true)
        #expect(notice.message == "Curo can't see your screen yet.")
        #expect(notice.action == .openScreenRecordingSettings)
    }

    @Test("Presenting a notice opens Curo and clears the old draft")
    func noticeOpensOverlay() {
        let state = AppState()
        state.draft = "some half-typed thing"
        state.present(.forBlocked("Stuck.", canResume: true))

        #expect(state.mode == .chatOpen)
        #expect(state.notice != nil)
        #expect(state.draft.isEmpty, "the previous attempt's text is not the new one")
    }

    @Test("A new goal supersedes the previous notice")
    func submittingClearsNotice() {
        let state = AppState()
        state.present(.forBlocked("Stuck.", canResume: true))
        state.draft = "Move image.png to Pictures"
        state.submit()
        #expect(state.notice == nil)
    }

    @Test("Dismissing Curo clears the notice with it")
    func closingClearsNotice() {
        let state = AppState()
        state.present(.forBlocked("Stuck.", canResume: true))
        state.closeChat()
        #expect(state.notice == nil)
        #expect(state.mode == .idle)
    }
}
