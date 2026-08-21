import Foundation
import Testing

@testable import Curo

/// Curo's orb is the one element that carries every state, so what it must
/// guarantee is coverage: no state it cannot express, and no state that is
/// visible only as motion.
@Suite("Curo orb")
struct CuroOrbTests {

    private let everyMode: [CuroOrb.Mode] = [.idle, .typing, .analysing, .waiting, .completed]

    @Test("Every mode announces itself to assistive technology")
    func everyModeIsDescribed() {
        // Motion is how a sighted user reads the orb's state. A VoiceOver user
        // gets none of it, so the orb must never be the only channel — each mode
        // needs a distinct sentence, not a shared "Curo".
        let descriptions = everyMode.map(\.accessibilityDescription)
        #expect(descriptions.allSatisfy { !$0.isEmpty })
        #expect(Set(descriptions).count == everyMode.count,
                "two modes are indistinguishable to VoiceOver")
    }

    @Test("Only genuine work makes the interior move")
    func onlyWorkFlows() {
        // Motion that runs when nothing is happening stops meaning anything —
        // which is the whole reason the previous analysing animation had to go.
        for mode in everyMode {
            #expect(mode.isFlowing == (mode == .analysing),
                    "\(mode) should not be flowing")
        }
    }

    @Test("The orb is still when there is nothing to wait for")
    func breathIsReserved() {
        // Idle is the resting state: Curo summoned, no task. Completed is the
        // last beat before withdrawing. Neither is waiting on anything, so
        // neither breathes.
        #expect(!CuroOrb.Mode.idle.breathes)
        #expect(!CuroOrb.Mode.completed.breathes)
        #expect(CuroOrb.Mode.typing.breathes)
        #expect(CuroOrb.Mode.waiting.breathes)
        #expect(CuroOrb.Mode.analysing.breathes)
    }

    @Test("Guidance modes map onto the same orb the user typed into")
    func guidanceModesMapToOrbModes() {
        // The orb on screen during guidance is the same presence that was at the
        // head of the command bar. If these ever stopped mapping, the user would
        // be tracking two different indicators through one task.
        #expect(GuidanceOverlayView.Mode.guiding.orbMode == .waiting)
        #expect(GuidanceOverlayView.Mode.analysing.orbMode == .analysing)
        #expect(GuidanceOverlayView.Mode.completed.orbMode == .completed)
    }
}

/// The command surface is one capsule whose width changes. These pin the
/// geometry that makes that read as a single object rather than a swap.
@Suite("Command surface geometry")
struct CommandSurfaceTests {

    @Test("The capsule is a circle at its collapsed width")
    func collapsedCapsuleIsACircle() {
        // The morph works only because the corner radius is exactly half the
        // height: at `height` wide the same shape *is* the orb. Any other radius
        // and collapsing would produce a lozenge, not a circle.
        #expect(CuroTheme.Command.cornerRadius == CuroTheme.Command.height / 2)
    }

    @Test("The surface is smaller than the capsule it replaced")
    func surfaceIsSmallerThanTheOldCapsule() {
        // The old bar was 560×76 and mostly empty space around a short sentence.
        #expect(CuroTheme.Command.height < 76)
        #expect(CuroTheme.Command.width >= 560 && CuroTheme.Command.width <= 680)
    }

    @Test("The orb fits its collapsed capsule with room to breathe")
    func orbFitsCollapsed() {
        // Collapsed, the capsule is a circle of `height` and the orb sits inside
        // it. Too small and it reads as an empty pill with a dot in it; too
        // large and the breath would clip against the edge.
        let breathing = CuroTheme.Orb.focused * (1 + CuroTheme.Orb.breathScale)
        #expect(breathing < CuroTheme.Command.height)
        #expect(CuroTheme.Orb.focused > CuroTheme.Command.height * 0.35,
                "the orb is lost inside its own capsule")
    }

    @Test("The window leaves room for the surface's shadow")
    func panelClearsTheShadow() {
        // The panel is transparent now, so anything drawn outside the content
        // bounds is clipped by the window rather than by the surface. Without
        // the inset the shadow would be sliced off square.
        #expect(CuroTheme.Metrics.panelWidth > CuroTheme.Command.width)
        #expect(CuroTheme.Metrics.panelHeight > CuroTheme.Command.height)
        #expect(CuroTheme.Command.shadowInset > 16)
    }

    @Test("The morph is quick enough to read as a response")
    func morphIsQuick() {
        // Long enough to be seen as one object opening, short enough that the
        // user is never waiting to type.
        #expect(CuroTheme.Command.morphDuration >= 0.2)
        #expect(CuroTheme.Command.morphDuration <= 0.45)
    }
}
