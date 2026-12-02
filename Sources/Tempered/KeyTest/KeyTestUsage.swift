import Foundation

/// One HID **usage** as the platform reports it, in the same terms a keymap spells
/// it — a page and an id inside that page.
///
/// The Keyboard Test's whole comparison is "the usage I observed" against "the usage
/// this binding produces", and both spellings have to be read before they can be
/// compared:
///
/// | where the value comes from | spelling | example |
/// | --- | --- | --- |
/// | `IOHIDValue` on an element | page + id | page `0x07`, id `0x04` (`A`) |
/// | ZMK firmware in a binding | `page << 16 \| id` | `0x70004` |
/// | the Synthetic Device's keymap | bare id, flat numbering | `0x04` |
/// | any keymap using `LS(…)` | modifier-wrapped | `0x0207001E` (`shift` + `1`) |
///
/// The last two are why the value cannot simply be compared as a number. A bare id
/// has no page of its own, and ZMK's pages overlap (`0xE2` is Left Alt on the
/// keyboard page and Mute on the consumer page), so a bare id is given its page by
/// `KeycodeCatalogue.pageOfBareID(_:)` — the flat numbering's own rule, the same one
/// that names a keycap. A modifier-wrapped value loses its modifier bits: what is
/// pressed on the wire is a *set* of usages (shift, then the key), so a wrapped
/// keycode matches on the page and id it carries.
///
/// Type is a value, not a spelling, which is what makes a page-aware match possible:
/// `0x0C00E9` (Volume Up) and `0x700E9` (ZMK's Stop extension) are different usages
/// that happen to share an id, and the Keyboard Test must not confuse them.
struct KeyTestUsage: Hashable, Sendable {
    /// The HID usage page: `0x07` keyboard, `0x0C` consumer, `0x01` generic desktop.
    let page: UInt32

    /// The id inside the page, which is what the metadata's bounds describe.
    let id: UInt32

    init(page: UInt32, id: UInt32) {
        self.page = page & 0xFF
        self.id = id & 0xFFFF
    }

    /// The usage a ZMK keymap value names, or `nil` when the value names none.
    ///
    /// Zero is "no usage" — the second parameter of a one-parameter behaviour, a
    /// parameter the device left unset — and is never a press to match against.
    init?(keymapValue value: UInt32) {
        let bare = HIDUsage.strippingModifiers(value)
        guard HIDUsage.id(of: bare) != 0 else { return nil }
        switch HIDUsage.page(of: bare) {
        case 0:
            // The flat numbering: the catalogue decides which page a bare id is on.
            self.init(page: KeycodeCatalogue.pageOfBareID(HIDUsage.id(of: bare)), id: HIDUsage.id(of: bare))
        default:
            self.init(page: HIDUsage.page(of: bare), id: HIDUsage.id(of: bare))
        }
    }

    /// The same usage in ZMK's own encoding, for anything that looks things up in the
    /// keycode catalogue.
    var keymapValue: UInt32 { HIDUsage.usage(page: page, id: id) }

    /// What a **sentence** calls it, in the session's own modifier convention: `A`, `Left
    /// Shift`, `Volume Up`, `Unknown usage` — and `⌘` / `⊞` / `Left GUI` for the eight modifier
    /// keys, depending on the Settings pane's choice.
    ///
    /// The convention is required rather than defaulted, because the Keyboard Test is a
    /// surface like any other: GLOSSARY's *Modifier display* says a keycap, the sentence
    /// beside it and the pickers' option lists all read the one choice, and a call that fell
    /// back to `.appDefault` here would read macOS glyphs on a Mac set to Text. `display`
    /// therefore travels from the document the surface loaded (`KeymapDocument.modifierDisplay`)
    /// to every sentence it composes.
    ///
    /// The catalogue's own naming, so the surface and a keycap cannot disagree about what a
    /// key is called.
    func name(_ display: ModifierDisplay) -> String {
        HIDUsageName.sentence(keymapValue, display: display)
    }

    /// The value's technical spelling, when the catalogue cannot name it.
    var technicalValue: String? { HIDUsageName.technical(keymapValue) }

    /// Every modifier this usage presses, as usages of their own — ZMK's
    /// `APPLY_MODS` above the page is a real modifier press on the wire.
    static func modifiers(ofKeymapValue value: UInt32) -> [KeyTestUsage] {
        HIDModifier.all(in: HIDUsage.modifiers(of: value)).map {
            // HID puts the eight modifier bits at the top of the keyboard page.
            KeyTestUsage(page: HIDUsage.keyboardPage, id: 0xE0 + UInt32($0.rawValue.trailingZeroBitCount))
        }
    }
}
