import Foundation

/// Everything Curo tells the user about what it does with their screen.
///
/// ## Why this is one file rather than strings in three views
///
/// Privacy copy is the one part of the interface where being *slightly* wrong is
/// a serious defect rather than a rough edge. Scattered across onboarding,
/// settings and a menu tooltip, three sentences drift apart, and the day one of
/// them says something the implementation no longer guarantees is the day Curo
/// is lying to its user. Collected here, they can be read together in ten
/// seconds and asserted against in tests.
///
/// ## The standard every line has to meet
///
/// Each claim below is a statement about the implementation, and each one is
/// true of the code as written:
///
/// - During a task, AX and low-resolution local frames detect changes.
/// - Semantic UI context and necessary still images may be sent to OpenAI.
/// - No video stream is sent; idle or paused Curo observes nothing.
/// - *"isn't saved"* — nothing writes an image to disk anywhere in the app; a
///   capture lives in memory for one request.
///
/// What is deliberately **absent** is as important: no "100% private", no "your
/// data never leaves your Mac", no "completely secure". Curo sends screenshots
/// to a third party. A privacy notice that opened with a reassurance would be
/// worse than none.
enum PrivacyCopy {

    /// Why Curo is asking for Screen Recording, shown at the permission step.
    static let whyScreenAccess =
        "Curo needs to see your screen so it can point you to the right place."

    /// The heart of it: what happens, when, and where it goes. Three short
    /// sentences in the order a user would ask them.
    static let howItWorks =
        "When you ask for help, Curo sends relevant interface labels and, when needed, a screen image to OpenAI. "
        + "During your task, it observes interface changes and low-resolution frames locally to wait for the screen to settle. "
        + "Video is never sent, and screen images aren't saved by Curo. OpenAI's data policies apply to what is sent."

    /// The shorter form, for the Settings pane where space is tighter.
    static let settingsSummary =
        "Curo sends relevant interface labels and, when needed, a screen image to OpenAI for analysis. "
        + "During a task it observes changes locally; video is never sent. "
        + "It does not capture while idle or paused. Screen images aren't saved by Curo. OpenAI's data policies apply to what is sent."

    /// What pausing actually does. Phrased as what Curo stops doing, not as a
    /// guarantee about macOS: pausing does not revoke the system permission, and
    /// implying it did would be exactly the kind of overclaim this file exists
    /// to prevent.
    static let pauseExplanation =
        "Curo stops new captures and requests, and cancels work in progress. Data already sent cannot be recalled."

    /// Where the key lives, for the Settings key row.
    static let keyHandling =
        "Curo never displays a saved key. OpenAI usage is billed to your own OpenAI account."

    /// Claims Curo must never make, because they are not true of it.
    ///
    /// Read by a test rather than by any view. Keeping the list next to the copy
    /// means a future edit that reaches for one of these phrases fails a test in
    /// the same file it was written in.
    static let forbiddenClaims = [
        "never leaves your mac",
        "100% private",
        "completely secure",
        "fully private",
        "processed locally",
        "everything is processed on your mac",
        "we don't collect",
        "end-to-end encrypted",
        "anonymous",
    ]

    /// Every user-facing string here, for the test that checks all of them.
    static let allUserFacing = [
        whyScreenAccess, howItWorks, settingsSummary, pauseExplanation, keyHandling,
    ]
}
