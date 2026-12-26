#if DEBUG
import Foundation

/// Counts how often each kind of interaction is actually guided, during
/// development only.
///
/// ## Why this exists
///
/// B1 added interaction semantics but deliberately stopped short of drag
/// coordinates, a drag path, or a second target rectangle. Whether that
/// machinery is worth building depends on a number nobody has yet: how often
/// Curo really needs a non-click interaction. This counter is how that number
/// gets measured before the complexity is committed to.
///
/// ## Privacy
///
/// `#if DEBUG` only, so it does not exist in a release build. Counts live in
/// memory for the lifetime of the process and are **never** written to disk,
/// never logged with screen content, and never transmitted anywhere. It records
/// a tally of five enum cases and nothing else — no goals, no instructions, no
/// target labels, no screenshots.
/// Lock-guarded rather than actor- or `@Observable`-based: a provider adapter is
/// not MainActor-isolated, so an unrecognised value has to be recordable from
/// whatever thread `URLSession` delivered the response on.
final class InteractionMetrics: @unchecked Sendable {

    /// Shared so the closed loop, the adapters and diagnostics see the same
    /// tally without threading an instance through every layer. Debug-only, so
    /// this adds no global state to the shipping app.
    static let shared = InteractionMetrics()

    private let lock = NSLock()
    private var _counts: [Interaction: Int] = [:]
    private var _unrecognised: [String: Int] = [:]

    private init() {}

    /// Records one guided step. Called where a step becomes guidance the user
    /// actually sees, not at decode time — an analysis that never reaches the
    /// screen is not a step the user needed.
    func record(_ interaction: Interaction) {
        lock.lock(); defer { lock.unlock() }
        _counts[interaction, default: 0] += 1
    }

    /// Interactions a provider sent that Curo did not recognise, kept so schema
    /// drift shows up as a count. Arbitrary model text may contain screen data.
    func recordUnrecognised(_ rawValue: String) {
        lock.lock(); defer { lock.unlock() }
        _unrecognised["[redacted]", default: 0] += 1
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        _counts.removeAll()
        _unrecognised.removeAll()
    }

    var counts: [Interaction: Int] {
        lock.lock(); defer { lock.unlock() }
        return _counts
    }

    var unrecognised: [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return _unrecognised
    }

    var total: Int { counts.values.reduce(0, +) }

    /// Share of steps that were something other than a click — the single
    /// number that decides whether B2 is worth building.
    var nonClickShare: Double {
        let snapshot = counts
        let sum = snapshot.values.reduce(0, +)
        guard sum > 0 else { return 0 }
        return Double(sum - snapshot[.click, default: 0]) / Double(sum)
    }

    /// One line per case, in a stable order so the display does not reshuffle.
    var summaryLines: [(label: String, count: Int)] {
        let snapshot = counts
        return Interaction.allCases.map { ($0.rawValue, snapshot[$0, default: 0]) }
    }
}
#endif
