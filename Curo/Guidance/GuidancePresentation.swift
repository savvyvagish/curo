import CoreGraphics
import Foundation

/// Everything the guidance overlay needs to draw one piece of guidance.
///
/// Built once when an analysis arrives, then handed to the overlay. The overlay
/// performs **no coordinate conversion of its own** — that all happens here,
/// through the Phase 1 `CoordinateMapper`, so there is exactly one place where a
/// coordinate mistake could live.
///
/// ## Why frames are display-local
///
/// The overlay window is sized to its display. Inside such a window, SwiftUI's
/// coordinate space — origin top-left, Y increasing downward — is *identical* to
/// display-local CoreGraphics points. So a display-local frame can be used
/// directly as a SwiftUI position with no flip, on any display, including ones
/// with negative global origins. Keeping the flip out of the drawing code is the
/// single biggest reason this layer stays simple.
struct GuidancePresentation: Equatable {

    /// Which display the guidance belongs on.
    let displayID: CGDirectDisplayID

    /// The display's bounds in global CoreGraphics points.
    let displayBounds: CGRect

    /// The target's frame in display-local points (top-left origin, Y down).
    let targetFrame: CGRect

    /// Where the pointer should come to rest, display-local.
    let pointerRestPoint: CGPoint

    /// Where the pointer should start from, display-local.
    ///
    /// Seeded from the real cursor when it is on the same display, so the
    /// pointer appears to set off from where the user is already looking. The
    /// system cursor is only ever *read* for this — never moved.
    let pointerStartPoint: CGPoint

    /// The instruction from the model, shown in the bubble.
    let instruction: String

    /// How the user should interact with the target.
    ///
    /// Carried purely so the bubble can name the action and assistive technology
    /// can describe it. Nothing downstream acts on it — the pointer and
    /// highlight are drawn the same way for every case.
    let interaction: Interaction

    /// Short name of the target, for the bubble's caption and diagnostics.
    let targetLabel: String

    /// Global CG frame of the target, kept for diagnostics and for the debug
    /// crosshair, which must consume the *same* coordinate the pointer does.
    let targetGlobalFrame: CGRect

    /// Where a drag should be released, display-local.
    ///
    /// `nil` for every non-drag step, and `nil` for a drag whose destination
    /// failed validation. The overlay treats nil as "draw ordinary guidance":
    /// the pointer still marks where to grab and the instruction still says
    /// where to let go, which is strictly better than a path drawn to a
    /// coordinate nobody trusts.
    let endTargetFrame: CGRect?

    /// Global CG frame of the destination, for diagnostics.
    let endTargetGlobalFrame: CGRect?

    /// Whether there are two valid anchors to draw a path between.
    var isDragGuidance: Bool {
        interaction == .drag && endTargetFrame != nil
    }

    /// Builds a presentation from an analysis and the capture it came from.
    ///
    /// - Returns: `nil` when the analysis has no located target — there is
    ///   nothing to point at, and inventing a position would be worse than
    ///   showing nothing.
    static func make(
        analysis: ScreenAnalysis,
        capture: CapturedScreen,
        mapper: CoordinateMapper,
        cursorGlobalPoint: CGPoint?
    ) -> GuidancePresentation? {
        guard let step = analysis.nextStep, let target = step.target else { return nil }

        let display = capture.display

        // ONE conversion, used for every anchor. A drag's destination travels
        // the identical path as its start — same mapper, same Retina handling,
        // same display origin — so there is no second coordinate system to get
        // out of step.
        let (targetFrame, targetGlobalFrame) = frames(
            for: target, capture: capture, mapper: mapper
        )

        // The destination, when this is a drag and the model supplied one.
        var endFrame: CGRect?
        var endGlobalFrame: CGRect?
        if step.interaction == .drag, let endTarget = step.endTarget {
            let (local, global) = frames(for: endTarget, capture: capture, mapper: mapper)
            if isUsable(local, on: display), isUsable(targetFrame, on: display) {
                endFrame = local
                endGlobalFrame = global
            } else {
                // Deliberately dropped rather than clamped. A destination that
                // failed validation is a destination Curo does not know, and
                // drawing a path to a corrected guess would be a confident lie.
                Log.guidance.notice(
                    "Drag destination failed validation; showing single-anchor guidance instead"
                )
            }
        }

        let rest = pointerRest(for: targetFrame, in: display.bounds.size)

        // Start from the real cursor if it is on this display, otherwise from
        // just off the nearest edge, so the pointer always travels *into* view
        // rather than materialising on top of the target.
        let start: CGPoint
        if let cursorGlobalPoint, display.bounds.contains(cursorGlobalPoint) {
            start = CGPoint(
                x: cursorGlobalPoint.x - display.bounds.minX,
                y: cursorGlobalPoint.y - display.bounds.minY
            )
        } else {
            start = CGPoint(x: rest.x, y: min(rest.y + 160, display.bounds.height))
        }

        return GuidancePresentation(
            displayID: display.id,
            displayBounds: display.bounds,
            targetFrame: targetFrame,
            pointerRestPoint: rest,
            pointerStartPoint: start,
            instruction: step.instruction,
            interaction: step.interaction,
            targetLabel: target.label,
            targetGlobalFrame: targetGlobalFrame,
            endTargetFrame: endFrame,
            endTargetGlobalFrame: endGlobalFrame
        )
    }

    /// Normalised bounds → (display-local frame, global CG frame).
    ///
    /// The single place that conversion happens, so both anchors are guaranteed
    /// to agree. Everything it uses comes from the Phase 1 mapper.
    private static func frames(
        for target: ScreenTarget,
        capture: CapturedScreen,
        mapper: CoordinateMapper
    ) -> (local: CGRect, global: CGRect) {
        let imageFrame = target.imagePixelFrame(in: capture.pixelSize)
        let bottomRightPixel = CGPoint(x: imageFrame.maxX, y: imageFrame.maxY)

        let localTopLeft = mapper.displayLocalPoint(fromImagePixel: imageFrame.origin)
        let localBottomRight = mapper.displayLocalPoint(fromImagePixel: bottomRightPixel)
        let local = CGRect(
            x: localTopLeft.x,
            y: localTopLeft.y,
            width: localBottomRight.x - localTopLeft.x,
            height: localBottomRight.y - localTopLeft.y
        )

        let globalTopLeft = mapper.globalPoint(fromImagePixel: imageFrame.origin)
        let globalBottomRight = mapper.globalPoint(fromImagePixel: bottomRightPixel)
        let global = CGRect(
            x: globalTopLeft.x,
            y: globalTopLeft.y,
            width: globalBottomRight.x - globalTopLeft.x,
            height: globalBottomRight.y - globalTopLeft.y
        )

        return (local, global)
    }

    /// Whether a display-local frame is something Curo is willing to draw at.
    ///
    /// Finite, non-degenerate, and actually on this display. Both anchors of a
    /// drag are checked, which is also what keeps guidance from spanning two
    /// displays: they are converted through one capture's mapper, so a
    /// destination that belongs to a different screen lands outside these bounds
    /// and is rejected rather than silently reinterpreted.
    private static func isUsable(_ frame: CGRect, on display: DisplayInfo) -> Bool {
        guard frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.width.isFinite, frame.height.isFinite,
              frame.width > 0, frame.height > 0
        else { return false }

        // A point of slack absorbs rounding at the very edge without admitting a
        // frame that genuinely belongs somewhere else.
        let bounds = CGRect(origin: .zero, size: display.bounds.size).insetBy(dx: -1, dy: -1)
        return bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Where the pointer settles relative to the target.
    ///
    /// Below and slightly left of the target's centre, so the mark's own
    /// tip — which points up and to the right — aims into the target rather than
    /// away from it, and so the pointer never sits on top of the thing it is
    /// indicating. Flips above the target when there is no room below.
    static func pointerRest(for targetFrame: CGRect, in displaySize: CGSize) -> CGPoint {
        let gap: CGFloat = 18
        let below = targetFrame.maxY + gap
        let fitsBelow = below + 44 <= displaySize.height

        return CGPoint(
            x: max(12, targetFrame.midX - targetFrame.width / 4),
            y: fitsBelow ? below : max(12, targetFrame.minY - gap - 30)
        )
    }
}
