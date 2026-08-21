import SwiftUI

/// Composes the guidance cursor, target highlight and bubble into one piece of
/// guidance.
///
/// ## Coordinates
///
/// Everything here is positioned in **display-local points**, which inside a
/// window sized to its display is exactly SwiftUI's own coordinate space —
/// origin top-left, Y downward. No conversion happens in this file; the
/// presentation arrives already mapped. That is deliberate: coordinate logic
/// lives in one place so there is one place for it to be wrong.
struct GuidanceOverlayView: View {

    /// What the overlay is currently saying.
    enum Mode: Equatable {
        /// Pointing at a target the user should act on.
        case guiding
        /// The user has acted; Curo is reading the new screen.
        case analysing
        /// The task is done and Curo is about to withdraw.
        case completed

        /// Both of these withdraw the pointer and highlight: one because the
        /// step has been taken, the other because there are no steps left.
        var showsTarget: Bool { self == .guiding }

        /// How Curo's orb reads this mode. Guiding is `waiting`, because from
        /// the orb's point of view that is what it is doing: the guidance is up
        /// and the next move is the user's.
        var orbMode: CuroOrb.Mode {
            switch self {
            case .guiding: .waiting
            case .analysing: .analysing
            case .completed: .completed
            }
        }
    }

    let presentation: GuidancePresentation
    let mode: Mode
    let showDebugCrosshair: Bool

    /// Drives the entrance. Starts false so the first render is the "before"
    /// state, then flips once to animate everything in together.
    @State private var hasEntered = false

    /// Honoured rather than assumed: with Reduce Motion on, the pointer appears
    /// in place instead of travelling, and the highlight does not scale.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Transparent hit-free canvas. The window ignores mouse events
            // outright, so nothing here can intercept a click regardless.
            Color.clear

            // The start always gets the full highlight. For a drag that is the
            // stronger of the two marks by design: grabbing is the thing the
            // user does, and the destination is only where they end up.
            TargetHighlightView(
                frame: presentation.targetFrame,
                isSettled: hasEntered
            )
            .opacity(mode.showsTarget ? 1 : 0)

            if mode.showsTarget,
               presentation.isDragGuidance,
               let endFrame = presentation.endTargetFrame {
                DragPathView(
                    start: CGPoint(x: presentation.targetFrame.midX,
                                   y: presentation.targetFrame.midY),
                    end: CGPoint(x: endFrame.midX, y: endFrame.midY),
                    endFrame: endFrame,
                    isSettled: hasEntered
                )
            }

            bubble

            // Flies in from where the user's attention already is, then settles
            // on the target. Positioned by its TIP throughout — the arc carries
            // the tip, and `centre(forTarget:)` applies the offset — so the
            // point is on the target at the moment it lands.
            GuidanceCursorView(
                interaction: presentation.interaction,
                isSettled: hasEntered
            )
            .arcFlight(
                progress: reduceMotion ? 1 : (hasEntered ? 1 : 0),
                from: flightStart,
                to: flightEnd)
            // Linear on the outside because the easing lives inside the curve:
            // `ArcFlight` applies smoothstep to `progress`, so a spring here
            // would ease an already-eased value and overshoot the target.
            .animation(
                reduceMotion ? nil : .linear(duration: ArcFlight.duration(from: flightStart, to: flightEnd)),
                value: hasEntered)
            .opacity(mode.showsTarget ? 1 : 0)

            if showDebugCrosshair && mode.showsTarget {
                // The target point, which is also what the pointer aims at, so
                // the crosshair can never agree with a pointer that is wrong.
                DebugCrosshairView(point: targetPoint)
            }
        }
        .ignoresSafeArea()
        // Withdrawing the pointer is the visible half of the acknowledgement, so
        // it is quick — slow enough to read as a deliberate step back, fast
        // enough that it has finished before the user looks for a reply.
        .animation(reduceMotion ? nil : CuroTheme.Motion.standard, value: mode)
        .onAppear {
            guard !hasEntered else { return }
            if reduceMotion {
                hasEntered = true
            } else {
                // Short and deliberate. Long enough to read as movement, short
                // enough that the user is not kept waiting after the model has
                // already answered.
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82).delay(0.05)) {
                    hasEntered = true
                }
            }
        }
    }

    // MARK: - Target

    /// The single point everything aims at: the target's visual centre.
    ///
    /// The cursor and the debug crosshair both read this, so a coordinate
    /// mistake shows up in both rather than one silently confirming the other.
    private var targetPoint: CGPoint {
        CGPoint(x: presentation.targetFrame.midX, y: presentation.targetFrame.midY)
    }

    /// Where the cursor's flight begins, as a canvas centre.
    ///
    /// Seeded from the real pointer when it is on this display, so the guidance
    /// appears to set off from where the user is already looking rather than
    /// materialising somewhere unrelated. The system cursor is only ever *read*
    /// for this, once, when the presentation is built.
    private var flightStart: CGPoint {
        GuidanceCursorView.centre(forTarget: presentation.pointerStartPoint)
    }

    private var flightEnd: CGPoint {
        GuidanceCursorView.centre(forTarget: targetPoint)
    }

    // MARK: - Bubble

    private var isAnalysing: Bool { mode == .analysing }

    /// What the bubble says while Curo is reading the new screen.
    ///
    /// Phrased as an observation rather than a progress report: the user has
    /// just done something, and the useful thing to tell them is that Curo
    /// noticed. The sparkle is the bubble's own, so this reads as "✦ Looking at
    /// what changed…" without a second indicator being introduced.
    static let analysingMessage = "Looking at what changed…"

    /// What the bubble says once the task is finished.
    ///
    /// One word. The user's attention is already back on their own application,
    /// and anything longer would ask them to read a sentence about something
    /// they just watched happen.
    static let completedMessage = "Done"

    /// The bubble's text for the current mode.
    private var bubbleText: String {
        switch mode {
        case .guiding: presentation.instruction
        case .analysing: Self.analysingMessage
        case .completed: Self.completedMessage
        }
    }

    /// The caption naming the target, which only means anything while there is
    /// still something to point at.
    private var bubbleCaption: String {
        mode.showsTarget ? presentation.targetLabel : ""
    }

    private var bubble: some View {
        // Placement stays keyed to the instruction, not to whatever is currently
        // displayed, so the bubble does not jump when the text swaps.
        let size = CGSize(
            width: GuidanceBubbleView.width,
            height: GuidanceBubbleView.estimatedHeight(for: presentation.instruction)
        )
        // Drag guidance has a corridor to avoid, not just a target.
        let placement: BubblePlacement.Result
        if let endFrame = presentation.endTargetFrame, presentation.isDragGuidance {
            placement = BubblePlacement.place(
                startFrame: presentation.targetFrame,
                endFrame: endFrame,
                bubbleSize: size,
                displaySize: presentation.displayBounds.size
            )
        } else {
            placement = BubblePlacement.place(
                targetFrame: presentation.targetFrame,
                bubbleSize: size,
                displaySize: presentation.displayBounds.size
            )
        }

        return GuidanceBubbleView(
            instruction: bubbleText,
            targetLabel: bubbleCaption,
            interaction: presentation.interaction,
            orbMode: mode.orbMode
        )
        .frame(width: size.width)
        .position(x: placement.frame.midX, y: placement.frame.midY)
        .opacity(hasEntered ? 1 : 0)
        .scaleEffect(hasEntered ? 1 : 0.96)
    }
}

/// Developer-only crosshair at the exact point the pointer aims for.
///
/// Consumes the **same** coordinate the pointer does, so it can never agree with
/// a pointer that is wrong — which is the only way it is useful for diagnosis.
private struct DebugCrosshairView: View {
    let point: CGPoint

    var body: some View {
        ZStack {
            Rectangle().fill(Color.red).frame(width: 1, height: 40)
            Rectangle().fill(Color.red).frame(width: 40, height: 1)
            Circle().stroke(Color.red, lineWidth: 1).frame(width: 10, height: 10)
        }
        .position(point)
        .accessibilityHidden(true)
    }
}
