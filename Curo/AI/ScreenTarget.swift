import CoreGraphics
import Foundation

/// A place on screen a model has identified, in **Curo's** coordinate contract.
///
/// ## A target is a place, not necessarily a control
///
/// Most targets are things to interact with — a button, a field, a menu item.
/// One is not: the destination of a drag. "The bottom-right corner of A20" is a
/// perfectly good target even though nothing there is clickable and the cell has
/// no affordance of its own. The type carries a *region of the screen*, and what
/// the user is meant to do there is described by `Interaction`, not by this.
///
/// That is why nothing here is named for clicking, and why `label` and
/// `semanticDescription` describe what a place *is* rather than what it does.
///
/// ## The contract
///
/// ```
/// normalizedBounds   CGRect, all components 0…1
///                    origin top-left, x rightward, y DOWNWARD
///                    relative to the image the model was shown
/// ```
///
/// This is the single internal representation. Every provider normalises into
/// it inside its own adapter, so no vendor's coordinate convention reaches this
/// type — Gemini's `[ymin, xmin, ymax, xmax]` 0–1000 boxes and OpenAI's schema
/// output are both decoded before they get here.
///
/// ## Three separable forms
///
/// - **Semantic** — `label` / `semanticDescription`: what the thing *is*.
///   Survives scrolling, resizing and window movement.
/// - **Visual** — `normalizedBounds`: where it sits, as a fraction. Independent
///   of resolution.
/// - **Coordinate** — derived on demand via `imagePixelFrame(in:)` and then the
///   Phase 1 `CoordinateMapper`. Only meaningful alongside the exact image it
///   came from.
///
/// Collapsing these into one "position" would make a target useless the moment
/// the screen changed, and would hide which space a number is in.
///
/// ## Downstream chain
///
/// ```
/// normalizedBounds
///       ↓ × model image pixel size
/// model image pixels
///       ↓ ImageTransform (identity while captures are unresized)
/// screenshot pixels
///       ↓ CoordinateMapper (Phase 1)
/// global display coordinates
/// ```
struct ScreenTarget: Equatable {

    /// Short human name, e.g. "Google profile picture".
    let label: String

    /// How to recognise the element, so a later phase can re-locate it on a
    /// changed screen without relying on stale coordinates.
    let semanticDescription: String

    /// Bounds within the model's image: 0…1, x-first, origin top-left, Y down.
    let normalizedBounds: CGRect

    /// Per-target confidence when the provider supplies one, distinct from the
    /// analysis-level confidence. Nil when the provider reports only one value.
    let confidence: Double?

    init(
        label: String,
        semanticDescription: String,
        normalizedBounds: CGRect,
        confidence: Double? = nil
    ) {
        self.label = label
        self.semanticDescription = semanticDescription
        self.normalizedBounds = normalizedBounds
        self.confidence = confidence
    }

    /// Validates and clamps bounds coming from a provider adapter.
    ///
    /// Returns `nil` for an inverted or zero-area rectangle rather than a
    /// silently wrong one — a target that cannot be pointed at is worse than no
    /// target. Slight overhang past an edge is clamped instead, since that is a
    /// normal rounding artefact rather than a wrong answer.
    ///
    /// Adapters funnel through this so both providers get identical validation.
    static func validated(
        label: String,
        semanticDescription: String,
        minX: Double,
        minY: Double,
        maxX: Double,
        maxY: Double,
        confidence: Double? = nil
    ) -> ScreenTarget? {
        guard minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else { return nil }
        guard maxX > minX, maxY > minY else { return nil }

        let clampedMinX = min(max(minX, 0), 1)
        let clampedMinY = min(max(minY, 0), 1)
        let clampedMaxX = min(max(maxX, 0), 1)
        let clampedMaxY = min(max(maxY, 0), 1)

        // Clamping can collapse a box that lay entirely outside the image.
        guard clampedMaxX > clampedMinX, clampedMaxY > clampedMinY else { return nil }

        return ScreenTarget(
            label: label,
            semanticDescription: semanticDescription,
            normalizedBounds: CGRect(
                x: clampedMinX,
                y: clampedMinY,
                width: clampedMaxX - clampedMinX,
                height: clampedMaxY - clampedMinY
            ),
            confidence: confidence
        )
    }

    /// The target's bounds in the pixel space of the image the model saw.
    func imagePixelFrame(in imageSize: CGSize) -> CGRect {
        CGRect(
            x: normalizedBounds.minX * imageSize.width,
            y: normalizedBounds.minY * imageSize.height,
            width: normalizedBounds.width * imageSize.width,
            height: normalizedBounds.height * imageSize.height
        )
    }

    /// The centre of the target in the model image's pixel space — the point a
    /// later phase would aim at.
    func imagePixelCentre(in imageSize: CGSize) -> CGPoint {
        let frame = imagePixelFrame(in: imageSize)
        return CGPoint(x: frame.midX, y: frame.midY)
    }
}
