import SwiftUI

/// Curo's command surface: an orb that becomes an input, and becomes an orb again.
///
/// ## One shape, two widths
///
/// The surface and the orb are the same rounded capsule. Its corner radius is
/// always half its height, so at `height` wide it *is* a circle and at full
/// width it is the command bar. Expanding is therefore a width change on a
/// single object rather than one view being swapped for another, which is what
/// makes the user read it as "the orb became the input" instead of "a window
/// opened".
///
/// ## Why it collapses again on submit
///
/// The moment Return is pressed the text is gone and the surface contracts back
/// to the orb, which starts analysing. Waiting for the network before changing
/// state would leave the user reading their own command back for five seconds —
/// which is the whole complaint the old capsule earned.
struct CuroChatView: View {

    @Bindable var state: AppState

    /// Handles a notice's recovery button. Supplied by the composition root so
    /// this view never reaches into settings or the AI layer itself.
    let onRecoveryAction: (AIError.RecoveryAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// False for the first frame after summoning, so the surface has a collapsed
    /// state to expand *from*. Without it the bar would simply appear.
    @State private var isExpanded = false

    private var isThinking: Bool { state.isThinking }

    /// Expanded only while taking a command. Analysing, and the moment of
    /// arrival, are both the bare orb.
    private var showsInput: Bool { isExpanded && !isThinking }

    private var orbMode: CuroOrb.Mode {
        if isThinking { return .analysing }
        return state.draft.isEmpty ? .idle : .typing
    }

    var body: some View {
        VStack(spacing: CuroTheme.Spacing.small) {
            surface

            // The one thing that ever appears below, and only when a task ended
            // with something the user should know.
            if let notice = state.notice {
                CuroNoticeView(notice: notice, onAction: onRecoveryAction)
                    .padding(.horizontal, CuroTheme.Command.horizontalPadding)
                    .padding(.vertical, CuroTheme.Spacing.medium)
                    .frame(width: CuroTheme.Command.width, alignment: .leading)
                    .background(CommandBackdrop(cornerRadius: CuroTheme.Radius.large))
                    .clipShape(RoundedRectangle(cornerRadius: CuroTheme.Radius.large,
                                                style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: CuroTheme.Radius.large,
                                              style: .continuous)
                        .strokeBorder(CuroTheme.Palette.edge, lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 5)
                    .transition(.opacity)
            }
        }
        // Fixed to the widest state, with room for the shadow: the window is
        // sized from this once, and the surface morphs inside it.
        .frame(width: CuroTheme.Command.width)
        .padding(CuroTheme.Command.shadowInset)
        .animation(morph, value: showsInput)
        .animation(CuroTheme.Motion.standard, value: state.notice)
        .task(id: state.openToken) {
            // Collapsed on arrival, then expanded a frame later, so the morph
            // has somewhere to start from on every summon.
            isExpanded = false
            try? await Task.sleep(for: .milliseconds(16))
            isExpanded = true
        }
    }

    private var morph: Animation? {
        reduceMotion
            ? nil
            : .spring(response: CuroTheme.Command.morphDuration, dampingFraction: 0.86)
    }

    /// One capsule. Its width is the only thing that changes between the orb and
    /// the command bar, and it grows from the centre outward so the orb appears
    /// to spread open rather than to slide aside.
    private var surface: some View {
        HStack(spacing: CuroTheme.Command.orbSpacing) {
            // Big while it is the only thing on the surface, small once it is a
            // label at the head of a sentence. Collapsed, a 16pt dot inside a
            // 64pt circle reads as an empty pill rather than as the orb; and
            // while analysing, the interior movement that says Curo is working
            // does not register at 16pt.
            CuroOrb(mode: orbMode,
                    size: showsInput ? CuroTheme.Orb.inline : CuroTheme.Orb.focused)

            if showsInput {
                ChatInputView(
                    text: $state.draft,
                    openToken: state.openToken,
                    onSubmit: state.submit)
                    // Faded in on its own schedule rather than with a transition,
                    // which would ride the width spring and leave the sentence
                    // half-legible and cut off mid-word while the surface is
                    // still narrow. The delay lets the shape open first, so the
                    // text arrives into space that already exists.
                    .opacity(textOpacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16).delay(0.14),
                               value: showsInput)
            } else if isThinking {
                Text(verbatim: "Reading your screen")
                    .font(CuroTheme.Typography.body)
                    .foregroundStyle(CuroTheme.Palette.placeholderText)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, contentInset)
        .frame(height: CuroTheme.Command.height)
        .frame(width: showsInput ? CuroTheme.Command.width : nil)
        .fixedSize(horizontal: !showsInput, vertical: false)
        .background(CommandBackdrop())
        .clipShape(capsule)
        .overlay(capsule.strokeBorder(CuroTheme.Palette.edge, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 16, y: 5)
    }

    /// The text is present only once the surface has room for it.
    private var textOpacity: Double { showsInput ? 1 : 0 }

    /// Enough inset to centre the orb in a circle when collapsed, and to keep the
    /// text clear of the curve when open.
    private var contentInset: CGFloat {
        showsInput || isThinking
            ? CuroTheme.Command.horizontalPadding
            : (CuroTheme.Command.height - CuroTheme.Orb.focused) / 2
    }

    private var capsule: RoundedRectangle {
        RoundedRectangle(cornerRadius: CuroTheme.Command.cornerRadius, style: .circular)
    }
}
