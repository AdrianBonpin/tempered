import Foundation

/// A HID **usage** — a page, and an id inside that page — and the spellings the
/// protocol allows for one in a binding parameter.
///
/// ZMK writes a keycode as `ZMK_HID_USAGE(page, id) = (page << 16) | id`
/// (`dt-bindings/zmk/hid_usage_pages.h`), and that number is what a binding
/// parameter carries on real firmware: `&kp Q` arrives as `0x70014`, not `0x14`,
/// and `&kp C_VOL_UP` as `0x0C00E9`. The Synthetic Temper writes the id alone,
/// which is what `TemperProfile`'s keymap and every demo fixture carry. Neither
/// spelling is normalised away by the protocol — a binding parameter is an
/// opaque `uint32` — so the client has to read and write both.
///
/// | Spelling | `&kp Q` | What writes it |
/// | --- | --- | --- |
/// | bare id | `0x14` | the Synthetic Device (`TemperProfile`) |
/// | page-prefixed | `0x70014` | ZMK firmware (`ZMK_HID_USAGE(0x07, 0x14)`) |
/// | modifier-wrapped | `0x0207001E` for `&kp EXCL` | any keymap using `LS(…)` (`APPLY_MODS`) |
///
/// The distinction is not cosmetic, because the metadata's `keyboard_max` and
/// `consumer_max` bound the **id inside a page**, never the whole value. Reading
/// a page-prefixed value against those bounds is what turned every key on the
/// owner's keyboard into a hex label, and (on the write side) what turned a
/// re-chosen behaviour into a refused parameter: `min(0x70014, 0x29C)` is
/// `0x29C`, a number that is not a usage on any page.
enum HIDUsage {
    /// HID Usage Tables 0x07 — keyboard/keypad, the page keys and modifiers are
    /// on (`HID_USAGE_KEY` in ZMK's headers).
    static let keyboardPage: UInt32 = 0x07

    /// HID Usage Tables 0x0C — consumer, the page media and brightness keys are
    /// on (`HID_USAGE_CONSUMER`).
    static let consumerPage: UInt32 = 0x0C

    /// HID Usage Tables 0x01 — generic desktop, which ZMK binds for the three
    /// system power keys (`HID_USAGE_GD`): `&kp SYSTEM_POWER` and its siblings.
    static let genericDesktopPage: UInt32 = 0x01

    /// The page a usage carries, or `0` for the bare spelling. Masked to a byte
    /// as ZMK's own `ZMK_HID_USAGE_PAGE` does.
    static func page(of usage: UInt32) -> UInt32 {
        (usage >> 16) & 0xFF
    }

    /// The id inside the page — the value the metadata bounds describe.
    static func id(of usage: UInt32) -> UInt32 {
        usage & 0xFFFF
    }

    /// One usage, from a page and an id inside it.
    static func usage(page: UInt32, id: UInt32) -> UInt32 {
        (page << 16) | (id & 0xFFFF)
    }

    /// Whether the value names its page, rather than being a bare id.
    static func isPaged(_ usage: UInt32) -> Bool {
        page(of: usage) != 0
    }

    /// The modifier bits a keycode carries, or `0` for an unwrapped one — ZMK's
    /// own `SELECT_MODS(keycode) = keycode >> 24` (`modifiers.h`).
    ///
    /// ZMK lets a keymap wrap any keycode in modifiers: `&kp LC(A)` is
    /// `APPLY_MODS(MOD_LCTL, A)` = `0x01070004`, and `&kp EXCL` is the same thing
    /// as `&kp LS(NUMBER_1)` = `0x0207001E`. The bits live above the page, which
    /// is why `page(of:)` and `id(of:)` read a wrapped value correctly and only
    /// the *name* needs to know the wrapping is there.
    static func modifiers(of usage: UInt32) -> UInt32 {
        usage >> 24
    }

    /// `usage` with its modifier bits removed — ZMK's `STRIP_MODS`.
    static func strippingModifiers(_ usage: UInt32) -> UInt32 {
        usage & ~(0xFF << 24)
    }

    /// `usage` wrapped in `modifiers` — ZMK's `APPLY_MODS`.
    static func wrapping(_ usage: UInt32, in modifiers: UInt32) -> UInt32 {
        (modifiers << 24) | strippingModifiers(usage)
    }
}

/// One of ZMK's eight modifier bits (`dt-bindings/zmk/modifiers.h`), in the two
/// spellings a label layer needs: the keymap's own macro name (`LS`) and the
/// words a sentence uses (`Left Shift`).
///
/// The bits are a mask, not a choice: `MOD_LSFT | MOD_LCTL` is a legal wrapping,
/// so `HIDModifier.spellings(of:)` returns one name per set bit, in ZMK's
/// declaration order. The modifier-display preference (ticket 08) picks which of
/// the two spellings — or a glyph — a surface draws; this type is the data it
/// chooses from.
enum HIDModifier: UInt32, CaseIterable, Sendable {
    case leftControl = 0x01
    case leftShift = 0x02
    case leftAlt = 0x04
    case leftGUI = 0x08
    case rightControl = 0x10
    case rightShift = 0x20
    case rightAlt = 0x40
    case rightGUI = 0x80

    /// The name ZMK's `keys.h` gives the wrapping macro: `LC`, `LS`, `LA`, `LG`,
    /// `RC`, `RS`, `RA`, `RG`.
    var zmkName: String {
        switch self {
        case .leftControl: "LC"
        case .leftShift: "LS"
        case .leftAlt: "LA"
        case .leftGUI: "LG"
        case .rightControl: "RC"
        case .rightShift: "RS"
        case .rightAlt: "RA"
        case .rightGUI: "RG"
        }
    }

    /// The words a sentence uses: `Left Control`, `Right GUI`.
    var plainName: String {
        switch self {
        case .leftControl: "Left Control"
        case .leftShift: "Left Shift"
        case .leftAlt: "Left Alt"
        case .leftGUI: "Left GUI"
        case .rightControl: "Right Control"
        case .rightShift: "Right Shift"
        case .rightAlt: "Right Alt"
        case .rightGUI: "Right GUI"
        }
    }

    /// Every modifier bit set in `modifiers`, in ZMK's declaration order.
    static func all(in modifiers: UInt32) -> [HIDModifier] {
        allCases.filter { modifiers & $0.rawValue != 0 }
    }

    /// The short and plain spellings of a modifier mask — `LS(1)` and
    /// `Left Shift + 1`. Empty masks yield empty names, and the caller never asks:
    /// an unwrapped keycode has no modifier part.
    static func spellings(of modifiers: UInt32) -> (short: String, plain: String) {
        let names = all(in: modifiers)
        return (
            short: names.map(\.zmkName).joined(separator: "+"),
            plain: names.map(\.plainName).joined(separator: " + ")
        )
    }
}

/// How one keyboard spells a usage in a binding parameter.
///
/// A **fact about the device**, read from the device's own keymap rather than
/// assumed (ADR 0002: probe, never version-gate): a keyboard that reports
/// `0x70014` for `&kp Q` wants `0x70004` written back to it, and a keyboard that
/// reports `0x14` — the Synthetic Temper — wants `0x4`. `KeymapDocument`
/// derives it from the bindings the device sent.
enum HIDUsageEncoding: Equatable, Sendable {
    /// The id alone: `&kp A` is `0x04`. What `TemperProfile` and the demo
    /// fixtures use, and what the metadata's bounds are written in.
    case bare

    /// `page << 16 | id`: `&kp A` is `0x70004`. What ZMK firmware uses, and what
    /// its `zmk_behavior_validate_binding` requires — a bare id has page `0`,
    /// which it refuses as an unsupported page.
    case pagePrefixed

    /// `id`, spelled the way this device spells usages.
    func encoded(id: UInt32, in page: UInt32) -> UInt32 {
        switch self {
        case .bare:
            id
        case .pagePrefixed:
            HIDUsage.usage(page: page, id: id)
        }
    }
}
