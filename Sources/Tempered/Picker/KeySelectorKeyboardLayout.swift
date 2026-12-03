import Foundation

/// The **drawn HID keyboard** the Key Selector's second view mode draws: rows of
/// authored key positions, each naming one row of `KeycodeCatalogue`.
///
/// # Provenance: authored data, not a generated artefact
///
/// This table is **hand-authored data for the Key Selector**. It is a generic
/// HID reference keyboard, typed out by hand the way `KeycodeCatalogue` is, and it
/// is:
///
/// - **not generated** by any script, and has no generator to re-run;
/// - **not imported** from a firmware layout — it does not read
///   `firmware/temper.dtsi`, the bundled Temper layout
///   (`Sources/Tempered/Device/Generated/TemperLayout.swift`), the device's
///   Physical Layout, or anything else the keyboard sent;
/// - **never presented as firmware-derived.** The Keyboard view says so on screen
///   (`keyselector.keyboard.note`), because the rest of the app is
///   firmware-authoritative about geometry: the canvas draws the device's own
///   Physical Layout, key for key, and this board must not be mistaken for it.
///
/// `scripts/lint.sh` guards both halves of that claim: the provenance note has to
/// be here, and this file may not name the firmware layout types.
///
/// # What it is for
///
/// The board exists so a keycode can be found where a keymap owner looks for it —
/// its place on a keyboard — instead of only by name in a list. It is a **second
/// rendering of one catalogue and one write path** (see `KeySelectorModel`): a key
/// here carries a catalogue *usage*, and the view resolves it through the same
/// offered options the list draws, so the board cannot offer a keycode the list
/// would refuse. Where the parameter does not admit a key, the board draws it
/// **disabled with the reason** rather than leaving a hole: a keyboard picture with
/// no F row would say something false about the keyboard, and the truth is that
/// this one keycode is not writable there.
///
/// # What it deliberately does not carry
///
/// The spec's open question 5 left the row set to implementation. Settled here:
///
/// - **Power** keys, because the generic-desktop ones are page 0x01 — refused by
///   ZMK's `validate_hid_usage` and therefore absent from the list too — and the
///   keyboard page's sleep/lock keys have no place on the printed board.
/// - **Language / international** keys, and the consumer page's several hundred
///   application-control usages: no place on a keyboard picture either.
/// - **Pixel geometry beyond row order, key widths and the leading gap of an
///   offset row.** The handle is "row, width in key units"; rotation, stagger and
///   the device's own spacing are the Physical Layout's business, not this board's
///   (spec: keycap spacing is a rendering inset, and nobody "fixes" the firmware's
///   geometry).
enum KeySelectorKeyboardLayout {
    /// One drawn key: which catalogue row it is, and how many key units wide it is.
    struct Key: Identifiable, Equatable, Sendable {
        /// The catalogue's own value for this key (`0x70014` for `Q`) — a *usage*,
        /// not a device value, so the same board draws on every keyboard's spelling
        /// and the view resolves it through `KeySelectorModel`.
        let usage: UInt32

        /// The key's width in key units. Every row of the main block sums to the
        /// same total, which is what makes it read as a keyboard.
        let width: Double

        init(_ usage: UInt32, width: Double = 1) {
            self.usage = usage
            self.width = width
        }

        var id: UInt32 { usage }
    }

    /// One row of keys, left to right, with the inset of a row that starts mid-key
    /// (the navigation cluster's up arrow).
    struct Row: Identifiable, Equatable, Sendable {
        let keys: [Key]

        /// How far the row starts from the left edge, in key units.
        let leadingGap: Double

        init(keys: [Key], leadingGap: Double = 0) {
            self.keys = keys
            self.leadingGap = leadingGap
        }

        /// The row's keys make it unique: a user-visible row has no other identity,
        /// and naming it by content keeps the board's drawing honest.
        var id: String { keys.map { String(format: "%X", $0.usage) }.joined(separator: "-") }
    }

    /// A side-by-side column of rows: the main keyboard, the navigation cluster, the
    /// keypad.
    struct Block: Identifiable, Equatable, Sendable {
        /// What the block is, for the file's own readability and for a test failure
        /// that has to name which block is wrong. Not drawn.
        let title: String

        let rows: [Row]

        var id: String { title }
    }

    /// The media strip above the function row: mute, the two volume keys, and the
    /// transport keys ZMK names on the keyboard page. A strip rather than a block,
    /// because that is where a keyboard prints these keys; the keys are three units
    /// wide so the strip spans the board beneath it instead of huddling in a corner.
    static let mediaStrip = Row(keys: [
        Key(0x7007F, width: 3), // Mute
        Key(0x70081, width: 3), // Volume Down
        Key(0x70080, width: 3), // Volume Up
        Key(0x700EA, width: 3), // Previous Track
        Key(0x700E8, width: 3), // Play/Pause
        Key(0x700EB, width: 3), // Next Track
        Key(0x700E9, width: 3), // Stop
        Key(0x700EC, width: 3), // Eject
    ])

    /// The board, as columns laid out left to right.
    static let blocks: [Block] = [
        Block(title: "Main", rows: [
            // Escape, F1–F12.
            Row(keys: [Key(0x70029)] + (0x7003A...0x70045).map { Key($0) }),
            // F13–F24: ZMK's full function range, which every 104-key board prints.
            Row(keys: (0x70068...0x70073).map { Key($0) }),
            // ` 1 2 3 4 5 6 7 8 9 0 - = Backspace
            Row(keys: [
                Key(0x70035), Key(0x7001E), Key(0x7001F), Key(0x70020), Key(0x70021),
                Key(0x70022), Key(0x70023), Key(0x70024), Key(0x70025), Key(0x70026),
                Key(0x70027), Key(0x7002D), Key(0x7002E), Key(0x7002A, width: 2),
            ]),
            // Tab Q W E R T Y U I O P [ ] \
            Row(keys: [
                Key(0x7002B, width: 1.5), Key(0x70014), Key(0x7001A), Key(0x70008),
                Key(0x70015), Key(0x70017), Key(0x7001C), Key(0x70018), Key(0x7000C),
                Key(0x70012), Key(0x70013), Key(0x7002F), Key(0x70030),
                Key(0x70031, width: 1.5),
            ]),
            // Caps A S D F G H J K L ; ' Enter
            Row(keys: [
                Key(0x70039, width: 1.75), Key(0x70004), Key(0x70016), Key(0x70007),
                Key(0x70009), Key(0x7000A), Key(0x7000B), Key(0x7000D), Key(0x7000E),
                Key(0x7000F), Key(0x70033), Key(0x70034), Key(0x70028, width: 2.25),
            ]),
            // Shift Z X C V B N M , . / Shift
            Row(keys: [
                Key(0x700E1, width: 2.5), Key(0x7001D), Key(0x7001B), Key(0x70006),
                Key(0x70019), Key(0x70005), Key(0x70011), Key(0x70010), Key(0x70036),
                Key(0x70037), Key(0x70038), Key(0x700E5, width: 2.5),
            ]),
            // Control Alt GUI Space GUI Alt Control
            Row(keys: [
                Key(0x700E0, width: 1.25), Key(0x700E2, width: 1.25), Key(0x700E3, width: 1.5),
                Key(0x7002C, width: 7),
                Key(0x700E7, width: 1.5), Key(0x700E6, width: 1.25), Key(0x700E4, width: 1.25),
            ]),
        ]),
        // The clusters' keys are a quarter wider than the main block's: a keyboard's
        // navigation and keypad keys are, and their labels (`PGDN`, `KPNUM`) need it.
        Block(title: "Navigation", rows: [
            Row(keys: nav(0x70049, 0x7004A, 0x7004B)), // Insert Home Page Up
            Row(keys: nav(0x7004C, 0x7004D, 0x7004E)), // Delete End Page Down
            Row(keys: nav(0x70052), leadingGap: 1.25), // Up, over the middle column
            Row(keys: nav(0x70050, 0x70051, 0x7004F)), // Left Down Right
        ]),
        Block(title: "Keypad", rows: [
            Row(keys: nav(0x70053, 0x70054, 0x70055, 0x70056)), // Num / * -
            Row(keys: nav(0x7005F, 0x70060, 0x70061, 0x70057)), // 7 8 9 +
            Row(keys: nav(0x7005C, 0x7005D, 0x7005E, 0x70058)), // 4 5 6 Enter
            Row(keys: nav(0x70059, 0x7005A, 0x7005B, 0x70067)), // 1 2 3 =
            Row(keys: [Key(0x70062, width: 2.25), Key(0x70063, width: 1.25), Key(0x70085, width: 1.25)]), // 0 . ,
            Row(keys: nav(0x700B6, 0x700B7, 0x70086, 0x700D8)), // ( ) =AS Clear
            Row(keys: nav(0x700CD)), // Space
        ]),
    ]

    /// A cluster key: one and a quarter units, the width a navigation or keypad key is
    /// printed at.
    private static func nav(_ usages: UInt32...) -> [Key] {
        usages.map { Key($0, width: 1.25) }
    }

    /// Every key on the board, strip and blocks alike, in drawing order.
    static let allKeys: [Key] = mediaStrip.keys + blocks.flatMap { $0.rows.flatMap(\.keys) }
}

/// The drawn board's **size**, derived from the authored table above and from nothing else.
///
/// The board used to be a fixed 648 × 220 (its unit was a constant), so the sheet it was drawn in
/// was mostly empty: the owner's note was a board huddled in the upper-left of a 900-point sheet.
/// It is now a function of the room it is given — the sheet scales it to fill that room, keeping
/// the aspect ratio the table was authored at — and the sheet's own size is a function of the
/// board (`KeySelectorGridMetrics.sheetSize(for:)`), so neither can leave a hole for the other.
///
/// Every number here is read off the table: a key added to a row, a row added to a block or a
/// block's width changing all move these values without anyone editing a scale factor by hand.
/// The *provenance* of the table is unchanged and is the point: this is authored data for the
/// selector, scaled — never firmware geometry, and never presented as it.
enum KeySelectorKeyboardMetrics {
    /// One key unit at scale 1: the design the table was authored at.
    static let designUnit: Double = 24

    /// The gap between neighbouring keys at scale 1.
    static let designGap: Double = 3

    /// The gap between the media strip and the blocks below it, and between a block's rows, at
    /// scale 1.
    static let rowGap: Double = 10

    /// The gap between the blocks side by side at scale 1.
    static let blockGap: Double = 12

    /// The band the provenance note needs under the board: one line of micro copy and the gap
    /// above it. The note is a caption, not geometry — it does not scale with the board, which is
    /// why the room the board is fitted into is the sheet's less this.
    static let noteBand: Double = 24

    /// The board's size in points at `scale`: its width and height are linear in it, so a scale
    /// multiplies the whole drawing — keys, gaps and spacing together — and no part of the board
    /// is stretched relative to another.
    static func size(atScale scale: Double) -> CGSize {
        let unit = designUnit * scale
        let gap = designGap * scale

        func keyWidth(_ key: KeySelectorKeyboardLayout.Key) -> Double {
            max(key.width * unit + (key.width - 1) * gap, unit)
        }

        func rowWidth(_ row: KeySelectorKeyboardLayout.Row) -> Double {
            let keys = row.keys.reduce(0) { $0 + keyWidth($1) }
            // A row with a leading gap draws one extra item, so it also has one extra gap.
            let gaps = Double(row.keys.count - 1 + (row.leadingGap > 0 ? 1 : 0))
            return row.leadingGap * unit + keys + gaps * gap
        }

        let stripWidth = rowWidth(KeySelectorKeyboardLayout.mediaStrip)
        let blockWidths = KeySelectorKeyboardLayout.blocks.map { block in
            block.rows.map(rowWidth).max() ?? 0
        }
        let blockHeights = KeySelectorKeyboardLayout.blocks.map { block -> Double in
            Double(block.rows.count) * unit + Double(max(0, block.rows.count - 1)) * gap
        }

        let blocksWidth = blockWidths.reduce(0, +)
            + blockGap * scale * Double(max(0, KeySelectorKeyboardLayout.blocks.count - 1))
        let height = unit + rowGap * scale + (blockHeights.max() ?? 0)

        return CGSize(width: max(stripWidth, blocksWidth), height: height)
    }

    /// The board's own size at the design scale: what the sheet is sized against.
    static let naturalSize: CGSize = size(atScale: 1)

    /// The scale at which the board fills `room` without cropping or stretching: the smaller of
    /// the two ratios, so the board is as large as the room allows and keeps its aspect ratio.
    static func scale(fitting room: CGSize) -> Double {
        guard naturalSize.width > 0, naturalSize.height > 0 else { return 1 }
        let byWidth = room.width / naturalSize.width
        let byHeight = room.height / naturalSize.height
        let scale = min(byWidth, byHeight)
        guard scale.isFinite, scale > 0 else { return 1 }
        return scale
    }
}

/// What the drawn board can do with one key on this keyboard, in this search.
///
/// The board's whole rule, as one value: a key is drawable because the layout names
/// it, but it is **pickable** only when the list would offer it *and* the search keeps
/// it. Everything else is drawn disabled, with the reason, because "this key exists
/// and you cannot use it here" is a fact a drawn keyboard can and should say.
enum KeySelectorDrawnKeyState: Equatable, Sendable {
    /// Not a catalogue row. The layout may not draw this, and the view draws nothing
    /// for it — a test pins that no key on the board is fictional.
    case fictional

    /// Drawn, disabled, and why.
    case unavailable(KeycodeCatalogue.Entry, KeySelectorDrawnKeyUnavailability)

    /// Drawn, live: clicking it writes `option.value` — the same value the list's row
    /// for it writes.
    case pickable(KeySelectorOption)
}

/// Why a drawn key cannot be picked right now.
enum KeySelectorDrawnKeyUnavailability: Equatable, Sendable {
    /// This parameter does not admit the keycode: the write path would rename it (a
    /// bare-speaking keyboard cannot hold F20, because its `0x6F` is Brightness Up),
    /// bound it away, or refuse its page outright.
    case notAdmitted

    /// The parameter admits it, but the search does not match it.
    case filteredOut
}
