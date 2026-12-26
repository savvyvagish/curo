import SwiftUI

/// Curo's settings, as a standard macOS tabbed preferences window.
///
/// Four tabs, each holding only things a person might genuinely want to change.
/// There is no model picker, no reasoning-effort control and no capture
/// settings: those are engineering choices Curo has already made on evidence,
/// and exposing them would invite users to make Curo worse while implying the
/// defaults were arbitrary.
struct SettingsView: View {

    let model: SettingsModel

    var body: some View {
        TabView {
            GeneralSettingsView(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }

            AppearanceSettingsView(model: model)
                .tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }

            AISettingsView(model: model)
                .tabItem { Label("AI", systemImage: "sparkle") }

            PermissionsSettingsView(model: model)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }

            AboutSettingsView()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 480)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    let model: SettingsModel

    var body: some View {
        Form {
            LabeledContent("Shortcut") {
                VStack(alignment: .leading, spacing: CuroTheme.Spacing.tight) {
                    Text(model.shortcutDisplay ?? "Not available")
                        .font(.body.monospaced())
                    Text("Press this anytime to summon Curo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Launch Curo at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }))
                .disabled(!model.canManageLaunchAtLogin)

            if !model.canManageLaunchAtLogin {
                Text("Available once Curo is moved to your Applications folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Appearance

private struct AppearanceSettingsView: View {
    let model: SettingsModel

    var body: some View {
        Form {
            Picker("Appearance", selection: Binding(
                get: { model.appearance },
                set: { model.setAppearance($0) })) {
                    ForEach(CuroAppearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.inline)

            Text("Curo's guidance stays readable over light and dark applications either way.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

// MARK: - AI

private struct AISettingsView: View {
    let model: SettingsModel
    @State private var entry = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("OpenAI key") {
                    HStack(spacing: CuroTheme.Spacing.tight) {
                        Image(systemName: model.keyStatus.isConfigured
                              ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(model.keyStatus.isConfigured ? .green : .secondary)
                        Text(model.keyStatus.summary)
                    }
                }

                // The field is always empty and always secure: Curo cannot read
                // a stored key back, so there is nothing to prefill and nothing
                // to reveal.
                SecureField(
                    model.keyStatus.isConfigured ? "Enter a new key to replace" : "Paste your key",
                    text: $entry)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)

                HStack {
                    Button(model.keyStatus.isConfigured ? "Replace Key" : "Save Key", action: save)
                        .disabled(entry.isEmpty)
                    if model.keyStatus.isConfigured {
                        Button("Remove Key", role: .destructive) {
                            model.removeKey()
                            message = "Key removed."
                        }
                    }
                }

                if let message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text(PrivacyCopy.keyHandling)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        message = model.saveKey(entry)
        entry = ""
    }
}

// MARK: - Permissions

private struct PermissionsSettingsView: View {
    let model: SettingsModel

    var body: some View {
        Form {
            LabeledContent("Screen access") {
                HStack(spacing: CuroTheme.Spacing.tight) {
                    Image(systemName: model.hasScreenAccess
                          ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(model.hasScreenAccess ? .green : .orange)
                    Text(model.hasScreenAccess ? "Enabled" : "Not enabled")
                }
            }

            Text(PrivacyCopy.whyScreenAccess)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !model.hasScreenAccess {
                Button("Open System Settings") { model.openScreenRecordingSettings() }
            }

            Section {
                LabeledContent("Accessibility") {
                    Text(model.hasAccessibilityAccess ? "Enabled" : "Optional")
                }
                Text("Curo reads controls and observes changes to guide you accurately. It never clicks or types for you.")
                    .font(.caption).foregroundStyle(.secondary)
                if !model.hasAccessibilityAccess {
                    Button("Enable Accessibility in System Settings") { AccessibilityProvider.openSettings() }
                }
            }

            Section {
                LabeledContent("AI analysis") { Text("OpenAI") }

                LabeledContent("Curo") {
                    HStack(spacing: CuroTheme.Spacing.tight) {
                        Text(model.isPaused ? "Paused" : "Active")
                            .foregroundStyle(model.isPaused ? .secondary : .primary)
                        Button(model.isPaused ? "Resume" : "Pause") { model.togglePause() }
                    }
                }

                Text(model.isPaused ? PrivacyCopy.pauseExplanation : PrivacyCopy.settingsSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Privacy")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - About

struct AboutSettingsView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(short) (\($0))" } ?? "Version \(short)"
    }

    var body: some View {
        VStack(spacing: CuroTheme.Spacing.small) {
            Image("CuroMark")
                .resizable().scaledToFit().frame(width: 56, height: 56)
            Text("Curo").font(.title2.weight(.semibold))
            Text("Visual guidance for your Mac.")
                .font(.callout).foregroundStyle(.secondary)
            Text(version).font(.caption).foregroundStyle(.tertiary)
            Text("Screen analysis by OpenAI.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(CuroTheme.Spacing.large)
    }
}
