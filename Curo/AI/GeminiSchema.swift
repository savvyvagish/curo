import Foundation

/// The schema Gemini must satisfy when analysing a screen.
///
/// Every field is described in the schema itself, because those descriptions are
/// part of the prompt as far as the model is concerned — they do more to shape
/// the answer than the same words in the system instruction would.
enum ScreenAnalysisSchema {

    static let schema = JSONSchema.object(
        properties: [
            "task_state": .stringEnum(
                values: ["needs_action", "completed", "blocked", "uncertain"],
                description: """
                    Judge the ORIGINAL GOAL against this screen. \
                    needs_action: not yet achieved, and you can see the next control. \
                    completed: this screen shows the goal accomplished — no next_step. \
                    blocked: cannot progress from here; the control is not visible. Use this \
                    rather than guessing. \
                    uncertain: too ambiguous to act on.
                    """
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
                            and phrased as a physical action, e.g. "Click your profile picture \
                            in the top-right corner." You are not performing this yourself.
                            """
                    ),
                    "target": .object(
                        properties: [
                            "label": .string(
                                description: "Short name of the element, e.g. 'Google profile picture'."
                            ),
                            "semantic_description": .string(
                                description: """
                                    How to recognise this element visually, so it can be found \
                                    again if the screen shifts.
                                    """
                            ),
                            "box_2d": .array(
                                items: .integer(),
                                description: """
                                    Bounding box of the element as [ymin, xmin, ymax, xmax], \
                                    normalised 0-1000 relative to the image.
                                    """,
                                minItems: 4,
                                maxItems: 4
                            ),
                        ],
                        required: ["label", "semantic_description", "box_2d"],
                        description: "Omit entirely unless the element is genuinely visible in the image."
                    ),
                ],
                required: ["instruction"],
                description: "Omit unless task_state is needs_action."
            ),
            "confidence": .number(
                description: """
                    0.0-1.0. How certain you are that the identified element is correct and \
                    the step advances the goal. Be honest: a low score is more useful than \
                    an overstated one.
                    """,
                minimum: 0,
                maximum: 1
            ),
            "message": .string(
                description: """
                    When task_state is not needs_action, explain plainly why. Empty otherwise.
                    """
            ),
        ],
        required: ["task_state", "screen_summary", "goal_interpretation", "confidence"]
    )
}
