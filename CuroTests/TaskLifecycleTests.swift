import AppKit
import Foundation
import Testing

@testable import Curo

/// These gates deliberately ignore task cancellation. Even a late dependency
/// result must not regain ownership of a retired coordinator cycle.
private final class LifecycleGate<Value: Sendable> {
    private(set) var calls = 0
    private(set) var returned = 0
    private var pending: [Int: CheckedContinuation<Value, any Error>] = [:]

    func next() async throws -> Value {
        let index = calls
        calls += 1
        defer { returned += 1 }
        return try await withCheckedThrowingContinuation { pending[index] = $0 }
    }

    func resolve(_ index: Int, _ result: Result<Value, any Error>) {
        pending.removeValue(forKey: index)?.resume(with: result)
    }

    func releaseAll() {
        let continuations = Array(pending.values)
        pending.removeAll()
        for continuation in continuations { continuation.resume(throwing: CancellationError()) }
    }
}

private final class LifecycleClicks: TaskClickObserving {
    private(set) var isObserving = false
    private(set) var observedCount = 0
    private(set) var callback: ((CGPoint) -> Void)?
    private(set) var trigger: ClickObserver.Trigger?

    func start(trigger: ClickObserver.Trigger, onClick: @escaping (CGPoint) -> Void) {
        self.trigger = trigger
        callback = onClick
        isObserving = true
    }

    func stop() {
        isObserving = false
        callback = nil
    }

    func click() {
        observedCount += 1
        callback?(.zero)
    }
}

private final class LifecycleFixture {
    let responses = LifecycleGate<ScreenAnalysis>()
    let captures = LifecycleGate<CapturedScreen>()
    let delays = LifecycleGate<Void>()
    let clicks = LifecycleClicks()
    let pause = PauseController()
    let command = AppState()
    let guidance = GuidanceSession()
    let screen: CapturedScreen
    var holdCapture = false
    private(set) var captureCount = 0
    private(set) var requests: [(goal: String, context: ConversationContext?)] = []
    private(set) var states: [TaskCoordinator.State] = []
    private(set) var completions = 0
    private(set) var clears = 0
    private(set) var sleepDurations: [Duration] = []

    lazy var coordinator = TaskCoordinator(
        captureScreen: { [self] in
            captureCount += 1
            if holdCapture { return try await captures.next() }
            return screen
        },
        analyzeScreen: { [self] goal, _, context in
            requests.append((goal, context))
            return try await responses.next()
        },
        displayManager: DisplayManager(),
        clickObserver: clicks,
        pause: pause,
        sleep: { [self] duration in
            sleepDurations.append(duration)
            try await delays.next()
        })

    init() throws {
        let context = try #require(CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        screen = CapturedScreen(
            image: try #require(context.makeImage()),
            display: DisplayInfo(id: 1, name: "Test", bounds: CGRect(x: 0, y: 0, width: 100, height: 100), scaleFactor: 1),
            capturedAt: Date())
        coordinator.onStateChange = { [weak self] state in
            self?.states.append(state)
            switch state {
            case .settling, .analysing(isFirst: false): self?.guidance.beginAnalysing()
            case .failed(let error):
                guard let self else { return }
                AppDelegate.presentTaskFailure(error, state: command, canResume: coordinator.canResume)
            default: break
            }
        }
        coordinator.onGuidance = { [weak self] presentation in
            self?.command.closeChat()
            self?.guidance.present(presentation)
        }
        coordinator.onGuidanceCleared = { [weak self] in
            self?.clears += 1
            self?.guidance.dismiss()
        }
        coordinator.onCompleted = { [weak self] in
            guard let self else { return false }
            completions += 1
            return AppDelegate.completeTask(state: command, guidanceSession: guidance)
        }
        command.onSubmitGoal = { [weak self] goal in self?.coordinator.start(goal: goal) }
    }

    func stop() {
        coordinator.cancel()
        responses.releaseAll()
        captures.releaseAll()
        delays.releaseAll()
    }

    func answer(_ index: Int, _ analysis: ScreenAnalysis) async throws {
        let returned = responses.returned
        responses.resolve(index, .success(analysis))
        try await eventually { self.responses.returned > returned }
    }

    func releaseDelay(_ index: Int) async throws {
        let returned = delays.returned
        delays.resolve(index, .success(()))
        try await eventually { self.delays.returned > returned }
    }

    func guide() async throws {
        coordinator.start(goal: "Original goal")
        try await eventually { self.responses.calls == 1 }
        try await answer(0, result(.needsAction))
        #expect(coordinator.state == .guiding)
    }
}

private func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while !condition(), ContinuousClock.now < deadline { await Task.yield() }
    try #require(condition(), "Lifecycle event did not arrive")
}

private func result(_ state: ScreenAnalysis.TaskState, instruction: String = "Click target") -> ScreenAnalysis {
    ScreenAnalysis(
        taskState: state, screenSummary: "Screen", goalInterpretation: "Goal",
        nextStep: state == .needsAction ? .init(
            instruction: instruction,
            target: ScreenTarget(label: "Target", semanticDescription: "Test target",
                                 normalizedBounds: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)),
            expectedEffect: "The target opens") : nil,
        confidence: 0.9, message: state == .completed ? "Done" : nil,
        modelIdentifier: "test", duration: 0)
}

@Suite("Task lifecycle")
struct TaskLifecycleTests {
    @Test("Pause while capture is pending prevents sending even after resume")
    func pauseDuringCapture() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.holdCapture = true
        f.coordinator.start(goal: "G")
        try await eventually { f.captures.calls == 1 }
        f.pause.pause()
        f.pause.resume()
        f.captures.resolve(0, .success(f.screen))
        try await eventually { f.captures.returned == 1 }
        #expect(f.responses.calls == 0)
        #expect(f.coordinator.state == .idle)
        #expect(f.coordinator.revalidate(reason: "resume"))
        try await eventually { f.captures.calls == 2 }
        #expect(f.responses.calls == 0, "Restoration must wait for a fresh capture")
    }

    @Test("First-turn completion closes thinking, releases the session and fires once")
    func firstTurnCompletion() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.command.openChat()
        f.command.draft = "Already done"
        f.command.submit()
        #expect(f.command.isThinking)
        try await eventually { f.responses.calls == 1 }
        try await f.answer(0, result(.completed))
        #expect(f.coordinator.state == .completed("Done"))
        #expect(f.coordinator.session == nil)
        #expect(!f.coordinator.canResume)
        #expect(!f.coordinator.retry())
        #expect(!f.coordinator.revalidate(reason: "wake"))
        #expect(f.command.mode == .idle)
        #expect(!f.command.isThinking)
        #expect(f.completions == 1)
        #expect(f.delays.calls == 0)
        #expect(f.states.filter { $0 == .completed("Done") }.count == 1)
    }

    @Test("Normal completion preserves the Done dwell and then releases context")
    func normalCompletion() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        try await f.guide()
        f.clicks.click()
        #expect(f.coordinator.state == .settling)
        #expect(!f.clicks.isObserving)
        try await eventually { f.delays.calls == 1 }
        #expect(f.captureCount == 1)
        try await f.releaseDelay(0)
        try await eventually { f.responses.calls == 2 }
        #expect(f.requests[1].goal == "Original goal")
        #expect(f.requests[1].context?.promptSummary?.contains("The target opens") == true)
        try await f.answer(1, result(.completed))
        try await eventually { f.delays.calls == 2 }
        #expect(f.coordinator.state == .completed("Done"))
        #expect(f.guidance.state.presentation != nil)
        #expect(!f.coordinator.canResume)
        #expect(!f.coordinator.retry())
        #expect(!f.coordinator.revalidate(reason: "wake during dwell"))
        #expect(f.completions == 1)
        #expect(f.sleepDurations == [f.coordinator.settleDelay, CuroTheme.Motion.completionDwell])
        try await f.releaseDelay(1)
        #expect(f.coordinator.session == nil)
        #expect(f.coordinator.lastClick == nil)
        #expect(f.guidance.state == .idle)
        #expect(f.responses.calls == 2)
    }

    @Test("Cancellation is idempotent and rejects a delayed success or failure", arguments: [false, true])
    func cancellation(lateFailure: Bool) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "Cancel me")
        try await eventually { f.responses.calls == 1 }
        f.coordinator.cancel()
        let states = f.states
        let clears = f.clears
        f.coordinator.cancel()
        #expect(f.states == states)
        #expect(f.clears == clears)
        if lateFailure {
            f.responses.resolve(0, .failure(AIError.networkUnavailable))
            try await eventually { f.responses.returned == 1 }
        } else {
            try await f.answer(0, result(.completed))
        }
        #expect(f.states == states)
        #expect(f.coordinator.state == .idle)
        #expect(f.coordinator.session == nil)
        #expect(f.completions == 0)
        #expect(!f.coordinator.revalidate(reason: "wake"))
    }

    @Test("Cancelled capture cannot proceed to the provider")
    func cancelledCapture() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.holdCapture = true
        f.coordinator.start(goal: "Cancel capture")
        try await eventually { f.captures.calls == 1 }
        f.coordinator.cancel()
        f.captures.resolve(0, .success(f.screen))
        try await eventually { f.captures.returned == 1 }
        #expect(f.responses.calls == 0)
        #expect(f.coordinator.state == .idle)
    }

    @Test("Cancellation or suspension during settling cannot restart analysis", arguments: [false, true])
    func stoppedWhileSettling(suspend: Bool) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        try await f.guide()
        f.clicks.click()
        try await eventually { f.delays.calls == 1 }
        if suspend { f.coordinator.suspend(reason: "lock") }
        else { f.coordinator.cancel() }
        let states = f.states
        try await f.releaseDelay(0)
        #expect(f.states == states)
        #expect(f.coordinator.state == .idle)
        #expect(f.captureCount == 1)
        #expect(f.responses.calls == 1)
        #expect(f.coordinator.canResume == suspend)
    }

    @Test("Latest revalidation wins even when earlier responses arrive last", arguments: [false, true])
    func overlappingRevalidation(olderFails: Bool) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "Original goal")
        let id = f.coordinator.session?.id
        try await eventually { f.responses.calls == 1 }
        #expect(f.coordinator.revalidate(reason: "wake"))
        try await eventually { f.responses.calls == 2 }
        #expect(f.coordinator.revalidate(reason: "display changed"))
        try await eventually { f.responses.calls == 3 }
        try await f.answer(2, result(.needsAction, instruction: "Newest instruction"))
        if olderFails {
            f.responses.resolve(1, .failure(AIError.networkUnavailable))
            try await eventually { f.responses.returned == 2 }
        } else {
            try await f.answer(1, result(.completed))
        }
        try await f.answer(0, result(.needsAction, instruction: "Stale instruction"))
        #expect(f.coordinator.state == .guiding)
        #expect(f.coordinator.session?.id == id)
        #expect(f.coordinator.session?.steps.map(\.instruction) == ["Newest instruction"])
        #expect(f.completions == 0)
        #expect(f.clicks.isObserving)
    }

    @Test("Restoring a suspended session preserves history and ignores its retired response")
    func sessionRestoration() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        try await f.guide()
        let id = f.coordinator.session?.id
        let staleClick = f.clicks.callback
        f.coordinator.revalidate(reason: "first change")
        try await eventually { f.responses.calls == 2 }
        f.coordinator.suspend(reason: "lock")
        #expect(f.coordinator.session?.stepNumber == 1)
        #expect(!f.clicks.isObserving)
        #expect(f.coordinator.revalidate(reason: "unlock"))
        #expect(f.coordinator.retry()) // Already resuming: no duplicate analysis.
        #expect(f.coordinator.retry())
        try await eventually { f.responses.calls == 3 }
        try await f.answer(2, result(.needsAction, instruction: "Restored step"))
        staleClick?(.zero)
        #expect(f.coordinator.state == .guiding)
        try await f.answer(1, result(.completed))
        #expect(f.coordinator.session?.id == id)
        #expect(f.coordinator.session?.goal == "Original goal")
        #expect(f.coordinator.session?.steps.map(\.instruction) == ["Click target", "Restored step"])
        #expect(f.responses.calls == 3)
        #expect(f.completions == 0)
    }

    @Test("Blocked and failed tasks retain their session and retry once", arguments: [false, true])
    func retryAfterTerminalFailure(blocked: Bool) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "Keep this goal")
        let id = f.coordinator.session?.id
        try await eventually { f.responses.calls == 1 }
        if blocked { try await f.answer(0, result(.blocked)) }
        else {
            f.responses.resolve(0, .failure(AIError.networkUnavailable))
            try await eventually { f.responses.returned == 1 }
        }
        #expect(!f.coordinator.state.isActive)
        #expect(f.coordinator.canResume)
        #expect(f.coordinator.retry())
        #expect(f.coordinator.retry())
        #expect(f.coordinator.session?.id == id)
        try await eventually { f.responses.calls == 2 }
        try await f.answer(1, result(.completed))
        #expect(f.requests.map(\.goal) == ["Keep this goal", "Keep this goal"])
        #expect(id != nil)
        #expect(f.coordinator.session == nil)
        #expect(f.completions == 1)
    }

    @Test("An older task cannot complete a replacement task")
    func replacedTask() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "Old goal")
        try await eventually { f.responses.calls == 1 }
        let oldID = f.coordinator.session?.id
        f.coordinator.start(goal: "New goal")
        try await eventually { f.responses.calls == 2 }
        try await f.answer(0, result(.completed))
        #expect(f.coordinator.state == .analysing(isFirst: true))
        #expect(f.coordinator.session?.id != oldID)
        #expect(f.coordinator.session?.goal == "New goal")
        #expect(f.completions == 0)
        try await f.answer(1, result(.completed))
        #expect(f.completions == 1)
    }

    @Test("A retired completion dwell cannot clear newer guidance", arguments: [false, true])
    func retiredFinalization(cancelOnly: Bool) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        try await f.guide()
        f.coordinator.revalidate(reason: "finished")
        try await eventually { f.responses.calls == 2 }
        try await f.answer(1, result(.completed))
        try await eventually { f.delays.calls == 1 }
        f.coordinator.cancel()
        if !cancelOnly {
            f.coordinator.start(goal: "Next task")
            try await eventually { f.responses.calls == 3 }
            try await f.answer(2, result(.needsAction, instruction: "New guidance"))
        }
        let states = f.states
        let clears = f.clears
        try await f.releaseDelay(0)
        #expect(f.states == states)
        #expect(f.clears == clears)
        #expect(f.coordinator.state == (cancelOnly ? .idle : .guiding))
        #expect(f.coordinator.session?.goal == (cancelOnly ? nil : "Next task"))
    }

    @Test("Both cancellation error forms suspend without a failed transition", arguments: [false, true])
    func cancellationErrors(providerError: Bool) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "Preserve goal")
        try await eventually { f.responses.calls == 1 }
        f.responses.resolve(0, .failure(providerError ? AIError.cancelled : CancellationError()))
        try await eventually { f.responses.returned == 1 }
        #expect(f.coordinator.state == .idle)
        #expect(f.coordinator.canResume)
        #expect(f.completions == 0)
    }

    @Test("Revalidation retires an in-flight capture before another provider call")
    func revalidationDuringCapture() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.holdCapture = true
        f.coordinator.start(goal: "Original goal")
        try await eventually { f.captures.calls == 1 }
        f.coordinator.revalidate(reason: "new screen")
        try await eventually { f.captures.calls == 2 }
        f.captures.resolve(0, .success(f.screen))
        try await eventually { f.captures.returned == 1 }
        #expect(f.responses.calls == 0)
        #expect(f.coordinator.state == .analysing(isFirst: false))
        f.captures.resolve(1, .success(f.screen))
        try await eventually { f.responses.calls == 1 }
        try await f.answer(0, result(.completed))
        #expect(f.completions == 1)
    }

    @Test("Revalidation retires the settling delay without a duplicate capture")
    func revalidationDuringSettling() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        try await f.guide()
        f.clicks.click()
        try await eventually { f.delays.calls == 1 }
        f.coordinator.revalidate(reason: "display changed")
        try await eventually { f.responses.calls == 2 }
        try await f.releaseDelay(0)
        #expect(f.responses.calls == 2)
        #expect(f.captureCount == 2)
        #expect(f.coordinator.state == .analysing(isFirst: false))
        try await f.answer(1, result(.needsAction))
        #expect(f.coordinator.state == .guiding)
    }

    @Test("Cancellation from a guidance callback cannot restart observation")
    func cancellationDuringPresentation() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.onGuidance = { [weak f] _ in f?.coordinator.cancel() }
        f.coordinator.start(goal: "Stop when guidance arrives")
        try await eventually { f.responses.calls == 1 }
        try await f.answer(0, result(.needsAction))
        #expect(f.coordinator.state == .idle)
        #expect(f.coordinator.session == nil)
        #expect(!f.clicks.isObserving)
        #expect(!f.states.contains(.guiding))
    }
}

/// Older synchronous lifecycle tests only inspect state immediately after
/// start/suspend/retry. Their scheduled work must never photograph the desktop
/// or use a developer's credentials after the assertion has returned.
func makeInertLifecycleCoordinator(pause: PauseController = PauseController()) -> TaskCoordinator {
    TaskCoordinator(
        captureScreen: { throw CancellationError() },
        analyzeScreen: { _, _, _ in
            Issue.record("An inert lifecycle test reached analysis")
            throw CancellationError()
        },
        displayManager: DisplayManager(),
        clickObserver: LifecycleClicks(),
        pause: pause)
}

@Suite("Typed failure recovery")
struct TypedFailureRecoveryTests {
    @Test("Typed AI failures reach the UI with their existing recovery action", arguments: [
        AIError.missingAPIKey(provider: "OpenAI"), .authenticationFailed,
        .modelUnavailable(model: "test"), .networkUnavailable,
        .rateLimited(retryAfter: nil), .requestFailed(status: 503, diagnostic: "test"),
        .invalidResponse(diagnostic: "test"), .schemaParsingFailed(diagnostic: "test"),
    ])
    func aiFailure(error: AIError) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "Keep my task")
        try await eventually { f.responses.calls == 1 }
        f.responses.resolve(0, .failure(error))
        try await eventually { f.command.notice != nil }
        #expect(f.coordinator.state == .failed(error))
        let credential: Bool
        switch error {
        case .missingAPIKey, .authenticationFailed, .modelUnavailable: credential = true
        default: credential = false
        }
        #expect(f.command.notice?.action == (credential ? .openSettings : .retry))
        #expect(f.command.notice?.resumesTask == !credential)
        #expect(f.coordinator.session?.goal == "Keep my task")
        #expect(f.command.mode == .chatOpen)
    }

    @Test("Capture failures keep permission denial separate from runtime failures", arguments: [
        ScreenCaptureError.permissionDenied, .captureFailed(underlying: "runtime failure"),
        .displayUnavailable(1), .noDisplaysFound,
    ])
    func captureFailure(error: ScreenCaptureError) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.holdCapture = true
        f.coordinator.start(goal: "Keep my task")
        try await eventually { f.captures.calls == 1 }
        f.captures.resolve(0, .failure(error))
        try await eventually { f.command.notice != nil }
        #expect(f.command.notice?.action == (error == .permissionDenied ? .openScreenRecordingSettings : .retry))
        #expect(f.coordinator.state == .failed(AIError.from(error)))
        #expect(f.requests.isEmpty)
        #expect(f.coordinator.canResume)
    }

    @Test("Unknown failures use the safe generic fallback without exposing raw text")
    func unknownFailure() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "G")
        try await eventually { f.responses.calls == 1 }
        f.responses.resolve(0, .failure(NSError(domain: "private diagnostic", code: 1)))
        try await eventually { f.command.notice != nil }
        #expect(f.coordinator.state == .failed(.unknownFailure))
        #expect(f.command.notice?.action == .retry)
        #expect(f.command.notice?.message.contains("private diagnostic") == false)
    }

    @Test("Cancellation and pause produce no recovery notice", arguments: [0, 1, 2, 3])
    func cancellation(kind: Int) async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.holdCapture = true
        f.coordinator.start(goal: "G")
        try await eventually { f.captures.calls == 1 }
        let errors: [any Error] = [CancellationError(), AIError.cancelled, URLError(.cancelled), ScreenCaptureError.paused]
        f.captures.resolve(0, .failure(errors[kind]))
        try await eventually { f.coordinator.state == .idle }
        #expect(f.command.notice == nil)
        AppDelegate.presentTaskFailure(.cancelled, state: f.command, canResume: true)
        #expect(f.command.notice == nil)
    }

    @Test("A delayed credential failure cannot revive a cancelled task")
    func lateFailure() async throws {
        let f = try LifecycleFixture()
        defer { f.stop() }
        f.coordinator.start(goal: "G")
        try await eventually { f.responses.calls == 1 }
        f.coordinator.cancel()
        f.responses.resolve(0, .failure(AIError.authenticationFailed))
        try await eventually { f.responses.returned == 1 }
        #expect(f.coordinator.state == .idle)
        #expect(f.command.notice == nil)
    }
}
