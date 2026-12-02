import Foundation

/// The Profiles section's words, in one place.
///
/// The section has four states and each one has to explain itself without a person
/// guessing: an empty list that says *why* it is empty and what fills it, a store that
/// could not be read and says so, a save in flight, and a save that failed. The strings
/// live here rather than in a view body so a test can read them — the same division
/// `StockSettingsReset` makes for the rail's destructive verb — and so the vocabulary can
/// be checked against [GLOSSARY.md](../../../GLOSSARY.md): a Profile is a Profile, never a
/// "preset", and nothing in the app calls one "active".
enum ProfileSectionCopy {
    /// The action the ticket names, spelled exactly as the spec spells it. The empty state
    /// points at this button by name.
    static let saveAction = "Save current state as Profile…"

    /// The empty state: what is missing, and what a Profile is.
    static let emptyHeadline = "No Profiles yet"

    static let emptyDetail = """
    A Profile is a snapshot of this keyboard's whole editable state — its keymap, combos and \
    runtime behaviours — kept by Tempered and never written to the keyboard. Save the current \
    state to make the first one.
    """

    /// The section while the store is being read.
    static let reading = "Reading the Profiles…"

    /// A store that could not be read. The reason follows it, from `ProfileStoreError`.
    static let failedHeadline = "The Profiles store could not be loaded."

    static let failedDetail = """
    Nothing is listed, and nothing has been changed on disk: the store is left exactly as it \
    was so it can be recovered.
    """

    /// What the save action says when it cannot be offered, so a disabled button is not a
    /// mystery. `nil` when the action is available.
    static func saveHelp(isLocked: Bool, hasKeyboard: Bool) -> String? {
        if !hasKeyboard { return "A Profile is taken from a connected keyboard." }
        if isLocked { return "Unlock the keyboard to read its state for a Profile." }
        return "Save this keyboard's whole editable state as a Profile, kept by Tempered."
    }

    /// A row's spoken label: the three things it draws — icon, colour, title — in the order
    /// a person reads them.
    static func rowLabel(_ profile: Profile) -> String {
        "\(profile.title), \(profile.color.title), \(profile.icon.title)"
    }

    /// A row's tooltip: where it came from, and when. The timestamp is the store's own
    /// spelling (`ProfileTimestamp`), so the tooltip and the file agree.
    static func rowHelp(_ profile: Profile) -> String {
        """
        \(profile.title) — saved from \(profile.originDeviceName) on \
        \(ProfileTimestamp.text(profile.created)). Applying it is a validated Import, and it \
        never makes the profile the keyboard's state.
        """
    }
}
