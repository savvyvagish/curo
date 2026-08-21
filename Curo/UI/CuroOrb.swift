import SwiftUI

/// Curo's presence.
///
/// One element carries every state: summoned, taking a command, analysing,
/// waiting for the user, done. Because it is always the same object changing
/// rather than a series of different indicators, the user tracks one thing
/// through the whole interaction instead of learning a vocabulary of icons.
///
/// ## Why a bead rather than a glowing sphere
///
/// Three forms were drawn and compared at both sizes, on light and dark. A
/// luminous orb with a white-hot core read as a generic AI motif. A fluid,
/// visibly churning orb looked good large and became an indistinct smudge at
/// 16pt. What survived both sizes was the quietest option: a small dimensional
/// bead with a soft top highlight and a restrained glow — form and weight,
/// without announcing itself.
///
/// The life is in the motion, not the shape. The bead breathes while it waits,
/// and its interior drifts only while it is actually thinking, at the one size
/// where that movement is legible.
struct CuroOrb: View {

    /// What Curo is doing. The orb never disappears between these — it changes.
    enum Mode: Equatable {
        /// Summoned, or sitting at the head of the command surface.
        case idle
        /// The user is typing. Breathes very slightly.
        case typing
        /// Reading the screen. The interior moves.
        case analysing
        /// Guidance is up and Curo is waiting for the user to act.
        case waiting
        /// The task finished.
        case completed

        /// Whether the interior drifts. Only while genuinely working — motion
        /// that runs when nothing is happening stops meaning anything.
        var isFlowing: Bool { self == .analysing }

        /// Whether the orb breathes.
        var breathes: Bool { self == .typing || self == .waiting || self == .analysing }

        /// What assistive technology is told. The orb must never be the only
        /// channel for a state.
        var accessibilityDescription: String {
            switch self {
            case .idle: "Curo is ready"
            case .typing: "Curo is ready for your task"
            case .analysing: "Curo is analysing the screen"
            case .waiting: "Curo is waiting for your action"
            case .completed: "Curo completed the task"
            }
        }
    }

    var mode: Mode = .idle
    var size: CGFloat = CuroTheme.Orb.inline

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives both the breath and the interior drift. One continuous value
    /// rather than several repeating animations, so nothing accumulates drift
    /// and the two motions stay in a known relationship.
    @State private var phase: Double = 0

    var body: some View {
        ZStack {
            bead
            if mode.isFlowing && !reduceMotion {
                interior
            }
            rim
            if mode == .completed {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(breath)
        .shadow(color: CuroTheme.Palette.accent.opacity(0.38),
                radius: size * CuroTheme.Orb.glowRatio, y: size * 0.05)
        .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
        .animation(reduceMotion ? nil : CuroTheme.Motion.standard, value: mode)
        .onAppear(perform: start)
        .accessibilityElement()
        .accessibilityLabel(mode.accessibilityDescription)
    }

    /// The body: a soft vertical gradient, lighter at the top, so it reads as a
    /// small object catching light rather than a flat dot.
    private var bead: some View {
        Circle()
            .fill(LinearGradient(
                colors: [CuroTheme.Palette.accent.opacity(0.95),
                         CuroTheme.Palette.accent.opacity(0.70)],
                startPoint: .top, endPoint: .bottom))
            .overlay(
                Circle()
                    .fill(LinearGradient(
                        colors: [.white.opacity(0.55), .clear],
                        startPoint: .top, endPoint: .center))
                    .padding(size * 0.06))
    }

    /// Two soft masses drifting inside the bead at unrelated rates, so the
    /// interior never quite repeats. Clipped to the circle, so the silhouette
    /// stays perfectly still while its inside moves — the orb is thinking, not
    /// wobbling.
    private var interior: some View {
        ZStack {
            // Light and shade rather than two tints of the accent: masses the
            // same colour as the bead they sit in read as a faint mottle at any
            // size, which is indistinguishable from the orb simply sitting there.
            Circle()
                .fill(.white.opacity(0.75))
                .frame(width: size * 0.50, height: size * 0.50)
                .offset(x: cos(phase * 1.0) * size * 0.18,
                        y: sin(phase * 1.37) * size * 0.16)
                .blur(radius: size * 0.11)

            Circle()
                .fill(.black.opacity(0.34))
                .frame(width: size * 0.58, height: size * 0.58)
                .offset(x: cos(phase * 0.73 + 2.1) * size * 0.20,
                        y: sin(phase * 1.09 + 1.2) * size * 0.17)
                .blur(radius: size * 0.12)
        }
        .clipShape(Circle())
    }

    private var rim: some View {
        Circle().strokeBorder(.white.opacity(0.28), lineWidth: max(0.6, size * 0.035))
    }

    /// A slow swell, and only in the states where Curo is actually doing or
    /// awaiting something.
    private var breath: CGFloat {
        guard !reduceMotion, mode.breathes else { return 1 }
        let swell = sin(phase * 2 * .pi / CuroTheme.Orb.breathPeriod)
        return 1 + CuroTheme.Orb.breathScale * CGFloat(swell)
    }

    private func start() {
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: 120).repeatForever(autoreverses: false)) {
            phase = 120
        }
    }
}
