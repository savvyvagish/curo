import SwiftUI

/// Curo's design tokens.
///
/// Everything visual resolves through this namespace so that the overlay today,
/// and the pointer and target highlights of later phases, read as one system.
/// The ordering the product asks for is typography → spacing → hierarchy →
/// motion → decoration; there is deliberately no decoration layer here.
enum CuroTheme {

    // MARK: - Metrics

    enum Metrics {
        /// The window the command surface lives in.
        ///
        /// Sized to the surface's widest state and left there: the surface
        /// morphs *inside* the window, so the window itself never resizes
        /// mid-animation. Extra height carries the notice when a task ends with
        /// something to say.
        static let panelWidth: CGFloat = Command.width + Command.shadowInset * 2
        static let panelHeight: CGFloat = Command.height + Command.shadowInset * 2

        /// The arrow occupies only part of its square canvas — 65% wide and 77%
        /// tall, measured from the asset — because the artwork is a tilted
        /// pointer with clearance around it.
        ///
        /// The sizes below are *canvas* sizes, so each is divided by this to
        /// keep the visible mark the size it is meant to look. Without it, a
        /// 22pt token would draw a 17pt arrow.
        static let markCanvasFill: CGFloat = 0.77

        /// The mark in the menu bar. 17pt of visible arrow inside a 22pt canvas
        /// is the conventional weight for a 22pt bar: legible, with room left
        /// for the bar's own padding.
        static let menuBarIconSize: CGFloat = 17 / markCanvasFill

        /// How far down the screen's visible height the overlay's top edge sits.
        /// Above centre keeps it clear of the content being worked on and lands
        /// near where the eye already is.
        static let verticalPositionRatio: CGFloat = 0.22

        /// How far the panel rises while fading in.
        static let entryRise: CGFloat = 6
    }

    // MARK: - Orb

    /// Curo's presence: the one element that persists across every state.
    ///
    /// Three sizes only. The orb is small when it is a label on the command
    /// surface, larger when it is the only thing on screen and doing the
    /// talking, and smaller again when it is attached to a target.
    enum Orb {
        /// Sitting at the head of the command surface.
        static let inline: CGFloat = 16

        /// Alone on screen, analysing. Big enough for the internal movement to
        /// be legible, which it is not at `inline`.
        static let focused: CGFloat = 30

        /// Glow radius as a fraction of the orb's size, so it scales with it.
        static let glowRatio: CGFloat = 0.24

        /// How far the orb breathes while waiting or typing. Deliberately tiny:
        /// the user's text is the focus, and a pulsing dot beside it competes.
        static let breathScale: CGFloat = 0.05

        /// One breath, slow enough to read as alive rather than as a signal.
        static let breathPeriod: TimeInterval = 2.4
    }

    // MARK: - Command surface

    enum Command {
        /// Expanded width. Narrower than the old capsule, which was mostly
        /// empty space either side of a short sentence.
        static let width: CGFloat = 600

        /// Expanded height, and therefore also the orb capsule's diameter when
        /// collapsed — the surface and the orb are the same shape at different
        /// widths, which is what makes the morph read as one object.
        static let height: CGFloat = 64

        /// A capsule at every width: at `height` it is a circle.
        static var cornerRadius: CGFloat { height / 2 }

        static let horizontalPadding: CGFloat = 22

        /// Gap between the orb and the text.
        static let orbSpacing: CGFloat = 14

        /// Clearance around the surface for its shadow, since the panel is now
        /// transparent and anything drawn outside the content bounds is clipped
        /// by the window rather than by the surface.
        static let shadowInset: CGFloat = 26

        /// Orb → surface, and back. Fast enough to feel like a response to the
        /// keypress rather than an animation to sit through.
        static let morphDuration: TimeInterval = 0.34
    }

    // MARK: - Spacing

    /// The only gaps Curo uses.
    ///
    /// A short scale rather than a long one: four values force a decision about
    /// which relationship a gap expresses, where a dozen would just be a palette
    /// of arbitrary numbers with names attached.
    enum Spacing {
        /// Between parts of one thing — an icon and its label.
        static let tight: CGFloat = 6
        /// Between related lines inside a block.
        static let small: CGFloat = 10
        /// Between blocks that belong to the same group.
        static let medium: CGFloat = 16
        /// Between groups.
        static let large: CGFloat = 24
    }

    // MARK: - Radius

    enum Radius {
        /// Small controls and chips.
        static let small: CGFloat = 8
        /// Bubbles, cards, and anything holding a sentence.
        static let medium: CGFloat = 12
        /// Sheets and windows.
        static let large: CGFloat = 16
    }

    // MARK: - Motion

    enum Motion {
        /// Fast enough to feel instant, slow enough to read as arriving rather
        /// than blinking into place.
        static let showDuration: TimeInterval = 0.13
        static let hideDuration: TimeInterval = 0.09

        /// Growing to fit an answer. Slower than showing, because the panel is
        /// already on screen and a fast jump reads as a glitch.
        static let resizeDuration: TimeInterval = 0.18

        /// Used for in-view state changes such as the submit hint appearing.
        static let stateChange: Animation = .easeOut(duration: 0.12)

        /// A state swap the user should notice but not wait for.
        static let quick: Animation = .easeOut(duration: 0.12)

        /// Something arriving or leaving.
        static let standard: Animation = .easeOut(duration: 0.18)

        /// How long a completed task's "Done" stays before Curo withdraws.
        ///
        /// Long enough to register as an answer, short enough that it never
        /// becomes something to wait out. The user's application is what they
        /// wanted back.
        static let completionDwell: Duration = .milliseconds(900)

        /// Motion honours the system setting; everything else here is duration
        /// only, so a reduced-motion build still reads correctly.
        static var prefersReducedMotion: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    // MARK: - Palette

    enum Palette {
        /// Curo's single accent, following the user's own macOS accent colour so
        /// Curo reads as part of the system rather than a branded guest. The
        /// future pointer and target highlight will draw from this same token.
        static let accent = Color(nsColor: .controlAccentColor)

        static let primaryText = Color(nsColor: .labelColor)
        static let tertiaryText = Color(nsColor: .tertiaryLabelColor)

        /// Used only to mark a low-confidence answer, so the signal stays rare
        /// enough to mean something.
        static let caution = Color(nsColor: .systemOrange)

        /// Deliberately `secondaryLabelColor` rather than the system's default
        /// placeholder colour, which is faint enough to disappear once the
        /// material has gone near-black over a dark desktop.
        static let placeholderText = Color(nsColor: .secondaryLabelColor)

        /// A hairline tracing the pill. Without it the overlay dissolves into
        /// backgrounds close to its own luminance — a black desktop being the
        /// worst case — leaving the text floating with no surface behind it.
        static let edge = Color(nsColor: .separatorColor)
    }

    // MARK: - Typography

    enum Typography {
        /// Large, because the field is the entire interface.
        static let input = Font.system(size: 22)
        static let submitHint = Font.system(size: 15, weight: .medium)

        /// The analysis area, sized well below the input so the bar stays the
        /// centre of gravity.
        static let body = Font.system(size: 14)
        static let caption = Font.system(size: 12)
        static let footnote = Font.system(size: 11)
    }
}
