import SwiftUI

/// The text field inside Curo's command surface.
///
/// Keyboard-first: it claims focus the moment Curo opens and hands Return
/// straight back to its owner. It knows nothing about what happens to the text,
/// and nothing about the surface it sits in — the orb, the capsule and the
/// morph all belong to `CuroChatView`.
///
/// There is no field chrome — no border, no fill, no focus ring. The surface
/// *is* the field, and it is always focused while Curo is open, so a focus
/// indicator would only ever be redundant.
struct ChatInputView: View {

    @Binding var text: String

    /// Reissued every time Curo opens. Focus is re-asserted when this changes
    /// rather than only in `onAppear`, because the hosting view survives between
    /// openings — on a second open `onAppear` never fires and the field would
    /// come up unfocused.
    let openToken: UUID

    let onSubmit: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            // The prompt is styled explicitly rather than left to the system,
            // whose default placeholder colour is too faint to survive a dark
            // background showing through the material.
            TextField(
                "",
                text: $text,
                // Says what Curo is for. "Ask AI anything" would promise a
                // chatbot; Curo guides you through a task on your own screen.
                prompt: Text("Tell Curo what you want to do…")
                    .foregroundStyle(CuroTheme.Palette.placeholderText)
            )
            .textFieldStyle(.plain)
            .font(CuroTheme.Typography.input)
            .foregroundStyle(CuroTheme.Palette.primaryText)
            .focused($isFocused)
            .onSubmit(onSubmit)
            .lineLimit(1)
            .accessibilityLabel("What do you want to do?")
            .accessibilityHint("Type a task and press Return. Curo will point at what to do next.")

            if !text.isEmpty {
                submitHint
                    .padding(.leading, CuroTheme.Spacing.small)
            }
        }
        .animation(CuroTheme.Motion.stateChange, value: text.isEmpty)
        .task(id: openToken) {
            // Deferred by one turn of the run loop: the panel is ordered in and
            // made key in the same pass that bumps the token, and AppKit has no
            // field editor to give focus to until that has settled.
            try? await Task.sleep(for: .milliseconds(20))
            isFocused = true
        }
    }

    /// Appears only once there is something to submit, keeping the empty state
    /// as clean as Spotlight's. Drawn as a keycap, the way macOS shows a key
    /// to press, rather than as a coloured glyph competing with the text.
    private var submitHint: some View {
        Image(systemName: "return")
            .font(CuroTheme.Typography.submitHint)
            .foregroundStyle(CuroTheme.Palette.placeholderText)
            .frame(width: 28, height: 22)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .accessibilityHidden(true)
    }
}
