import AppKit

/// Watches for the moments when the screen Curo is guiding against stops being
/// the screen the user is looking at.
///
/// Curo's whole model is "the current screen is the source of truth". Three
/// system events quietly break that:
///
/// - **The Mac locks or sleeps.** Guidance is pointing at an interface nobody
///   can see. Continuing to observe clicks and photograph the display would be
///   both useless and, on a lock screen, exactly the kind of capture a user
///   would be alarmed to discover.
/// - **The Mac wakes or unlocks.** The previous screen state is now a guess. A
///   dialog may have appeared, the app may have quit, the user may have walked
///   away for an hour.
/// - **Displays change.** Every target coordinate Curo is holding was computed
///   against a display geometry that no longer exists. Pointing at the old
///   rectangle would put the mark somewhere arbitrary.
///
/// This type only reports; it holds no task state and decides nothing. The
/// composition root maps each event onto suspend-or-revalidate, which keeps the
/// policy in one readable place instead of spread across notification handlers.
final class SystemStateMonitor {

    /// What happened, in terms of what it means for guidance rather than which
    /// notification fired.
    enum Event: Equatable, Sendable {
        /// The screen can no longer be seen or trusted: locked, sleeping, or
        /// switched to another user.
        case screenUnavailable(reason: String)
        /// The screen is back, but nothing about it can be assumed.
        case screenNeedsRevalidation(reason: String)
        /// Display geometry changed, so every stored coordinate is stale.
        case displayGeometryChanged
    }

    /// Called on the main actor for each event.
    var onEvent: ((Event) -> Void)?

    enum UnavailableReason: Hashable { case lock, systemSleep, displaySleep, session }
    private(set) var unavailableReasons: Set<UnavailableReason> = []

    /// A wake event must not clear a still-locked or inactive session.
    func updateAvailability(_ cause: UnavailableReason, unavailable: Bool, reason: String) {
        if unavailable { unavailableReasons.insert(cause) }
        else { unavailableReasons.remove(cause) }
        if unavailable {
            onEvent?(.screenUnavailable(reason: reason))
        } else if unavailableReasons.isEmpty {
            onEvent?(.screenNeedsRevalidation(reason: reason))
        }
    }

    private func receive(_ event: Event, name: Notification.Name) {
        let cause: UnavailableReason?
        switch name {
        case Self.screenLocked, Self.screenUnlocked: cause = .lock
        case NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification: cause = .systemSleep
        case NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification: cause = .displaySleep
        case NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification: cause = .session
        default: cause = nil
        }
        if let cause {
            switch event {
            case .screenUnavailable(let reason): updateAvailability(cause, unavailable: true, reason: reason)
            case .screenNeedsRevalidation(let reason): updateAvailability(cause, unavailable: false, reason: reason)
            case .displayGeometryChanged: break
            }
        } else { onEvent?(event) }
    }

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var distributedTokens: [NSObjectProtocol] = []

    /// Screen lock has no public notification. These two names are what macOS
    /// has posted on the distributed centre for many releases, and they are the
    /// only way an unsandboxed agent can observe lock state without polling.
    ///
    /// Treated as best-effort: if Apple ever stops posting them, Curo loses the
    /// lock refinement but keeps sleep, wake and display handling, and nothing
    /// breaks. That is why there is no assertion that they ever arrive.
    private static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    private static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    func start() {
        guard tokens.isEmpty, distributedTokens.isEmpty else { return }

        // Seed session availability before accepting requests. The lock key, like
        // the distributed lock notifications, is undocumented and best-effort.
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            if session[kCGSessionOnConsoleKey as String] as? Bool != true {
                updateAvailability(.session, unavailable: true, reason: "the session is inactive")
            }
            if session["CGSSessionScreenIsLocked"] as? Bool == true {
                updateAvailability(.lock, unavailable: true, reason: "the screen is locked")
            }
        } else {
            updateAvailability(.session, unavailable: true, reason: "the session is unavailable")
        }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification,
                event: .screenUnavailable(reason: "the Mac went to sleep"))
        observe(workspace, NSWorkspace.screensDidSleepNotification,
                event: .screenUnavailable(reason: "the display went to sleep"))
        // Fast user switching: another account is in front, and capturing would
        // be capturing their session, not the user's.
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification,
                event: .screenUnavailable(reason: "another user session became active"))
        observe(workspace, NSWorkspace.didWakeNotification,
                event: .screenNeedsRevalidation(reason: "the Mac woke"))
        observe(workspace, NSWorkspace.screensDidWakeNotification,
                event: .screenNeedsRevalidation(reason: "the display woke"))
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification,
                event: .screenNeedsRevalidation(reason: "the user session became active"))

        // Monitor connected, disconnected, resolution or scaling changed — all
        // arrive as one notification, and all invalidate stored coordinates.
        observe(.default, NSApplication.didChangeScreenParametersNotification,
                event: .displayGeometryChanged)

        observeDistributed(Self.screenLocked,
                           event: .screenUnavailable(reason: "the screen locked"))
        observeDistributed(Self.screenUnlocked,
                           event: .screenNeedsRevalidation(reason: "the screen unlocked"))
    }

    /// Called explicitly by the composition root on termination.
    ///
    /// There is deliberately no `deinit` cleanup: `deinit` is nonisolated and
    /// this type is main-actor isolated, and the handlers already capture `self`
    /// weakly — so a monitor that is deallocated without being stopped leaves
    /// observers that are harmless no-ops rather than dangling calls.
    func stop() {
        for (centre, token) in tokens { centre.removeObserver(token) }
        tokens.removeAll()
        for token in distributedTokens {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        distributedTokens.removeAll()
    }

    private func observe(
        _ centre: NotificationCenter,
        _ name: Notification.Name,
        event: Event
    ) {
        let token = centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            // Notifications are delivered on the main queue by request above, but
            // are typed as nonisolated; asserting keeps the handler in the same
            // turn of the run loop as the state it is about to change.
            MainActor.assumeIsolated { self?.receive(event, name: name) }
        }
        tokens.append((centre, token))
    }

    private func observeDistributed(_ name: Notification.Name, event: Event) {
        let token = DistributedNotificationCenter.default().addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.receive(event, name: name) }
        }
        distributedTokens.append(token)
    }
}
