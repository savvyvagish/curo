/// The states Curo's interface can occupy.
///
/// Phase 0 needs exactly two. The states describing an active guidance session —
/// thinking, guiding, waiting for the user, completed, error — are deliberately
/// absent until the behaviour behind them exists; an enum full of unreachable
/// cases would be a false promise about what the app can do.
enum CuroMode: Equatable {
    /// Curo is resident in the menu bar with nothing on screen.
    case idle

    /// The chat overlay is visible and holding keyboard focus.
    case chatOpen
}
