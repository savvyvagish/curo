import Foundation

/// How the user should interact with the thing Curo is pointing at.
///
/// ## What this is not
///
/// This is a **description**, never a command. Nothing in Curo consumes an
/// `Interaction` to perform anything: there is no code path from any case here
/// to `CGEvent`, to an Accessibility action, or to a synthesised keystroke, and
/// there must never be one. `.drag` means "the user should drag" in exactly the
/// same sense that a sentence in the guidance bubble does.
///
/// ## Why it exists
///
/// Curo's step model previously assumed a target was something to click. That
/// held until efficient-strategy planning arrived: the correct next step for
/// filling a spreadsheet column is to *drag* a fill handle, and "click the fill
/// handle" is simply the wrong verb for it. The instruction already said the
/// right thing, but nothing structured said what kind of action it was, so the
/// UI, diagnostics and accessibility layer could not tell the difference.
///
/// ## Provider-neutral
///
/// Every adapter maps its own wire vocabulary into these cases inside its own
/// file. No vendor's spelling reaches this type, and the guidance UI knows only
/// these five values.
enum Interaction: String, CaseIterable, Equatable, Sendable {

    /// Click or tap the target.
    case click

    /// Press and hold the target, then move to somewhere the instruction
    /// describes in words. B1 carries no end coordinate on purpose — the
    /// destination lives in the instruction until there is evidence that drags
    /// are common enough to justify a second anchor.
    case drag

    /// Enter text into the target.
    case type

    /// Select or highlight the target.
    case select

    /// Read or confirm what the target shows, without changing anything. The
    /// one case that asks for no manipulation at all.
    case inspect

    /// What Curo assumes when a provider says nothing.
    ///
    /// `click` keeps every response that predates this type — and Gemini's,
    /// which does not emit the field — working exactly as before.
    static let `default`: Interaction = .click

    /// Short verb shown next to the target label. Sentence case, because it sits
    /// in running text rather than acting as a button.
    var affordanceLabel: String {
        switch self {
        case .click: "Click"
        case .drag: "Drag"
        case .type: "Type"
        case .select: "Select"
        case .inspect: "Check"
        }
    }

    /// Phrase used when describing the step to assistive technology, so a
    /// VoiceOver user learns the *kind* of action, not just its wording.
    var accessibilityVerb: String {
        switch self {
        case .click: "Click"
        case .drag: "Drag and hold"
        case .type: "Type into"
        case .select: "Select"
        case .inspect: "Look at"
        }
    }

    // MARK: - Decoding

    /// Turns a provider's raw value into an `Interaction`, without ever failing.
    ///
    /// Three steps, in order:
    ///
    /// 1. The raw value, when it is one Curo knows.
    /// 2. Otherwise the instruction's own leading verb — because a response that
    ///    says "Drag the fill handle down to A20" while sending an unrecognised
    ///    interaction is better read as a drag than silently flattened to a
    ///    click. This is a *fallback*, never an override: a valid explicit value
    ///    always wins.
    /// 3. Otherwise `.default`.
    ///
    /// An unrecognised value is reported through `unrecognised` so it shows up in
    /// diagnostics instead of vanishing.
    static func resolve(
        rawValue: String?,
        instruction: String,
        unrecognised: (String) -> Void = { _ in }
    ) -> Interaction {
        if let rawValue {
            let normalised = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let known = Interaction(rawValue: normalised) { return known }
            if !normalised.isEmpty { unrecognised(rawValue) }
        }
        return inferred(from: instruction) ?? .default
    }

    /// Best guess from an instruction's leading verb.
    ///
    /// Deliberately narrow — it reads the *first* verb only, and returns nil
    /// rather than guessing from a word buried mid-sentence. "Click Save, then
    /// the drag handle appears" is a click, and a looser match would call it a
    /// drag.
    static func inferred(from instruction: String) -> Interaction? {
        let firstWord = instruction
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .prefix { $0.isLetter }

        return switch String(firstWord) {
        case "drag": .drag
        case "type", "enter", "write": .type
        case "select", "choose", "highlight": .select
        case "check", "look", "read", "confirm", "verify": .inspect
        case "click", "tap", "press": .click
        default: nil
        }
    }
}
