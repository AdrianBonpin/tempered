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

    /// The empty state's headline: what is missing. One line, because a section's list is for its
    /// rows — the paragraph that explains what a Profile is sits in the section's ⓘ
    /// (`emptyDetail`, `EditorSidebarSection.info`).
    static let emptyHeadline = "No Profiles yet"

    /// What a Profile is, in full. Drawn in the Profiles section's ⓘ popover rather than under
    /// the first row: the words are unchanged, and they are still on screen with the action they
    /// qualify — one click away instead of in the list.

    static let emptyDetail = """
    A Profile is a snapshot of this keyboard's whole editable state — its keymap, combos and \
    runtime behaviours — kept by Tempered and never written to the keyboard. Save the current \
    state to make the first one, or import a settings file someone shared with you.
    """

    /// The action that imports a settings file into the list. A question about a **file**, not
    /// about the keyboard: it is offered in this section because the list is here, and the
    /// section exists only inside a session (spec, [Amendment 1](../../../docs/superpowers/specs/2026-12-02-tempered-v2.md#amendments)).
    static let importAction = "Import…"

    /// The action a row offers: write that Profile out as a settings file.
    static let exportAction = "Export…"

    /// **The sentence this ticket cannot leave unsaid.**
    ///
    /// An import validates the file against itself — its schema version and its internal
    /// consistency — and nothing else. Full device-level validation
    /// happens at apply time, through the same validated Import path as any other Profile. The
    /// copy says so where the action is — in the Profiles section's ⓘ, beside the heading that
    /// names the list Import fills — on the panel, and in the report after an import, so the
    /// structural check never implies more safety than it has.
    static let importNote = """
    A settings file is checked here against itself — that it is one keymap and that its version is one Tempered reads. Full validation against a keyboard happens when you apply the Profile, and a document that does not fit is refused whole then.
    """

    /// The open panel's message: the same truth, on the panel a person is reading when they
    /// pick the file.
    static let importPanelMessage = """
    A settings file: a Profile Tempered exported, or a keymap document. It is checked against itself now — full validation against a keyboard happens when you apply the Profile.
    """

    /// The save panel's message: what the file is, in the vocabulary of the thing it holds.
    static let exportPanelMessage = """
    This Profile as a settings file: its title, icon, colour and origin keyboard, around the same keymap document Export writes.
    """

    /// The section while the store is being read.
    static let reading = "Reading the Profiles…"

    /// A store that could not be read. The reason follows it, from `ProfileStoreError`.
    static let failedHeadline = "The Profiles store could not be loaded."

    static let failedDetail = """
    Nothing is listed, and nothing has been changed on disk: the store is left exactly as it \
    was so it can be recovered.
    """

    /// What the import action says when it cannot be offered — a store this build could not
    /// read is never written over, so importing into it would be a write that destroys the
    /// only copy of whatever the file holds. `nil` when the action is available.
    static func importHelp(storeIsUnreadable: Bool) -> String? {
        guard storeIsUnreadable else {
            return """
            Import a settings file into Profiles. It is checked against itself now, and against a \
            keyboard when you apply it.
            """
        }
        return "The Profiles store could not be read, so importing would write over it."
    }

    /// The export action's tooltip, naming the Profile it would write out.
    static func exportHelp(_ profile: Profile) -> String {
        "Write \"\(profile.title)\" to a settings file, with no keyboard needed."
    }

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

    // MARK: - A row's verbs

    /// A row's **Apply** as it is spoken: the verb and the Profile it acts on, so a list of
    /// identical buttons is a list a person can tell apart. The verb is drawn as a glyph at a
    /// sidebar's width, so this label is the only place the word appears in the tree.
    static func applyVerbLabel(_ profile: Profile) -> String {
        "Apply \(profile.title)"
    }

    /// **Manage** inside the verbs' `⋯` fallback, and as the row's VoiceOver action: the ellipsis
    /// promises the popover, and the row it belongs to is already named by the element it is an
    /// action on.
    static let manageVerbLabel = "Manage…"

    /// A row's **Export** as it is spoken, with what it writes.
    static func exportVerbLabel(_ profile: Profile) -> String {
        "Export \(profile.title) to a settings file"
    }

    /// The `⋯` a row draws when three verbs do not fit, as it is spoken: the verbs are not named
    /// one by one, so the label has to promise them and name the row they belong to.
    static func moreVerbsLabel(_ profile: Profile) -> String {
        "More actions for \(profile.title)"
    }

    /// The `⋯`'s tooltip.
    static let moreVerbsHelp = "Apply, manage or export this Profile."

    // MARK: - The manage popover (ticket 12)

    /// The row's manage button, as VoiceOver says it: the verb and the profile it acts on, so
    /// a list of identical buttons is a list a person can tell apart.
    static func manageLabel(_ profile: Profile) -> String {
        "Manage \(profile.title)"
    }

    /// The manage button's tooltip.
    static let manageHelp = "Rename, re-icon, re-colour, duplicate or delete this Profile."

    /// The popover's heading.
    static let manageTitle = "Manage Profile"

    /// The name field's label.
    static let titleLabel = "Title"

    /// What the name field is for.
    static let titleHelp = "What this Profile is called in the sidebar."

    /// The curated sets' two labels. They are headings rather than placeholders because both
    /// are choices from fixed sets, not free-form input (spec open question 4).
    static let iconLabel = "Icon"
    static let colorLabel = "Colour"

    /// Duplicating one profile: what it makes, and that the two are independent.
    static let duplicateAction = "Duplicate"

    static let duplicateHelp = "Make an independent copy of this Profile, with the same contents. Editing one never changes the other."

    /// Deleting one profile — a destructive verb, so it is spelled with the ellipsis that
    /// promises a confirmation, and the confirmation names what it drops.
    static let deleteAction = "Delete Profile…"

    static func deleteHelp(_ profile: Profile) -> String {
        "Remove \(profile.title) from Tempered. Nothing on the keyboard changes."
    }

    /// The confirmation's title: the one profile it removes, by name.
    static func deleteTitle(_ profile: Profile) -> String {
        "Delete the Profile “\(profile.title)”?"
    }

    /// The confirmation's body: what is dropped, what is not, and that it cannot be undone.
    /// The keyboard sentence is the point of the confirm — a Profile is the app's data
    /// (ADR 0003), and deleting one is not a change to the keyboard.
    static let deleteDetail = """
    The stored Profile is removed from Tempered, and this cannot be undone. Nothing on the \
    keyboard changes: its Keymap, combos and behaviours are left exactly as they are.
    """

    /// The confirmation's button.
    static let deleteConfirmLabel = "Delete Profile"

    /// The popover's dismissal.
    static let doneLabel = "Done"

    /// A management write in flight, so a click that changes something says it is landing.
    static let writing = "Saving the change…"
}
