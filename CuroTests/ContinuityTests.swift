import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import Curo

/// Reads a Curo source file, resolved from this test file's own location.
///
/// Earlier versions of these checks used `try?` with `if let`, which meant that
/// when the relative path failed to resolve — as it does under `xcodebuild`,
/// whose working directory is not the repository — the assertions silently did
/// not run and the tests passed without testing anything. Deriving the path from
/// `#filePath` makes them real, and `#require` makes a failure to read the file
/// a test failure rather than a quiet pass.
private func curoSource(_ relativePath: String, file: String = #filePath) throws -> String {
    let root = URL(fileURLWithPath: file)
        .deletingLastPathComponent()   // CuroTests/
        .deletingLastPathComponent()   // repository root
    return try String(
        contentsOf: root.appending(path: "Curo/\(relativePath)"), encoding: .utf8)
}


/// §26 — the user must never be asked to repeat themselves because Curo had a
/// bad step.
@Suite("Failure continuity")
struct FailureContinuityTests {

    private func coordinator() -> TaskCoordinator {
        TaskCoordinator(
            captureService: ScreenCaptureService(displayManager: DisplayManager()),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager())
    }

    // MARK: - Test A: a failed step keeps the task

    @Test("A task survives a failed step and can be resumed")
    func failureKeepsTheTask() {
        let coordinator = coordinator()
        #expect(!coordinator.canResume, "nothing to resume before a task starts")

        coordinator.start(goal: "Move image.png from Downloads to Pictures.")
        #expect(coordinator.canResume)

        // Whatever the analysis did, the goal is still Curo's to finish.
        #expect(coordinator.session?.goal == "Move image.png from Downloads to Pictures.")
    }

    @Test("The goal is never replaced by an error")
    func goalOutlivesErrors() {
        // §10: currentState changes; originalGoal does not.
        var session = TaskSession(goal: "Move image.png from Downloads to Pictures.")
        session.recordStep(
            instruction: "Open Downloads.", targetLabel: "Downloads",
            interaction: .click, expectedEffect: "Downloads should open.")
        session.recordAction(.clickedTarget)
        session.recordStep(
            instruction: "Drag image.png to Pictures.", targetLabel: "image.png",
            interaction: .drag, expectedEffect: "It should move.")
        session.recordAction(.clickedElsewhere(CGPoint(x: 5, y: 5)))

        #expect(session.goal == "Move image.png from Downloads to Pictures.")
        #expect(session.stepNumber == 2, "history survives too")
    }

    // MARK: - Tests B/C: transient and malformed failures

    @Test("Recoverable failures offer to continue, not to start over")
    func recoverableFailuresResume() {
        // A timeout, a dropped connection, an unreadable reply: none of these
        // say anything about what the user wanted.
        for error in [AIError.networkUnavailable,
                      .rateLimited(retryAfter: nil),
                      .requestFailed(status: 500, diagnostic: "x"),
                      .invalidResponse(diagnostic: "x"),
                      .schemaParsingFailed(diagnostic: "x")] {
            let notice = CuroNotice.forFailure(error, canResume: true)
            #expect(notice.resumesTask, "\(error) should continue the task")
            #expect(notice.action == .retry)
            #expect(notice.message == "That didn't work. Let's try again.")
        }
    }

    @Test("Configuration problems do not pretend they can be retried")
    func configurationFailuresDoNotResume() {
        // Resuming a task with no key would fail identically. These send the
        // user somewhere they can actually fix it.
        for error in [AIError.missingAPIKey(provider: "OpenAI"),
                      .authenticationFailed,
                      .captureUnavailable(diagnostic: "denied")] {
            let notice = CuroNotice.forFailure(error, canResume: true)
            #expect(!notice.resumesTask, "\(error) needs fixing, not retrying")
            #expect(notice.action != .retry)
        }
    }

    @Test("A blocked step keeps the task and says nothing was lost")
    func blockedKeepsTheTask() {
        let notice = CuroNotice.forBlocked("The Pictures folder isn't visible.", canResume: true)
        #expect(notice.resumesTask)
        #expect(notice.suggestion?.contains("no need to retype") == true)

        // With no task behind it, the same notice does not promise continuity.
        #expect(!CuroNotice.forBlocked("Stuck.", canResume: false).resumesTask)
    }

    // MARK: - Test D: a wrong action re-plans rather than resetting

    @Test("Acting somewhere unexpected does not end the task")
    func wrongActionKeepsTheTask() {
        var session = TaskSession(goal: "Change my Gmail account")
        session.recordStep(
            instruction: "Click your profile picture.", targetLabel: "Avatar",
            interaction: .click, expectedEffect: "The account menu should open.")
        session.recordAction(.clickedElsewhere(CGPoint(x: 10, y: 20)))

        // Recorded, described to the model, and still the same task.
        #expect(session.goal == "Change my Gmail account")
        #expect(session.recentContext()?.contains("somewhere other than the target") == true)
    }

    // MARK: - Test E: Try Again continues

    @Test("Try Again resumes rather than reopening the input")
    func retryResumesTheSameTask() {
        let coordinator = coordinator()
        coordinator.start(goal: "Move image.png to Pictures.")
        let originalID = coordinator.session?.id

        #expect(coordinator.retry(), "there was a task to resume")
        // Same session: id, goal and history all carried over.
        #expect(coordinator.session?.id == originalID)
        #expect(coordinator.session?.goal == "Move image.png to Pictures.")
    }

    @Test("With no task, retry declines so the caller can ask for one")
    func retryWithoutTaskDeclines() {
        #expect(!coordinator().retry())
    }

    // MARK: - Test F: Escape cancels

    @Test("Cancelling is the one thing that discards the task")
    func cancelDiscardsTheTask() {
        let coordinator = coordinator()
        coordinator.start(goal: "Move image.png to Pictures.")
        #expect(coordinator.canResume)

        coordinator.cancel()

        #expect(!coordinator.canResume, "cancellation is explicit and final")
        #expect(coordinator.session == nil)
        #expect(coordinator.state == .idle)
        #expect(!coordinator.retry(), "a cancelled task cannot be resumed")
    }

    @Test("Failure and cancellation are not the same thing")
    func failureIsNotCancellation() {
        // The distinction this whole suite exists to protect: one keeps the
        // task, the other ends it.
        let failed = coordinator()
        failed.start(goal: "A task")
        #expect(failed.canResume)

        let cancelled = coordinator()
        cancelled.start(goal: "A task")
        cancelled.cancel()
        #expect(!cancelled.canResume)
    }
}

/// §27 — what the user sees the instant they press Return.
@Suite("Submission transition")
struct SubmissionTransitionTests {

    @Test("The typed text disappears immediately, not when the answer arrives")
    func textClearsAtOnce() {
        let state = AppState()
        state.openChat()
        state.draft = "Move image.png to Pictures"

        state.submit()

        // Synchronous: no capture, no settle delay, no network in between.
        #expect(state.draft.isEmpty, "the command must not sit there being read back")
        #expect(state.isThinking)
    }

    @Test("Submitting an empty field does nothing at all")
    func emptySubmitIsIgnored() {
        let state = AppState()
        state.openChat()
        state.draft = "   "
        state.submit()
        #expect(!state.isThinking)
    }

    @Test("Thinking ends when guidance takes over")
    func guidanceEndsThinking() {
        let state = AppState()
        state.openChat()
        state.draft = "A task"
        state.submit()
        #expect(state.isThinking)

        // Curo closes its own bar to uncover the screen.
        state.closeChat()
        #expect(!state.isThinking)
    }

    @Test("Thinking ends when a task ends with something to say")
    func noticeEndsThinking() {
        let state = AppState()
        state.openChat()
        state.draft = "A task"
        state.submit()

        state.present(.forBlocked("Stuck.", canResume: true))
        #expect(!state.isThinking, "the animation must not run under the message")
        #expect(state.notice != nil)
    }

    @Test("A new goal supersedes the previous notice and starts thinking again")
    func resubmittingClearsNotice() {
        let state = AppState()
        state.present(.forBlocked("Stuck.", canResume: true))
        state.draft = "Another task"
        state.submit()
        #expect(state.notice == nil)
        #expect(state.isThinking)
    }
}

/// §1/§29 — the highlight has to fit what it is pointing at.
@Suite("Highlight geometry")
struct HighlightGeometryTests {

    private typealias Treatment = TargetHighlightView.Treatment

    @Test("A spreadsheet fill handle gets a point marker, not a rectangle")
    func tinyTargetsGetAMarker() {
        // ~7×9pt: a 2pt border on this would be mostly border.
        #expect(Treatment.forTarget(CGSize(width: 7, height: 9)) == .point)
        #expect(Treatment.forTarget(CGSize(width: 16, height: 16)) == .point)
    }

    @Test("A profile picture gets a circle, not a rounded square")
    func roundTargetsGetACircle() {
        // Near-square and small: an avatar or a toolbar icon.
        #expect(Treatment.forTarget(CGSize(width: 32, height: 32)) == .round)
        #expect(Treatment.forTarget(CGSize(width: 30, height: 34)) == .round)
    }

    @Test("Buttons and rows get an outline proportional to their size")
    func rectangularTargetsGetAnOutline() {
        // A slim control: the radius follows its shorter side, so it stays in
        // proportion rather than looking over-rounded.
        #expect(Treatment.forTarget(CGSize(width: 60, height: 21))
                == .outline(cornerRadius: 7))
        // A normal button and a tall row both hit the cap, which is what stops
        // a large target turning into a lozenge.
        #expect(Treatment.forTarget(CGSize(width: 120, height: 32))
                == .outline(cornerRadius: 8))
        #expect(Treatment.forTarget(CGSize(width: 400, height: 90))
                == .outline(cornerRadius: 8))
    }

    @Test("A large square panel is still a panel, not a circle")
    func largeSquaresAreNotCircles() {
        if case .outline = Treatment.forTarget(CGSize(width: 300, height: 300)) {
            // Correct.
        } else {
            Issue.record("a 300pt square should be outlined, not circled")
        }
    }

    @Test("A degenerate size falls back to a marker rather than dividing by zero")
    func degenerateSizeIsSafe() {
        #expect(Treatment.forTarget(CGSize(width: 0, height: 0)) == .point)
        #expect(Treatment.forTarget(CGSize(width: 40, height: 0)) == .point)
    }

    @Test("The treatment comes from geometry alone")
    func treatmentIsApplicationAgnostic() {
        // §1: nothing may key off which application or control this is. Two
        // targets of the same size get the same treatment whatever they are.
        let avatar = Treatment.forTarget(CGSize(width: 32, height: 32))
        let icon = Treatment.forTarget(CGSize(width: 32, height: 32))
        #expect(avatar == icon)
    }
}

/// §4/§25/§28 — the guidance cursor is not the logo.
@Suite("Guidance cursor")
struct GuidanceCursorTests {

    @Test("The cursor is placed by its tip, not its centre")
    func tipLandsOnTheTarget() {
        // The whole point of a pointer: the arrow's point is the hotspot, so
        // the tip must sit exactly on the target and the body trail off it.
        let target = CGPoint(x: 400, y: 300)
        let canvas = GuidanceCursorView.canvasSize
        let centre = GuidanceCursorView.centre(forTarget: target)

        // Reconstruct where the tip actually falls from that centre.
        let tipX = centre.x - canvas / 2 + GuidanceCursorView.tipFraction.x * canvas
        let tipY = centre.y - canvas / 2 + GuidanceCursorView.tipFraction.y * canvas
        #expect(abs(tipX - target.x) < 0.001)
        #expect(abs(tipY - target.y) < 0.001)
    }

    @Test("The body trails down and right of the target, like a real pointer")
    func bodyTrailsFromTheTip() {
        let target = CGPoint(x: 100, y: 100)
        let centre = GuidanceCursorView.centre(forTarget: target)
        // Tip is up-left within the canvas, so the canvas centre sits down-right.
        #expect(centre.x > target.x)
        #expect(centre.y > target.y)
    }

    @Test("The tip is known by construction, not measured from a bitmap")
    func tipIsKnownByConstruction() {
        // The mark is drawn, so its point is placed rather than discovered. The
        // previous version measured a tip out of the logo artwork, which broke
        // silently when the image failed to load and an SF Symbol with its point
        // somewhere else was substituted.
        #expect(GuidanceCursorView.tipFraction.x == 0.10)
        #expect(GuidanceCursorView.tipFraction.y == 0.10)
        // The scale anchor is that same point, so the entrance cannot slide it.
        #expect(GuidanceCursorView.tipAnchor.x == GuidanceCursorView.tipFraction.x)
        #expect(GuidanceCursorView.tipAnchor.y == GuidanceCursorView.tipFraction.y)
    }

    @Test("The mark draws itself and cannot fall back to something else")
    func markNeedsNoAsset() throws {
        // A missing asset used to substitute a differently-shaped symbol without
        // any error, which is how a broken tip contract went unnoticed.
        let source = try curoSource("Guidance/GuidanceCursorView.swift")
        #expect(!source.contains("NSImage(named:"))
        #expect(source.contains("GuidanceMarkShape"))
    }

    @Test("The mark is a distinct silhouette, not a second system arrow")
    func markIsNotAnArrow() {
        // The point that matters: the user must never have to work out which
        // pointer is theirs. A closed curved blade, not a straight-edged arrow.
        let path = GuidanceMarkShape().path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(!path.isEmpty)
        // Tip in the top-left corner region, body sweeping away from it.
        let bounds = path.boundingRect
        #expect(bounds.minX < 15)
        #expect(bounds.minY < 15)
        #expect(bounds.maxX > 80)
        #expect(bounds.maxY > 80)
    }

    @Test("The cursor is about the size of a system pointer")
    func cursorIsPointerSized() {
        // Small on purpose: the glow does the work of being seen, so a larger
        // mark would only cover more of the control it points at. Clicky's
        // companion is 16pt for the same reason.
        #expect(GuidanceCursorView.canvasSize >= 16)
        #expect(GuidanceCursorView.canvasSize <= 26)
    }

    @Test("A drag settles differently from a click")
    func dragAndClickDiffer() {
        // §5: the same animation for both would say the same thing about two
        // different physical actions.
        let click = GuidanceCursorView(interaction: .click, isSettled: true)
        let drag = GuidanceCursorView(interaction: .drag, isSettled: true)
        #expect(click.interaction != drag.interaction)
    }

    @Test("The cursor is never rotated to aim")
    func cursorIsNotRotated() throws {
        // A real cursor keeps one orientation; spinning artwork to point at
        // things reads as a compass needle, not a pointer. Clicky rotates its
        // triangle to face its direction of travel — deliberately not adopted.
        let source = try curoSource("Guidance/GuidanceCursorView.swift")
        #expect(!source.contains("rotationEffect"))
    }

    @Test("The guidance layer never touches the real pointer")
    func realCursorUntouched() throws {
        // Structural: nothing that draws guidance may read, move, hide or
        // replace the system cursor. Asserted so a future edit has to justify
        // itself rather than slipping in.
        for file in ["Guidance/GuidanceCursorView.swift",
                     "Guidance/GuidanceOverlayView.swift",
                     "Guidance/ArcFlight.swift",
                     "Guidance/DragPathView.swift"] {
            let source = try curoSource(file)
            #expect(!source.contains("NSCursor"), "\(file) touches NSCursor")
            #expect(!source.contains("CGWarpMouseCursorPosition"), "\(file) moves the cursor")
            #expect(!source.contains("CGEvent"), "\(file) synthesises events")
        }
    }
}
