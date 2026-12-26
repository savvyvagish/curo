import SwiftUI

/// The instruction Curo is giving, anchored near its target.
///
/// Carries the model's own sentence verbatim. It is phrased for the user to act
/// on — Curo is describing what *they* should do, never narrating something it
/// is about to do itself.
struct GuidanceBubbleView: View {

    let instruction: String
    let targetLabel: String

    /// Named in the caption only when it is something other than a click.
    ///
    /// Clicking is the overwhelmingly common case and the instruction already
    /// begins with "Click", so labelling it would add a word to every bubble and
    /// tell the user nothing. A drag or a typing step is worth naming, because
    /// the difference changes what they physically do.
    var interaction: Interaction = .default

    /// What the orb leading the bubble is doing. The same orb the user typed
    /// into: it travelled here with the guidance, so there is one presence to
    /// follow through the task rather than a sparkle here and an indicator
    /// there. It shows a checkmark of its own on the final beat.
    var orbMode: CuroOrb.Mode = .waiting

    /// The bubble's fixed width. Fixed rather than intrinsic so placement can be
    /// computed before layout — the position depends on the size, so the size
    /// has to be known first.
    static let width: CGFloat = 300

    /// Tahoe's floating surfaces are rounder than the 12pt cards they replaced.
    static let cornerRadius: CGFloat = 18

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CuroOrb(mode: orbMode, size: 14)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(instruction)
                    .font(CuroTheme.Typography.body)
                    .foregroundStyle(CuroTheme.Palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                // Omitted entirely rather than rendered blank, so the bubble
                // closes up instead of leaving a gap where a label used to be.
                if !caption.isEmpty {
                    Text(caption)
                        .font(CuroTheme.Typography.caption)
                        .foregroundStyle(CuroTheme.Palette.placeholderText)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: Self.width, alignment: .leading)
        // Liquid Glass, as on the command bar. `.regularMaterial` blurs only
        // the window's own content, which in this transparent overlay is
        // nothing, so it rendered as a flat grey card over the user's app.
        .background(CommandBackdrop(cornerRadius: Self.cornerRadius))
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 16, x: 0, y: 6)
        // Read as one phrase rather than three fragments, and led by the kind of
        // action so a VoiceOver user hears "Drag and hold" before the details.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    /// The caption beneath the instruction: the target's name, prefixed with the
    /// interaction when it is not a plain click.
    private var caption: String {
        guard !targetLabel.isEmpty else { return "" }
        guard interaction != .click else { return targetLabel }
        return "\(interaction.affordanceLabel) · \(targetLabel)"
    }

    private var accessibilityDescription: String {
        guard !targetLabel.isEmpty else { return instruction }
        return "\(interaction.accessibilityVerb) \(targetLabel). \(instruction)"
    }

    /// Height estimate used for placement, before the view is laid out.
    ///
    /// Deliberately generous: over-estimating pushes the bubble slightly further
    /// from the target, whereas under-estimating would let it overlap the thing
    /// it is explaining — the one outcome placement exists to prevent.
    static func estimatedHeight(for instruction: String) -> CGFloat {
        let charactersPerLine = 38.0
        let lines = max(1, ceil(Double(instruction.count) / charactersPerLine))
        return 12 + CGFloat(lines) * 18 + 16 + 12
    }
}
