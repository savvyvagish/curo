import Foundation

/// The schema OpenAI must satisfy, built for **strict** structured outputs.
///
/// Deliberately not a copy of the Gemini schema. OpenAI's strict mode imposes
/// three rules Gemini's schema breaks:
///
/// 1. `additionalProperties: false` on **every** object.
/// 2. **Every** property must appear in `required` — omission is not allowed.
/// 3. Optionality is therefore expressed as a nullable union (`["object",
///    "null"]`), not by leaving a field out.
///
/// So `next_step`, `target` and `message` — genuinely optional in Curo's model —
/// are required-but-nullable here, and the adapter maps `null` back to Swift's
/// `nil`.
///
/// The coordinate format also differs. Gemini has a trained native box
/// convention worth requesting; OpenAI does not, so this schema asks for Curo's
/// internal contract directly — `x`, `y`, `width`, `height` as fractions 0–1,
/// x-first, origin top-left. Here the schema *is* the specification.
enum OpenAIScreenAnalysisSchema {

    static let name = "screen_analysis"

    /// One anchor on screen: the shared shape behind both `target` and
    /// `end_target`.
    ///
    /// Factored so the two cannot drift apart. A drag's start and destination
    /// must speak the **same** coordinate contract — same fractions, same
    /// origin, same axes — because both travel through exactly the same mapper
    /// afterwards. Two near-identical inline copies would be an invitation for
    /// one to acquire a stray convention.
    private static func anchor(description: String) -> JSONSchema {
        .object(
            properties: [
                "label": .string(
                    description: "Short name of the place, e.g. 'Google profile picture'."
                ),
                "semantic_description": .string(
                    description: """
                        How to recognise this place visually, so it can be found again if \
                        the screen shifts.
                        """
                ),
                "x": .number(
                    description: "Left edge as a fraction of image width, 0.0 = far left.",
                    minimum: 0, maximum: 1
                ),
                "y": .number(
                    description: "Top edge as a fraction of image height, 0.0 = very top.",
                    minimum: 0, maximum: 1
                ),
                "width": .number(
                    description: "Width as a fraction of image width.",
                    minimum: 0, maximum: 1
                ),
                "height": .number(
                    description: "Height as a fraction of image height.",
                    minimum: 0, maximum: 1
                ),
            ],
            required: ["label", "semantic_description", "x", "y", "width", "height"],
            description: description,
            additionalProperties: false,
            nullable: true
        )
    }

    static let schema = JSONSchema.object(
        properties: [
            "task_state": .stringEnum(
                values: ["needs_action", "completed", "blocked", "uncertain"],
                description: """
                    Judge the ORIGINAL GOAL against this screen. Decide completed FIRST, \
                    before looking for anything to click. \
                    completed: this screen already shows the goal accomplished. next_step \
                    MUST be null. Choose this even when a plausible control is visible — \
                    something clickable being on screen is not evidence the goal is \
                    unfinished. \
                    needs_action: the goal is genuinely not yet achieved AND you can see the \
                    next control the user should use. \
                    blocked: the goal cannot progress from here, because the control needed \
                    is not visible or something is in the way. next_step MUST be null. Use \
                    this rather than guessing at an element. \
                    uncertain: the screen or goal is too ambiguous to act on.
                    """
            ),
            "previous_outcome": .stringEnum(
                values: ["as_expected", "unexpected"],
                description: """
                    Only when you were told about a previous action: did the screen change the \
                    way that action predicted? \
                    as_expected: it did, and you are continuing the plan. \
                    unexpected: it did not — the action had no effect, or the user did \
                    something else, or a dialog appeared, or the application moved somewhere \
                    you did not predict — so you re-planned from what is actually on screen. \
                    null when there was no previous action. This is a note about what you \
                    observed; it does not change what task_state should be.
                    """,
                nullable: true
            ),
            "screen_summary": .string(
                description: "One sentence describing what application and screen is visible."
            ),
            "goal_interpretation": .string(
                description: "One sentence restating what the user is ultimately trying to accomplish."
            ),
            "next_step": .object(
                properties: [
                    "instruction": .string(
                        description: """
                            One short sentence telling the user what to do, addressed to them \
                            and phrased as a physical action. You are not performing this \
                            yourself. This is one human INTERACTION, which need not be a single \
                            click: "Click your profile picture in the top-right corner.", \
                            "Drag the fill handle from A1 down to A20.", "Select all the files \
                            from the Edit menu." Prefer the efficient interaction over a \
                            sequence of small ones. When the action is a drag or a range \
                            selection, name both where it starts and where it ends here.
                            """
                    ),
                    "interaction": .stringEnum(
                        values: Interaction.allCases.map(\.rawValue),
                        description: """
                            HOW the user should interact with the target, and it must match \
                            the instruction's own verb. \
                            click: click or tap it. \
                            drag: press and hold it and move to the place the instruction \
                            names. \
                            type: enter text into it. \
                            select: select or highlight it. \
                            inspect: read or confirm what it shows, changing nothing. \
                            Choose what the visible interface actually supports — never drag \
                            merely because dragging would be quicker.
                            """
                    ),
                    "target": anchor(
                        description: """
                            The element the instruction refers to. When task_state is \
                            needs_action this MUST NOT be null — an instruction Curo cannot point \
                            at is useless to the user, so if you cannot see the element, choose \
                            blocked instead of needs_action. Where the instruction describes a \
                            drag or a range selection, this is the thing the user must grab \
                            FIRST — the fill handle, the first cell, the slider knob — never the \
                            destination and never the whole range.
                            """
                    ),
                    "expected_effect": .string(
                        description: """
                            One sentence describing how the screen should differ once the user \
                            has carried out this instruction — what should appear, disappear, \
                            open, close, or change. Curo hands this back to you on the next \
                            screen so you can judge whether it happened. \
                            Say what genuinely follows from the action: "image.png should leave \
                            Downloads and appear in Pictures", "the account menu should open", \
                            "the page should show the signed-in state". Include the \
                            disappearance when something is moved, deleted, sent or closed — \
                            that is the part most easily mistaken for failure later.
                            """,
                        nullable: true
                    ),
                    "end_target": anchor(
                        description: """
                            Where a drag should be RELEASED. Non-null only when interaction is \
                            drag; null for click, type, select and inspect. \
                            This is a place, not necessarily a control — "the bottom-right corner \
                            of cell A20" or "the 70% position on the slider track" are valid, and \
                            nothing there needs to be clickable. \
                            It must be visible on THIS screen. If you cannot determine the \
                            destination reliably, leave it null and say so, or choose blocked — \
                            never estimate coordinates for somewhere you cannot see, because Curo \
                            will draw a path to whatever you return.
                            """
                    ),
                ],
                // Strict mode requires every property here, `interaction`
                // included — it is not optional on the wire even though Curo's
                // model defaults it.
                required: ["instruction", "interaction", "target", "end_target", "expected_effect"],
                description: """
                    MUST be null unless task_state is needs_action. A completed or blocked \
                    goal has no next step, however tempting a nearby control looks.
                    """,
                additionalProperties: false,
                nullable: true
            ),
            "confidence": .number(
                description: """
                    0.0-1.0. How certain you are that the identified element is correct and \
                    the step advances the goal. Be honest: a low score is more useful than \
                    an overstated one.
                    """,
                minimum: 0, maximum: 1
            ),
            "message": .string(
                description: """
                    When task_state is not needs_action, explain plainly why — what is \
                    missing, already done, or unclear. null otherwise.
                    """,
                nullable: true
            ),
        ],
        required: [
            "task_state", "previous_outcome", "screen_summary", "goal_interpretation",
            "next_step", "confidence", "message",
        ],
        additionalProperties: false
    )
}
