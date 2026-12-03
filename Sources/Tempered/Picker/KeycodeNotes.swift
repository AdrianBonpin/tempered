import Foundation

/// The sentences a keycode needs when its two spellings do not say what pressing it
/// does: the Key Selector's detail line, and every square's accessibility hint.
///
/// `KeycodeCatalogue` is transcribed from ZMK, and it carries what ZMK publishes —
/// a short spelling, a plain spelling, and every alias. That is enough for `VOL+`:
/// the keycap and "Volume Up" already answer the question. It is not enough for
/// `KPSPC`, `INT4` or `SEP`, where the short is an abbreviation of a word most
/// people have never met and the plain spelling only expands the abbreviation
/// ("Keypad Space", "International 4", "Separator").
///
/// This table is that missing sentence, and it is **authored prose rather than ZMK
/// data**, which is why it lives here and not in the catalogue: the catalogue stays
/// a transcription (and its completeness test stays a staleness check against
/// upstream), while what a key *does* is a judgement the app makes and a person can
/// read. A row is looked up by its catalogue usage, so a note cannot attach itself
/// to a value some keyboard spells differently.
///
/// ## What earns a note, and what does not
///
/// A note exists only where the app can say more than the catalogue's own two
/// spellings already do — the key's effect (the keypad's calculator keys), the
/// layout it belongs to (the international and language keys), or the fact that
/// almost nothing answers it (the 101-key era's leftovers and the consumer page's
/// remote-control usages). It is deliberately not an inventory: `A` needs nothing,
/// nor does `VOL+`, `Play/Pause`, `EJECT` or `⌘`, and pinning a note on those would
/// bury the ones that matter. `KeySelectorTests` pins both halves — this exact set,
/// and the keys that must stay bare.
///
/// Each note is written as a **phrase**, lower-case first and without a closing full
/// stop, because that is how it is read: the detail line puts it after an em dash
/// (`KPSPC · Keypad Space · Keypad — the space bar on the numeric keypad`), and a
/// square's accessibility hint puts it after the write it makes.
enum KeycodeNotes {
    /// Every note, by the catalogue's own usage.
    ///
    /// The usage — the whole value, page included — is the key: `0x700CD` is the
    /// keyboard page's Keypad Space, and the consumer page's unrelated `0xCD` is not
    /// it. `KeycodeCatalogue.entry(for:)` is what resolves a device value to one of
    /// these, so the note follows the row and never the spelling.
    static let byUsage: [UInt32: String] = [
        // MARK: The numeric keypad

        // `KP` is the only word on any of these keycaps, and "Keypad …" repeats the
        // abbreviation rather than explaining it. The calculator's keys are the ones a
        // person has never pressed, so each says what it is for.
        0x70053: "locks the numeric keypad's digits on until the key is pressed again",
        0x70086: "the second equals key of an AS/400 keypad, for calculator use",
        0x700B6: "the left parenthesis of a calculator keypad",
        0x700B7: "the right parenthesis of a calculator keypad",
        0x700CD: "the space bar on the numeric keypad",
        0x700D8: "clears the calculator's current entry on the numeric keypad",

        // MARK: The international and language keys

        // What these do is the *layout's* business, not the keycode's: HID reserves one
        // usage per function and leaves the mapping to the keyboard layout, so the note
        // names the layout. The meanings come from the aliases ZMK publishes for the same
        // rows (`INT_RO`, `INT_KANA`, `LANG_HANGEUL`, …), which is the one place the
        // catalogue names them.
        0x70087: "types the Romanian characters of a Romanian layout; other layouts ignore it",
        0x70088: "switches a Japanese layout between katakana and hiragana",
        0x70089: "types the yen sign on a Japanese layout",
        0x7008A: "converts the composed characters of a Japanese layout (Henkan)",
        0x7008B: "cancels a conversion on a Japanese layout (Muhenkan)",
        0x7008C: "the comma on a Japanese layout's numeric keypad",
        0x70090: "switches a Korean layout between Hangul and English (Hangeul)",
        0x70091: "converts Hangul to Chinese characters on a Korean layout (Hanja)",
        0x70092: "switches a Japanese layout to katakana",
        0x70093: "switches a Japanese layout to hiragana",
        0x70094: "toggles full-width and half-width input on a Japanese layout",

        // MARK: The keyboard page's leftovers

        // The 101-key era's editing keys, and two ZMK keeps beside them. A person meets
        // these in the catalogue and nowhere else, so the note is the honest answer:
        // what the key was for, and that nothing much answers it now.
        0x70065: "opens the focused app's context menu, as a right-click does",
        0x70074: "a terminal-era run key; almost nothing responds to it",
        0x70078: "the keyboard page's stop key, not the media player's",
        0x70079: "repeats the last action — Redo in most apps",
        0x70099: "erases to the left, the way Backspace does on some systems",
        0x7009A: "a terminal-era attention key; almost nothing responds to it",
        0x7009D: "the original name for Page Up; most apps treat it as one",
        0x7009E: "the keyboard page's second Return usage; apps read it as Enter",
        0x7009F: "a separator key from the 101-key era; almost nothing responds to it",
        0x700A0: "the out key of the 101-key keypad; almost nothing responds to it",
        0x700A1: "the operate key beside Out; almost nothing responds to it",
        0x700A2: "clears the entry, or repeats the last action, depending on the app",
        0x700A3: "a spreadsheet-era cursor-select key; almost nothing responds to it",
        0x700A4: "a spreadsheet-era extended-select key; almost nothing responds to it",
        0x700B4: "types the current locale's currency symbol, where the layout has one",

        // MARK: The consumer page's remote-control usages

        // HID gives a television remote several hundred usages, and ZMK publishes them
        // all. The ones whose names are a television's are explained; the rest of the
        // Media group (`VOL+`, `Play/Pause`, `BRI+`) says what it does already.
        0xC0060: "a teletext page key; almost nothing on a desktop responds to it",
        0xC0082: "steps through the device's media inputs",
        0xC0083: "returns to the previous channel",
        0xC0183: "an unassigned consumer-page key; almost nothing responds to it",
    ]

    /// The note for a catalogue usage, when it has one.
    static func note(for usage: UInt32) -> String? {
        byUsage[usage]
    }
}

extension KeycodeCatalogue.Entry {
    /// The authored explanation for this keycode, when the catalogue's own two
    /// spellings do not say what pressing it does (`KeycodeNotes`).
    var note: String? { KeycodeNotes.note(for: usage) }
}
