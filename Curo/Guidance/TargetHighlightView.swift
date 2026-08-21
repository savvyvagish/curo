import SwiftUI

/// Outlines the element Curo is talking about.
///
/// ## Why this is not always a rectangle
///
/// It used to be, and it looked like a rectangle dropped on top of the screen:
/// too big around a small icon, too square around a round avatar, and a heavy
/// 6pt border swallowing a 10pt spreadsheet handle. The shape has to come from
/// the target, and the only honest source for that is the target's own
/// geometry — its size and its aspect ratio. Nothing here inspects which
/// application is running or what the control is called.
///
/// Three treatments, chosen by measurement:
///
/// - **Point** — anything smaller than a touch of ink. A ring *around* the
///   target rather than a border *on* it, because a 2pt stroke on a 10pt
///   control is mostly stroke.
/// - **Round** — near-square and small enough to be an icon or avatar. A circle
///   fits those far better than a rounded square does.
/// - **Outline** — everything else: a rounded rectangle whose corner radius is
///   derived from the target's own size, so a tall list row and a small button
///   are each rounded in proportion.
///
/// The underlying control stays visible in all three: no opaque fill, and the
/// stroke sits outside the bounds rather than over them.
struct TargetHighlightView: View {

    let frame: CGRect
    let isSettled: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How the target should be drawn, derived from its measured geometry.
    enum Treatment: Equatable {
        case point
        case round
        case outline(cornerRadius: CGFloat)

        /// Below this, a border would be a larger visual event than the thing it
        /// surrounds, so the target gets a ring beside it instead.
        static let pointThreshold: CGFloat = 18

        /// Within this much of square, a circle reads as a better fit than a
        /// rounded rectangle — avatars, toolbar icons, radio controls.
        static let squareTolerance: CGFloat = 1.25

        /// Only small near-square things get the circle: a large square panel is
        /// still a panel.
        static let roundMaximum: CGFloat = 46

        static func forTarget(_ size: CGSize) -> Treatment {
            let shorter = min(size.width, size.height)
            let longer = max(size.width, size.height)
            guard shorter > 0 else { return .point }

            if longer <= pointThreshold { return .point }

            let aspect = longer / shorter
            if aspect <= squareTolerance && longer <= roundMaximum { return .round }

            // Proportional, and capped: a tall row should not become a lozenge.
            return .outline(cornerRadius: min(8, shorter / 3))
        }
    }

    private var treatment: Treatment {
        Treatment.forTarget(frame.size)
    }

    /// The stroke sits just outside the target so the control itself is never
    /// under ink. Half the line width plus a hair of clearance.
    private static let inset: CGFloat = 3

    var body: some View {
        Group {
            switch treatment {
            case .point:
                pointMarker
            case .round:
                shape(Circle())
            case .outline(let radius):
                shape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }
        .position(x: frame.midX, y: frame.midY)
        // One restrained breath as it settles, rather than a permanent pulse
        // that would keep pulling the eye back after the point is made.
        .scaleEffect(reduceMotion || isSettled ? 1.0 : 1.06)
        .opacity(reduceMotion || isSettled ? 1.0 : 0.0)
        .accessibilityHidden(true)
    }

    /// Outline for anything big enough to carry one.
    ///
    /// Drawn twice: a dark backing so the accent survives a light background,
    /// then the accent itself. No fill — a wash over the control is exactly what
    /// makes a highlight feel like it is covering rather than indicating.
    private func shape(_ shape: some InsettableShape) -> some View {
        ZStack {
            shape.strokeBorder(Color.black.opacity(0.3), lineWidth: 3.5)
            shape.strokeBorder(CuroTheme.Palette.accent, lineWidth: 2)
        }
        .frame(
            width: frame.width + Self.inset * 2,
            height: frame.height + Self.inset * 2)
    }

    /// A ring held off a very small target, so the control stays legible inside
    /// it. Sized from the target rather than fixed, so a 6pt handle and a 16pt
    /// icon each get a ring that fits.
    private var pointMarker: some View {
        let diameter = max(frame.width, frame.height) + 14

        return ZStack {
            Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 3)
            Circle().strokeBorder(CuroTheme.Palette.accent, lineWidth: 1.75)
        }
        .frame(width: diameter, height: diameter)
    }
}
