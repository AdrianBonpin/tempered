import Foundation

/// Which spelling a **modifier** takes on every surface that names one — the
/// keycap label, the plain-English sentence beside it, and the pickers' option
/// lists.
///
/// One preference, three conventions, and one place that decides between them
/// (the Settings pane, `08-settings-modifier-display.md`). The label layer owns
/// the *words*; this type says which words are the app's, so no surface can pick
/// its own and disagree with the keycap next to it:
///
/// | convention | `&kp LGUI` keycap | `&mt LGUI A` sentence |
/// | --- | --- | --- |
/// | `.macOS` (the default) | `⌘` | `Mod Tap: Hold = ⌘, Tap = A` |
/// | `.windows` | `⊞` | `Mod Tap: Hold = ⊞, Tap = A` |
/// | `.text` (v1) | `LGUI` | `Mod Tap: Hold = Left GUI, Tap = A` |
///
/// The two icon conventions spell a modifier the same way in both of the label
/// layer's columns (`short` and `plain`): a glyph is a word here, which is what
/// makes "Hold = ⌘" come out of the same table the keycap reads. The text
/// convention keeps v1's pair — the keymap's `LGUI` inside a key, the words
/// "Left GUI" in a sentence — exactly as the catalogue publishes them.
///
/// It is a **rendering** choice and nothing more. It does not change what a usage
/// means, which page it is on, whether the catalogue can name it, or what goes on
/// the wire: a shifted alias is still the character it types (`!`), and a usage
/// the catalogue does not know is still "Unknown usage" in every convention.
enum ModifierDisplay: String, CaseIterable, Sendable, Identifiable {
    /// macOS ligatures: ⌘ ⌥ ⌃ ⇧. The spec's default, and what a first run shows
    /// with no settings action.
    case macOS = "macos"

    /// The Windows convention: ⊞ for the GUI key, and the words Ctrl / Alt /
    /// Shift for the rest.
    case windows = "windows"

    /// v1's literal spellings: `LGUI`, `LALT`, `LCTRL` on a keycap and "Left
    /// GUI", "Left Alt", "Left Control" in a sentence.
    case text = "text"

    /// The convention every launch starts with — macOS glyphs — and the answer
    /// for a preference nobody has set yet.
    ///
    /// A stored value the label layer cannot read also lands here rather than
    /// leaving a surface blank: an unreadable preference is an unset one.
    static let appDefault: ModifierDisplay = .macOS

    /// The `rawValue`, for `Picker`/`ForEach` identity.
    var id: String { rawValue }

    /// The row's name in the Settings pane: the spec's own three labels.
    var title: String {
        switch self {
        case .macOS: "Icons (macOS)"
        case .windows: "Icons (Windows)"
        case .text: "Text"
        }
    }

    /// One line beside the row, saying what the convention draws. The pane's copy,
    /// not the label layer's: the labels themselves stay one word.
    var detail: String {
        switch self {
        case .macOS: "Modifiers as macOS glyphs — ⌘ ⌥ ⌃ ⇧."
        case .windows: "Modifiers as Windows spells them — ⊞ Ctrl Alt Shift."
        case .text: "Modifiers as keymap code — LGUI, LALT, LCTRL, LSHFT."
        }
    }

    /// This convention's two spellings of one modifier key.
    ///
    /// Both sides of a modifier share the icon conventions' spelling on purpose:
    /// macOS draws one ⌘ for both Command keys and Windows one ⊞ for both, so a
    /// side would be an invention. The text convention is where the side is said
    /// (`LGUI` vs `RGUI`).
    func spelling(of modifier: HIDModifier) -> HIDUsageName.Spelling {
        switch self {
        case .macOS:
            return HIDUsageName.Spelling(short: glyph(of: modifier), plain: glyph(of: modifier))
        case .windows:
            let name = word(of: modifier)
            return HIDUsageName.Spelling(short: name, plain: name)
        case .text:
            // The catalogue's own row for the key, so the text convention cannot
            // drift from the tables the Key Selector searches.
            let spelling = KeycodeCatalogue.entry(for: modifier.usage)?.spelling
            return spelling ?? HIDUsageName.Spelling(short: modifier.zmkName, plain: modifier.plainName)
        }
    }

    /// A keycode wrapped in modifiers, in this convention's own form: macOS glues
    /// its glyphs to the key (`⌃A`), Windows joins tokens with `+` (`Ctrl+A`,
    /// `⊞+A`), and text keeps the keymap's macro call (`LC(A)`) beside the words a
    /// sentence uses (`Left Control + A`).
    ///
    /// The wrapping is a mask, so every set bit is named, in ZMK's declaration
    /// order — `LC+LS(1)` and `⌃⇧1` are one value, said two ways.
    func composed(modifiers: UInt32, key: HIDUsageName.Spelling) -> HIDUsageName.Spelling {
        let set = HIDModifier.all(in: modifiers)

        switch self {
        case .macOS:
            let glyphs = set.map(glyph(of:)).joined()
            return HIDUsageName.Spelling(short: glyphs + key.short, plain: glyphs + key.short)
        case .windows:
            let tokens = set.map(word(of:)) + [key.short]
            let composed = tokens.joined(separator: "+")
            return HIDUsageName.Spelling(short: composed, plain: composed)
        case .text:
            return HIDUsageName.Spelling(
                short: set.map(\.zmkName).joined(separator: "+") + "(\(key.short))",
                plain: set.map(\.plainName).joined(separator: " + ") + " + " + key.plain
            )
        }
    }

    /// The macOS ligature for a modifier key.
    private func glyph(of modifier: HIDModifier) -> String {
        switch modifier {
        case .leftControl, .rightControl: "⌃"
        case .leftShift, .rightShift: "⇧"
        case .leftAlt, .rightAlt: "⌥"
        case .leftGUI, .rightGUI: "⌘"
        }
    }

    /// The Windows word (or symbol) for a modifier key. Only the GUI key has one
    /// of those; the rest are the names Windows puts in its own shortcut lists.
    private func word(of modifier: HIDModifier) -> String {
        switch modifier {
        case .leftControl, .rightControl: "Ctrl"
        case .leftShift, .rightShift: "Shift"
        case .leftAlt, .rightAlt: "Alt"
        case .leftGUI, .rightGUI: "⊞"
        }
    }
}

extension HIDModifier {
    /// The usage each modifier key is bound as on the keyboard page: `&kp LGUI` is
    /// `0x700E3`, and the eight are contiguous from `0x700E0`.
    var usage: UInt32 {
        HIDUsage.usage(page: HIDUsage.keyboardPage, id: 0xE0 + UInt32(bitIndex))
    }

    /// This modifier's position in ZMK's declaration order — the offset from
    /// `0xE0` on the keyboard page.
    private var bitIndex: Int {
        HIDModifier.allCases.firstIndex(of: self) ?? 0
    }

    /// The modifier a keyboard-page row names, or `nil` for any other usage.
    static func keyboardPageKey(id: UInt32) -> HIDModifier? {
        guard id >= 0xE0, id <= 0xE7 else { return nil }
        return allCases.first { $0.usage == HIDUsage.usage(page: HIDUsage.keyboardPage, id: id) }
    }
}
