import AppKit
import SwiftUI

/// Drives the first-run flow.
///
/// Free of AppKit window handling: it knows which step it is on and what the
/// system currently reports, and announces completion. The window that presents
/// it lives elsewhere, so the sequence can be reasoned about — and tested —
/// without anything on screen.
@Observable
final class OnboardingModel {

    enum Step: Int, CaseIterable, Comparable {
        case welcome, permission, key, ready

        static func < (lhs: Step, rhs: Step) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private enum Key {
        static let completed = "curo.onboarding.completed"
    }

    private(set) var step: Step = .welcome
    private(set) var hasScreenAccess: Bool
    private(set) var hasKey: Bool
    private(set) var keyMessage: String?

    /// Bound to the secure field. Cleared the moment it is saved.
    var keyEntry = ""

    let shortcutDisplay: String?
    private let provider: AIProvider

    @ObservationIgnored var onFinish: (() -> Void)?

    /// Whether first run has already happened.
    ///
    /// A user who has completed onboarding must never see it again — including
    /// after an update — so this is one of the few things Curo does persist.
    static var hasCompleted: Bool {
        UserDefaults.standard.bool(forKey: Key.completed)
    }

    init(shortcutDisplay: String?, provider: AIProvider) {
        self.shortcutDisplay = shortcutDisplay
        self.provider = provider
        self.hasScreenAccess = ScreenRecordingPermission.isAuthorized
        self.hasKey = APIKeyStore.status(for: provider).isConfigured
    }

    /// True once asking again would show nothing, so the only route left is
    /// System Settings.
    var permissionNeedsSystemSettings: Bool {
        ScreenRecordingPermission.status == .denied
    }

    func refresh() {
        hasScreenAccess = ScreenRecordingPermission.isAuthorized
        hasKey = APIKeyStore.status(for: provider).isConfigured
    }

    func advance() {
        refresh()
        // Skips the steps that are already satisfied, so a user who has granted
        // access and added a key is not walked through two screens of nothing.
        var next = Step(rawValue: step.rawValue + 1) ?? .ready
        while next != .ready {
            if next == .permission, hasScreenAccess { next = Step(rawValue: next.rawValue + 1)! ; continue }
            if next == .key, hasKey { next = Step(rawValue: next.rawValue + 1)! ; continue }
            break
        }
        step = next
    }

    func requestScreenAccess() {
        // The system prompt appears here, on a screen that has just explained
        // why — never unprompted at launch.
        _ = ScreenRecordingPermission.requestIfNeeded()
        refresh()
        if hasScreenAccess { advance() }
    }

    func openSystemSettings() {
        ScreenRecordingPermission.openSystemSettings()
    }

    func saveKey() {
        guard !keyEntry.isEmpty else { return }
        do {
            try APIKeyStore.save(keyEntry, for: provider)
            keyEntry = ""
            keyMessage = nil
            refresh()
            advance()
        } catch {
            keyEntry = ""
            keyMessage = (error as? LocalizedError)?.errorDescription ?? "Couldn't save that key."
        }
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: Key.completed)
        onFinish?()
    }
}
