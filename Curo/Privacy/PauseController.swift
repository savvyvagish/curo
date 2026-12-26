import Foundation

/// The user's "stop looking" switch.
///
/// Curo can see the screen. The single most important thing a tool with that
/// privilege owes its user is a way to switch it off that they can trust without
/// reading the source — so this is deliberately the crudest possible mechanism:
/// shared state, checked at capture and transmission boundaries.
///
/// ## Why it is enforced at the boundary rather than at the call sites
///
/// `ScreenCaptureService` consults this before it captures, so *no* code path —
/// the task loop, diagnostics, the benchmark runner, anything added later — can
/// start photographing the screen while paused. That is a structural guarantee rather
/// than a convention someone has to remember. `TaskCoordinator` consults it too,
/// which stops a request being prepared at all instead of failing after the
/// capture is refused. Both provider clients also check it before every send.
///
/// Because it is injected rather than global, there is still no shared mutable
/// state: the composition root owns the instance and shares it with all consumers.
///
/// ## What pausing does not do
///
/// It does not revoke the macOS permission — Curo cannot, and pretending
/// otherwise would be the kind of overclaim §36 rules out. It stops Curo from
/// exercising it. The honest description is "Curo isn't looking", not "Curo
/// can't look".
@Observable
final class PauseController {

    /// No new capture or send may start. Already-sent data cannot be recalled.
    private(set) var isPaused = false

    /// System availability is independent of the user's pause preference.
    private(set) var isScreenAvailable = true
    private(set) var generation = UUID()
    var allowsScreenData: Bool { !isPaused && isScreenAvailable }
    @ObservationIgnored private var cancellations: [UUID: () -> Void] = [:]

    func checkAccess(generation expected: UUID? = nil) throws {
        try Task.checkCancellation()
        guard allowsScreenData, expected == nil || expected == generation else {
            throw CancellationError()
        }
    }

    func setScreenAvailable(_ available: Bool) {
        guard isScreenAvailable != available else { return }
        isScreenAvailable = available
        if !available { invalidate() }
    }

    /// Register work before its first await, so pause/lock cancels all consumers,
    /// including diagnostics. A generation check also rejects late results.
    private func registerCancellation(_ cancel: @escaping () -> Void) -> UUID {
        let id = UUID()
        cancellations[id] = cancel
        return id
    }

    private func removeCancellation(_ id: UUID) { cancellations[id] = nil }

    private func invalidate() {
        generation = UUID()
        let callbacks = Array(cancellations.values)
        for cancel in callbacks { cancel() }
    }

    func withAccess<Value: Sendable>(
        generation: UUID,
        operation: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        try checkAccess(generation: generation)
        let task = Task {
            try self.checkAccess(generation: generation)
            return try await operation()
        }
        let id = registerCancellation { task.cancel() }
        defer { removeCancellation(id) }
        let value = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        try checkAccess(generation: generation)
        return value
    }

    /// Fired on change so the composition root can tear down anything already
    /// running. Pausing must stop work in flight, not merely refuse new work.
    @ObservationIgnored var onChange: ((Bool) -> Void)?

    init(isPaused: Bool = false) {
        self.isPaused = isPaused
    }

    func pause() { setPaused(true) }
    func resume() { setPaused(false) }
    func toggle() { setPaused(!isPaused) }

    private func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused { invalidate() }
        Log.app.info("Curo \(paused ? "paused" : "resumed", privacy: .public) by the user")
        onChange?(paused)
    }
}
