import AppKit

/// The guidance state machine.
///
/// One enum rather than a scatter of `isShowingPointer` / `isAnimating` /
/// `isGuiding` booleans: those can express contradictory combinations, and the
/// bugs that follow are exactly the kind that only appear on someone else's
/// machine.
///
/// ```
/// idle ──▶ presenting ──▶ guiding ──▶ idle
///                  ▲                    │
///                  └──── new target ────┘
/// ```
///
/// ## Curo still has no hands
///
/// Nothing in this type — or anything it drives — moves the cursor, synthesises
/// a click, or touches Accessibility. The cursor is *read* once, to decide where
/// the pointer should fly in from. That is the full extent of its involvement.
@Observable
final class GuidanceSession {

    enum State: Equatable {
        /// No guidance on screen.
        case idle
        /// Guidance is being placed; the command overlay is on its way out.
        case presenting(GuidancePresentation)
        /// Guidance is on screen and the user is free to act on it.
        case guiding(GuidancePresentation)
        /// The user has acted and Curo is looking at the result.
        ///
        /// The previous presentation is carried along, but only so the bubble
        /// stays anchored where the user is already looking. The pointer and
        /// highlight are withdrawn on purpose: they describe a step that has
        /// just been taken, and leaving them up for the seconds a request takes
        /// would have Curo insisting on something the user already did.
        case analysing(GuidancePresentation)

        /// The task is finished; Curo is saying so before withdrawing.
        ///
        /// Brief by design. The point of finishing is that the user gets their
        /// application back, so this exists only to close the loop — without it
        /// the guidance simply vanishes and the user is left wondering whether
        /// it worked or Curo gave up.
        case completed(GuidancePresentation)

        var presentation: GuidancePresentation? {
            switch self {
            case .idle: nil
            case .presenting(let value), .guiding(let value),
                 .analysing(let value), .completed(let value): value
            }
        }

        var isActive: Bool { self != .idle }
    }

    private(set) var state: State = .idle {
        didSet {
            guard state != oldValue else { return }
            Log.guidance.info("State → \(String(describing: self.state).prefix(20), privacy: .public)")
            onStateChange?(state)
        }
    }

    /// Set by the composition root so the window layer and the command overlay
    /// can react without this type importing either.
    @ObservationIgnored
    var onStateChange: ((State) -> Void)?

    /// Whether the developer crosshair is drawn alongside the pointer.
    var showDebugCrosshair = false

    // MARK: - Transitions

    func present(_ presentation: GuidancePresentation) {
        state = .presenting(presentation)
        // Straight through: the overlay's own entrance animation carries the
        // sense of arrival, so an artificial delay here would only make the user
        // wait after the model has already answered.
        state = .guiding(presentation)
    }

    /// Switches the guidance already on screen into its thinking state.
    ///
    /// Called the instant a click is observed, not when the request goes out, so
    /// the acknowledgement lands in the same moment the user acts rather than
    /// after the settle delay. A no-op when nothing is being guided — there is
    /// nothing on screen to reinterpret.
    func beginAnalysing() {
        guard let presentation = state.presentation else { return }
        state = .analysing(presentation)
    }

    /// Shows that the task finished, if there is guidance on screen to finish.
    ///
    /// Returns whether anything is being shown, so the caller knows whether to
    /// wait before withdrawing. A task that completed on its very first
    /// analysis has nothing on screen and should simply end.
    @discardableResult
    func complete() -> Bool {
        guard let presentation = state.presentation else { return false }
        state = .completed(presentation)
        return true
    }

    func dismiss() {
        guard state.isActive else { return }
        state = .idle
    }
}
