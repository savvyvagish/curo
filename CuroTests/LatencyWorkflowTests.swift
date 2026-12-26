import AppKit
import Testing
@testable import Curo

private final class LatencyAX: AccessibilityReading {
    var onChange: ((String) -> Void)?
    var phase = 0
    var reads = 0
    var revealNext = false
    func read(display: DisplayInfo) -> ComputerState {
        reads += 1
        var elements: [ComputerState.Element] = [.init(id: "target", parentID: nil, role: "AXButton", name: "Stage \(phase)",
                frame: CGRect(x: display.bounds.minX + 20, y: display.bounds.minY + 20, width: 100, height: 40),
                enabled: true, focused: false, selected: false, actions: ["AXPress"])]
        if revealNext {
            elements.append(.init(id: "future", parentID: nil, role: "AXButton", name: "Stage \(phase + 1)",
                frame: CGRect(x: display.bounds.minX + 20, y: display.bounds.minY + 80, width: 100, height: 40),
                enabled: true, focused: false, selected: false, actions: ["AXPress"]))
        }
        return ComputerState(application: "Synthetic Portal", processID: 777, windowTitle: "Portal", url: "https://example.test/",
            elements: elements,
            accessibilityAvailable: true, truncated: false, busy: false)
    }
    func stop() {}
}

private final class LatencyStream: LocalScreenObserving {
    var hasFrame = true
    var failed = false
    var onChange: (() -> Void)?
    func start(display: DisplayInfo, pause: PauseController) async throws { try pause.checkAccess() }
    func stop() {}
}

@Suite("Latency workflow", .serialized)
struct LatencyWorkflowTests {
    @Test("Profile synthetic full-resolution PNG and semantic serialization work")
    func payloadProfile() throws {
        let display = DisplayInfo(id: 1, name: "Fixture", bounds: CGRect(x: 0, y: 0, width: 1280, height: 800), scaleFactor: 2)
        let context = try #require(CGContext(data: nil, width: 2560, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for i in 0..<100 {
            context.setFillColor(CGColor(red: CGFloat(i % 7) / 7, green: 0.4, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: (i % 10) * 256, y: (i / 10) * 160, width: 250, height: 150))
        }
        let image = try #require(context.makeImage())
        let screen = CapturedScreen(image: image, display: display, capturedAt: Date())
        let state = LatencyAX().read(display: display)
        let request = OpenAIWire.Request(model: OpenAIClient.defaultModel, instructions: SemanticPlan.instructions,
            input: [.init(role: "user", content: [.text("Synthetic fixture"), .text(try state.promptData())])],
            text: .init(format: .init(name: "semantic_guidance", schema: SemanticPlan.schema)),
            reasoning: .init(effort: "low"), promptCacheKey: "curo-semantic-guidance-v2")
        let metrics = LatencyMetrics()
        for _ in 0..<20 {
            _ = try metrics.measure(.encoding) { try ScreenEncoder.encode(screen, maximumBytes: 20_000_000) }
            _ = try metrics.measure(.serialization) { try JSONEncoder().encode(request) }
            _ = try metrics.measure(.decoding) { try makePlan(phase: 0) }
        }
        try JSONEncoder().encode(metrics.summaries).write(to: URL(fileURLWithPath: "/private/tmp/curo-payload-profile.json"))
    }
    private func makePlan(phase: Int) throws -> SemanticPlan {
        let future: [[String: Any]] = ((phase + 1)..<4).map { index in
            ["role": "AXButton", "name": "Stage \(index)", "windowTitle": "Portal", "url": "https://example.test/", "instruction": "Open stage \(index)",
             "interaction": "click", "expectedRole": "AXButton", "expectedName": "Stage \(index + 1)", "expectedEffect": "Stage \(index + 1) appears"]
        }
        let json: [String: Any] = ["state": "needs_action", "summary": "Synthetic portal", "instruction": "Open stage \(phase)",
            "interaction": "click", "targetID": "target", "endTargetID": NSNull(), "expectedEffect": "Next stage appears",
            "expectedRole": "AXButton", "expectedName": "Stage \(phase + 1)",
            "previousOutcome": phase == 0 ? NSNull() : "as_expected", "confidence": 1, "continuations": future]
        return try JSONDecoder().decode(SemanticPlan.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test("An already present expected control cannot authorize cached progression")
    func preexistingEvidence() async throws {
        let displays = DisplayManager(), pause = PauseController(), ax = LatencyAX()
        ax.revealNext = true
        var calls = 0
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: LatencyStream(), semanticPlanner: { _, _, _, _, _ in
                calls += 1; return try makePlan(phase: ax.phase)
            })
        defer { engine.stop() }
        _ = try await engine.analyze(goal: "Reach stage 4", context: nil)
        ax.phase = 1; ax.onChange?("AXLayoutChanged")
        try await engine.waitForTransition()
        _ = try await engine.analyze(goal: "Reach stage 4", context: ConversationContext(goal: "Reach stage 4")
            .appending(screenSummary: "Stage 0", instruction: "Open stage 0"))
        #expect(calls == 2)
    }
    @Test("Four synthetic navigation stages through the production engine")
    func benchmark() async throws {
        let displays = DisplayManager(), pause = PauseController(), ax = LatencyAX()
        LatencyMetrics.shared.reset()
        var calls = 0
        let engine = PerceptionEngine(capture: ScreenCaptureService(displayManager: displays, pause: pause),
            providers: AIProviderStore(provider: .openAI, pause: pause), displays: displays, pause: pause,
            accessibility: ax, visual: LatencyStream(), semanticPlanner: { _, _, _, _, _ in
                calls += 1
                return try makePlan(phase: ax.phase)
            })
        defer { engine.stop() }
        let start = ProcessInfo.processInfo.systemUptime
        var latencies: [Double] = []
        for phase in 0..<4 {
            let turn = ProcessInfo.processInfo.systemUptime
            if phase > 0 {
                ax.phase = phase
                ax.onChange?("AXLayoutChanged")
                try await engine.waitForTransition()
            }
            let context = phase == 0 ? nil : ConversationContext(goal: "Reach stage 4").appending(screenSummary: "User opened prior stage", instruction: "Open next stage")
            let result = try await engine.analyze(goal: "Reach stage 4", context: context)
            #expect(result.analysis.nextStep?.instruction == "Open stage \(phase)")
            latencies.append((ProcessInfo.processInfo.systemUptime - turn) * 1000)
        }
        let report: [String: Any] = ["workflow_ms": (ProcessInfo.processInfo.systemUptime - start) * 1000,
            "turn_ms": latencies, "planner_calls": calls, "ax_reads": ax.reads, "screenshots": 0,
            "note": "Synthetic AX/stream; instant injected planner; production engine waits. No human or network time."]
        #expect(calls == 1)
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: "/private/tmp/curo-latency-workflow.json"))
        try JSONEncoder().encode(LatencyMetrics.shared.summaries).write(to: URL(fileURLWithPath: "/private/tmp/curo-latency-stages.json"))
        // Export only synthetic request data, never the user's screen or credentials.
        let display = try #require(displays.displayUnderCursor())
        ax.phase = 0
        let request = OpenAIWire.Request(model: OpenAIClient.defaultModel, instructions: SemanticPlan.instructions,
            input: [.init(role: "user", content: [.text("Guide the user through Stage 0 to Stage 4; clicking each stage reveals the next numbered button."),
                .text(try ax.read(display: display).promptData()), .text("No prior history"), .text("First turn")])],
            text: .init(format: .init(name: "semantic_guidance", schema: SemanticPlan.schema)),
            reasoning: .init(effort: "low"), promptCacheKey: "curo-semantic-guidance-v2")
        try JSONEncoder().encode(request).write(to: URL(fileURLWithPath: "/private/tmp/curo-latency-synthetic-request.json"))
    }
}
