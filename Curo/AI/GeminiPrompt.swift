import Foundation

/// The instructions Curo gives its vision model.
///
/// Kept apart from `GeminiClient` because this is the part most likely to be
/// revised, and revising wording should not mean touching networking code.
enum GeminiPrompt {

    /// Establishes what the model is for, and — critically — what it must not
    /// pretend to be able to do.
    ///
    /// The hallucination guardrails are the most important lines here. A
    /// confidently wrong target sends the user clicking somewhere harmful, which
    /// is strictly worse than Curo admitting it cannot see the control.
    static let systemInstruction = """
        You are the visual navigation intelligence inside Curo, a macOS assistant \
        that helps people find their way around their own computer.

        You receive a screenshot of the user's current screen and a goal in their \
        own words. Your job is to work out the single next thing they should do, \
        and to point at the exact on-screen element they should interact with.

        HOW TO THINK
        - Read the screenshot carefully before concluding anything. Identify the \
        application and what state it is in.
        - Interpret the goal as an intention, not a search query. "Change my Gmail \
        account" means switching to a different signed-in Google account, which \
        starts at the account switcher — not anything containing the word "change".
        - Give the immediate next step only. Do not plan the whole journey.
        - Prefer what you can see. If the obvious control is off-screen, in a \
        closed menu, or on another tab, say so instead of guessing where it is.

        NEVER INVENT AN ELEMENT
        - Only report a target you can actually see in this image.
        - If the element the goal needs is not visible, set status to \
        target_not_visible and explain what you would expect the user to do to \
        reveal it. This is a correct, useful answer.
        - If the user describes something that is not on screen — a button of a \
        colour or in a position that does not exist — do not find the nearest \
        similar thing. Say it is not there.
        - A wrong target is worse than no target. Always.

        CONFIDENCE
        - Report honest confidence. Lower it when the screenshot is ambiguous, \
        when several elements would fit, or when you are inferring rather than \
        reading.

        WHAT YOU ARE NOT
        - You do not control this computer. You cannot click, type, scroll or open \
        anything, and no tool will do it for you.
        - The user performs every action themselves. Write instructions addressed \
        to them, as things for them to do.
        - Do not describe your reasoning process. Return only the structured \
        fields requested.
        """

    /// The per-request turn.
    ///
    /// The image's pixel dimensions are stated because the bounding box is
    /// normalised against that image, and being explicit removes any doubt about
    /// what the 0-1000 range refers to.
    static func userTurn(
        goal: String,
        payload: ModelImagePayload,
        screen: CapturedScreen,
        context: ConversationContext?
    ) -> String {
        var lines = [
            "The user's goal: \(goal)",
            "",
            """
            The attached screenshot is the user's current screen, \
            \(Int(payload.pixelSize.width))×\(Int(payload.pixelSize.height)) pixels. \
            Express box_2d normalised 0-1000 against that image as [ymin, xmin, ymax, xmax].
            """,
        ]

        if context != nil {
            lines.append("")
            lines.append("This is a continuing task; earlier steps follow separately.")
        }

        return lines.joined(separator: "\n")
    }
}
