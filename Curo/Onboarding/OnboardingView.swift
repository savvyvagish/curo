import SwiftUI

/// First run: three short steps, then out of the way.
///
/// Not a tutorial. Curo's whole proposition is that it is a shortcut away and
/// otherwise invisible, and a five-page walkthrough would contradict that before
/// the user had used it once. So: what Curo is, the one permission it needs, the
/// key, and the shortcut to remember.
struct OnboardingView: View {

    let model: OnboardingModel

    var body: some View {
        VStack(spacing: CuroTheme.Spacing.large) {
            switch model.step {
            case .welcome: welcome
            case .permission: permission
            case .key: key
            case .ready: ready
            }
        }
        .frame(width: 460)
        .padding(CuroTheme.Spacing.large * 1.5)
        .animation(
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                ? nil : CuroTheme.Motion.standard,
            value: model.step)
    }

    // MARK: - Steps

    private var welcome: some View {
        VStack(spacing: CuroTheme.Spacing.medium) {
            mark
            Text("Curo").font(.largeTitle.weight(.semibold))
            Text("See it. Point it. Done.")
                .font(.title3).foregroundStyle(.secondary)
            Text("Tell Curo what you want to do, and it points at the right place on your screen. You stay in control — Curo never clicks or types for you.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Get Started") { model.advance() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                        .buttonStyle(.glassProminent)
        }
    }

    private var permission: some View {
        VStack(spacing: CuroTheme.Spacing.medium) {
            Image(systemName: model.hasScreenAccess ? "checkmark.circle.fill" : "rectangle.inset.filled")
                .font(.system(size: 44))
                .foregroundStyle(model.hasScreenAccess ? .green : CuroTheme.Palette.accent)
            Text(model.hasScreenAccess ? "Screen access enabled" : "Let Curo see your screen")
                .font(.title2.weight(.semibold))
            Text(PrivacyCopy.whyScreenAccess)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // §5: the user is told where their screen goes *before* they grant
            // access, not buried in Settings afterwards.
            Text(PrivacyCopy.howItWorks)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, CuroTheme.Spacing.medium)

            if model.hasScreenAccess {
                Button("Continue") { model.advance() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                        .buttonStyle(.glassProminent)
            } else {
                VStack(spacing: CuroTheme.Spacing.small) {
                    Button("Allow Screen Access") { model.requestScreenAccess() }
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                        .buttonStyle(.glassProminent)
                    if model.permissionNeedsSystemSettings {
                        Button("Open System Settings") { model.openSystemSettings() }
                            .buttonStyle(.glass)
                        Text("Turn Curo on under Screen & System Audio Recording, then come back.")
                            .font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button("Skip for now") { model.advance() }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private var key: some View {
        VStack(spacing: CuroTheme.Spacing.medium) {
            Image(systemName: model.hasKey ? "checkmark.circle.fill" : "key")
                .font(.system(size: 44))
                .foregroundStyle(model.hasKey ? .green : CuroTheme.Palette.accent)
            Text(model.hasKey ? "Connected" : "Connect your OpenAI key")
                .font(.title2.weight(.semibold))
            Text("Curo uses OpenAI to read your screen. Usage is billed to your own OpenAI account.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.hasKey {
                SecureField("Paste your key", text: Binding(
                    get: { model.keyEntry },
                    set: { model.keyEntry = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.saveKey() }
            }
            if let message = model.keyMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: CuroTheme.Spacing.small) {
                if model.hasKey {
                    Button("Continue") { model.advance() }
                        .keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.glassProminent)
                } else {
                    Button("Save Key") { model.saveKey() }
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                        .buttonStyle(.glassProminent)
                        .disabled(model.keyEntry.isEmpty)
                    Button("Skip for now") { model.advance() }.buttonStyle(.link)
                }
            }
        }
    }

    private var ready: some View {
        VStack(spacing: CuroTheme.Spacing.medium) {
            mark
            Text("You're ready").font(.title2.weight(.semibold))
            VStack(spacing: CuroTheme.Spacing.tight) {
                Text("Press this anytime to summon Curo")
                    .foregroundStyle(.secondary)
                Text(model.shortcutDisplay ?? "the Curo menu bar icon")
                    .font(.title3.monospaced().weight(.medium))
                    .padding(.horizontal, CuroTheme.Spacing.medium)
                    .padding(.vertical, CuroTheme.Spacing.small)
                    .background(
                        RoundedRectangle(cornerRadius: CuroTheme.Radius.small, style: .continuous)
                            .fill(.quaternary))
            }
            Button("Done") { model.finish() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                        .buttonStyle(.glassProminent)
        }
    }

    private var mark: some View {
        Image("CuroMark")
            .resizable().scaledToFit().frame(width: 64, height: 64)
            .accessibilityHidden(true)
    }
}
