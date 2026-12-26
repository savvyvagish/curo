import AppKit
import ServiceManagement
import SwiftUI

/// Which appearance Curo's own surfaces adopt.
enum CuroAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// `nil` means "follow the system", which is what AppKit expects.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// State behind the settings window.
///
/// Holds preferences and the *status* of things Curo depends on — never a
/// secret, and never anything the AI layer owns. Views read this; they do not
/// reach into the provider layer themselves.
@Observable
final class SettingsModel {

    private enum Key {
        static let appearance = "curo.appearance"
    }

    let shortcutDisplay: String?
    private let provider: AIProvider

    /// The pause switch, shared with the menu bar and the capture layer rather
    /// than duplicated: the Settings toggle and the menu item must be the same
    /// switch, or one will silently disagree with what Curo is actually doing.
    private let pause: PauseController

    private(set) var keyStatus: APIKeyStore.Status
    private(set) var hasScreenAccess: Bool
    private(set) var hasAccessibilityAccess = AccessibilityProvider.isAuthorized
    private(set) var appearance: CuroAppearance

    /// Called when the appearance changes, so the composition root can apply it.
    @ObservationIgnored var onAppearanceChange: ((CuroAppearance) -> Void)?

    var isPaused: Bool { pause.isPaused }

    func togglePause() { pause.toggle() }

    init(shortcutDisplay: String?, provider: AIProvider, pause: PauseController = PauseController()) {
        self.shortcutDisplay = shortcutDisplay
        self.provider = provider
        self.pause = pause
        self.keyStatus = APIKeyStore.status(for: provider)
        self.hasScreenAccess = ScreenRecordingPermission.isAuthorized
        self.appearance = UserDefaults.standard.string(forKey: Key.appearance)
            .flatMap(CuroAppearance.init(rawValue:)) ?? .system
    }

    /// Re-reads anything that can change outside Curo — the permission in
    /// particular, which the user grants in System Settings.
    func refresh() {
        hasAccessibilityAccess = AccessibilityProvider.isAuthorized
        keyStatus = APIKeyStore.status(for: provider)
        hasScreenAccess = ScreenRecordingPermission.isAuthorized
    }

    // MARK: - Appearance

    func setAppearance(_ value: CuroAppearance) {
        appearance = value
        UserDefaults.standard.set(value.rawValue, forKey: Key.appearance)
        onAppearanceChange?(value)
    }

    // MARK: - API key

    /// - Returns: a short message for the user, never containing the key.
    func saveKey(_ key: String) -> String {
        do {
            try APIKeyStore.save(key, for: provider)
            refresh()
            return "Key saved."
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Couldn't save that key."
        }
    }

    func removeKey() {
        try? APIKeyStore.remove(for: provider)
        refresh()
    }

    // MARK: - Permissions

    func openScreenRecordingSettings() {
        ScreenRecordingPermission.openSystemSettings()
    }

    // MARK: - Launch at login

    /// Only offered when Curo is somewhere macOS will agree to launch it from.
    /// Registering a login item from a Downloads folder fails in ways that are
    /// confusing to explain, so the control is disabled rather than broken.
    var canManageLaunchAtLogin: Bool {
        Bundle.main.bundleURL.path.hasPrefix("/Applications")
    }

    var launchAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.app.error("Could not update login item: \(error.localizedDescription, privacy: .public)")
        }
    }
}
