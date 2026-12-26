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
/// Production uses task-scoped AX and visual observation through PerceptionEngine.
/// A user action or UI event begins a state-aware wait. Idle Curo observes nothing.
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
        case failed(AIError)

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

    /// Compatibility boundary for injected legacy lifecycle fixtures only.
    /// The production initializer always supplies state-aware perception.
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

    private let captureScreen: @MainActor () async throws -> CapturedScreen
    private let analyzeScreen: @MainActor (String, CapturedScreen, ConversationContext?) async throws -> ScreenAnalysis
    private let sleep: @MainActor (Duration) async throws -> Void
    private let displayManager: DisplayManager
    private let clickObserver: any TaskClickObserving
    private let pause: PauseController
    private let confidenceThreshold: Double
    private var perception: (any TaskPerceiving)?

    @ObservationIgnored private var work: Task<Void, Never>?

    /// Scrolling moves the target out from under the highlight without doing
    /// the step. Production watches for it; injected lifecycle fixtures do not.
    private let observesScrolling: Bool
    @ObservationIgnored private var scrollMonitor: Any?
    @ObservationIgnored private var scrollSettle: Task<Void, Never>?

    /// How long scrolling must stop before the target is looked for again.
    static let scrollQuiet: Duration = .milliseconds(600)
    /// Task identity preserves the goal; cycle identity retires individual
    /// captures, requests, mouse callbacks and delays within that same goal.
    @ObservationIgnored private var cycleID: UUID?

    /// The target currently being pointed at, for hit-testing clicks.
    @ObservationIgnored private var currentTargetGlobalFrame: CGRect?

    convenience init(
        captureService: ScreenCaptureService,
        providerStore: AIProviderStore,
        displayManager: DisplayManager,
        clickObserver: ClickObserver = ClickObserver(),
        pause: PauseController = PauseController(),
        confidenceThreshold: Double? = nil
    ) {
        self.init(
            captureScreen: { try await captureService.captureDisplayUnderCursor() },
            analyzeScreen: { goal, screen, context in
                try await providerStore.currentClient().analyzeScreen(
                    goal: goal, screen: screen, context: context)
            },
            displayManager: displayManager,
            clickObserver: clickObserver,
            pause: pause,
            confidenceThreshold: confidenceThreshold,
            observesScrolling: true
        )
        let engine = PerceptionEngine(capture: captureService, providers: providerStore,
                                      displays: displayManager, pause: pause)
        perception = engine
        engine.onObservedAction = { [weak self] in
            guard let self, self.state == .guiding, let session = self.session else { return }
            self.session?.recordAction(.observedStateChange)
            self.advanceAfterClick(sessionID: session.id)
        }
    }

    /// Injectable asynchronous boundaries keep lifecycle tests independent of
    /// screen permission, credentials, network requests and wall-clock delays.
    init(
        captureScreen: @escaping @MainActor () async throws -> CapturedScreen,
        analyzeScreen: @escaping @MainActor (String, CapturedScreen, ConversationContext?) async throws -> ScreenAnalysis,
        displayManager: DisplayManager,
        clickObserver: any TaskClickObserving,
        pause: PauseController = PauseController(),
        confidenceThreshold: Double? = nil,
        perception: (any TaskPerceiving)? = nil,
        observesScrolling: Bool = false,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.observesScrolling = observesScrolling
        self.captureScreen = captureScreen
        self.analyzeScreen = analyzeScreen
        self.sleep = sleep
        self.displayManager = displayManager
        self.clickObserver = clickObserver
        self.pause = pause
        self.confidenceThreshold = confidenceThreshold
            ?? ProcessInfo.processInfo.environment["CURO_CONFIDENCE_THRESHOLD"].flatMap(Double.init)
            ?? 0.6
        self.perception = perception
        perception?.onObservedAction = { [weak self] in
            guard let self, self.state == .guiding, let session = self.session else { return }
            self.session?.recordAction(.observedStateChange)
            self.advanceAfterClick(sessionID: session.id)
        }
    }

    var observedClickCount: Int { clickObserver.observedCount }

    /// Whether there is still a task to pick back up.
    ///
    /// True after a failed or blocked step, because neither clears the session —
    /// completion and `cancel()` do. This is what lets Curo say "let's try again"
    /// instead of "what would you like to do?".
    var canResume: Bool {
        if case .completed = state { return false }
        return session != nil
    }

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

        guard pause.allowsScreenData else { return }
        let newSession = TaskSession(goal: goal)
        session = newSession
        taskStartedAt = LatencyMetrics.now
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
        guard let session, canResume, pause.allowsScreenData else { return false }
        // Repeated recovery clicks must not start duplicate work. System
        // revalidation, unlike retry, explicitly supersedes an active cycle.
        guard !state.isActive else { return true }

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
        perception?.stop()
        invalidateWork()
        stopObservingInput()
        currentTargetGlobalFrame = nil
        lastClick = nil
        session = nil
        taskStartedAt = nil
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
        perception?.stop()
        guard state.isActive else { return }

        Log.guidance.info("Task suspended: \(reason, privacy: .public)")
        invalidateWork()
        stopObservingInput()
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
        guard let session, canResume, pause.allowsScreenData else { return false }

        // Revalidation supersedes the observation lifetime as well as the AI
        // request. In-flight stream startup cannot own the new cycle.
        perception?.stop()

        Log.guidance.info(
            "Revalidating task \(session.id.uuidString.prefix(8), privacy: .public): \(reason, privacy: .public)"
        )
        analyse(sessionID: session.id, isFirst: false)
        return true
    }

    // MARK: - The loop

    private func analyse(sessionID: UUID, isFirst: Bool) {
        guard isCurrent(sessionID), pause.allowsScreenData else { return }
        let cycle = replaceWork()
        stopObservingInput()
        currentTargetGlobalFrame = nil
        setState(.analysing(isFirst: isFirst))
        guard isCurrent(sessionID, cycle: cycle) else { return }

        work = Task { [weak self] in
            guard let self, isCurrent(sessionID, cycle: cycle), !Task.isCancelled else { return }
            do {
                let generation = pause.generation
                try pause.checkAccess(generation: generation)
                guard let live = session else { return }
                let context = live.recentContext().map {
                    ConversationContext(goal: live.goal).appendingRawSummary($0)
                }

                let analysis: ScreenAnalysis
                let display: DisplayInfo
                if let perception {
                    let result = try await perception.analyze(goal: live.goal, context: context)
                    analysis = result.analysis
                    display = result.display
                } else {
                    let screen = try await captureScreen()
                    try pause.checkAccess(generation: generation)
                    guard isCurrent(sessionID, cycle: cycle), !Task.isCancelled else { return }
                    analysis = try await analyzeScreen(live.goal, screen, context)
                    display = screen.display
                }
                guard isCurrent(sessionID, cycle: cycle), !Task.isCancelled else {
                    Log.guidance.info("Discarded a response belonging to a cancelled task")
                    return
                }

                work = nil
                apply(analysis, display: display, sessionID: sessionID, cycle: cycle)
            } catch {
                guard isCurrent(sessionID, cycle: cycle), !Task.isCancelled else { return }
                if let failure = error as? PerceptionFailure {
                    finish(.blocked(failure.localizedDescription))
                    return
                }
                let failure = AIError.from(error)
                if failure == .cancelled {
                    suspend(reason: "the analysis was cancelled")
                    return
                }
                finish(.failed(failure))
            }
        }
    }

    private func apply(
        _ analysis: ScreenAnalysis,
        display: DisplayInfo,
        sessionID: UUID,
        cycle: UUID
    ) {
        switch analysis.taskState {
        case .completed:
            finish(.completed(analysis.message ?? analysis.screenSummary))

        case .blocked, .uncertain:
            finish(.blocked(analysis.message ?? analysis.screenSummary))

        case .needsAction:
            guard var live = session else { return }
            guard analysis.isActionable(threshold: confidenceThreshold),
                  let step = analysis.nextStep
            else {
                finish(.blocked(analysis.message
                    ?? "Curo isn't confident enough about the next step to point at it."))
                return
            }

            guard let presentation = GuidancePresentation.make(
                analysis: analysis,
                display: display,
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
            // Commit only a new step, before callbacks. Terminal responses must
            // never write an old session back after finish() has released it.
            session = live
            currentTargetGlobalFrame = presentation.targetGlobalFrame

            #if DEBUG
            // Counted here rather than at decode time: this is the point where a
            // step becomes guidance the user actually sees.
            InteractionMetrics.shared.record(step.interaction)
            #endif

            // Snapshot diagnostic values for the logging autoclosure.
            let taskTag = String(live.id.uuidString.prefix(8))
            let stepNumber = live.stepNumber
            let targetRect = NSStringFromRect(presentation.targetGlobalFrame)
            let confidence = String(format: "%.2f", analysis.confidence)
            let millis = String(format: "%.0f", analysis.duration * 1000)

            Log.guidance.info(
                """
                task \(taskTag, privacy: .public) step \(stepNumber, privacy: .public) \
                \(step.interaction.rawValue, privacy: .public) \
                target at \(targetRect, privacy: .public) \
                confidence \(confidence, privacy: .public) in \(millis, privacy: .public)ms
                """
            )

            onGuidance?(presentation)
            guard isCurrent(sessionID, cycle: cycle) else { return }
            setState(.guiding)
            guard isCurrent(sessionID, cycle: cycle) else { return }
            // A drag advances on release, everything else on press. Capturing at
            // mouse-down mid-drag would photograph an unfinished gesture.
            beginObserving(
                sessionID: sessionID,
                cycle: cycle,
                trigger: perception != nil || step.interaction == .drag ? .release : .press
            )
            beginObservingScroll(sessionID: sessionID, cycle: cycle)
        }
    }

    // MARK: - Observing the user

    private func beginObserving(sessionID: UUID, cycle: UUID, trigger: ClickObserver.Trigger) {
        guard !clickObserver.isObserving else { return }

        clickObserver.start(trigger: trigger) { [weak self] appKitPoint in
            guard let self, isCurrent(sessionID, cycle: cycle), state == .guiding else { return }
            // Focusing a text field must not advance a typing instruction.
            // AX value changes will observe the user's actual edit.
            if perception?.canObserveTyping == true, session?.steps.last?.interaction == .type { return }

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

    /// Watches scroll gestures while guidance is up. Like clicks, scroll events
    /// are observed copies and need no permission; nothing is synthesised.
    private func beginObservingScroll(sessionID: UUID, cycle: UUID) {
        guard observesScrolling, scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.userScrolled(sessionID: sessionID, cycle: cycle)
            }
        }
    }

    /// A scroll is not the step: it is recorded as nothing. Once the gesture
    /// (momentum included) has stopped, the screen is looked at afresh so the
    /// highlight follows the content instead of marking where it used to be.
    private func userScrolled(sessionID: UUID, cycle: UUID) {
        guard isCurrent(sessionID, cycle: cycle), state == .guiding else { return }
        scrollSettle?.cancel()
        scrollSettle = Task { [weak self] in
            do { try await Task.sleep(for: Self.scrollQuiet) } catch { return }
            guard let self, isCurrent(sessionID, cycle: cycle), state == .guiding else { return }
            scrollSettle = nil
            revalidate(reason: "the user scrolled")
        }
    }

    private func stopObservingInput() {
        clickObserver.stop()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        scrollSettle?.cancel()
        scrollSettle = nil
    }

    private func advanceAfterClick(sessionID: UUID) {
        let cycle = replaceWork()
        // Stop listening while the next analysis runs, so clicks during the
        // request cannot queue up a second one.
        stopObservingInput()
        setState(.settling)
        guard isCurrent(sessionID, cycle: cycle) else { return }

        work = Task { [weak self] in
            guard let self, isCurrent(sessionID, cycle: cycle), !Task.isCancelled else { return }
            // Let the interface redraw before looking at it. Capturing at the
            // instant of the click would photograph the *previous* screen.
            do {
                if let perception { try await perception.waitForTransition() }
                else { try await sleep(settleDelay) }
            } catch {
                guard isCurrent(sessionID, cycle: cycle), !Task.isCancelled else { return }
                if let failure = error as? PerceptionFailure {
                    finish(.blocked(failure.localizedDescription))
                } else {
                    let failure = AIError.from(error)
                    if failure == .cancelled { suspend(reason: "observation was cancelled") }
                    else { finish(.failed(failure)) }
                }
                return
            }
            guard isCurrent(sessionID, cycle: cycle), !Task.isCancelled else { return }
            analyse(sessionID: sessionID, isFirst: false)
        }
    }

    // MARK: - Ending

    private var taskStartedAt: Double?

    private func finish(_ terminal: State) {
        if case .completed = terminal, let start = taskStartedAt {
            LatencyMetrics.shared.record(.taskLifetime, since: start)
            taskStartedAt = nil
            LatencyMetrics.shared.reportIfEnabled()
        }
        perception?.stop()
        let cycle = replaceWork()
        let sessionID = session?.id
        stopObservingInput()
        currentTargetGlobalFrame = nil

        // Publish the terminal state before callbacks: completion is no longer
        // resumable even while the existing bubble is saying "Done".
        setState(terminal)
        guard cycleID == cycle else { return }

        let showsCompletion: Bool
        if case .completed = terminal {
            showsCompletion = onCompleted?() == true
        } else {
            showsCompletion = false
        }
        guard cycleID == cycle else { return }

        if showsCompletion {
            work = Task { [weak self] in
                guard let self, cycleID == cycle, !Task.isCancelled else { return }
                do { try await sleep(CuroTheme.Motion.completionDwell) }
                catch { return }
                guard cycleID == cycle, !Task.isCancelled,
                      self.session?.id == sessionID else { return }
                work = nil
                releaseCompletedSession(sessionID)
                onGuidanceCleared?()
            }
        } else {
            if case .completed = terminal { releaseCompletedSession(sessionID) }
            onGuidanceCleared?()
        }

        switch terminal {
        case .completed:
            Log.guidance.info(
                """
                task COMPLETED after \(self.session?.stepNumber ?? 0, privacy: .public) step(s)
                """
            )
        case .blocked:
            Log.guidance.info("task BLOCKED after \(self.session?.stepNumber ?? 0, privacy: .public) step(s)")
        case .failed(let why):
            Log.guidance.error("task FAILED: \(why.errorDescription ?? "Something went wrong.", privacy: .public)")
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

    /// Retire ownership before cancelling: a non-cooperative operation can
    /// still return, but no longer has permission to publish state.
    private func invalidateWork() {
        cycleID = nil
        work?.cancel()
        work = nil
    }

    private func replaceWork() -> UUID {
        invalidateWork()
        let cycle = UUID()
        cycleID = cycle
        return cycle
    }

    private func isCurrent(_ sessionID: UUID, cycle: UUID) -> Bool {
        isCurrent(sessionID) && cycleID == cycle
    }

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
