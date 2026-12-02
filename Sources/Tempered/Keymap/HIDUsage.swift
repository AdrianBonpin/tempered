import Foundation

/// A HID **usage** — a page, and an id inside that page — and the two spellings
/// the protocol allows for one in a binding parameter.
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
