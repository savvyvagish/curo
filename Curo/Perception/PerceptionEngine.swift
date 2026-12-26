import AppKit

protocol TaskPerceiving: AnyObject {
    var canObserveTyping: Bool { get }
    var onObservedAction: (() -> Void)? { get set }
    func analyze(goal: String, context: ConversationContext?) async throws -> PerceptionEngine.Result
    func waitForTransition() async throws
    func stop()
}

/// Owns the task's current computer state and observation lifetime. No action
/// execution APIs are used: a semantic plan still becomes the existing overlay.
final class PerceptionEngine: TaskPerceiving {
    struct Result {
        let analysis: ScreenAnalysis
        let display: DisplayInfo
    }

    private let accessibility: any AccessibilityReading
    private let visual: any LocalScreenObserving
    typealias Planner = @MainActor (String, ComputerState, ConversationContext?, String, UUID) async throws -> SemanticPlan
    private let semanticPlanner: Planner?
    private let pause: PauseController
    private let displays: DisplayManager
    private let capture: ScreenCaptureService
    private let providers: AIProviderStore
    private(set) var currentState: ComputerState?
    var canObserveTyping: Bool { currentState?.accessibilityAvailable == true }
    private var detector = StateChangeDetector(quietInterval: 0.8)
    private var display: DisplayInfo?
    private var dirty = true
    private var visualDirty = false
    private var active = false
    private var lifetime = UUID()
    private var workspaceToken: NSObjectProtocol?
    private var expectedRole: String?
    private var expectedName: String?
    private var pendingInteraction: Interaction? {
        // People pause mid-phrase. 0.8 s of quiet after the first keystroke
        // sent "s" to the model as if "something in the way" were finished.
        didSet { detector.quietInterval = pendingInteraction == .type ? 2.0 : 0.8 }
    }
    private var guidanceRevision: Int?
    private var planCache = GuidancePlanCache()
    private var currentGoal = ""
    private var expectedWasPresent = false
    private var effectCheck: Task<Void, Never>?
    private var stableRevision: Int?
    private var transitionVerified = false
    private var wake: AsyncStream<Void>.Continuation?
    private var streamStartup: Task<Void, Error>?
    var onObservedAction: (() -> Void)?

    init(capture: ScreenCaptureService, providers: AIProviderStore,
         displays: DisplayManager, pause: PauseController,
         accessibility: any AccessibilityReading = AccessibilityProvider(),
         visual: any LocalScreenObserving = LiveScreenObserver(),
         semanticPlanner: Planner? = nil) {
        self.accessibility = accessibility; self.visual = visual; self.semanticPlanner = semanticPlanner
        self.capture = capture; self.providers = providers
        self.displays = displays; self.pause = pause
        accessibility.onChange = { [weak self] name in
            guard let self, self.active, self.pause.allowsScreenData else { return }
            self.dirty = true
            self.detector.lastChange = self.now
            // Editable values deliberately never enter the snapshot. The event
            // itself records the edit without retaining the user's text.
            if name.hasPrefix("AXValueChanged") { self.detector.changed(at: self.now) }
            self.wake?.yield(())
            // An AX notification is evidence the UI changed, not that the user
            // acted: apps relayout, retitle and tick progress sliders on their
            // own. Treating those as actions recorded steps the user never took,
            // and the next turn then skipped ahead to "check that it worked".
            // Mouse actions arrive through the click observer; the only AX event
            // that stands for a user action is an edit in the focused field.
            if self.pendingInteraction == .type, name == "AXValueChanged" {
                self.onObservedAction?()
            } else {
                self.scheduleEffectCheck()
            }
        }
        visual.onChange = { [weak self] in
            guard let self, self.active, self.pause.allowsScreenData else { return }
            self.detector.changed(at: self.now)
            // Pixel motion does not require a full AX walk at video cadence.
            // AX events remain immediate; visual-only changes coalesce until
            // quiet time or the bounded fallback refresh.
            self.visualDirty = true
            self.wake?.yield(())
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func begin() async throws {
        try pause.checkAccess()
        guard let selected = displays.displayUnderCursor() else { throw PerceptionFailure.unavailable }
        if display?.id != selected.id { stop() }
        display = selected
        if !active {
            active = true
            detector.changed(at: now)
            workspaceToken = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated {
                    guard let self, self.active, self.pause.allowsScreenData,
                          let pid, pid != ProcessInfo.processInfo.processIdentifier else { return }
                    self.dirty = true
                    self.planCache.clear()
                    self.detector.changed(at: self.now)
                    self.wake?.yield(())
                    self.onObservedAction?()
                }
            }
            refresh()
            // Stream startup and semantic stabilization are independent. AX-only
            // guidance must not wait for ScreenCaptureKit startup.
            streamStartup = Task { [visual, pause] in
                let start = LatencyMetrics.now
                defer { LatencyMetrics.shared.record(.streamStart, since: start) }
                try await visual.start(display: selected, pause: pause)
            }
        }
    }

    private func refresh() {
        guard let display, active, pause.allowsScreenData else { return }
        let snapshot = LatencyMetrics.shared.measure(.axRead) { accessibility.read(display: display) }
        let start = LatencyMetrics.now
        defer { LatencyMetrics.shared.record(.stateBuild, since: start) }
        if snapshot != currentState { detector.changed(at: now) }
        currentState = snapshot
        detector.busy = snapshot.busy
        dirty = false
        visualDirty = false
    }

    /// Timers only evaluate quiet/deadline predicates and serve a bounded 1 Hz
    /// fallback for applications that omit AX notifications. They never send
    /// model requests. A timeout never upgrades an unchanged screen to success.
    func waitForTransition() async throws {
        transitionVerified = false
        try await waitUntilStable(after: guidanceRevision)
        transitionVerified = true
    }

    private func waitUntilStable(after baseline: Int?) async throws {
        let start = LatencyMetrics.now
        defer { LatencyMetrics.shared.record(.stabilization, since: start) }
        let generation = pause.generation
        let observation = lifetime
        try pause.checkAccess(generation: generation)
        if baseline == nil, !dirty, !visualDirty, stableRevision == detector.revision { return }
        let deadline = now + 12
        var lastRefresh = now
        var candidate: ComputerState?
        var candidateRevision: Int?
        var candidateAt = now
        let (ticks, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wake = continuation
        let timer = Timer(timeInterval: 1, repeats: true) { _ in continuation.yield(()) }
        var quietTimer: Timer?
        RunLoop.main.add(timer, forMode: .common)
        continuation.yield(())
        defer {
            timer.invalidate(); quietTimer?.invalidate(); continuation.finish()
            if lifetime == observation { wake = nil }
        }
        for await _ in ticks {
            try pause.checkAccess(generation: generation)
            guard active, lifetime == observation else { throw CancellationError() }
            if dirty || now - lastRefresh >= 1 {
                refresh()
                lastRefresh = now
            }
            if now >= deadline { throw PerceptionFailure.transitionTimedOut }
            // A newly satisfied explicit predicate plus two consistent fresh AX
            // readings can bypass generic quiet time. Never do this for typing,
            // partial trees, ambiguous targets, old evidence, or a busy screen.
            if baseline != nil, detector.revision > (baseline ?? 0), pendingInteraction != .type,
               let state = currentState, let display, !expectedWasPresent,
               ActionVerifier.matches(role: expectedRole, name: expectedName, in: state) == true,
               planCache.resolve(goal: currentGoal, state: state, display: display, now: now) != nil {
                if candidate == state, candidateRevision == detector.revision, now - candidateAt >= 0.05 {
                    refresh()
                    if currentState == candidate, detector.revision == candidateRevision {
                        stableRevision = detector.revision
                        return
                    }
                }
                if candidate != currentState || candidateRevision != detector.revision {
                    candidate = currentState; candidateRevision = detector.revision; candidateAt = now
                }
            } else { candidate = nil; candidateRevision = nil }
            if detector.isReady(at: now, after: baseline) {
                if visualDirty {
                    refresh()
                    if !detector.isReady(at: now, after: baseline) { continuation.yield(()); continue }
                }
                guard currentState?.hasSemanticContent == true || visual.hasFrame else {
                    if !ScreenRecordingPermission.isAuthorized { throw AIError.screenRecordingPermissionDenied }
                    if visual.failed { throw PerceptionFailure.unavailable }
                    // Startup may still be producing its first frame.
                    continue
                }
                stableRevision = detector.revision
                return
            }
            quietTimer?.invalidate()
            let interval = candidate == nil ? max(0.01, detector.lastChange + detector.quietInterval - now) : 0.05
            // Busy/unchanged UIs rely on events or the 1 Hz fallback, not a tight loop.
            let delay = detector.busy || (baseline != nil && detector.revision == baseline) ? 1 : interval
            quietTimer = Timer(timeInterval: delay, repeats: false) { _ in continuation.yield(()) }
            if let quietTimer { RunLoop.main.add(quietTimer, forMode: .common) }
        }
        throw CancellationError()
    }

    func analyze(goal: String, context: ConversationContext?) async throws -> Result {
        let start = LatencyMetrics.now
        defer {
            LatencyMetrics.shared.record(.analysis, since: start)
            LatencyMetrics.shared.reportIfEnabled()
        }
        for attempt in 0..<3 {
            do { return try await analyzeOnce(goal: goal, context: context) }
            catch PerceptionFailure.staleState where attempt < 2 {
                LatencyMetrics.shared.record(.retry, since: LatencyMetrics.now)
                planCache.clear()
                // A new observation, never a replay of the old screenshot.
                try pause.checkAccess()
            }
        }
        throw PerceptionFailure.staleState
    }

    private func analyzeOnce(goal: String, context: ConversationContext?) async throws -> Result {
        let generation = pause.generation
        return try await pause.withAccess(generation: generation) { [self] in
            try await begin()
            let observation = lifetime
            currentGoal = goal
            try await waitUntilStable(after: nil)
            guard let snapshot = currentState, let display else { throw PerceptionFailure.unavailable }
            let revision = detector.revision
            let previous = context?.promptSummary != nil
            let matches = ActionVerifier.matches(role: expectedRole, name: expectedName, in: snapshot)
            if previous, transitionVerified, !expectedWasPresent, matches == true,
               let (next, local) = planCache.resolve(goal: goal, state: snapshot, display: display, now: now) {
                let localStart = LatencyMetrics.now
                // Rebind to the just-observed state; no old AX IDs or coordinates survive.
                try validate(snapshot: snapshot, revision: revision, generation: generation, observation: observation)
                planCache.consume()
                expectedRole = next.expectedRole; expectedName = next.expectedName
                expectedWasPresent = ActionVerifier.matches(role: expectedRole, name: expectedName, in: snapshot) == true
                pendingInteraction = local.nextStep?.interaction
                guidanceRevision = detector.revision
                transitionVerified = false
                LatencyMetrics.shared.record(.localGuidance, since: localStart)
                return Result(analysis: local, display: display)
            }
            planCache.clear()
            let verification = matches.map { $0 ? "Expected element is present and enabled." : "Expected element is absent. Do not claim as_expected." }
                ?? "No conclusive local predicate. Verify using the supplied current state."
            let client = providers.currentClient()
            let started = Date()
            var analysis: ScreenAnalysis?
            var plan: SemanticPlan?
            if snapshot.hasSemanticContent, semanticPlanner != nil || client is OpenAIClient {
                let proposed: SemanticPlan
                if let semanticPlanner {
                    proposed = try await semanticPlanner(goal, snapshot, context, verification, generation)
                } else if let openAI = client as? OpenAIClient {
                    proposed = try await openAI.planUI(goal: goal, state: snapshot, context: context,
                        verification: verification, generation: generation)
                } else { throw PerceptionFailure.unavailable }
                try validate(snapshot: snapshot, revision: revision, generation: generation, observation: observation)
                // A sparse tree (window buttons only, as in Spotify) still counts
                // as semantic content, so "blocked" or "uncertain" from text alone
                // usually means the control was not in the tree, not that it is
                // not on screen. Look at the pixels before giving up.
                if !["needs_vision", "blocked", "uncertain"].contains(proposed.state) {
                    if previous && (proposed.previousOutcome == "unverified" ||
                        (matches == false && proposed.previousOutcome == "as_expected")) {
                        throw PerceptionFailure.transitionTimedOut
                    }
                    analysis = try proposed.analysis(state: snapshot, display: display, goal: goal,
                        model: client.modelIdentifier, duration: Date().timeIntervalSince(started))
                    plan = proposed
                }
            }
            if analysis == nil {
                try await streamStartup?.value
                guard visual.hasFrame, !visual.failed else {
                    if !ScreenRecordingPermission.isAuthorized { throw AIError.screenRecordingPermissionDenied }
                    throw PerceptionFailure.unavailable
                }
                // Take one fresh full-resolution frame only when semantic
                // information is inadequate. The low-resolution stream is local.
                let captureStart = LatencyMetrics.now
                let screen = try await capture.capture(display)
                LatencyMetrics.shared.record(.capture, since: captureStart)
                try validate(snapshot: snapshot, revision: revision, generation: generation, observation: observation)
                // Only real history may be sent as history: the vision prompt reads
                // any context as "the screen AFTER that action". Wrapping the AX
                // dump as a step on a first turn told the model the goal's action
                // had already been taken, so it skipped to verifying it.
                let history = context.map {
                    $0.appending(screenSummary: "Local verification: \(verification)", instruction: nil)
                }
                analysis = try await client.analyzeScreen(goal: goal, screen: screen, context: history)
                try validate(snapshot: snapshot, revision: revision, generation: generation, observation: observation)
            }
            guard let analysis,
                  ActionVerifier.canContinue(hasPreviousAction: previous, outcome: analysis.previousOutcome) else {
                throw PerceptionFailure.transitionTimedOut
            }
            if matches == false && analysis.previousOutcome == .asExpected { throw PerceptionFailure.transitionTimedOut }
            expectedRole = plan?.expectedRole
            expectedName = plan?.expectedName
            expectedWasPresent = ActionVerifier.matches(role: expectedRole, name: expectedName, in: snapshot) == true
            if let plan { planCache.install(plan, goal: goal, state: snapshot, now: now) }
            transitionVerified = false
            pendingInteraction = analysis.nextStep?.interaction
            guidanceRevision = detector.revision
            Log.guidance.info("Hybrid plan accepted: semantic \(plan != nil, privacy: .public), revision \(revision, privacy: .public)")
            return Result(analysis: analysis, display: display)
        }
    }

    private func validate(snapshot: ComputerState, revision: Int, generation: UUID, observation: UUID) throws {
        let start = LatencyMetrics.now
        defer { LatencyMetrics.shared.record(.verification, since: start) }
        try pause.checkAccess(generation: generation)
        guard active, lifetime == observation else { throw CancellationError() }
        refresh()
        guard currentState == snapshot, detector.revision == revision, !detector.busy else {
            throw PerceptionFailure.staleState
        }
    }

    /// A step finished from the keyboard (Tab, Space, Return) produces no click.
    /// The planner's expected element newly appearing is evidence the step was
    /// done however it was done, unlike a bare UI notification. Coalesced so a
    /// burst of notifications costs one bounded AX read.
    private func scheduleEffectCheck() {
        guard effectCheck == nil, expectedRole != nil, expectedName != nil, !expectedWasPresent,
              pendingInteraction != nil, pendingInteraction != .drag, pendingInteraction != .type else { return }
        let observation = lifetime
        effectCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self else { return }
            effectCheck = nil
            guard active, lifetime == observation, pause.allowsScreenData, let display else { return }
            let snapshot = accessibility.read(display: display)
            if ActionVerifier.matches(role: expectedRole, name: expectedName, in: snapshot) == true {
                onObservedAction?()
            }
        }
    }

    func stop() {
        effectCheck?.cancel(); effectCheck = nil
        active = false
        lifetime = UUID()
        streamStartup?.cancel(); streamStartup = nil
        wake?.finish(); wake = nil
        planCache.clear(); currentGoal = ""; stableRevision = nil; transitionVerified = false; expectedWasPresent = false
        accessibility.stop()
        visual.stop()
        if let workspaceToken { NSWorkspace.shared.notificationCenter.removeObserver(workspaceToken) }
        workspaceToken = nil
        currentState = nil
        display = nil
        expectedRole = nil; expectedName = nil; pendingInteraction = nil; guidanceRevision = nil
        dirty = true
        visualDirty = false
        detector = StateChangeDetector(quietInterval: 0.8)
    }
}
