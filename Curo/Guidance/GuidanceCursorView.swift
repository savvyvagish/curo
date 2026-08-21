import SwiftUI

/// Curo's guidance mark: "act here".
///
/// ## Why this is drawn rather than the logo
///
/// The mark was briefly the brand artwork — a blue arrow. Three problems, in
/// order of how much they hurt:
///
/// 1. **It looked like the system cursor.** Two arrows on screen and the user
///    has to work out which one is theirs. A guidance mark has to be instantly
///    distinguishable from the pointer they are holding.
/// 2. **It read as a sticker.** Flat fill with a drop shadow sits *on* the
///    screen. Clicky's companion (MIT, github.com/farzaa/clicky) gets its
///    presence from a coloured glow — `shadow(color: accent)` rather than
///    `shadow(color: black)` — so the mark reads as lit rather than pasted.
///    That one idea is the biggest visual difference between the two apps, and
///    it is adopted here.
/// 3. **It could vanish.** Loading artwork by name meant a missing asset fell
///    back to an SF Symbol with its point in a different place, silently
///    breaking the tip contract. A drawn shape cannot fail to load, tints itself
///    from the user's accent colour, and puts its tip at a known coordinate by
///    construction rather than by measurement.
///
/// The brand artwork is still Curo's logo — menu bar, command bar, onboarding,
/// settings, app icon. It is simply not doing guidance any more.
///
/// ## The real cursor is untouched
///
/// Drawn in a click-through window. Nothing here reads `NSEvent.mouseLocation`
/// and nothing moves, hides or replaces the system cursor.
struct GuidanceCursorView: View {

    /// What the user is being asked to do. A drag settles slightly larger, so a
    /// gesture needing a grip looks weightier than one needing a tap.
    let interaction: Interaction

    /// Flipped once, after the view is on screen, to run the entrance.
    let isSettled: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Side of the square the mark is drawn into.
    ///
    /// Small on purpose. Clicky's companion is 16pt and reads clearly because
    /// the glow does the work of being seen; a large mark just covers more of
    /// the interface it is pointing at.
    static let canvasSize: CGFloat = 21

    /// Where the point sits inside the canvas.
    ///
    /// Known by construction — the shape is drawn with its tip here — rather
    /// than measured out of a bitmap. The small inset accounts for the rounded
    /// tip and its stroke, so the *visible* point lands on the target.
    static let tipFraction = CGPoint(x: 0.10, y: 0.10)

    static let tipAnchor = UnitPoint(x: tipFraction.x, y: tipFraction.y)

    /// Canvas centre placing the tip on `target`.
    static func centre(forTarget target: CGPoint, canvas: CGFloat = canvasSize) -> CGPoint {
        CGPoint(
            x: target.x + (0.5 - tipFraction.x) * canvas,
            y: target.y + (0.5 - tipFraction.y) * canvas)
    }

    private var restingScale: CGFloat {
        interaction == .drag ? 1.08 : 1.0
    }

    var body: some View {
        ZStack {
            // The glow. Drawn as a blurred copy underneath rather than a shadow
            // on the shape, so it stays soft and circular instead of tracing the
            // silhouette's corners.
            GuidanceMarkShape()
                .fill(CuroTheme.Palette.accent)
                .blur(radius: 5)
                .opacity(0.85)

            // A dark rim first: on a saturated background the accent alone can
            // sit at the same luminance as what is behind it.
            GuidanceMarkShape()
                .stroke(Color.black.opacity(0.30), lineWidth: 2.5)

            GuidanceMarkShape()
                .fill(CuroTheme.Palette.accent)

            // A hairline highlight, which is what keeps it legible on top of a
            // control tinted the same accent colour.
            GuidanceMarkShape()
                .stroke(Color.white.opacity(0.9), lineWidth: 1)
        }
        .frame(width: Self.canvasSize, height: Self.canvasSize)
        .scaleEffect(scale, anchor: Self.tipAnchor)
        .opacity(isSettled || reduceMotion ? 1 : 0)
        .animation(
            reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.74),
            value: isSettled)
        .accessibilityHidden(true)
    }

    /// Scaled about the tip so the point stays on the target throughout the
    /// entrance rather than sliding into place.
    private var scale: CGFloat {
        guard !reduceMotion else { return restingScale }
        return isSettled ? restingScale : restingScale * 0.7
    }
}

/// Curo's guidance silhouette: a soft pointed blade, tip at the top-left.
///
/// Deliberately neither an arrow nor a triangle — an arrow duplicates the system
/// cursor, and a plain triangle is Clicky's. The curved trailing edges make it
/// read as a mark rather than a cursor, while the sharp point keeps it precise
/// enough to sit on an 8pt control.
nonisolated struct GuidanceMarkShape: Shape {

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        // Inset matches `tipFraction`, so the drawn point is where callers are
        // told it is.
        let tip = CGPoint(x: rect.minX + w * 0.10, y: rect.minY + h * 0.10)

        var path = Path()
        path.move(to: tip)
        // Long trailing edge, sweeping down.
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.36, y: rect.minY + h * 0.96),
            control: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.66))
        // The waist, which gives the blade its notch.
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.96, y: rect.minY + h * 0.44),
            control: CGPoint(x: rect.minX + w * 0.70, y: rect.minY + h * 0.84))
        // Back to the point.
        path.addQuadCurve(
            to: tip,
            control: CGPoint(x: rect.minX + w * 0.46, y: rect.minY + h * 0.16))
        path.closeSubpath()
        return path
    }
}
