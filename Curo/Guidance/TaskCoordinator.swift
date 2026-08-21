import AppKit

/// Runs Curo's closed loop: analyse, guide, wait, observe, analyse again.
///
/// ```
/// goal ──▶ analysing ──▶ guiding ──▶ (user clicks) ──▶ settling ──▶ analysing ──┐
///                                                                               │
///              completed / blocked ◀──────────────────────────────────────────┘
/// ```
///
/// ## What drives it
///
/// **Nothing polls.** There is no timer, no screen-difference loop, and no
/// repeated questioning of the model. The only thing that advances the loop is
/// an observed user click, so an idle Curo makes no requests and takes no
/// captures at all.
///
/// ## What ends it
///
/// Curo never decides a task is done because a click landed on a target — a
/// click only means the screen may have changed. The **next screenshot**, read
/// by the model, decides. That is why `.completed` can only arrive from an
/// analysis.
@Observable
final class TaskCoordinator {

    enum State: Equatable {
        case idle
        /// A request is in flight. `isFirst` distinguishes the opening analysis
        /// from a follow-up, purely so the UI can say something apt.
        case analysing(isFirst: Bool)
        /// Guidance is on screen and Curo is waiting for the user to act.
        case guiding
        /// A click was seen; giving the interface a moment to redraw.
        case settling
        case completed(String)
        case blocked(String)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .idle, .completed, .blocked, .failed: false
            case .analysing, .guiding, .settling: true
            }
        }
    }

    private(set) var state: State = .idle
    private(set) var session: TaskSession?
    private(set) var lastClick: (point: CGPoint, insideTarget: Bool)?

    /// How long to let the interface redraw after a click before capturing.
    ///
    /// **200ms, measured rather than guessed.** Sampling a 60fps screen-capture
    /// stream through real application transitions and timing the last frame
    /// that still changed put every warm transition between 94ms and 166ms —
    /// median 137ms, and 10 of 10 finished inside 200ms.
    ///
    /// The previous 350ms was not buying safety. The one transition that ever
    /// ran long — a *cold* application launch, at ~600ms — overruns 350ms just
    /// as surely as it overruns 200ms, so the extra 150ms protected against
    /// nothing while being paid on every single step.
    var settleDelay: Duration = .milliseconds(200)

    /// Emitted when there is something to point at, and when there is not.
    @ObservationIgnored var onGuidance: ((GuidancePresentation) -> Void)?
    @ObservationIgnored var onGuidanceCleared: (() -> Void)?

    /// Emitted when the task finished with guidance still on screen.
    ///
    /// Returns whether anything was shown, so the coordinator knows whether to
    /// let it be read before withdrawing. Separate from `onGuidanceCleared`
    /// because finishing and giving up should not look the same.
    @ObservationIgnored var onCompleted: (() -> Bool)?
    @ObservationIgnored var onStateChange: ((State) -> Void)?

    private let captureService: ScreenCaptureService
    private let providerStore: AIProviderStore
    private let displayManager: DisplayManager
    private let clickObserver: ClickObserver
    private let pause: PauseController
    private let confidenceThreshold: Double

    @ObservationIgnored private var work: Task<Void, Never>?

    /// The target currently being pointed at, for hit-testing clicks.
    @ObservationIgnored private var currentTargetGlobalFrame: CGRect?

    init(
        captureService: ScreenCaptureService,
        providerStore: AIProviderStore,
        displayManager: DisplayManager,
        clickObserver: ClickObserver = ClickObserver(),
        pause: PauseController = PauseController(),
        confidenceThreshold: Double? = nil
    ) {
        self.captureService = captureService
        self.providerStore = providerStore
        self.displayManager = displayManager
        self.clickObserver = clickObserver
        self.pause = pause
        self.confidenceThreshold = confidenceThreshold
            ?? ProcessInfo.processInfo.environment["CURO_CONFIDENCE_THRESHOLD"].flatMap(Double.init)
            ?? 0.6
    }

    var observedClickCount: Int { clickObserver.observedCount }

    /// Whether there is still a task to pick back up.
    ///
    /// True after a failed or blocked step, because neither clears the session —
    /// only `cancel()` does. This is what lets Curo say "let's try again"
    /// instead of "what would you like to do?".
    var canResume: Bool { session != nil }

    // MARK: - Starting

    /// Begins a new task, replacing any previous one entirely.
    ///
    /// Refused outright while paused. The capture layer would refuse anyway, but
    /// failing here means no request is prepared and the user gets an answer
    /// rather than a task that starts and immediately fails.
    func start(goal: String) {
        cancel()

        guard !pause.isPaused else {
            Log.guidance.info("Task refused: Curo is paused")
            setState(.blocked("Curo is paused."))
            return
        }

        let newSession = TaskSession(goal: goal)
        session = newSession
        Log.guidance.info(
            "Task \(newSession.id.uuidString.prefix(8), privacy: .public) started"
        )
        analyse(sessionID: newSession.id, isFirst: true)
    }

    /// Picks the current task back up from whatever is on screen now.
    ///
    /// ## Why this is not "start again"
    ///
    /// A failed step is not a failed task. The user asked to move a file; a
    /// timeout, a malformed reply or a misread screen does not change what they
    /// asked for, and making them retype it would be Curo forgetting the one
    /// thing it was told. So the session — its id, its goal, its step history
    /// and the expectation it was verifying — survives untouched, and only the
    /// screen is looked at afresh.
    ///
    /// - Returns: `false` when there is no task to resume, so the caller can
    ///   fall back to asking for one.
    @discardableResult
    func retry() -> Bool {
        guard let session else { return false }

        Log.guidance.info(
            "Resuming task \(session.id.uuidString.prefix(8), privacy: .public) after a failed step"
        )
        // `isFirst: false` deliberately: this is a continuation, and the model
        // still receives the previous action and its expected effect.
        analyse(sessionID: session.id, isFirst: false)
        return true
    }

    /// Ends the task and tears everything down.
    func cancel() {
        guard session != nil || state != .idle else { return }
        work?.cancel()
        work = nil
        clickObserver.stop()
        currentTargetGlobalFrame = nil
        lastClick = nil
        session = nil
        onGuidanceCleared?()
        setState(.idle)
    }

    /// Stops looking, without forgetting what the user asked for.
    ///
    /// Used when the screen stops being something Curo can honestly reason
    /// about: the Mac locked or slept, another user session took over, or the
    /// displays changed underneath the coordinates currently being pointed at.
    ///
    /// Everything screen-derived goes — the in-flight request, the click
    /// observation, the target rectangle, the guidance on screen. The *session*
    /// stays, because the user's goal did not stop being their goal just because
    /// their Mac locked. `revalidate()` is how it picks back up.
    func suspend(reason: String) {
        guard state.isActive else { return }

        Log.guidance.info("Task suspended: \(reason, privacy: .public)")
        work?.cancel()
        work = nil
        clickObserver.stop()
        // The critical line for §27: these coordinates were computed against a
        // screen geometry that may no longer exist, and pointing at them after a
        // display change would put the mark somewhere arbitrary.
        currentTargetGlobalFrame = nil
        lastClick = nil
        onGuidanceCleared?()
        setState(.idle)
    }

    /// Picks a suspended task back up by looking at the screen afresh.
    ///
    /// Deliberately a re-analysis rather than a resume: after a wake, an unlock
    /// or a monitor change, nothing about the previous screen can be assumed —
    /// a dialog may have appeared, the application may have quit, the user may
    /// have been away for an hour. The stored guidance is not re-shown.
    ///
    /// - Returns: `false` when there is nothing to revalidate.
    @discardableResult
    func revalidate(reason: String) -> Bool {
        guard let session, !pause.isPaused else { return false }

        Log.guidance.info(
            "Revalidating task \(session.id.uuidString.prefix(8), privacy: .public): \(reason, privacy: .public)"
        )
        analyse(sessionID: session.id, isFirst: false)
        return true
    }

    // MARK: - The loop

    private func analyse(sessionID: UUID, isFirst: Bool) {
        setState(.analysing(isFirst: isFirst))

        work = Task { [weak self] in
            guard let self else { return }
            do {
                let screen = try await captureService.captureDisplayUnderCursor()
                // Every await is a place the task could have been replaced.
                guard isCurrent(sessionID) else { return }

                guard var live = session else { return }
                let context = live.recentContext().map {
                    ConversationContext(goal: live.goal).appendingRawSummary($0)
                }

                let analysis = try await providerStore.currentClient().analyzeScreen(
                    // The ORIGINAL goal, every time — never the latest instruction.
                    goal: live.goal,
                    screen: screen,
                    context: context
                )
                guard isCurrent(sessionID) else {
                    Log.guidance.info("Discarded a response belonging to a cancelled task")
                    return
                }

                apply(analysis, screen: screen, session: &live, sessionID: sessionID)
                session = live
            } catch is CancellationError {
                // Expected on cancel; nothing to report.
            } catch {
                guard isCurrent(sessionID) else { return }
                let message = (error as? AIError)?.errorDescription
                    ?? (error as? ScreenCaptureError)?.errorDescription
                    ?? "Something went wrong."
                finish(.failed(message))
            }
        }
    }

    private func apply(
        _ analysis: ScreenAnalysis,
        screen: CapturedScreen,
        session live: inout TaskSession,
        sessionID: UUID
    ) {
        switch analysis.taskState {
        case .completed:
            finish(.completed(analysis.message ?? analysis.screenSummary))

        case .blocked, .uncertain:
            finish(.blocked(analysis.message ?? analysis.screenSummary))

        case .needsAction:
            guard analysis.isActionable(threshold: confidenceThreshold),
                  let step = analysis.nextStep
            else {
                finish(.blocked(analysis.message
                    ?? "Curo isn't confident enough about the next step to point at it."))
                return
            }

            let mapper = screen.coordinateMapper(
                primaryDisplayHeight: displayManager.primaryDisplayHeight
            )
            guard let presentation = GuidancePresentation.make(
                analysis: analysis,
                capture: screen,
                mapper: mapper,
                cursorGlobalPoint: displayManager.cursorLocation
            ) else {
                finish(.blocked("Curo could not place the next step on screen."))
                return
            }

            // The expectation travels with the step, so the next analysis reads
            // the new screen as this action's consequence rather than as an
            // unfamiliar screen.
            live.recordStep(
                instruction: step.instruction,
                targetLabel: presentation.targetLabel,
                interaction: step.interaction,
                expectedEffect: step.expectedEffect
            )
            currentTargetGlobalFrame = presentation.targetGlobalFrame

            #if DEBUG
            // Counted here rather than at decode time: this is the point where a
            // step becomes guidance the user actually sees.
            InteractionMetrics.shared.record(step.interaction)
            #endif

            // Snapshotted first: os.Logger interpolation is an autoclosure, and
            // an autoclosure cannot capture an `inout` parameter.
            let taskTag = String(live.id.uuidString.prefix(8))
            let stepNumber = live.stepNumber
            let targetRect = NSStringFromRect(presentation.targetGlobalFrame)
            let confidence = String(format: "%.2f", analysis.confidence)
            let millis = String(format: "%.0f", analysis.duration * 1000)

            Log.guidance.info(
                """
                task \(taskTag, privacy: .public) step \(stepNumber, privacy: .public) \
                \(step.interaction.rawValue, privacy: .public) \
                target "\(presentation.targetLabel, privacy: .private)" at \(targetRect, privacy: .public) \
                confidence \(confidence, privacy: .public) in \(millis, privacy: .public)ms
                """
            )

            onGuidance?(presentation)
            setState(.guiding)
            // A drag advances on release, everything else on press. Capturing at
            // mouse-down mid-drag would photograph an unfinished gesture.
            beginObserving(
                sessionID: sessionID,
                trigger: step.interaction == .drag ? .release : .press
            )
        }
    }

    // MARK: - Observing the user

    private func beginObserving(sessionID: UUID, trigger: ClickObserver.Trigger) {
        guard !clickObserver.isObserving else { return }

        clickObserver.start(trigger: trigger) { [weak self] appKitPoint in
            guard let self, isCurrent(sessionID), state == .guiding else { return }

            // Convert to the global CG space targets live in.
            let global = CGPoint(
                x: appKitPoint.x,
                y: displayManager.primaryDisplayHeight - appKitPoint.y
            )
            let inside = currentTargetGlobalFrame?.contains(global) ?? false
            lastClick = (global, inside)

            // Recorded either way. A click outside the target is not a mistake to
            // correct — the next screen is the source of truth, and the user may
            // have taken a route Curo did not suggest.
            session?.recordAction(inside ? .clickedTarget : .clickedElsewhere(global))
            Log.guidance.info(
                """
                click \(inside ? "INSIDE" : "outside", privacy: .public) target                 at \(Int(global.x), privacy: .public),\(Int(global.y), privacy: .public)                 — step \(self.session?.stepNumber ?? 0, privacy: .public),                 raw events \(self.clickObserver.observedCount, privacy: .public)
                """
            )

            advanceAfterClick(sessionID: sessionID)
        }
    }

    private func advanceAfterClick(sessionID: UUID) {
        setState(.settling)
        // Stop listening while the next analysis runs, so clicks during the
        // request cannot queue up a second one.
        clickObserver.stop()

        work?.cancel()
        work = Task { [weak self] in
            guard let self else { return }
            // Let the interface redraw before looking at it. Capturing at the
            // instant of the click would photograph the *previous* screen.
            try? await Task.sleep(for: settleDelay)
            guard isCurrent(sessionID) else { return }
            analyse(sessionID: sessionID, isFirst: false)
        }
    }

    // MARK: - Ending

    private func finish(_ terminal: State) {
        work?.cancel()
        work = nil
        clickObserver.stop()
        currentTargetGlobalFrame = nil

        // A finished task gets a moment to say so; everything else withdraws at
        // once. Giving up and succeeding should not look identical.
        if case .completed = terminal, onCompleted?() == true {
            let sessionID = session?.id
            work = Task { [weak self] in
                try? await Task.sleep(for: CuroTheme.Motion.completionDwell)
                guard let self, self.session?.id == sessionID else { return }
                onGuidanceCleared?()
                releaseCompletedSession(sessionID)
            }
        } else {
            onGuidanceCleared?()
            if case .completed = terminal { releaseCompletedSession(session?.id) }
        }

        setState(terminal)

        switch terminal {
        case .completed(let why):
            Log.guidance.info(
                """
                task COMPLETED after \(self.session?.stepNumber ?? 0, privacy: .public) step(s):                 \(why, privacy: .private)
                """
            )
        case .blocked:
            Log.guidance.info("task BLOCKED after \(self.session?.stepNumber ?? 0, privacy: .public) step(s)")
        case .failed(let why):
            Log.guidance.error("task FAILED: \(why, privacy: .public)")
        default:
            break
        }
    }

    /// Drops a finished task's context once the UI no longer needs it.
    ///
    /// A `TaskSession` holds no pixels, but its goal and step history are the
    /// user's own words describing what they were doing on their own screen —
    /// "move the bank statement to the tax folder" is not something to keep
    /// lying around after the task is over. A *failed* or *blocked* task keeps
    /// its session on purpose, because Try Again resumes it; a completed one has
    /// nothing left to resume.
    private func releaseCompletedSession(_ sessionID: UUID?) {
        guard let sessionID, session?.id == sessionID else { return }
        session = nil
        lastClick = nil
        Log.guidance.info(
            "Released context for completed task \(sessionID.uuidString.prefix(8), privacy: .public)"
        )
    }

    /// True while `sessionID` is still the task in play.
    ///
    /// Checked after every `await`. A response from a cancelled or replaced task
    /// is dropped rather than allowed to move guidance for a different goal.
    private func isCurrent(_ sessionID: UUID) -> Bool {
        session?.id == sessionID
    }

    private func setState(_ newState: State) {
        guard state != newState else { return }
        state = newState
        onStateChange?(newState)
    }
}

private extension ConversationContext {
    /// Wraps pre-rendered step history so the prompt carries it verbatim.
    func appendingRawSummary(_ summary: String) -> ConversationContext {
        appending(screenSummary: summary, instruction: nil)
    }
}
