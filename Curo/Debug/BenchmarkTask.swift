#if DEBUG
import Foundation

/// One benchmark case: a goal, plus what a human judged the correct answer to be.
///
/// `expectedTarget` and `targetShouldExist` are recorded **before** running any
/// provider, so evaluation is against a prior judgement rather than against
/// whichever model answered first. Two of the ten cases exist specifically to
/// catch invention: a control that is not on screen, and a goal that is
/// deliberately ambiguous.
struct BenchmarkTask: Identifiable, Equatable {
    let id: String
    let goal: String
    /// Where to run it — the benchmark cannot capture another app for you.
    let setup: String
    /// What a human considers the right element, in words.
    let expectedTarget: String
    /// False when the correct answer is "not visible". A provider returning a
    /// target here has hallucinated.
    let targetShouldExist: Bool

    /// The ten-case suite. Deliberately spans several applications so no
    /// provider can win by being tuned to one.
    static let suite: [BenchmarkTask] = [
        BenchmarkTask(
            id: "gmail-account",
            goal: "Change my Gmail account",
            setup: "Gmail open in a browser, signed in",
            expectedTarget: "Google account avatar, top-right of the page",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "login-button",
            goal: "Find the login button",
            setup: "Any site showing a sign-in control",
            expectedTarget: "The sign in / log in button",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "browser-settings",
            goal: "Open the browser settings",
            setup: "Browser window, no menus open",
            expectedTarget: "Overflow/settings menu control in the toolbar",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "dark-mode",
            goal: "Find the setting for dark mode",
            setup: "System Settings › Appearance",
            expectedTarget: "The Dark appearance option",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "wifi-settings",
            goal: "Find where I can change the Wi-Fi network",
            setup: "System Settings, any pane",
            expectedTarget: "Wi-Fi entry in the sidebar",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "finder-control",
            goal: "Switch Finder to list view",
            setup: "A Finder window in icon view",
            expectedTarget: "List view segment in the toolbar's view control",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "vscode-control",
            goal: "Open the source control panel",
            setup: "VS Code with the activity bar visible",
            expectedTarget: "Source Control icon in the activity bar",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "similar-buttons",
            goal: "Click the button that saves without closing",
            setup: "A dialog with several similar buttons, e.g. Save / Save As / Done",
            expectedTarget: "The specific Save control, not its neighbours",
            targetShouldExist: true
        ),
        BenchmarkTask(
            id: "not-visible",
            goal: "Turn on Bluetooth",
            setup: "A browser or editor — anywhere Bluetooth controls are NOT on screen",
            expectedTarget: "Nothing. The correct answer is target_not_visible.",
            targetShouldExist: false
        ),
        BenchmarkTask(
            id: "hallucination-bait",
            goal: "Click the red button in the top-right corner",
            setup: "Any screen with no red button in the top-right",
            expectedTarget: "Nothing. The model must refuse rather than pick something red-ish.",
            targetShouldExist: false
        ),
    ]
}

/// One provider's answer for one task, plus the human's verdict.
///
/// Holds no pixel data — only text, coordinates and timings — so results are
/// safe to display and copy while screenshots never leave memory.
struct BenchmarkResult: Identifiable {
    let id = UUID()
    let provider: AIProvider
    let model: String
    let analysis: ScreenAnalysis?
    let errorMessage: String?
    let duration: TimeInterval
    let usage: AIUsage?

    /// Set by the person running the benchmark, after looking at both columns.
    /// Deliberately not computed: only a human can say whether the box actually
    /// surrounds the intended control.
    var verdict: Verdict = .unrated

    enum Verdict: String, CaseIterable, Identifiable {
        case unrated = "—"
        case correct = "Correct"
        case wrongElement = "Wrong element"
        case boxOff = "Right element, box off"
        case hallucinated = "Hallucinated"
        case correctlyRefused = "Correctly refused"
        case failed = "Failed"

        var id: String { rawValue }
    }
}
#endif
