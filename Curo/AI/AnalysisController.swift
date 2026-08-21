import Foundation

/// Drives one screen analysis: capture, request, result.
///
/// Sits between `AppState` (which stays free of services) and the AI layer, so
/// the overlay observes a small phase enum rather than orchestrating anything.
///
/// ## Privacy
///
/// A capture happens only inside `analyze(goal:)` — that is, only when the user
/// has typed a goal and pressed Return. There is no timer, no polling and no
/// background capture anywhere in Curo. The `CapturedScreen` is released as soon
/// as the request finishes, so screen pixels do not outlive the request that
/// needed them.
@Observable
final class AnalysisController {

    enum Phase: Equatable {
        case idle
        case capturing
        case analyzing
        case result(ScreenAnalysis)
        case failed(message: String, recovery: String?)
    }

    private(set) var phase: Phase = .idle

    /// Called after any phase change, so the window layer can resize to fit.
    @ObservationIgnored
    var onPhaseChange: (() -> Void)?

    /// Called when an analysis produced an actionable, located target.
    ///
    /// The capture and its mapper travel with it, because building guidance
    /// needs the exact image the model was shown — a later capture would have
    /// different geometry and could place the pointer wrongly.
    @ObservationIgnored
    var onGuidanceAvailable: ((ScreenAnalysis, CapturedScreen, CoordinateMapper) -> Void)?

    /// Supplies the primary display height the mapper needs. Injected rather
    /// than reached for, so this type keeps no display dependency of its own.
    @ObservationIgnored
    var primaryDisplayHeightProvider: (() -> CGFloat)?

    /// Below this, a result is shown as an explanation rather than as
    /// confident direction. Overridable via `CURO_CONFIDENCE_THRESHOLD`.
    let confidenceThreshold: Double

    private let captureService: ScreenCaptureService
    private let providerStore: AIProviderStore

    @ObservationIgnored
    private var task: Task<Void, Never>?

    /// Retained across turns of one task; discarded when the overlay closes.
    @ObservationIgnored
    private var context: ConversationContext?

    init(
        captureService: ScreenCaptureService,
        providerStore: AIProviderStore,
        confidenceThreshold: Double? = nil
    ) {
        self.captureService = captureService
        self.providerStore = providerStore
        self.confidenceThreshold = confidenceThreshold
            ?? ProcessInfo.processInfo.environment["CURO_CONFIDENCE_THRESHOLD"].flatMap(Double.init)
            ?? 0.6
    }

    var modelIdentifier: String { providerStore.currentClient().modelIdentifier }

    // MARK: - Lifecycle

    func analyze(goal: String) {
        // One request at a time: a second submission supersedes the first rather
        // than racing it, so a stale reply can never overwrite a newer one.
        task?.cancel()

        task = Task { [weak self] in
            guard let self else { return }

            setPhase(.capturing)
            do {
                let screen = try await captureService.captureDisplayUnderCursor()
                try Task.checkCancellation()

                setPhase(.analyzing)
                let analysis = try await providerStore.currentClient().analyzeScreen(
                    goal: goal,
                    screen: screen,
                    context: context
                )
                try Task.checkCancellation()

                context = (context ?? ConversationContext(goal: goal))
                    .appending(
                        screenSummary: analysis.screenSummary,
                        instruction: analysis.nextStep?.instruction
                    )

                setPhase(.result(analysis))

                // Hand off for visual guidance only when there is genuinely
                // something to point at and the model was confident enough.
                if analysis.isActionable(threshold: confidenceThreshold) {
                    let mapper = screen.coordinateMapper(
                        primaryDisplayHeight: primaryDisplayHeightProvider?() ?? 0
                    )
                    onGuidanceAvailable?(analysis, screen, mapper)
                }
                // `screen` goes out of scope here; nothing retains the pixels.
            } catch is CancellationError {
                setPhase(.idle)
            } catch let error as AIError {
                if error == .cancelled { setPhase(.idle); return }
                setPhase(.failed(message: error.errorDescription ?? "Something went wrong.",
                                 recovery: error.recoverySuggestion))
            } catch let error as ScreenCaptureError {
                setPhase(.failed(message: error.errorDescription ?? "The screen could not be captured.",
                                 recovery: error.recoverySuggestion))
            } catch {
                setPhase(.failed(message: "Something went wrong.", recovery: nil))
            }
        }
    }

    /// Cancels any in-flight work and clears the result.
    ///
    /// Called when the overlay is dismissed, so a reply that arrives afterwards
    /// cannot update an interface the user has already closed.
    func cancel() {
        task?.cancel()
        task = nil
        context = nil
        if phase != .idle { setPhase(.idle) }
    }

    private func setPhase(_ newPhase: Phase) {
        guard phase != newPhase else { return }
        phase = newPhase
        onPhaseChange?()
    }
}
