import SwiftUI

/// Flies a view along a curved path from one point to another.
///
/// ## Why an arc rather than a straight line
///
/// Curo's cursor used to fade in on the target. That tells the user *where* to
/// look but not that anything moved, so on a busy screen it is easy to miss
/// entirely. Travelling to the target draws the eye along with it, and a gentle
/// curve reads as deliberate movement where a straight line reads as a slide.
///
/// The approach is adapted from Clicky (MIT licensed,
/// github.com/farzaa/clicky), which flies its companion along a quadratic
/// bezier with distance-scaled duration. Two things are done differently here:
///
/// - **No timer.** Clicky steps the curve from a 60fps `Timer`, which pins the
///   work to the main thread and drifts from the display's refresh. This is an
///   `Animatable` modifier instead, so SwiftUI interpolates `progress` on the
///   display link and the curve is evaluated as part of normal layout.
/// - **No rotation.** Clicky turns its triangle to face the direction of travel.
///   Curo's cursor is a pointer, and a pointer that swings around to face where
///   it is going stops reading as a cursor and starts reading as a compass
///   needle. It keeps one orientation the whole way.
struct ArcFlight: ViewModifier, Animatable {

    /// 0 at the start point, 1 on the target.
    var progress: Double

    /// Where the flight begins, display-local.
    let start: CGPoint

    /// Where it lands, display-local.
    let end: CGPoint

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// How long a flight should take, scaled by distance and clamped.
    ///
    /// A short hop across a toolbar and a sweep to the far corner should not
    /// take the same time; equally, no journey should keep the user waiting.
    static func duration(from start: CGPoint, to end: CGPoint) -> TimeInterval {
        let distance = hypot(end.x - start.x, end.y - start.y)
        return min(max(distance / 1400, 0.28), 0.62)
    }

    func body(content: Content) -> some View {
        content.position(Self.point(from: start, to: end, progress: progress))
    }

    /// A point along the arc.
    ///
    /// Quadratic bezier with the control point lifted perpendicular to the line
    /// of travel, so the bow is always "above" the path whichever way it runs —
    /// lifting straight up would flatten a vertical flight into a straight line.
    static func point(from start: CGPoint, to end: CGPoint, progress: Double) -> CGPoint {
        let control = controlPoint(from: start, to: end)

        // Smoothstep, so the cursor eases out of the start and into the target
        // rather than arriving at full speed.
        let t = progress * progress * (3 - 2 * progress)
        let inverse = 1 - t

        return CGPoint(
            x: inverse * inverse * start.x + 2 * inverse * t * control.x + t * t * end.x,
            y: inverse * inverse * start.y + 2 * inverse * t * control.y + t * t * end.y)
    }

    /// The bow of the curve: the midpoint pushed sideways, by a fraction of the
    /// distance and capped so a long flight does not balloon across the screen.
    static func controlPoint(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distance = hypot(dx, dy)
        guard distance > 0.001 else { return start }

        // Perpendicular to the direction of travel.
        let normalX = -dy / distance
        let normalY = dx / distance
        let lift = min(distance * 0.16, 54)

        return CGPoint(
            x: (start.x + end.x) / 2 + normalX * lift,
            y: (start.y + end.y) / 2 + normalY * lift)
    }
}

extension View {
    /// Places the view along an arc between two points.
    func arcFlight(progress: Double, from start: CGPoint, to end: CGPoint) -> some View {
        modifier(ArcFlight(progress: progress, start: start, end: end))
    }
}
