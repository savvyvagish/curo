import AppKit
import Testing
@testable import Curo

private let hybridDisplay = DisplayInfo(id: 1, name: "Fixture",
    bounds: CGRect(x: -100, y: 0, width: 100, height: 100), scaleFactor: 2)

private func ui(enabled: Bool = true, truncated: Bool = false, name: String = "Sign in") -> ComputerState {
    ComputerState(application: "Fixture", processID: 123, windowTitle: "Portal", url: "https://example.test/",
        elements: [.init(id: "0.1", parentID: "0", role: "AXButton", name: name,
            frame: CGRect(x: -90, y: 10, width: 30, height: 20), enabled: enabled,
            focused: false, selected: false, actions: ["AXPress"])],
        accessibilityAvailable: true, truncated: truncated, busy: false)
}

@Suite("Hybrid perception")
struct HybridPerceptionTests {
    @Test("Delayed browser navigation cannot use unchanged pre-navigation state")
    func delayedNavigation() {
        var detector = StateChangeDetector(quietInterval: 0.8)
        detector.changed(at: 0)
        let baseline = detector.revision
        #expect(!detector.isReady(at: 3, after: baseline))
        detector.busy = true
        detector.changed(at: 3)
        #expect(!detector.isReady(at: 5, after: baseline))
        detector.busy = false
        detector.changed(at: 5)
        #expect(!detector.isReady(at: 5.5, after: baseline))
        #expect(detector.isReady(at: 6, after: baseline))
    }

    @Test("Animation restarts quiet time after each meaningful change")
    func animation() {
        var detector = StateChangeDetector(quietInterval: 0.8)
        for time in [0.0, 0.4, 0.9, 1.4, 2.0] {
            detector.changed(at: time)
            #expect(!detector.isReady(at: time + 0.3, after: 0))
        }
        #expect(detector.isReady(at: 3, after: 0))
    }

    @Test("Semantic target uses exact ID and correct multi-display geometry")
    func resolution() throws {
        let target = try #require(SemanticActionResolver.target(id: "0.1", in: ui(), display: hybridDisplay))
        #expect(abs(target.normalizedBounds.minX - 0.1) < 1e-9)
        #expect(abs(target.normalizedBounds.minY - 0.1) < 1e-9)
        #expect(abs(target.normalizedBounds.width - 0.3) < 1e-9)
        #expect(abs(target.normalizedBounds.height - 0.2) < 1e-9)
        #expect(SemanticActionResolver.target(id: "invented", in: ui(), display: hybridDisplay) == nil)
        #expect(SemanticActionResolver.target(id: "0.1", in: ui(enabled: false), display: hybridDisplay) == nil)
    }

    @Test("Absent expected element and partial tree are not success")
    func verification() {
        #expect(ActionVerifier.matches(role: "AXButton", name: "Dashboard", in: ui()) == false)
        #expect(ActionVerifier.matches(role: "AXButton", name: "Dashboard", in: ui(truncated: true)) == nil)
        #expect(ActionVerifier.matches(role: "AXButton", name: "Sign in", in: ui()) == true)
        #expect(!ActionVerifier.canContinue(hasPreviousAction: true, outcome: nil))
        #expect(ActionVerifier.canContinue(hasPreviousAction: true, outcome: .unexpected))
        #expect(ActionVerifier.canContinue(hasPreviousAction: false, outcome: nil))
    }

    @Test("Local change detection ignores noise but notices meaningful changes")
    func pixels() {
        #expect(!VisualChangeDetector.changed([100, 100, 100], [101, 100, 100]))
        #expect(VisualChangeDetector.changed([100, 100, 100], [180, 100, 100]))
    }

    @Test("Semantic schema is strict, nullable, and has no coordinate action fields")
    func schema() throws {
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(SemanticPlan.schema)) as? [String: Any])
        let properties = try #require(object["properties"] as? [String: Any])
        #expect(Set(properties.keys) == Set(try #require(object["required"] as? [String])))
        #expect(object["additionalProperties"] as? Bool == false)
        #expect(properties["x"] == nil && properties["y"] == nil)
        let interaction = try #require(properties["interaction"] as? [String: Any])
        #expect((interaction["enum"] as? [Any])?.last is NSNull)
    }

    @Test("Application switches and new windows invalidate the computer state")
    func identityChanges() {
        let original = ui()
        let window = ComputerState(application: original.application, processID: original.processID,
            windowTitle: "New window", url: nil, elements: original.elements,
            accessibilityAvailable: true, truncated: false, busy: false)
        let application = ComputerState(application: "Other app", processID: 456,
            windowTitle: original.windowTitle, url: nil, elements: original.elements,
            accessibilityAvailable: true, truncated: false, busy: false)
        #expect(original != window)
        #expect(original != application)
    }
}

private final class HybridClicks: TaskClickObserving {
    var isObserving = false
    var observedCount = 0
    var callback: ((CGPoint) -> Void)?
    var trigger: ClickObserver.Trigger?
    func start(trigger: ClickObserver.Trigger, onClick: @escaping (CGPoint) -> Void) {
        self.trigger = trigger; callback = onClick; isObserving = true
    }
    func stop() { callback = nil; isObserving = false }
}

private final class HybridFixture: TaskPerceiving {
    var canObserveTyping = true
    var onObservedAction: (() -> Void)?
    var plans = 0
    var waits = 0
    var stops = 0
    var interaction: Interaction = .click
    var waiting: CheckedContinuation<Void, any Error>?
    var pending: CheckedContinuation<PerceptionEngine.Result, any Error>?
    var holdPlan = false
    let clicks = HybridClicks()
    let pause = PauseController()
    lazy var coordinator = TaskCoordinator(
        captureScreen: { Issue.record("Semantic path unexpectedly captured"); throw CancellationError() },
        analyzeScreen: { _, _, _ in Issue.record("Legacy vision path unexpectedly ran"); throw CancellationError() },
        displayManager: DisplayManager(), clickObserver: clicks, pause: pause, perception: self)

    func result() -> PerceptionEngine.Result {
        .init(analysis: .init(taskState: .needsAction, screenSummary: "Fixture", goalInterpretation: "Goal",
            nextStep: .init(instruction: "Use the field", interaction: interaction,
                target: .init(label: "Field", semanticDescription: "Field",
                    normalizedBounds: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)), expectedEffect: "Dashboard appears"),
            confidence: 1, message: nil, modelIdentifier: "fixture", duration: 0,
            previousOutcome: plans > 1 ? .asExpected : nil), display: hybridDisplay)
    }
    func analyze(goal: String, context: ConversationContext?) async throws -> PerceptionEngine.Result {
        plans += 1
        if holdPlan { return try await withCheckedThrowingContinuation { pending = $0 } }
        return result()
    }
    func waitForTransition() async throws {
        waits += 1
        try await withCheckedThrowingContinuation { waiting = $0 }
    }
    func stop() { stops += 1 }
    func cleanup() {
        coordinator.cancel()
        waiting?.resume(throwing: CancellationError()); waiting = nil
        pending?.resume(throwing: CancellationError()); pending = nil
    }
    func ready() { waiting?.resume(); waiting = nil }
}

private func hybridEventually(_ test: () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while !test(), ContinuousClock.now < end { await Task.yield() }
    try #require(test())
}

@Suite("Hybrid coordinator behavior")
struct HybridCoordinatorTests {
    @Test("Multiple steps wait for the transition boundary before requesting another plan")
    func sequentialActions() async throws {
        let f = HybridFixture(); defer { f.cleanup() }
        f.coordinator.start(goal: "Goal")
        try await hybridEventually { f.coordinator.state == .guiding }
        for step in 1...3 {
            f.clicks.callback?(.zero)
            try await hybridEventually { f.waiting != nil }
            #expect(f.coordinator.state == .settling)
            #expect(f.plans == step)
            f.ready()
            try await hybridEventually { f.coordinator.state == .guiding }
            #expect(f.plans == step + 1)
        }
    }

    @Test("Focusing a field does not advance typing; observed edits do")
    func typing() async throws {
        let f = HybridFixture(); f.interaction = .type; defer { f.cleanup() }
        f.coordinator.start(goal: "Enter a name")
        try await hybridEventually { f.coordinator.state == .guiding }
        f.clicks.callback?(.zero)
        #expect(f.coordinator.state == .guiding)
        #expect(f.waits == 0)
        f.onObservedAction?()
        try await hybridEventually { f.waiting != nil }
        #expect(f.plans == 1)
        f.ready()
        try await hybridEventually { f.plans == 2 }
    }

    @Test("Cancellation during settling ignores a delayed observation")
    func cancellation() async throws {
        let f = HybridFixture(); defer { f.cleanup() }
        f.coordinator.start(goal: "Goal")
        try await hybridEventually { f.coordinator.state == .guiding }
        f.clicks.callback?(.zero)
        try await hybridEventually { f.waiting != nil }
        f.coordinator.cancel(); f.coordinator.cancel()
        f.ready()
        for _ in 0..<20 { await Task.yield() }
        #expect(f.coordinator.state == .idle && f.coordinator.session == nil)
        #expect(f.plans == 1)
        #expect(f.stops == 1)
    }

    @Test("Failed transition blocks without spending a request")
    func noResult() async throws {
        let f = HybridFixture(); defer { f.cleanup() }
        f.coordinator.start(goal: "Goal")
        try await hybridEventually { f.coordinator.state == .guiding }
        f.onObservedAction?()
        try await hybridEventually { f.waiting != nil }
        f.waiting?.resume(throwing: PerceptionFailure.transitionTimedOut); f.waiting = nil
        try await hybridEventually { !f.coordinator.state.isActive }
        #expect(f.coordinator.canResume)
        #expect(f.plans == 1)
        #expect(f.stops == 1)
    }

    @Test("Pause or lock tears down perception and rejects delayed model results", arguments: [true, false])
    func unavailable(paused: Bool) async throws {
        let f = HybridFixture(); f.holdPlan = true; defer { f.cleanup() }
        f.coordinator.start(goal: "Goal")
        try await hybridEventually { f.pending != nil }
        if paused { f.pause.pause() } else { f.pause.setScreenAvailable(false) }
        f.coordinator.suspend(reason: "unavailable")
        f.pending?.resume(returning: f.result()); f.pending = nil
        for _ in 0..<20 { await Task.yield() }
        #expect(f.coordinator.state == .idle)
        #expect(!f.clicks.isObserving)
        #expect(f.stops == 1)
        #expect(!f.coordinator.retry())
    }

    @Test("Permission failure during settling reaches typed recovery")
    func settlingPermissionFailure() async throws {
        let f = HybridFixture(); defer { f.cleanup() }
        f.coordinator.start(goal: "Goal")
        try await hybridEventually { f.coordinator.state == .guiding }
        f.onObservedAction?()
        try await hybridEventually { f.waiting != nil }
        f.waiting?.resume(throwing: AIError.screenRecordingPermissionDenied); f.waiting = nil
        try await hybridEventually { !f.coordinator.state.isActive }
        #expect(f.coordinator.state == .failed(.screenRecordingPermissionDenied))
        #expect(f.plans == 1 && f.stops == 1)
    }
}

private final class FixtureAccessibility: AccessibilityReading {
    var onChange: ((String) -> Void)?
    var snapshot = ui()
    var reads = 0
    func read(display: DisplayInfo) -> ComputerState { reads += 1; return snapshot }
    func stop() {}
}

private final class FixtureStream: LocalScreenObserving {
    var hasFrame = false
    var failed = false
    var onChange: (() -> Void)?
    var starts = 0
    var stops = 0
    func start(display: DisplayInfo, pause: PauseController) async throws {
        try pause.checkAccess(); starts += 1; hasFrame = true
    }
    func stop() { stops += 1; hasFrame = false }
}

@Suite("Perception engine boundaries", .serialized)
struct PerceptionEngineBoundaryTests {
    @Test("A retired lifetime cannot publish into a new analysis even on identical UI")
    func retiredLifetime() async throws {
        let displays = DisplayManager(), pause = PauseController()
        let ax = FixtureAccessibility(), stream = FixtureStream()
        var pending: CheckedContinuation<SemanticPlan, Never>?
        var calls = 0
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: stream, semanticPlanner: { _, _, _, _, _ in
                calls += 1
                if calls == 1 { return await withCheckedContinuation { pending = $0 } }
                return try self.plan()
            })
        defer { engine.stop() }
        let old = Task { try await engine.analyze(goal: "Fixture", context: nil) }
        try await hybridEventually { pending != nil }
        engine.stop()
        _ = try await engine.analyze(goal: "Fixture", context: nil)
        pending?.resume(returning: try plan()); pending = nil
        do { _ = try await old.value; Issue.record("Retired plan was accepted") }
        catch is CancellationError {}
        #expect(calls == 2 && engine.currentState != nil)
    }
    private func plan() throws -> SemanticPlan {
        try JSONDecoder().decode(SemanticPlan.self, from: Data(#"{"state":"completed","summary":"Fixture complete","instruction":null,"interaction":null,"targetID":null,"endTargetID":null,"expectedEffect":null,"expectedRole":null,"expectedName":null,"previousOutcome":null,"confidence":1}"#.utf8))
    }

    @Test("Text edit notifications establish a transition without retaining entered text")
    func textEditTransition() async throws {
        let displays = DisplayManager(), pause = PauseController()
        let ax = FixtureAccessibility(), stream = FixtureStream()
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: stream, semanticPlanner: { _, _, _, _, _ in try self.plan() })
        defer { engine.stop() }
        _ = try await engine.analyze(goal: "Fixture", context: nil)
        let before = engine.currentState
        ax.onChange?("AXValueChanged")
        try await engine.waitForTransition()
        #expect(engine.currentState == before)
    }

    @Test("UI notifications the user did not cause never count as an action")
    func passiveNotificationsAreNotActions() async throws {
        let displays = DisplayManager(), pause = PauseController()
        let ax = FixtureAccessibility(), stream = FixtureStream()
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: stream, semanticPlanner: { _, _, _, _, _ in try self.plan() })
        defer { engine.stop() }
        _ = try await engine.analyze(goal: "Fixture", context: nil)
        var actions = 0
        engine.onObservedAction = { actions += 1 }
        for name in ["AXLayoutChanged", "AXTitleChanged", "AXFocusedUIElementChanged", "AXValueChanged.unfocused"] {
            ax.onChange?(name)
        }
        #expect(actions == 0)
    }

    @Test("Idle and paused engine never starts observation; stopping clears state")
    func idleAndPause() async throws {
        let displays = DisplayManager(), pause = PauseController(isPaused: true)
        let ax = FixtureAccessibility(), stream = FixtureStream()
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: stream, semanticPlanner: { _, _, _, _, _ in try self.plan() })
        #expect(stream.starts == 0 && ax.reads == 0 && engine.currentState == nil)
        do { _ = try await engine.analyze(goal: "Fixture", context: nil); Issue.record("Paused analysis ran") }
        catch is CancellationError {}
        #expect(stream.starts == 0 && ax.reads == 0)
        engine.stop(); engine.stop()
        #expect(engine.currentState == nil && !stream.hasFrame)
    }

    @Test("A state change during reasoning retires the response and replans on a fresh snapshot")
    func staleResponse() async throws {
        let displays = DisplayManager(), pause = PauseController()
        let ax = FixtureAccessibility(), stream = FixtureStream()
        var requests: [String] = []
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: stream, semanticPlanner: { _, snapshot, _, _, _ in
                requests.append(snapshot.elements.first?.name ?? "")
                if requests.count == 1 {
                    ax.snapshot = ui(name: "Dashboard")
                    ax.onChange?("AXLayoutChanged")
                }
                return try self.plan()
            })
        defer { engine.stop() }
        let result = try await engine.analyze(goal: "Fixture", context: nil)
        #expect(result.analysis.taskState == .completed)
        #expect(requests == ["Sign in", "Dashboard"])
        #expect(stream.starts == 1)
        engine.stop()
        #expect(engine.currentState == nil && !stream.hasFrame)
    }

    @Test("Cancellation of a real engine request cannot publish its late plan")
    func cancelRequest() async throws {
        let displays = DisplayManager(), pause = PauseController()
        let ax = FixtureAccessibility(), stream = FixtureStream()
        var pending: CheckedContinuation<SemanticPlan, Never>?
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: stream, semanticPlanner: { _, _, _, _, _ in
                await withCheckedContinuation { pending = $0 }
            })
        let task = Task { try await engine.analyze(goal: "Fixture", context: nil) }
        try await hybridEventually { pending != nil }
        task.cancel(); engine.stop()
        pending?.resume(returning: try plan()); pending = nil
        do { _ = try await task.value; Issue.record("Late plan was accepted") }
        catch is CancellationError {}
        #expect(engine.currentState == nil && !stream.hasFrame)
    }
}
