import AppKit
import Foundation
import Testing

@testable import Curo

@Suite("Privacy boundaries")
struct PrivacyBoundaryTests {
    @Test("Missing permission stops at the permission boundary without fallback capture",
          arguments: [ScreenRecordingPermission.Status.denied, .notRequested])
    func permissionRefusesCapture(status: ScreenRecordingPermission.Status) async {
        var permissionChecks = 0
        let service = ScreenCaptureService(displayManager: DisplayManager(), requestPermission: {
            permissionChecks += 1
            return status
        })
        let display = DisplayInfo(id: 1, name: "synthetic", bounds: CGRect(x: 0, y: 0, width: 10, height: 10), scaleFactor: 1)
        await #expect(throws: ScreenCaptureError.permissionDenied) { _ = try await service.capture(display) }
        #expect(permissionChecks == 1)
    }

    @Test("Unavailable screens refuse capture before permission or ScreenCaptureKit")
    func unavailableCapture() async {
        let pause = PauseController()
        pause.setScreenAvailable(false)
        let service = ScreenCaptureService(displayManager: DisplayManager(), pause: pause)
        let display = DisplayInfo(id: 1, name: "synthetic", bounds: CGRect(x: 0, y: 0, width: 10, height: 10), scaleFactor: 1)
        await #expect(throws: CancellationError.self) { _ = try await service.capture(display) }
    }

    @Test("Wake does not clear lock or session unavailability")
    func independentUnavailableStates() {
        let monitor = SystemStateMonitor()
        let pause = PauseController()
        var revalidations = 0
        monitor.onEvent = { event in
            switch event {
            case .screenUnavailable: pause.setScreenAvailable(false)
            case .screenNeedsRevalidation: pause.setScreenAvailable(true); revalidations += 1
            case .displayGeometryChanged: break
            }
        }
        monitor.updateAvailability(.lock, unavailable: true, reason: "lock")
        monitor.updateAvailability(.systemSleep, unavailable: true, reason: "sleep")
        monitor.updateAvailability(.systemSleep, unavailable: false, reason: "wake")
        #expect(!pause.allowsScreenData)
        #expect(revalidations == 0)
        monitor.updateAvailability(.session, unavailable: true, reason: "inactive")
        monitor.updateAvailability(.lock, unavailable: false, reason: "unlock")
        #expect(!pause.allowsScreenData)
        monitor.updateAvailability(.session, unavailable: false, reason: "active")
        #expect(pause.allowsScreenData)
        #expect(revalidations == 1)
        pause.pause()
        monitor.updateAvailability(.lock, unavailable: false, reason: "unlock")
        #expect(!pause.allowsScreenData, "Unlock must not override user pause")
    }

    @Test("Diagnostics retain shape and metrics without screen prose or unknown keys")
    func redaction() throws {
        let raw = #"{"task_state":"needs_action","screen_summary":"SECRET","next_step":{"instruction":"SECRET","interaction":"SECRET","target":{"label":"SECRET","x":0.25}},"SECRET":"SECRET","confidence":0.9}"#
        let redacted = try #require(ResponseDiagnostics.redacted(raw))
        #expect(!redacted.contains("SECRET"))
        #expect(redacted.contains("needs_action"))
        #expect(redacted.contains("0.25"))
        #expect(redacted.contains("0.9"))
        #expect(ResponseDiagnostics.redacted("SECRET invalid JSON") == nil)
    }

    @Test("Pause cancels active boundary operations and discards noncooperative results")
    func invalidatedOperation() async throws {
        let pause = PauseController()
        var continuation: CheckedContinuation<Int, Never>?
        let task = Task {
            try await pause.withAccess(generation: pause.generation) {
                await withCheckedContinuation { continuation = $0 }
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while continuation == nil, ContinuousClock.now < deadline { await Task.yield() }
        let pending = try #require(continuation)
        pause.pause()
        pause.resume()
        pending.resume(returning: 42)
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test("Privacy teardown clears diagnostic goals and refuses queued benchmark work")
    func debugTeardown() async {
        let pause = PauseController(isPaused: true)
        let display = DisplayManager()
        let capture = ScreenCaptureService(displayManager: display, pause: pause)
        let model = ScreenDiagnosticsModel(displayManager: display, captureService: capture,
                                           providerStore: AIProviderStore(pause: pause))
        model.benchmark.run(goal: "SECRET")
        model.analyze(goal: "SECRET")
        model.captureDisplayUnderCursor()
        model.clearSensitiveData()
        await Task.yield()
        #expect(model.benchmark.lastGoal == nil)
        #expect(model.benchmark.results.isEmpty)
        #expect(model.capture == nil)
        #expect(model.analysis == nil)
        #expect(model.rawResponseJSON == nil)
        #expect(!model.benchmark.exportSummary.contains("SECRET"))
    }
}
