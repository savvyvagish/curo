import CoreGraphics
import Foundation

/// One task Curo is helping with, from the goal to its conclusion.
///
/// In memory only, for the life of the task. Nothing is written to disk: the
/// goal and the steps describe what the user was doing on their own screen.
struct TaskSession: Identifiable, Equatable {

    /// Distinguishes this task from any other.
    ///
    /// Load-bearing rather than decorative. Every asynchronous request carries
    /// the id it was started for and is discarded if the id no longer matches,
    /// which is what stops this:
    ///
    /// ```
    /// task A starts → request A sent → user cancels → task B starts
    ///                                → request A returns → ignored ✓
    /// ```
    let id: UUID

    /// The user's own words, unchanged for the whole task.
    ///
    /// Re-sent with every analysis. Replacing it with the latest instruction
    /// would lose the *why* — the model needs to know the account menu matters
    /// because the goal was to switch accounts, not because a menu is open.
    let goal: String

    let startedAt: Date

    private(set) var steps: [Step]

    struct Step: Equatable {
        let index: Int
        let instruction: String
        let targetLabel: String
        /// How the user was asked to interact — a click and a drag have very
        /// different consequences, and the next turn needs to know which it was.
        let interaction: Interaction
        /// What the screen was expected to look like afterwards, if the model
        /// said. Carried forward so the next analysis can check it.
        let expectedEffect: String?
        /// Filled in once the user acts.
        var userAction: UserAction?
    }

    enum UserAction: Equatable {
        case observedStateChange
        /// The click landed inside the target Curo pointed at.
        case clickedTarget
        /// The click landed somewhere else. Not an error — the user may know
        /// something Curo does not, and the next screen decides either way.
        case clickedElsewhere(CGPoint)
    }

    init(goal: String, id: UUID = UUID(), startedAt: Date = Date()) {
        self.id = id
        self.goal = goal
        self.startedAt = startedAt
        self.steps = []
    }

    var stepNumber: Int { steps.count }

    mutating func recordStep(
        instruction: String,
        targetLabel: String,
        interaction: Interaction = .default,
        expectedEffect: String? = nil
    ) {
        steps.append(
            Step(
                index: steps.count + 1,
                instruction: instruction,
                targetLabel: targetLabel,
                interaction: interaction,
                expectedEffect: expectedEffect
            )
        )
    }

    mutating func recordAction(_ action: UserAction) {
        guard !steps.isEmpty else { return }
        steps[steps.count - 1].userAction = action
    }

    /// Recent history for the next prompt.
    ///
    /// Only the last few steps: the whole history would grow every request's
    /// cost for context that stops mattering once the screen has moved on.
    ///
    /// The most recent acted-on step is rendered in full — instruction,
    /// interaction and expected effect — because the screen being analysed is
    /// *its consequence*. Earlier steps stay one-liners; they are background,
    /// not the thing to verify.
    /// - Parameter limit: how many recent steps to mention at all. Two, because
    ///   the model needs the task's current state rather than its biography:
    ///   the step just taken (in full, so its consequence can be judged) and one
    ///   before it for orientation. Older steps stop being relevant the moment
    ///   the screen moves on, and every one of them is paid for on every request.
    func recentContext(limit: Int = 2) -> String? {
        let recent = steps.suffix(limit).filter { $0.userAction != nil }
        guard let latest = recent.last else { return nil }

        var lines: [String] = []

        let earlier = recent.dropLast()
        if !earlier.isEmpty {
            lines.append("Earlier steps:")
            lines += earlier.map { "  Step \($0.index): you said \"\($0.instruction)\" — \(described($0))." }
        }

        lines.append("The action the user has just taken:")
        lines.append("  Previous instruction: \(latest.instruction)")
        lines.append("  Previous interaction: \(latest.interaction.rawValue)")
        if let expectedEffect = latest.expectedEffect {
            lines.append("  Expected effect: \(expectedEffect)")
        }
        lines.append("  What was observed: \(described(latest))")

        return lines.joined(separator: "\n")
    }

    private func described(_ step: Step) -> String {
        switch step.userAction {
        case .observedStateChange:
            "the UI changed; verify the actual result rather than assuming the instruction succeeded"
        case .clickedTarget:
            "the user acted on the target Curo pointed at"
        case .clickedElsewhere:
            "the user acted somewhere other than the target Curo pointed at"
        case nil:
            "no action yet"
        }
    }
}
