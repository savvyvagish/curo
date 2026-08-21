import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// The task session model: identity, history, and the context sent to the model.
@Suite("Task session")
struct TaskSessionTests {

    @Test("The original goal never changes as steps accumulate")
    func goalIsStable() {
        var session = TaskSession(goal: "Help me change my Gmail account")
        session.recordStep(instruction: "Click your profile picture.", targetLabel: "Profile")
        session.recordAction(.clickedTarget)
        session.recordStep(instruction: "Select the account.", targetLabel: "Account")

        // The model needs the *why*, not the latest instruction: the account
        // menu matters because the goal was switching accounts.
        #expect(session.goal == "Help me change my Gmail account")
    }

    @Test("Each task gets a distinct identity")
    func distinctIdentities() {
        #expect(TaskSession(goal: "A").id != TaskSession(goal: "A").id)
    }

    @Test("Steps are numbered in order")
    func stepNumbering() {
        var session = TaskSession(goal: "Goal")
        #expect(session.stepNumber == 0)
        session.recordStep(instruction: "One", targetLabel: "A")
        #expect(session.stepNumber == 1)
        session.recordStep(instruction: "Two", targetLabel: "B")
        #expect(session.stepNumber == 2)
        #expect(session.steps.map(\.index) == [1, 2])
    }

    @Test("An action attaches to the current step")
    func actionAttachesToCurrentStep() {
        var session = TaskSession(goal: "Goal")
        session.recordStep(instruction: "Click it", targetLabel: "Thing")
        session.recordAction(.clickedTarget)
        #expect(session.steps.last?.userAction == .clickedTarget)
    }

    @Test("A click elsewhere is recorded, not discarded")
    func recordsClickElsewhere() {
        var session = TaskSession(goal: "Goal")
        session.recordStep(instruction: "Click it", targetLabel: "Thing")
        session.recordAction(.clickedElsewhere(CGPoint(x: 10, y: 20)))

        // Not an error to correct — the user may know something Curo does not,
        // and the next screen decides either way.
        #expect(session.steps.last?.userAction == .clickedElsewhere(CGPoint(x: 10, y: 20)))
        #expect(session.recentContext()?.contains("somewhere other than the target") == true)
    }

    @Test("A fresh session contributes no context")
    func noContextAtStart() {
        #expect(TaskSession(goal: "Goal").recentContext() == nil)
    }

    @Test("Only acted-on steps appear in context")
    func contextSkipsPendingSteps() {
        var session = TaskSession(goal: "Goal")
        session.recordStep(instruction: "Pending step", targetLabel: "A")
        // No action recorded yet — nothing has happened to describe.
        #expect(session.recentContext() == nil)
    }

    @Test("Context is bounded so cost cannot grow with task length")
    func contextIsBounded() {
        var session = TaskSession(goal: "Goal")
        for index in 1...10 {
            session.recordStep(instruction: "Step \(index)", targetLabel: "T\(index)")
            session.recordAction(.clickedTarget)
        }
        let context = try? #require(session.recentContext(limit: 3))
        // The newest steps are what still matter. Boundedness is asserted by
        // which steps appear, not by a line count — the latest step is now
        // rendered as a labelled block so its consequence can be verified.
        #expect(context?.contains("Step 10") == true)
        #expect(context?.contains("Step 8") == true)
        #expect(context?.contains("Step 7") == false, "older than the limit")
        #expect(context?.contains("Step 1:") == false)
    }
}

/// The analysis contract that drives the loop.
@Suite("Task state contract")
struct TaskStateTests {

    private func analysis(
        _ taskState: ScreenAnalysis.TaskState,
        confidence: Double = 0.9,
        hasTarget: Bool = true
    ) -> ScreenAnalysis {
        let target = hasTarget
            ? ScreenTarget(
                label: "T", semanticDescription: "D",
                normalizedBounds: CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1)
            )
            : nil
        return ScreenAnalysis(
            taskState: taskState,
            screenSummary: "A screen.",
            goalInterpretation: "A goal.",
            nextStep: ScreenAnalysis.NextStep(instruction: "Do it.", target: target),
            confidence: confidence, message: nil,
            modelIdentifier: "test", duration: 1
        )
    }

    @Test("Only needs_action with a located target is actionable")
    func actionability() {
        #expect(analysis(.needsAction).isActionable(threshold: 0.6))
        #expect(!analysis(.needsAction, confidence: 0.2).isActionable(threshold: 0.6))
        #expect(!analysis(.needsAction, hasTarget: false).isActionable(threshold: 0.6))
        #expect(!analysis(.completed).isActionable(threshold: 0.6))
        #expect(!analysis(.blocked).isActionable(threshold: 0.6))
    }

    @Test("Completed and blocked end the session; needs_action does not")
    func terminalStates() {
        #expect(analysis(.completed).isTerminal)
        #expect(analysis(.blocked).isTerminal)
        #expect(!analysis(.needsAction).isTerminal)
        // Uncertain is not terminal on its own — the coordinator decides.
        #expect(!analysis(.uncertain).isTerminal)
    }

    @Test("Task states round-trip through their wire values")
    func wireValues() {
        #expect(ScreenAnalysis.TaskState(rawValue: "needs_action") == .needsAction)
        #expect(ScreenAnalysis.TaskState(rawValue: "completed") == .completed)
        #expect(ScreenAnalysis.TaskState(rawValue: "blocked") == .blocked)
        #expect(ScreenAnalysis.TaskState(rawValue: "uncertain") == .uncertain)
        #expect(ScreenAnalysis.TaskState(rawValue: "guidance_available") == nil)
    }

    @Test("Clicking a target does not by itself mean the task is done")
    func clickIsNotCompletion() {
        // The distinction Phase 4 turns on: a click means the screen may have
        // changed, nothing more. Only an analysis of the NEW screen can say
        // `completed`, and that value can only come from the model.
        var session = TaskSession(goal: "Goal")
        session.recordStep(instruction: "Click Sign in", targetLabel: "Sign in")
        session.recordAction(.clickedTarget)

        // Nothing in the session can express completion.
        #expect(session.steps.last?.userAction == .clickedTarget)
        // Completion lives only in an analysis.
        #expect(analysis(.completed).taskState == .completed)
    }
}

/// Debounce: one physical click must not become several analyses.
@Suite("Click debounce")
struct ClickDebounceTests {

    @Test("The debounce window is long enough to absorb a double-click")
    func windowCoversDoubleClick() {
        // macOS double-click interval is ~0.5s at its longest default; the
        // window must be comfortably above a fast double-click's second event.
        #expect(ClickObserver.debounceInterval >= 0.25)
        #expect(ClickObserver.debounceInterval <= 1.0, "too long would drop deliberate clicks")
    }

    @Test("A fresh observer is not observing")
    func startsInactive() {
        let observer = ClickObserver()
        #expect(!observer.isObserving)
        #expect(observer.observedCount == 0)
    }

    @Test("Stopping an observer that never started is safe")
    func stopWhenNotStarted() {
        let observer = ClickObserver()
        observer.stop()
        #expect(!observer.isObserving)
    }
}
