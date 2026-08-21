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
/// - *"only when you ask, and after each action"* — `TaskCoordinator` captures
///   on `start`, on an observed click, and on `revalidate`. There is no timer,
///   no polling and no screen-difference loop, so an idle Curo captures nothing.
/// - *"isn't continuously recorded"* — the same fact, said the way a user would
///   ask it. Curo takes still images at those moments and holds no video.
/// - *"sends the screen image ... to OpenAI"* — stated plainly rather than
///   softened. It is the one thing about Curo a user could be surprised by.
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
        "When you ask for help, Curo sends the screen image it needs to OpenAI for analysis. "
        + "It looks only when you ask, and once after each action you take during a task. "
        + "Your screen isn't continuously recorded, and screen images aren't saved."

    /// The shorter form, for the Settings pane where space is tighter.
    static let settingsSummary =
        "Curo sends the screen image needed for the current step to OpenAI for analysis. "
        + "It looks when you ask it to, and after each action you take during a task — "
        + "never in the background. Screen images aren't saved."

    /// What pausing actually does. Phrased as what Curo stops doing, not as a
    /// guarantee about macOS: pausing does not revoke the system permission, and
    /// implying it did would be exactly the kind of overclaim this file exists
    /// to prevent.
    static let pauseExplanation =
        "Curo stops capturing your screen and stops sending anything to OpenAI."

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
