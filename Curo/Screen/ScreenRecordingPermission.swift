import AppKit
import CoreGraphics

/// The Screen Recording permission that ScreenCaptureKit requires.
///
/// Two rules shape this type:
///
/// 1. **Never prompt just because Curo launched.** `status` uses
///    `CGPreflightScreenCaptureAccess`, which reports the current state without
///    showing anything. Only `requestIfNeeded()` can surface a system prompt,
///    and only a real capture attempt calls it.
///
/// 2. **Never spam the prompt.** macOS shows its dialog once per process; after
///    a denial it silently returns false forever. Curo records that it has asked
///    so it can send the user to System Settings instead of appearing to do
///    nothing.
enum ScreenRecordingPermission {

    enum Status: Equatable {
        /// macOS currently reports Screen Recording access; capture can still fail.
        case authorized
        /// Not granted, and Curo has not yet asked in this launch.
        /// Preflight cannot distinguish a past denial from never having asked.
        case notRequested
        /// Not granted after this launch requested access. This is not a
        /// complete TCC authorization status; System Settings is the recovery route.
        case denied
    }

    /// Whether the prompt has been triggered **in this launch**.
    ///
    /// Deliberately in memory, not `UserDefaults`. A persisted flag was the
    /// original design and it was wrong in a way that made Curo unusable:
    /// macOS identifies an app to TCC by its code signature, and an ad-hoc
    /// signed build gets a new cdhash on **every rebuild**. So a grant — or a
    /// denial — belongs to one specific build. Persisting "already asked" across
    /// builds meant one denial permanently suppressed the prompt for every
    /// future build, including brand-new identities that macOS would happily
    /// have prompted for.
    ///
    /// Nothing is lost by dropping it: macOS itself shows the dialog at most
    /// once per app identity and silently returns false thereafter, so the
    /// anti-spam guard this replaced was duplicating a system guarantee while
    /// breaking recovery.
    private nonisolated(unsafe) static var hasRequestedThisLaunch = false

    /// The current state. Never prompts.
    static var status: Status {
        if CGPreflightScreenCaptureAccess() { return .authorized }
        return hasRequestedThisLaunch ? .denied : .notRequested
    }

    /// Convenience for the UI, which only ever needs the yes/no.
    static var isAuthorized: Bool { status == .authorized }

    /// Asks macOS for access if it has never been asked before.
    ///
    /// - Returns: whether access is granted afterwards.
    ///
    /// Calling this when already denied is a no-op by design: macOS would show
    /// nothing, and re-invoking it would give the user no feedback at all.
    @discardableResult
    static func requestIfNeeded() -> Status {
        switch status {
        case .authorized:
            return .authorized

        case .denied:
            Log.screen.notice("Screen Recording denied for this build; System Settings is the only route")
            return .denied

        case .notRequested:
            Log.screen.info("Requesting Screen Recording permission")
            hasRequestedThisLaunch = true

            // Shows the system prompt for an identity macOS has not seen. For an
            // already-denied identity it returns false without showing anything,
            // which is why no separate anti-spam guard is needed.
            let granted = CGRequestScreenCaptureAccess()
            Log.screen.info("Screen Recording granted: \(granted, privacy: .public)")
            return granted ? .authorized : .denied
        }
    }

    /// Opens the exact System Settings pane where the user can grant access.
    static func openSystemSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}
