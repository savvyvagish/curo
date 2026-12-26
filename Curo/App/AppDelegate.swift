import AppKit
import SwiftUI

/// Curo's composition root.
///
/// This is the one place the layers meet: the shortcut drives state, and state
/// drives the window. Concentrating the wiring here is what allows `AppState` to
/// stay free of AppKit, `OverlayController` to stay free of Curo's semantics,
/// and `HotkeyManager` to know nothing about overlays at all.
///
/// It is also where the services of later phases — screen capture, an AI client,
/// task session — will be constructed and handed to whoever needs them.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let state = AppState()

    /// Screen perception. `DisplayManager` needs no permission, so it is built
    /// at launch; `ScreenCaptureService` only touches ScreenCaptureKit when a
    /// capture is actually requested.
    private let displayManager = DisplayManager()

    /// The user's "stop looking" switch, owned here and handed to both places
    /// that can act on the screen — the capture service and the task loop — so
    /// pausing is enforced at the boundary rather than by convention.
    private let pause = PauseController()

    private lazy var captureService = ScreenCaptureService(
        displayManager: displayManager, pause: pause)

    /// Watches for the screen ceasing to be something Curo can reason about.
    private let systemState = SystemStateMonitor()

    /// Which provider is in play.
    ///
    /// Owned here — the composition root — so no global mutable state is
    /// involved, and everything above still depends only on `AIClient`. A
    /// server-side proxy holding the credential would slot in as another case.
    ///
    /// Defaults to OpenAI: only `~/.config/curo/openai-api-key` is configured on
    /// this machine right now, and Gemini has no key, so starting Curo on
    /// Gemini would fail every request with `missingAPIKey`. Gemini's
    /// implementation is untouched and still fully selectable — switch this
    /// back, or pick it in Screen Diagnostics… → Provider, once a Gemini key is
    /// added.
    private lazy var providerStore = AIProviderStore(provider: .openAI, pause: pause)

    /// Visual guidance. The session holds what is on screen; the coordinator
    /// runs the closed loop; the controller owns the click-through window.
    private let guidanceSession = GuidanceSession()
    private let guidanceOverlay = GuidanceOverlayController()
    private lazy var taskCoordinator = TaskCoordinator(
        captureService: captureService,
        providerStore: providerStore,
        displayManager: displayManager,
        pause: pause
    )

    private var overlayController: OverlayController?
    private var hotkeyManager: HotkeyManager?
    private var statusItemController: StatusItemController?
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?

    #if DEBUG
    private lazy var diagnosticsWindow = DiagnosticsWindowController(
        model: ScreenDiagnosticsModel(
            displayManager: displayManager,
            captureService: captureService,
            providerStore: providerStore
        )
    )
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let overlay = OverlayController(
            content: NSHostingView(
                rootView: CuroChatView(
                    state: state,
                    onRecoveryAction: { [weak self] action in
                        self?.handle(action)
                    })
            ),
            // User-initiated dismissal only — Escape, or clicking away. Curo
            // closing the bar itself to uncover the screen goes through
            // `closeChat()` directly and must not cancel anything.
            onDismiss: { [weak self] in
                guard let self else { return }
                if taskCoordinator.state.isActive {
                    // §13: Escape means "stop helping me with this", which is
                    // the one explicit way to abandon a task.
                    taskCoordinator.cancel()
                }
                state.closeChat()
            }
        )
        // Clicking away closes the bar but keeps the task: during a 20-second
        // analysis the user naturally looks at, or clicks into, the app they
        // asked about. Only Escape abandons the task.
        overlay.onResignKey = { [state] in
            state.closeChat()
        }
        overlayController = overlay

        state.onModeChange = { [weak overlay] mode in
            switch mode {
            case .chatOpen:
                overlay?.show()
            case .idle:
                // A running guidance task deliberately survives this: closing
                // the command overlay is how guidance gets an unobstructed
                // screen, not a cancellation.
                overlay?.hide()
            }
        }

        // A goal starts a task, not a one-shot question. The coordinator keeps
        // asking after each user action until the model says the goal is done.
        state.onSubmitGoal = { [taskCoordinator] goal in
            taskCoordinator.start(goal: goal)
        }

        // The shortcut toggles the command overlay, but dismisses guidance first
        // when guidance is what is on screen — that is the thing the user is
        // most likely trying to get rid of.
        let hotkeys = HotkeyManager { [state, taskCoordinator] in
            if taskCoordinator.state.isActive {
                // Ends the task outright: pending requests are cancelled, click
                // observation stops, and a late response cannot resurrect it.
                taskCoordinator.cancel()
                state.closeChat()
            } else {
                state.toggleChat()
            }
        }
        hotkeys.register(preferring: [.optionPeriod, .controlOptionPeriod])
        hotkeyManager = hotkeys

        // The coordinator decides what to show; the overlay just shows it.
        taskCoordinator.onGuidance = { [state, guidanceSession] presentation in
            // The command overlay steps aside so the screen itself becomes the
            // interface. Leaving it floating mid-screen while Curo points
            // elsewhere would split the user's attention in two.
            state.closeChat()
            guidanceSession.present(presentation)
        }

        taskCoordinator.onGuidanceCleared = { [guidanceSession] in
            guidanceSession.dismiss()
        }

        // A finished task closes its own loop before withdrawing.
        taskCoordinator.onCompleted = { [state, guidanceSession] in
            Self.completeTask(state: state, guidanceSession: guidanceSession)
        }

        // A task that could not continue says so, rather than the guidance
        // simply vanishing and leaving the user to guess.
        taskCoordinator.onStateChange = { [weak self, state] taskState in
            guard let self else { return }
            switch taskState {
            case .settling, .analysing(isFirst: false):
                guidanceSession.beginAnalysing()
            case .blocked(let reason):
                // The session survives a blocked step, so Try Again continues
                // the same goal rather than asking for a new one.
                state.present(.forBlocked(reason, canResume: taskCoordinator.canResume))
                overlayController?.resizeToFitContent()
            case .failed(let error):
                Self.presentTaskFailure(error, state: state, canResume: taskCoordinator.canResume)
                overlayController?.resizeToFitContent()
            case .idle, .analysing(isFirst: true), .guiding, .completed:
                break
            }
        }

        guidanceSession.onStateChange = { [weak self] guidanceState in
            guard let self else { return }
            switch guidanceState {
            case .idle:
                guidanceOverlay.dismiss()
                hotkeyManager?.unregisterDismissKey()
                statusItemController?.setGuiding(false)
            case .presenting:
                break
            case .analysing(let presentation):
                // Same window, same bubble position — only the pointer withdraws
                // and the text changes.
                guidanceOverlay.present(
                    presentation,
                    mode: .analysing,
                    showDebugCrosshair: guidanceSession.showDebugCrosshair
                )
            case .completed(let presentation):
                guidanceOverlay.present(
                    presentation,
                    mode: .completed,
                    showDebugCrosshair: false
                )
            case .guiding(let presentation):
                guidanceOverlay.present(
                    presentation,
                    mode: .guiding,
                    showDebugCrosshair: guidanceSession.showDebugCrosshair
                )
                statusItemController?.setGuiding(true)
                // Escape is claimed only while guidance is on screen, and handed
                // straight back on dismissal.
                hotkeyManager?.registerDismissKey { [weak self] in
                    self?.taskCoordinator.cancel()
                }
            }
        }

        #if DEBUG
        let showDiagnostics: (() -> Void)? = { [weak self] in self?.diagnosticsWindow.show() }
        #else
        let showDiagnostics: (() -> Void)? = nil
        #endif

        let shortcut = hotkeys.activeShortcut?.display

        let settingsModel = SettingsModel(
            shortcutDisplay: shortcut, provider: providerStore.provider, pause: pause)
        settingsModel.onAppearanceChange = { appearance in
            NSApp.appearance = appearance.nsAppearance
        }
        // Applied at launch too, or the choice would only take effect after the
        // user changed it again.
        NSApp.appearance = settingsModel.appearance.nsAppearance
        settingsWindow = SettingsWindowController(model: settingsModel)

        statusItemController = StatusItemController(
            shortcutDisplay: shortcut,
            onOpen: { [state] in state.openChat() },
            onCancelTask: { [taskCoordinator] in taskCoordinator.cancel() },
            onTogglePause: { [pause] in pause.toggle() },
            onShowSettings: { [weak self] in self?.settingsWindow?.show() },
            onShowDiagnostics: showDiagnostics
        )

        // Pausing must stop work already running, not merely refuse new work.
        pause.onChange = { [weak self] paused in
            guard let self else { return }
            if paused {
                taskCoordinator.suspend(reason: "the user paused Curo")
                guidanceSession.dismiss()
                state.closeChat()
                #if DEBUG
                diagnosticsWindow.clearSensitiveData()
                #endif
            }
            statusItemController?.setPaused(paused)
        }

        // The policy for every way the screen can stop being trustworthy, in one
        // place. Suspending keeps the goal; revalidating takes a fresh look
        // rather than re-showing guidance computed against the old screen.
        systemState.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .screenUnavailable(let reason):
                pause.setScreenAvailable(false)
                taskCoordinator.suspend(reason: reason)
                guidanceSession.dismiss()
                state.closeChat()
                #if DEBUG
                diagnosticsWindow.clearSensitiveData()
                #endif
            case .screenNeedsRevalidation(let reason):
                pause.setScreenAvailable(true)
                taskCoordinator.revalidate(reason: reason)
            case .displayGeometryChanged:
                // Suspend first: every stored coordinate was computed against a
                // geometry that no longer exists, so the guidance on screen is
                // wrong from this instant. Then look again.
                taskCoordinator.suspend(reason: "the displays changed")
                taskCoordinator.revalidate(reason: "the displays changed")
            }
        }
        systemState.start()

        // Anything an earlier build left in the on-disk URL cache is a written
        // description of a screen the user has long since moved on from.
        AIURLSession.purgePersistedResponses()

        showOnboardingIfFirstRun(shortcut: shortcut)

        Log.app.info("Curo launched")
    }

    /// Completion also closes the initial thinking panel when the first screen
    /// already satisfies the goal. Later turns retain the existing Done dwell.
    static func completeTask(state: AppState, guidanceSession: GuidanceSession) -> Bool {
        state.closeChat()
        return guidanceSession.complete()
    }

    /// Keep the typed recovery action intact through the composition root.
    static func presentTaskFailure(_ error: AIError, state: AppState, canResume: Bool) {
        guard error != .cancelled else { return }
        state.present(.forFailure(error, canResume: canResume))
    }

    /// Carries out the button on a notice.
    ///
    /// Lives here rather than in the view: opening a window and re-running a
    /// task are the composition root's business, and a SwiftUI view that knew
    /// how to do either would have quietly become the application.
    private func handle(_ action: AIError.RecoveryAction) {
        state.clearNotice()
        overlayController?.resizeToFitContent()

        switch action {
        case .retry:
            // Continues the task the user already gave. Falling back to the
            // input only when there is genuinely nothing to resume — otherwise
            // Curo would be asking them to repeat themselves because it had a
            // bad step, which is the whole failure this fixes.
            state.closeChat()
            if !taskCoordinator.retry() {
                state.openChat()
            }
        case .openSettings:
            state.closeChat()
            settingsWindow?.show()
        case .openScreenRecordingSettings:
            state.closeChat()
            ScreenRecordingPermission.openSystemSettings()
        }
    }

    /// First run only. A returning user never sees this again.
    private func showOnboardingIfFirstRun(shortcut: String?) {
        guard !OnboardingModel.hasCompleted else { return }
        let model = OnboardingModel(
            shortcutDisplay: shortcut, provider: providerStore.provider)
        let controller = OnboardingWindowController(model: model)
        onboardingWindow = controller
        controller.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Nothing may outlive the app: a guidance panel left ordered-in would
        // survive as an unowned window over the user's screen.
        taskCoordinator.cancel()
        guidanceOverlay.dismiss()
        overlayController?.hide()

        // Nothing may keep watching the system once Curo is gone.
        systemState.stop()

        // Carbon hot keys are a process-wide registration, so they are released
        // explicitly rather than left to deinitialisation.
        hotkeyManager?.unregister()
        Log.app.info("Curo terminating")
    }
}
