import AppKit

/// The observation boundary used by the task loop; tests supply mouse events
/// without installing a system monitor.
protocol TaskClickObserving: AnyObject {
    var isObserving: Bool { get }
    var observedCount: Int { get }
    func start(trigger: ClickObserver.Trigger, onClick: @escaping (CGPoint) -> Void)
    func stop()
}

/// Notices when the user clicks. **Observation only.**
///
/// ## The distinction this type exists to enforce
///
/// ```
///  ALLOWED    user clicks → macOS → Curo is told about it
///  FORBIDDEN  Curo → synthesises a click → application receives it
/// ```
///
/// `NSEvent.addGlobalMonitorForEvents` can only ever *receive copies* of events
/// already delivered elsewhere. AppKit documents it plainly: "you can only
/// observe the event; you cannot modify or otherwise prevent the event from
/// being delivered to its original target application." There is no code path
/// from here to `CGEvent.post` or to an Accessibility action, and there must
/// never be one.
///
/// ## Permission
///
/// Mouse observation needs none. AppKit's contract is that "**key**-related
/// events may only be monitored if accessibility is enabled" — that restriction
/// is specific to keyboard events. Curo watches `.leftMouseDown` only, so no
/// prompt appears and no Accessibility trust is requested.
///
/// ## Privacy
///
/// The monitor exists only while a task is being guided. Curo starts it when
/// guidance appears and tears it down the moment the task ends, so there is no
/// background watching of the user's clicks. Nothing is recorded, stored or
/// transmitted: a click's only effect is to tell Curo that the screen may now be
/// worth looking at again.
final class ClickObserver: TaskClickObserving {

    /// Ignores a second click arriving within this window, so one physical
    /// click can never become two analyses. Double-clicks and the stray extra
    /// events some devices emit both collapse to one.
    static let debounceInterval: TimeInterval = 0.4

    private var monitor: Any?
    private var lastAcceptedAt: Date?

    /// Number of clicks seen since starting. Surfaced in diagnostics so a
    /// monitor that silently never fires is visible rather than mysterious.
    private(set) var observedCount = 0

    var isObserving: Bool { monitor != nil }

    /// Which end of a press should advance the loop.
    ///
    /// The whole of Curo's drag observation. A press and a drag both begin with
    /// mouse-down, and for a drag that instant is the *wrong* moment to look:
    /// capturing 200ms later would photograph a gesture still in progress. So a
    /// drag step waits for the release instead.
    ///
    /// Note what this is not. There is no movement tracking, no distance
    /// threshold, no matching of the release against the destination, and no
    /// gesture recogniser. Curo does not need to decide whether the user dragged
    /// *correctly* — the next screenshot answers that, and it answers it better.
    enum Trigger {
        case press
        case release

        var mask: NSEvent.EventTypeMask {
            switch self {
            case .press: .leftMouseDown
            case .release: .leftMouseUp
            }
        }
    }

    /// Starts watching for the end of a press anywhere outside Curo.
    ///
    /// - Parameters:
    ///   - trigger: whether to advance on mouse-down or mouse-up.
    ///   - onClick: called with the event's location in **global CoreGraphics
    ///     points**, matching the space targets are expressed in.
    func start(trigger: Trigger = .press, onClick: @escaping (CGPoint) -> Void) {
        guard monitor == nil else { return }
        observedCount = 0
        lastAcceptedAt = nil

        monitor = NSEvent.addGlobalMonitorForEvents(matching: trigger.mask) { [weak self] _ in
            // Delivered on the main queue by AppKit.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.observedCount += 1

                let now = Date()
                if let last = self.lastAcceptedAt, now.timeIntervalSince(last) < Self.debounceInterval {
                    Log.guidance.debug("Click ignored (within debounce window)")
                    return
                }
                self.lastAcceptedAt = now

                // Read the pointer's position; never write it.
                let appKit = NSEvent.mouseLocation
                onClick(appKit)
            }
        }

        if monitor == nil {
            // Do not fail silently: without this the loop would simply never
            // advance, with no indication why.
            Log.guidance.error("Click observation could not start; guidance cannot advance")
        } else {
            Log.guidance.info(
                "Click observation started on \(String(describing: trigger), privacy: .public)"
            )
        }
    }

    /// Stops watching. Called as soon as a task ends, so Curo is not observing
    /// while idle.
    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        lastAcceptedAt = nil
        Log.guidance.info("Click observation stopped after \(self.observedCount, privacy: .public) click(s)")
    }

    // No `deinit` cleanup: the monitor token is not Sendable, so a nonisolated
    // deinit cannot legally touch it. `stop()` is called on every path that ends
    // a task — completion, blocking, failure, cancellation and Escape — so the
    // monitor is released deterministically rather than at deallocation time,
    // which is the better guarantee for something that observes user input.
}
