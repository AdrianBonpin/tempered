import Foundation

/// Which of the Key Selector's view modes is showing.
///
/// Data, not view state: ticket 10's drawn keyboard is a second rendering of the
/// same catalogue and the same write path, so the mode belongs to the model the
/// sheet owns. A mode held in a `@State` beside the list would have been dropped by
/// every redraw the search causes, and ticket 10 would have had to move it before it
/// could add a toggle.
enum KeySelectorViewMode: String, CaseIterable, Sendable {
    /// The grouped, searchable list.
    case list

    /// The drawn HID keyboard (ticket 10).
    case keyboard

    /// What the mode chip in the sheet's header says.
    var title: String {
        switch self {
        case .list: "List"
        case .keyboard: "Keyboard"
        }
    }
}

/// One row of the Key Selector: a row of the keycode catalogue, and the value
/// picking it writes in this device's spelling.
/// The two are not the same number on every keyboard. A page-prefixed device writes
/// the catalogue's own value (`0x700E3`); the Synthetic Temper writes the flat id
/// (`0xE3`). Carrying both is what lets the row be *filed and identified* by the
/// catalogue — the one table ticket 01 pinned against ZMK's published list — while the
/// write stays in the spelling the keyboard accepts (see `HIDUsageEncoding`).
///
/// ## Two spellings, and which one is which
///
/// `entry` is the catalogue's, and it is the **identity**: which row a value decodes
/// to must never depend on a preference, or a search that finds a row would stop
/// finding it when the user changed a setting. `short`/`plain` are what the row
/// **draws**, and those follow `display` — the same `ModifierDisplay` the keycaps
/// behind the sheet read, so the modal cannot call a key `LGUI` while the keycap
/// beside it draws ⌘ (ticket 08's whole point).
struct KeySelectorOption: Identifiable, Equatable, Sendable {
    /// The catalogue row this option is, in the catalogue's own spelling — the row
    /// this value decodes to, whatever convention the user chose.
    let entry: KeycodeCatalogue.Entry

    /// What picking it writes: the row's usage, spelled the way this device spells
    /// usages.
    let value: UInt32

    /// The convention this row is **drawn** in (see `ModifierDisplay`). Carried on the
    /// row rather than read from the model at draw time, so a row cannot be labelled
    /// by two different conventions in the same sheet.
    let display: ModifierDisplay

    /// The value, which is unique: two rows that shared one would write one key under
    /// two names.
    var id: UInt32 { value }

    /// The value as the UI tests name a square by: `0x04`, `0xE3`, `0x700E8`. The
    /// keycode's own number, padded to two digits so the keyboard page's first keys read
    /// as ZMK writes them, so a test that names a square names the value it writes.
    var identifier: String { String(format: "0x%02X", value) }

    /// The catalogue's own value, which the row is filed and identified by.
    var usage: UInt32 { entry.usage }

    /// The keycap spelling, in `display`'s convention: `VOL+`, `Play/Pause`, and for a
    /// modifier `⌘` / `⊞` / `LGUI`.
    var short: String { HIDUsageName.label(value, display: display) }

    /// The plain-English spelling, in the same convention: `Volume Up`, `Left GUI` —
    /// and `⌘` under an icon convention, which spells a glyph in both of its columns
    /// on purpose.
    var plain: String { HIDUsageName.sentence(value, display: display) }

    /// The heading this row is filed under.
    var group: KeycodeCatalogue.Group { entry.group }

    /// What VoiceOver says for the row: both spellings, because a screen-reader user
    /// may know the key by either, and the row's own text is two short lines.
    ///
    /// Both are in `display`'s convention, which is what the keycap behind the sheet
    /// says for the same binding: an icon convention spells a glyph in both of its
    /// columns, so the row announces `⌘` there and the canvas publishes `⌘, KP, Key
    /// Press` for the same key. The text convention is where the pair is said out loud
    /// (`LGUI, Left GUI`).
    var voiceOverName: String {
        short == plain ? short : "\(short), \(plain)"
    }

    /// The authored explanation for this keycode, when the two spellings above do not
    /// say what pressing it does (`KeycodeNotes`). `nil` for the keys whose keycap and
    /// plain name already answer the question — `VOL+` is not improved by a sentence.
    var note: String? { entry.note }

    /// The one line the sheet draws under the grid when this square is the one being
    /// explained: **`VOL+ · Volume Up · Media`**, and
    /// **`KPSPC · Keypad Space · Keypad — the space bar on the numeric keypad`** when
    /// there is a note.
    ///
    /// A row whose two spellings are the same word is named once (`A · Letters`) rather
    /// than twice: the pair exists to show the keycap and the sentence side by side, and
    /// `A · A · Letters` says nothing the shorter line does not.
    var explanation: String {
        let identity = short == plain
            ? "\(short) · \(group.title)"
            : "\(short) · \(plain) · \(group.title)"
        guard let note else { return identity }
        return "\(identity) — \(note)"
    }

    /// What activating this square does, and — when it has one — what the key means, so
    /// the explanation is not only a line of text under the grid that VoiceOver skips
    /// over. The note is the same sentence the detail line draws.
    ///
    /// The **parameter's own name** is part of the sentence, and it is the caller's because
    /// only the caller knows it: the squares are shared, and `Writes A` alone lost the fact
    /// that the write goes to `Key Press` (or `Modifiers`, or `Hold`) — the one thing the
    /// hint was for.
    func actionHint(parameter: String) -> String {
        guard let note else { return "Writes \(plain) to \(parameter)" }
        return "Writes \(plain) to \(parameter) — \(note)"
    }
}

// MARK: - One square of the shared choice grid

extension KeySelectorOption: ChoiceGridItem {
    // `value`, `short`, `explanation` and `voiceOverName` are already this row's own
    // answers — the same ones the list drew and the squares draw — so the conformance is
    // the statement that a keycap *is* a choice-grid item, not a second spelling of one.
}

/// One heading of the Key Selector's list, and the rows filed under it.
struct KeySelectorSection: Identifiable, Equatable, Sendable {
    let group: KeycodeCatalogue.Group
    let options: [KeySelectorOption]

    var id: String { group.rawValue }
    var title: String { group.title }
}

/// The modal's whole state: what it offers, what is typed into it, and which view
/// mode it is in.
///
/// ## What it offers
///
/// The list is the keycode catalogue **projected onto what one parameter can carry**:
/// `BehaviourParameterEditor.options(layerIDs:layerNames:usageEncoding:modifierDisplay:)`
/// is the set of values this keyboard's metadata admits in this device's spelling, and
/// each of those is resolved back to its catalogue row. That is why there is no second
/// name table and no second set of bounds here — a row is offered because the parameter
/// path would write it *and read it back as itself*, which is the same rule ticket 01
/// applied to the flat menu and is now the gate for the whole modal. The projection is
/// asked for in the text convention (see `offered`), because "reads back as itself" is a
/// question about the row and not about the spelling on screen.
///
/// Two classes of catalogue row are therefore not offered, and both are deliberate:
///
/// - **ZMK's 24 modifier-wrapped aliases** (`EXCLAMATION` is `LS(NUMBER_1)`). A
///   keycode parameter carries one usage; the write path clamps a wrapped value
///   against its page and keeps the usage, so a pick of `!` would arrive as `1`.
/// - **Rows this keyboard's bounds or spelling would rename** — a bare-speaking
///   device's `F20` (bare `0x6F` is Brightness Up), the generic-desktop power keys
///   without a page, a `K_PP` above a metadata bound. Offering one would put a
///   different key on the wire than the row named, which is the same class of lie as
///   a hex keycap.
///
/// ## Search
///
/// The search is `KeycodeCatalogue.Entry.matches(_:)` — the catalogue's own, so short
/// spellings, plain spellings and every alias ZMK publishes (plus the words an owner
/// searches by: `cmd`, `play`) all find the row, and the modal cannot drift from the
/// table it is drawing.
///
/// **The search is deliberately convention-independent.** It matches the catalogue's
/// own words, not the words the row happens to be drawn with, because what a key *is*
/// is not a preference: `cmd` and `left gui` find `LGUI` under every convention, and
/// they go on doing so when the row above them reads `⌘`. A search that followed the
/// convention would make a key unfindable by the name its owner's keymap uses — a ⌘
/// glyph is neither typeable nor what ZMK calls the key — and the words to type are
/// then a moving target nobody can learn.
///
/// ## The convention
///
/// `modifierDisplay` is the document's (`KeymapDocument.modifierDisplay`), and it is
/// passed in rather than read from the environment here: this is a plain value with no
/// view around it, and a surface that picked its own convention is the disagreement
/// ticket 08 exists to prevent. It is a **drawing** choice — the rows' labels and the
/// header's "currently …" — and never an identity one; see `KeySelectorOption`.
struct KeySelectorModel: Equatable, Sendable {
    /// The parameter's own editor: its bounds are the domain the list is drawn
    /// inside, and `clamped` is the validator the pick is checked against.
    let editor: BehaviourParameterEditor

    /// How this device spells a usage (see `HIDUsageEncoding`).
    let usageEncoding: HIDUsageEncoding

    /// Which convention this sheet draws a modifier in — the document's, so the list
    /// and the keycaps behind it agree (`ModifierDisplay`).
    let modifierDisplay: ModifierDisplay

    /// The view mode the sheet is showing. Ticket 10's toggle writes this.
    private(set) var mode: KeySelectorViewMode

    /// What is typed into the search field.
    private(set) var query: String

    /// Every keycode this parameter admits, in the catalogue's value order — one
    /// rendering of both modes, so ticket 10's drawn keyboard picks from the same set.
    let options: [KeySelectorOption]

    init(
        editor: BehaviourParameterEditor,
        usageEncoding: HIDUsageEncoding,
        modifierDisplay: ModifierDisplay = .appDefault,
        mode: KeySelectorViewMode = .list,
        query: String = ""
    ) {
        self.editor = editor
        self.usageEncoding = usageEncoding
        self.modifierDisplay = modifierDisplay
        self.mode = mode
        self.query = query
        self.options = Self.offered(
            editor: editor,
            usageEncoding: usageEncoding,
            modifierDisplay: modifierDisplay
        )
    }

    /// The rows the current search keeps, across every heading.
    var matches: [KeySelectorOption] {
        options.filter { $0.entry.matches(query) }
    }

    /// The list as it is drawn: the catalogue's headings in the catalogue's order,
    /// each with its matching rows, and no empty heading.
    var sections: [KeySelectorSection] {
        let matches = matches
        return KeycodeCatalogue.Group.allCases.compactMap { group in
            let rows = matches.filter { $0.group == group }
            return rows.isEmpty ? nil : KeySelectorSection(group: group, options: rows)
        }
    }

    /// Whether the search found nothing — the sheet's own no-match state.
    var isEmpty: Bool { matches.isEmpty }

    /// What the sheet's explanation line reads when nothing is hovered and the cursor
    /// has not landed on a square: the binding's own explanation, or — for a value this
    /// parameter would not read back as itself — a sentence saying so, because the line
    /// must never be blank and its height must never move.
    func restingExplanation(for value: UInt32) -> String {
        option(for: value)?.explanation
            ?? "\(HIDUsageName.label(value, display: modifierDisplay)) · not one of the keycodes offered here"
    }

    /// The row a Return in the search field picks: the first the search found.
    var firstMatch: KeySelectorOption? { matches.first }

    /// The row for a value this device holds, when it is one of the offered ones. A
    /// binding can hold a keycode this parameter would not admit back (a `&kp K_PP`
    /// above a metadata bound, say), and then nothing in the list is marked current
    /// rather than a neighbour being marked for it.
    func option(for value: UInt32) -> KeySelectorOption? {
        options.first { $0.value == value }
    }

    mutating func setQuery(_ query: String) {
        self.query = query
    }

    mutating func setMode(_ mode: KeySelectorViewMode) {
        self.mode = mode
    }

    // MARK: - The drawn keyboard's view of the same catalogue (ticket 10)

    /// The offered row for a **catalogue usage**, which is what a drawn key carries.
    ///
    /// Not the same lookup as `option(for:)`: that one takes the device's value (a
    /// bare `0xE3` or a page-prefixed `0x700E3`), while a key on the board names the
    /// catalogue's row (`0x700E3`) so one board draws on every keyboard's spelling.
    /// The translation from usage to value happens here and nowhere else, which is
    /// what keeps the two modes from picking different numbers for one key.
    func option(forUsage usage: UInt32) -> KeySelectorOption? {
        options.first { $0.usage == usage }
    }

    /// What the board can do with one drawn key: pick it, draw it disabled and say
    /// why, or (never, for a layout this client ships) draw nothing because the key
    /// is not a catalogue row.
    ///
    /// The three cases are the whole contract between the board and the model, so the
    /// view has no rules of its own: a drawn key is live exactly when the list offers
    /// it and the search keeps it.
    func drawnKeyState(for key: KeySelectorKeyboardLayout.Key) -> KeySelectorDrawnKeyState {
        guard let entry = KeycodeCatalogue.entry(for: key.usage) else { return .fictional }
        guard let option = option(forUsage: key.usage) else {
            return .unavailable(entry, .notAdmitted)
        }
        guard entry.matches(query) else {
            return .unavailable(entry, .filteredOut)
        }
        return .pickable(option)
    }

    /// The offering: the values the parameter path admits, resolved to the catalogue
    /// rows they are.
    ///
    /// A parameter that is not a HID usage has no keycodes to select — a layer or an
    /// enumeration is edited by its own control — so it offers nothing rather than
    /// matching its values against the catalogue by accident.
    ///
    /// The editor's options are asked for in `.text` **on purpose**: the read-back
    /// guard asks *which catalogue row* a value decodes to, and that answer must not
    /// move when the user changes a convention. Comparing against the convention the
    /// row is drawn in is exactly the bug this reconciliation fixes — `"LGUI" == "⌘"`
    /// is false, so asking for the user's spelling filtered all eight modifier keycodes
    /// out of the list. The drawn spelling is applied afterwards, on the option, from
    /// the same `entry` that passed the guard.
    private static func offered(
        editor: BehaviourParameterEditor,
        usageEncoding: HIDUsageEncoding,
        modifierDisplay: ModifierDisplay
    ) -> [KeySelectorOption] {
        guard case .hidUsage = editor else { return [] }
        return editor
            .options(
                layerIDs: [],
                layerNames: [:],
                usageEncoding: usageEncoding,
                modifierDisplay: .text
            )
            .compactMap { option in
                // The row the value reads back as, in the catalogue's own spelling: the
                // guard that a value is never offered under a name it would not read
                // back as.
                guard let entry = KeycodeCatalogue.entry(for: option.value),
                      entry.short == option.label
                else { return nil }
                return KeySelectorOption(
                    entry: entry,
                    value: option.value,
                    display: modifierDisplay
                )
            }
    }
}
