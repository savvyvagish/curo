import Foundation

/// The minimum history needed for a task that spans several screens.
///
/// Deliberately small. Curo does not yet run multi-step tasks, so a memory
/// system would be speculation; this carries just enough for a later phase to
/// tell the model "you already sent them here, and this is what happened".
///
/// **Never persisted.** Goals and observations describe the user's screen and
/// intent, so the context lives in memory for the duration of a task and is
/// discarded with it.
struct ConversationContext: Equatable {

    /// The user's original goal, unchanged across the task.
    let goal: String

    /// Prior turns, oldest first.
    private(set) var turns: [Turn]

    struct Turn: Equatable {
        /// What the model said was on screen at the time.
        let screenSummary: String
        /// The guidance the user was given.
        let instruction: String?
        let recordedAt: Date
    }

    /// Older turns are dropped rather than accumulating without limit: an
    /// unbounded history would grow every request's token cost for information
    /// that stops being relevant after a few screens.
    static let maxTurns = 6

    init(goal: String, turns: [Turn] = []) {
        self.goal = goal
        self.turns = turns
    }

    func appending(screenSummary: String, instruction: String?) -> ConversationContext {
        var updated = turns
        updated.append(Turn(screenSummary: screenSummary, instruction: instruction, recordedAt: Date()))
        if updated.count > Self.maxTurns {
            updated.removeFirst(updated.count - Self.maxTurns)
        }
        return ConversationContext(goal: goal, turns: updated)
    }

    /// A compact rendering for the prompt. Empty when this is the first screen.
    var promptSummary: String? {
        guard !turns.isEmpty else { return nil }
        return turns.enumerated().map { index, turn in
            let guidance = turn.instruction.map { " You told them: \($0)" } ?? ""
            return "Step \(index + 1): \(turn.screenSummary)\(guidance)"
        }
        .joined(separator: "\n")
    }
}
