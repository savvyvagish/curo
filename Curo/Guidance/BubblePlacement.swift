import CoreGraphics
import Foundation

/// Decides where the guidance bubble sits relative to its target.
///
/// A pure function of geometry, so every edge case — target against the top of
/// the screen, hard against the right edge, in a corner — is testable without a
/// display attached. Two rules, in order:
///
/// 1. **Never cover the target.** The bubble exists to explain the thing; hiding
///    it would defeat the point.
/// 2. **Never leave the display.** A bubble half off-screen is unreadable.
///
/// Preference order is above → below → left → right, because vertical placement
/// keeps the bubble's text on the same reading axis as the target, and above
/// reads as a label for what follows.
enum BubblePlacement {

    enum Side: Equatable {
        case above, below, leftOf, rightOf
    }

    struct Result: Equatable {
        /// The bubble's frame in display-local points (top-left origin, Y down).
        let frame: CGRect
        let side: Side
    }

    /// Clearance between the bubble and the target.
    static let gap: CGFloat = 14

    /// Minimum breathing room against the display edge.
    static let margin: CGFloat = 16

    /// Placement for drag guidance, which has three things to keep clear of: the
    /// grab point, the release point, and the line joining them.
    ///
    /// A drag can span most of the display, so the "never cover the target" rule
    /// stops being satisfiable by preference order alone — above and below may
    /// both overlap a long vertical path. Candidates are therefore **scored**:
    /// each of the four sides is measured against the obstacles and the least
    /// obstructed one wins, with the original order breaking ties so ordinary
    /// guidance keeps behaving exactly as it did.
    ///
    /// - Parameters:
    ///   - startFrame: where the drag begins, display-local.
    ///   - endFrame: where it is released, display-local.
    ///   - bubbleSize: the bubble's measured size.
    ///   - displaySize: the display's size in points.
    static func place(
        startFrame: CGRect,
        endFrame: CGRect,
        bubbleSize: CGSize,
        displaySize: CGSize
    ) -> Result {
        // The corridor the gesture occupies: both anchors and the span between
        // them, treated as one region to avoid.
        let corridor = startFrame.union(endFrame)

        let candidates: [(side: Side, frame: CGRect)] = [
            (.above, CGRect(
                x: centredX(on: corridor, bubbleSize: bubbleSize, displaySize: displaySize),
                y: corridor.minY - gap - bubbleSize.height,
                width: bubbleSize.width, height: bubbleSize.height)),
            (.below, CGRect(
                x: centredX(on: corridor, bubbleSize: bubbleSize, displaySize: displaySize),
                y: corridor.maxY + gap,
                width: bubbleSize.width, height: bubbleSize.height)),
            (.leftOf, CGRect(
                x: corridor.minX - gap - bubbleSize.width,
                y: centredY(on: corridor, bubbleSize: bubbleSize, displaySize: displaySize),
                width: bubbleSize.width, height: bubbleSize.height)),
            (.rightOf, CGRect(
                x: corridor.maxX + gap,
                y: centredY(on: corridor, bubbleSize: bubbleSize, displaySize: displaySize),
                width: bubbleSize.width, height: bubbleSize.height)),
        ]

        // Every candidate is pulled on screen first, so scoring compares what
        // would actually be drawn rather than an off-screen ideal.
        let scored = candidates
            .map { candidate -> (side: Side, frame: CGRect, cost: CGFloat) in
                let onScreen = clampOnScreen(candidate.frame, displaySize: displaySize)
                return (candidate.side, onScreen, obstruction(
                    of: onScreen, startFrame: startFrame, endFrame: endFrame
                ))
            }

        // `min(by:)` keeps the first of equal costs, and the array is already in
        // preference order, so a clear placement still lands above the target.
        let best = scored.min { $0.cost < $1.cost } ?? scored[0]
        return Result(frame: best.frame, side: best.side)
    }

    /// How much of the gesture a candidate would cover: the two anchors count
    /// fully, and the path between them counts as sampled points so a bubble
    /// straddling a long diagonal is penalised proportionally.
    private static func obstruction(
        of frame: CGRect,
        startFrame: CGRect,
        endFrame: CGRect
    ) -> CGFloat {
        var cost = frame.intersection(startFrame).area + frame.intersection(endFrame).area

        // Anchors matter more than the line: covering the grab point is worse
        // than clipping a dash halfway along.
        cost *= 4

        let start = CGPoint(x: startFrame.midX, y: startFrame.midY)
        let end = CGPoint(x: endFrame.midX, y: endFrame.midY)
        let samples = 24
        for step in 0...samples {
            let t = CGFloat(step) / CGFloat(samples)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            if frame.contains(point) { cost += 200 }
        }
        return cost
    }

    private static func clampOnScreen(_ frame: CGRect, displaySize: CGSize) -> CGRect {
        CGRect(
            x: clamp(frame.minX,
                     min: margin,
                     max: max(margin, displaySize.width - frame.width - margin)),
            y: clamp(frame.minY,
                     min: margin,
                     max: max(margin, displaySize.height - frame.height - margin)),
            width: frame.width,
            height: frame.height
        )
    }

    private static func centredX(
        on frame: CGRect, bubbleSize: CGSize, displaySize: CGSize
    ) -> CGFloat {
        clamp(frame.midX - bubbleSize.width / 2,
              min: margin,
              max: max(margin, displaySize.width - bubbleSize.width - margin))
    }

    private static func centredY(
        on frame: CGRect, bubbleSize: CGSize, displaySize: CGSize
    ) -> CGFloat {
        clamp(frame.midY - bubbleSize.height / 2,
              min: margin,
              max: max(margin, displaySize.height - bubbleSize.height - margin))
    }

    /// - Parameters:
    ///   - targetFrame: the target, display-local.
    ///   - bubbleSize: the bubble's measured size.
    ///   - displaySize: the display's size in points.
    static func place(
        targetFrame: CGRect,
        bubbleSize: CGSize,
        displaySize: CGSize
    ) -> Result {
        // Vertical candidates, horizontally centred on the target then clamped.
        let centredX = clamp(
            targetFrame.midX - bubbleSize.width / 2,
            min: margin,
            max: max(margin, displaySize.width - bubbleSize.width - margin)
        )

        let aboveY = targetFrame.minY - gap - bubbleSize.height
        if aboveY >= margin {
            return Result(
                frame: CGRect(origin: CGPoint(x: centredX, y: aboveY), size: bubbleSize),
                side: .above
            )
        }

        let belowY = targetFrame.maxY + gap
        if belowY + bubbleSize.height <= displaySize.height - margin {
            return Result(
                frame: CGRect(origin: CGPoint(x: centredX, y: belowY), size: bubbleSize),
                side: .below
            )
        }

        // Horizontal candidates, vertically centred then clamped.
        let centredY = clamp(
            targetFrame.midY - bubbleSize.height / 2,
            min: margin,
            max: max(margin, displaySize.height - bubbleSize.height - margin)
        )

        let leftX = targetFrame.minX - gap - bubbleSize.width
        if leftX >= margin {
            return Result(
                frame: CGRect(origin: CGPoint(x: leftX, y: centredY), size: bubbleSize),
                side: .leftOf
            )
        }

        let rightX = targetFrame.maxX + gap
        if rightX + bubbleSize.width <= displaySize.width - margin {
            return Result(
                frame: CGRect(origin: CGPoint(x: rightX, y: centredY), size: bubbleSize),
                side: .rightOf
            )
        }

        // Nothing fits cleanly — a target nearly as large as the display. Place
        // it below and clamp inside; overlapping a target that big is
        // unavoidable, and staying on screen is what still makes it readable.
        let fallbackY = clamp(
            targetFrame.maxY + gap,
            min: margin,
            max: max(margin, displaySize.height - bubbleSize.height - margin)
        )
        return Result(
            frame: CGRect(origin: CGPoint(x: centredX, y: fallbackY), size: bubbleSize),
            side: .below
        )
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, lower), upper)
    }
}

private extension CGRect {
    /// Zero for a null rect, which is what `intersection` returns when two
    /// frames do not meet.
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
}
