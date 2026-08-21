import CoreGraphics
import Foundation

/// A vision model's reading of one screen, in Curo's own vocabulary.
///
/// Deliberately provider-neutral: nothing here names a vendor. The adapter
/// translates its wire format into this type, so swapping the model — or moving
/// behind a server-side proxy — changes one file and leaves the rest of Curo
/// untouched.
struct ScreenAnalysis: Equatable {

    /// Where the user's *goal* stands, judged against the current screen.
    ///
    /// This is the closed loop's pivot. Curo does not decide a task is finished
    /// because a click landed on a target — a click only means the screen may
    /// have changed. The next screenshot, read by the model, is what decides.
    enum TaskState: String, Equatable {
        /// The goal is not yet achieved and a further user action is needed.
        case needsAction = "needs_action"
        /// The screen shows the goal accomplished. The session ends.
        case completed
        /// The goal cannot progress from here — the control needed is not
        /// visible, or something is in the way. **A correct answer**, and far
        /// better than inventing a target.
        case blocked
        /// The screen or the goal is too ambiguous to act on.
        case uncertain
    }

    /// How the previous guided action actually turned out.
    ///
    /// Curo tells the user what to do; it never learns what they *did* except by
    /// looking at the next screen. This records what the model saw when it
    /// looked — whether the effect it predicted happened, or whether the screen
    /// went somewhere else and the plan had to be rebuilt.
    ///
    /// Deliberately **not** a task state. `needs_action` is the right answer
    /// whether the user followed the instruction or wandered into Settings; what
    /// differs is only how the next step was arrived at. Keeping that separate
    /// avoids multiplying states for something the user never needs to see.
    enum PreviousOutcome: String, Equatable {
        /// The screen changed the way the previous step predicted.
        case asExpected = "as_expected"
        /// It did not — the action failed, or the user went somewhere else, or
        /// something appeared in the way. The next step was re-planned from
        /// what is actually on screen.
        case unexpected
    }

    let taskState: TaskState

    /// What is on screen right now, in a sentence.
    let screenSummary: String

    /// What the model believes the user is ultimately trying to achieve.
    let goalInterpretation: String

    /// The single next step. Absent unless `taskState` is `needsAction`.
    ///
    /// One step at a time, deliberately: a numbered plan would be a tutorial,
    /// and would go stale the moment the interface did something unexpected.
    let nextStep: NextStep?

    /// The model's own uncertainty signal, 0…1. A signal, never ground truth.
    let confidence: Double

    /// Explanation shown when there is no step — why progress stopped, or what
    /// is ambiguous.
    let message: String?

    let modelIdentifier: String
    let duration: TimeInterval

    /// How the previous guided action turned out, or `nil` on a task's first
    /// analysis when there is nothing yet to judge.
    ///
    /// Reported for diagnostics only. Nothing branches on it — the model has
    /// already re-planned by the time this arrives, and treating it as control
    /// flow would be the "if X then Y" scripting this design avoids. Declared
    /// last, with a default, so every existing construction site keeps working.
    let previousOutcome: PreviousOutcome?

    init(
        taskState: TaskState,
        screenSummary: String,
        goalInterpretation: String,
        nextStep: NextStep?,
        confidence: Double,
        message: String?,
        modelIdentifier: String,
        duration: TimeInterval,
        previousOutcome: PreviousOutcome? = nil
    ) {
        self.taskState = taskState
        self.screenSummary = screenSummary
        self.goalInterpretation = goalInterpretation
        self.nextStep = nextStep
        self.confidence = confidence
        self.message = message
        self.modelIdentifier = modelIdentifier
        self.duration = duration
        self.previousOutcome = previousOutcome
    }

    struct NextStep: Equatable {
        /// Phrased for a human to carry out. Curo never performs it.
        let instruction: String

        /// How the user should interact with `target`.
        ///
        /// Describes the action; it does not enable one. Defaults to `.click`,
        /// so a provider that says nothing — or an older stored response —
        /// behaves exactly as it did before this existed.
        let interaction: Interaction

        /// Where to look. Absent when a step was described but nothing specific
        /// could be pointed at.
        ///
        /// For a `.drag`, this is where the gesture **begins** — the handle or
        /// item the user grabs.
        let target: ScreenTarget?

        /// Where a `.drag` should be released.
        ///
        /// `nil` for every other interaction, and `nil` for a drag whose
        /// destination the model could not identify — in which case Curo shows
        /// ordinary guidance rather than inventing somewhere to point. A
        /// destination is a *place*, not necessarily a control: "the bottom edge
        /// of A20" is a valid answer and nothing there is clickable.
        let endTarget: ScreenTarget?

        /// What the screen should look like once the user has done this.
        ///
        /// A sentence, not a state machine. "image.png should leave Downloads
        /// and appear in Pictures" is the whole representation — deliberately
        /// semantic, because the next turn hands it back to a model that can
        /// already read a screen, and a structured predicate would only be a
        /// worse description of the same thing.
        ///
        /// It exists because Curo was misreading consequences: told to drag a
        /// file out of a folder, it saw the file gone from that folder and
        /// concluded the task had failed, when disappearance was exactly what
        /// success looks like. Carrying the expectation forward turns the next
        /// screen from "an unfamiliar screen" into "the result of what they just
        /// did".
        ///
        /// A hypothesis, never a verdict: nothing in Curo treats a matching
        /// screen as automatic completion. Only the next analysis decides.
        let expectedEffect: String?

        init(
            instruction: String,
            interaction: Interaction = .default,
            target: ScreenTarget?,
            endTarget: ScreenTarget? = nil,
            expectedEffect: String? = nil
        ) {
            self.instruction = instruction
            self.interaction = interaction
            self.target = target
            self.endTarget = endTarget
            self.expectedEffect = expectedEffect
        }
    }

    /// Whether Curo should present this as confident guidance.
    ///
    /// Uncertain results still reach the user — as an explanation rather than as
    /// direction — but must not be dressed up as certainty.
    func isActionable(threshold: Double) -> Bool {
        taskState == .needsAction && confidence >= threshold && nextStep?.target != nil
    }

    /// Whether the session should end after this analysis.
    var isTerminal: Bool {
        taskState == .completed || taskState == .blocked
    }
}
