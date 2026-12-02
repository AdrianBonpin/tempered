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
///
/// The two are not the same number on every keyboard. A page-prefixed device writes
/// the catalogue's own value (`0x700E3`); the Synthetic Temper writes the flat id
/// (`0xE3`). Carrying both is what lets the row be *named* by the catalogue — the one
/// table ticket 01 pinned against ZMK's published list — while the write stays in the
/// spelling the keyboard accepts (see `HIDUsageEncoding`).
struct KeySelectorOption: Identifiable, Equatable, Sendable {
    /// The catalogue row this option is.
    let entry: KeycodeCatalogue.Entry

    /// What picking it writes: the row's usage, spelled the way this device spells
    /// usages.
    let value: UInt32

    /// The value, which is unique: two rows that shared one would write one key under
    /// two names.
    var id: UInt32 { value }

    /// The catalogue's own value, which the row is filed and identified by.
    var usage: UInt32 { entry.usage }

    /// The keycap spelling: `VOL+`, `LGUI`, `Play/Pause`.
    var short: String { entry.short }

    /// The plain-English spelling: `Volume Up`, `Left GUI`.
    var plain: String { entry.plain }

    /// The heading this row is filed under.
    var group: KeycodeCatalogue.Group { entry.group }

    /// What VoiceOver says for the row: both spellings, because a screen-reader user
    /// may know the key by either, and the row's own text is two short lines.
    var voiceOverName: String {
        short == plain ? short : "\(short), \(plain)"
    }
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
/// `BehaviourParameterEditor.options(layerIDs:layerNames:usageEncoding:)` is the set
/// of values this keyboard's metadata admits in this device's spelling, and each of
/// those is resolved back to its catalogue row. That is why there is no second name
/// table and no second set of bounds here — a row is offered because the parameter
/// path would write it *and read it back as itself*, which is the same rule ticket 01
/// applied to the flat menu and is now the gate for the whole modal.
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
struct KeySelectorModel: Equatable, Sendable {
    /// The parameter's own editor: its bounds are the domain the list is drawn
    /// inside, and `clamped` is the validator the pick is checked against.
    let editor: BehaviourParameterEditor

    /// How this device spells a usage (see `HIDUsageEncoding`).
    let usageEncoding: HIDUsageEncoding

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
        mode: KeySelectorViewMode = .list,
        query: String = ""
    ) {
        self.editor = editor
        self.usageEncoding = usageEncoding
        self.mode = mode
        self.query = query
        self.options = Self.offered(editor: editor, usageEncoding: usageEncoding)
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
    private static func offered(
        editor: BehaviourParameterEditor,
        usageEncoding: HIDUsageEncoding
    ) -> [KeySelectorOption] {
        guard case .hidUsage = editor else { return [] }
        return editor
            .options(layerIDs: [], layerNames: [:], usageEncoding: usageEncoding)
            .compactMap { option in
                // The row the value reads back as. The label check is the guard that a
                // value is never offered under a name it would not read back as: the
                // option's label and this row's spelling are both the catalogue's.
                guard let entry = KeycodeCatalogue.entry(for: option.value),
                      entry.short == option.label
                else { return nil }
                return KeySelectorOption(entry: entry, value: option.value)
            }
    }
}
