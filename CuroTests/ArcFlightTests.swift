import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// The cursor's travel to its target.
///
/// Adapted from Clicky's bezier flight (MIT, github.com/farzaa/clicky), with the
/// timer replaced by SwiftUI interpolation and the rotation dropped.
@Suite("Arc flight")
struct ArcFlightTests {

    private let start = CGPoint(x: 100, y: 500)
    private let end = CGPoint(x: 900, y: 200)

    @Test("The flight begins at the start and lands exactly on the target")
    func endpointsAreExact() {
        // The landing point is the one that matters: the cursor's tip has to be
        // on the target when it arrives, not near it.
        let atStart = ArcFlight.point(from: start, to: end, progress: 0)
        let atEnd = ArcFlight.point(from: start, to: end, progress: 1)

        #expect(abs(atStart.x - start.x) < 0.001)
        #expect(abs(atStart.y - start.y) < 0.001)
        #expect(abs(atEnd.x - end.x) < 0.001)
        #expect(abs(atEnd.y - end.y) < 0.001)
    }

    @Test("The path bows away from the straight line")
    func pathIsCurved() {
        let midway = ArcFlight.point(from: start, to: end, progress: 0.5)
        let straightMidpoint = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let deviation = hypot(midway.x - straightMidpoint.x, midway.y - straightMidpoint.y)

        // A straight slide reads as a jump; the bow is what makes it read as
        // travel. But it must stay modest, not loop across the screen.
        #expect(deviation > 4, "the path is effectively straight")
        #expect(deviation < 60, "the bow is too wide")
    }

    @Test("A vertical flight still curves")
    func verticalFlightCurves() {
        // Lifting the control point straight up would flatten this one into a
        // straight line, which is why the lift is perpendicular to travel.
        let top = CGPoint(x: 400, y: 100)
        let bottom = CGPoint(x: 400, y: 800)
        let midway = ArcFlight.point(from: top, to: bottom, progress: 0.5)
        #expect(abs(midway.x - 400) > 4, "a vertical flight collapsed to a straight line")
    }

    @Test("Motion eases in and out rather than running at constant speed")
    func easingIsSmooth() {
        // Smoothstep: the first and last tenths should cover less ground than
        // the middle tenth.
        func distance(_ a: Double, _ b: Double) -> CGFloat {
            let p1 = ArcFlight.point(from: start, to: end, progress: a)
            let p2 = ArcFlight.point(from: start, to: end, progress: b)
            return hypot(p2.x - p1.x, p2.y - p1.y)
        }
        let opening = distance(0.0, 0.1)
        let middle = distance(0.45, 0.55)
        let closing = distance(0.9, 1.0)

        #expect(middle > opening, "should accelerate out of the start")
        #expect(middle > closing, "should decelerate into the target")
    }

    @Test("Duration scales with distance but stays bounded")
    func durationIsBounded() {
        let hop = ArcFlight.duration(from: .zero, to: CGPoint(x: 40, y: 0))
        let sweep = ArcFlight.duration(from: .zero, to: CGPoint(x: 2400, y: 1200))

        #expect(hop < sweep, "a long flight should take longer than a short one")
        // Never long enough to be something the user waits out.
        #expect(hop >= 0.28)
        #expect(sweep <= 0.62)
    }

    @Test("A zero-length flight is safe")
    func degenerateFlightIsSafe() {
        let point = ArcFlight.point(from: start, to: start, progress: 0.5)
        #expect(abs(point.x - start.x) < 0.001)
        #expect(abs(point.y - start.y) < 0.001)
        #expect(ArcFlight.controlPoint(from: start, to: start) == start)
    }

    @Test("The flight carries the cursor's tip, not its centre")
    func flightCarriesTheTip() {
        // The arc is fed canvas centres derived from target points, so when
        // progress reaches 1 the tip is on the target — the same guarantee the
        // static placement makes.
        let target = CGPoint(x: 640, y: 360)
        let landed = ArcFlight.point(
            from: GuidanceCursorView.centre(forTarget: CGPoint(x: 100, y: 100)),
            to: GuidanceCursorView.centre(forTarget: target),
            progress: 1)

        let canvas = GuidanceCursorView.canvasSize
        let tipX = landed.x - canvas / 2 + GuidanceCursorView.tipFraction.x * canvas
        let tipY = landed.y - canvas / 2 + GuidanceCursorView.tipFraction.y * canvas
        #expect(abs(tipX - target.x) < 0.001)
        #expect(abs(tipY - target.y) < 0.001)
    }
}

/// Curo must not photograph its own guidance.
@Suite("Capture excludes Curo's own windows")
struct CaptureExclusionTests {

    private struct FakeWindow { let owner: String? }

    private func exclude(_ windows: [FakeWindow], own: String?) -> [FakeWindow] {
        ScreenCaptureService.windowsBelongingToCuro(
            windows, bundleIdentifier: own, identifierOf: \.owner)
    }

    @Test("Curo's own windows are excluded, the user's are kept")
    func excludesOnlyOwnWindows() {
        // Without this the model is shown Curo's own cursor, highlight and
        // bubble drawn over the interface it is being asked to read — Curo
        // restating its previous instruction on top of the screen it is
        // analysing, and sometimes covering the very control it names.
        let windows = [
            FakeWindow(owner: "com.apple.finder"),
            FakeWindow(owner: "com.curo.app"),
            FakeWindow(owner: "com.google.Chrome"),
            FakeWindow(owner: "com.curo.app"),
        ]
        let excluded = exclude(windows, own: "com.curo.app")
        #expect(excluded.count == 2)
        #expect(excluded.allSatisfy { $0.owner == "com.curo.app" })
    }

    @Test("An unknown own identifier excludes nothing")
    func unknownIdentifierExcludesNothing() {
        // The safe direction: a screenshot containing Curo's overlay is a
        // degraded analysis; excluding the user's windows would be a broken one.
        let windows = [FakeWindow(owner: "com.apple.finder"), FakeWindow(owner: nil)]
        #expect(exclude(windows, own: nil).isEmpty)
    }

    @Test("Windows with no owning application are never excluded")
    func unownedWindowsAreKept() {
        #expect(exclude([FakeWindow(owner: nil)], own: "com.curo.app").isEmpty)
    }
}
