import AppKit
import Carbon.HIToolbox

/// Registers and owns Curo's system-wide shortcut.
///
/// Carbon's `RegisterEventHotKey` is used deliberately. It is the only macOS API
/// that delivers a global shortcut **without** requiring Accessibility
/// permission — `NSEvent.addGlobalMonitorForEvents` and `CGEvent` taps both do —
/// and Curo must never ask for a permission before the feature that needs it
/// exists. It remains undeprecated in the macOS 27 SDK.
///
/// All global-shortcut knowledge lives here. Nothing else in Curo imports Carbon
/// or knows a shortcut is involved; callers receive a plain closure.
final class HotkeyManager {

    /// A shortcut expressed in the Carbon key/modifier vocabulary.
    struct Shortcut {
        let keyCode: UInt32
        let carbonModifiers: UInt32
        /// How the shortcut is written for the user, e.g. in the menu bar.
        let display: String

        /// Curo's preferred shortcut.
        ///
        /// Unlike the Space-based combinations, no macOS default binds ⌥. — but
        /// note that on a US layout ⌥. types "≥", which this shadows system-wide
        /// while Curo is running.
        static let optionPeriod = Shortcut(
            keyCode: UInt32(kVK_ANSI_Period),
            carbonModifiers: UInt32(optionKey),
            display: "⌥."
        )

        /// Fallback used only when registering the preferred shortcut genuinely
        /// fails. Note that this does *not* cover another application owning it
        /// — see `register(preferring:)` for why that case cannot be detected.
        static let controlOptionPeriod = Shortcut(
            keyCode: UInt32(kVK_ANSI_Period),
            carbonModifiers: UInt32(controlKey | optionKey),
            display: "⌃⌥."
        )
    }

    /// The shortcut that actually registered, or `nil` if none could be. Exposed
    /// so the menu bar advertises the real binding rather than an assumed one.
    private(set) var activeShortcut: Shortcut?

    private var hotKeyRef: EventHotKeyRef?
    private var dismissHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    private let onTrigger: () -> Void

    /// Invoked when the temporary dismiss key fires.
    private var onDismiss: (() -> Void)?

    /// Four-character code "CURO", distinguishing Curo's hot key events from
    /// those of any other client of the shared application event target.
    private static let signature = OSType(0x4355_524F)
    private static let hotKeyID: UInt32 = 1
    private static let dismissHotKeyID: UInt32 = 2

    init(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
    }

    /// Registers the first shortcut in `candidates` that macOS will grant.
    ///
    /// Be precise about what this can and cannot do. `RegisterEventHotKey`
    /// returns `eventHotKeyExistsErr` only when *this process* has already
    /// registered the same combination; it succeeds even when another
    /// application holds the shortcut, and macOS offers no API to ask who owns
    /// one. So a shortcut Curo shares with, say, Raycast will register happily
    /// here and both applications will respond to it — a real conflict this
    /// fallback cannot detect, let alone resolve.
    ///
    /// The candidate list therefore guards against genuine registration
    /// failure, not against cross-application collisions. Failure is reported,
    /// never swallowed: if nothing registers, Curo stays fully usable from the
    /// menu bar and says so in the log.
    func register(preferring candidates: [Shortcut]) {
        guard installEventHandler() else { return }

        for candidate in candidates where bind(candidate) {
            activeShortcut = candidate
            Log.hotkey.info("Registered global shortcut \(candidate.display, privacy: .public)")
            return
        }

        Log.hotkey.error("No global shortcut available; Curo can still be opened from the menu bar")
    }

    /// Registers Escape, and only for as long as guidance is on screen.
    ///
    /// A deliberately narrow mechanism. Curo does **not** install a global event
    /// tap or keyboard monitor — that would see every keystroke the user types
    /// anywhere, which is both a privacy problem and far more power than
    /// dismissing an overlay warrants. A single Carbon hot key, registered when
    /// guidance appears and released the moment it goes, is the smallest tool
    /// that does the job.
    ///
    /// The trade-off, stated plainly: while guidance is visible, Escape belongs
    /// to Curo and will not reach the application underneath. It is released
    /// again immediately on dismissal.
    func registerDismissKey(onDismiss: @escaping () -> Void) {
        guard dismissHotKeyRef == nil, installEventHandler() else { return }
        self.onDismiss = onDismiss

        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            EventHotKeyID(signature: Self.signature, id: Self.dismissHotKeyID),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            Log.hotkey.notice("Escape could not be registered (OSStatus \(status, privacy: .public))")
            return
        }
        dismissHotKeyRef = ref
        Log.hotkey.info("Escape registered for guidance dismissal")
    }

    /// Releases Escape back to the rest of the system.
    func unregisterDismissKey() {
        guard let dismissHotKeyRef else { return }
        UnregisterEventHotKey(dismissHotKeyRef)
        self.dismissHotKeyRef = nil
        onDismiss = nil
        Log.hotkey.info("Escape released")
    }

    func unregister() {
        unregisterDismissKey()
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        activeShortcut = nil
    }

    // MARK: - Carbon plumbing

    private func installEventHandler() -> Bool {
        guard eventHandler == nil else { return true }

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        // Unretained: `AppDelegate` owns this manager for the life of the
        // process, and `unregister()` tears the handler down before that ends.
        let context = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            curoHotKeyEventHandler,
            1,
            &spec,
            context,
            &eventHandler
        )

        guard status == noErr else {
            Log.hotkey.error("Could not install hot key event handler (OSStatus \(status, privacy: .public))")
            return false
        }
        return true
    }

    private func bind(_ shortcut: Shortcut) -> Bool {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: Self.hotKeyID),
            GetApplicationEventTarget(),
            0,
            &ref
        )

        guard status == noErr, let ref else {
            Log.hotkey.notice(
                "\(shortcut.display, privacy: .public) could not be registered (OSStatus \(status, privacy: .public)); -9878 means Curo already holds this combination"
            )
            return false
        }

        hotKeyRef = ref
        return true
    }

    fileprivate func handleHotKey(id: UInt32) {
        switch id {
        case Self.hotKeyID:
            Log.hotkey.info("Global shortcut pressed")
            onTrigger()
        case Self.dismissHotKeyID:
            Log.hotkey.info("Escape pressed")
            onDismiss?()
        default:
            break
        }
    }
}

/// Carbon's callback is a bare C function pointer: it cannot capture context and
/// cannot be actor-isolated, so it is declared `nonisolated` and recovers the
/// manager from the user-data pointer supplied at installation.
private nonisolated func curoHotKeyEventHandler(
    _ callRef: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }

    // The pointer is resolved out here: a raw pointer cannot cross into an
    // isolated context, whereas the main-actor-isolated manager it refers to is
    // implicitly Sendable and can.
    let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    let pressedID = hotKeyID.id

    // Carbon delivers hot keys on the main run loop, so this is already the main
    // actor. Asserting that rather than hopping keeps the overlay from being
    // delayed by a frame on every press.
    MainActor.assumeIsolated {
        manager.handleHotKey(id: pressedID)
    }

    return noErr
}
