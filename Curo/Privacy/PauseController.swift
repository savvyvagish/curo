import Foundation

/// The user's "stop looking" switch.
///
/// Curo can see the screen. The single most important thing a tool with that
/// privilege owes its user is a way to switch it off that they can trust without
/// reading the source — so this is deliberately the crudest possible mechanism:
/// one boolean, checked at the two boundaries where anything private can happen.
///
/// ## Why it is enforced at the boundary rather than at the call sites
///
/// `ScreenCaptureService` consults this before it captures, so *no* code path —
/// the task loop, diagnostics, the benchmark runner, anything added later — can
/// photograph the screen while paused. That is a structural guarantee rather
/// than a convention someone has to remember. `TaskCoordinator` consults it too,
/// which stops a request being prepared at all instead of failing after the
/// capture is refused.
///
/// Because it is injected rather than global, there is still no shared mutable
/// state: the composition root owns the one instance and hands it to both.
///
/// ## What pausing does not do
///
/// It does not revoke the macOS permission — Curo cannot, and pretending
/// otherwise would be the kind of overclaim §36 rules out. It stops Curo from
/// exercising it. The honest description is "Curo isn't looking", not "Curo
/// can't look".
@Observable
final class PauseController {

    /// Nothing captures and nothing is sent while this is true.
    private(set) var isPaused = false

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
        Log.app.info("Curo \(paused ? "paused" : "resumed", privacy: .public) by the user")
        onChange?(paused)
    }
}
