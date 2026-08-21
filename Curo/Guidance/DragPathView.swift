import SwiftUI

/// Draws the gesture Curo is asking for: grab here, release there.
///
/// ## A diagram, not a mouse trail
///
/// It deliberately does not imitate a cursor sweeping across the screen. A trail
/// suggests something *happened*; this has to read as an instruction about what
/// the user should do next. So: a thin dashed line, a single arrowhead for
/// direction, and two markers that look different from each other.
///
/// ## Nothing here touches the mouse
///
/// Every coordinate is a static value computed from the model's two anchors. The
/// system cursor is never read to drive this and never moved by it; the real
/// pointer goes wherever the user takes it while this sits underneath, inert and
/// click-through.
struct DragPathView: View {

    /// Where the gesture starts, display-local.
    let start: CGPoint
    /// Where it should be released, display-local.
    let end: CGPoint
    /// The destination's bounds, so the ring can match a region rather than
    /// always being a fixed dot.
    let endFrame: CGRect
    /// Drives the one-time entrance.
    let isSettled: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Below this, start and end markers would collide and a "path" would be
    /// shorter than the arrowhead drawn on it.
    static let shortDragThreshold: CGFloat = 44

    private var distance: CGFloat {
        hypot(end.x - start.x, end.y - start.y)
    }

    private var isShort: Bool { distance < Self.shortDragThreshold }

    /// Radius of the release ring: sized to the destination when that is a real
    /// region, clamped so a full-width destination does not become a hoop around
    /// half the screen.
    private var ringRadius: CGFloat {
        let fromFrame = max(endFrame.width, endFrame.height) / 2
        return min(max(fromFrame, 11), 26)
    }

    var body: some View {
        ZStack {
            if !isShort {
                path
                arrowhead
            } else {
                // Too close for a line: a compact chevron still shows direction
                // without drawing a stroke shorter than its own arrowhead.
                arrowhead
            }
            releaseRing
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Path

    /// Stroke stays thin regardless of length. A long drag covers a lot of the
    /// screen, and a heavy line across it would obscure the application the user
    /// is trying to work in.
    private var path: some View {
        // Draws itself on once, from grab to release, so direction is legible
        // before the arrowhead is even noticed. With Reduce Motion it is simply
        // already drawn. Trimming happens on the shape, before stroking, so the
        // dashes travel with it rather than being masked.
        let progress: CGFloat = reduceMotion || isSettled ? 1 : 0

        return ZStack {
            // Dark backing so the accent line survives a light background.
            pathShape
                .trim(from: 0, to: progress)
                .stroke(
                    Color.black.opacity(0.28),
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [7, 6])
                )
            pathShape
                .trim(from: 0, to: progress)
                .stroke(
                    CuroTheme.Palette.accent.opacity(0.9),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 6])
                )
        }
    }

    private var pathShape: Path {
        Path { path in
            path.move(to: trimmedStart)
            path.addLine(to: trimmedEnd)
        }
    }

    /// Pulled back at both ends so the line meets neither marker: it emerges
    /// from beside the pointer and stops at the edge of the ring rather than
    /// running through the middle of both.
    private var trimmedStart: CGPoint {
        pointAlong(from: start, to: end, distance: 16)
    }

    private var trimmedEnd: CGPoint {
        pointAlong(from: end, to: start, distance: ringRadius + 6)
    }

    private func pointAlong(from: CGPoint, to: CGPoint, distance: CGFloat) -> CGPoint {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = hypot(dx, dy)
        guard length > 0.001 else { return from }
        return CGPoint(
            x: from.x + dx / length * min(distance, length),
            y: from.y + dy / length * min(distance, length)
        )
    }

    // MARK: - Direction

    private var angle: Double {
        atan2(end.y - start.y, end.x - start.x) * 180 / .pi
    }

    /// Just short of the ring, approached from the start side.
    ///
    /// Clamped to the near half of a short drag: on a nudge of twenty points the
    /// ring's own radius would otherwise push the chevron back past the start
    /// and leave it sitting inside the ring, pointing at nothing.
    private var chevronPoint: CGPoint {
        let setback = min(ringRadius + 14, distance * 0.45)
        return pointAlong(from: end, to: start, distance: setback)
    }

    /// One small chevron just short of the ring. A single indicator, not a row
    /// of arrows marching down the path.
    private var arrowhead: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(CuroTheme.Palette.accent)
            .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
            .rotationEffect(.degrees(angle))
            .position(chevronPoint)
            .opacity(reduceMotion || isSettled ? 1 : 0)
    }

    // MARK: - Release marker

    /// An open ring, never a filled dot or a rounded rectangle.
    ///
    /// The start is a solid mark and the target highlight is a filled outline —
    /// both read as "here is a thing". A hollow ring reads as a place to arrive
    /// at, which is the distinction that matters: the user must not think the
    /// destination is a second thing to click.
    private var releaseRing: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.black.opacity(0.3), lineWidth: 4)
                .frame(width: ringRadius * 2 + 2, height: ringRadius * 2 + 2)

            Circle()
                .strokeBorder(CuroTheme.Palette.accent.opacity(0.95), lineWidth: 2)
                .frame(width: ringRadius * 2, height: ringRadius * 2)

            // A small centre dot fixes the exact release point when the ring is
            // wide because the destination is a region.
            Circle()
                .fill(CuroTheme.Palette.accent.opacity(0.55))
                .frame(width: 4, height: 4)
        }
        .position(end)
        .opacity(reduceMotion || isSettled ? 1 : 0)
        .scaleEffect(reduceMotion || isSettled ? 1 : 0.7)
    }
}
