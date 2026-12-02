import Foundation

/// What a keycap says: the binding the keyboard reported, short enough to draw
/// inside a 1u key and honest about what it is.
///
/// This is deliberately **not** the plain-English phrasing ticket 11 owns. It
/// names the pieces the wire actually carries — the behaviour's own display name
/// (as the device reports it) and the binding's parameters — and nothing else:
/// no "hold for layer 2, tap for escape", no invented glyphs. A keycap that said
/// less than the device did would be a lie, and one that said more would be
/// ticket 11's work done twice and differently.
///
/// The rules, in full:
///
/// | Binding | `primary` | `secondary` |
/// | --- | --- | --- |
/// | two parameters, both renderable | the second (`&lt 2 TAB` → `TAB`) | the behaviour and the first (`LT NAV`) |
/// | one parameter | it (`&kp Q` → `Q`) | the behaviour's abbreviation (`KP`) |
/// | no parameters | the behaviour's display name, upper-cased (`STUDIO UNLOCK`) | nothing |
/// | an opaque number (`&out TOGGLE`) | the behaviour's display name | the number (`0`) |
/// | a behaviour this device never described | `#12` | nothing |
///
/// Parameter values are rendered by their **declared** kind, taken from
/// `behaviors.get_behavior_details` metadata: a HID usage becomes its key name
/// (`Q`, `ESC`, `LGUI`), a layer id becomes that layer's display name (`NAV`),
/// and anything else is the number the device sent. A usage with no name in
/// `HIDUsageName`'s table renders as its hex value — an honest `0x9F` beats a
/// confident `?`, and the hex is always the value the device sent (see
/// `HIDUsageName.short`).
enum BindingLabel {
    /// The label for one binding.
    ///
    /// - Parameters:
    ///   - binding: the binding exactly as the layer reported it.
    ///   - behaviours: every behaviour the device described, by local id. A
    ///     missing entry means the device never answered for that id, and the
    ///     label says so instead of guessing.
    ///   - layerNames: layer display names by id, for a binding whose parameter
    ///     is a layer.
    static func keycap(
        for binding: BindingValue,
        position: Int,
        behaviours: [UInt32: BehaviourDescriptor],
        layerNames: [UInt32: String]
    ) -> KeycapLabel {
        guard binding.behaviorID >= 0,
              let descriptor = behaviours[UInt32(binding.behaviorID)]
        else {
            let unknown = "#\(binding.behaviorID)"
            let spoken = "unknown behaviour \(binding.behaviorID)"
            return KeycapLabel(
                primary: unknown,
                secondary: nil,
                spokenBinding: spoken,
                accessibility: "Key \(position), \(spoken)"
            )
        }

        let kinds = descriptor.parameterKinds
        let firstKind = kinds.count > 0 ? kinds[0] : BindingParameterKind.none
        let secondKind = kinds.count > 1 ? kinds[1] : BindingParameterKind.none
        let first = render(binding.param1, kind: firstKind, layerNames: layerNames)
        let second = render(binding.param2, kind: secondKind, layerNames: layerNames)
        let abbreviation = abbreviate(descriptor.displayName)

        let primary: String
        let secondary: String?
        // A parameter only earns the big line when it is a key or a layer. An
        // opaque number does not: `&out TOGGLE` is `0` on the wire, and a keycap
        // that said `0` would be technically true and useless. The behaviour's
        // own name takes the big line and the number rides below it, where ticket
        // 11 can turn it into a word.
        let isSelfDescribing = [firstKind, secondKind].contains { $0 == .usage || $0 == .layer }
        if !isSelfDescribing {
            // The behaviour's name is already the big line, so the small one
            // carries only the numbers — no abbreviation of a word the key is
            // already saying.
            let numbers = [first, second].compactMap { $0 }
            primary = descriptor.displayName.uppercased()
            secondary = numbers.isEmpty ? nil : numbers.joined(separator: " ")
        } else {
            switch (first, second) {
            case let (.some(first), .some(second)):
                primary = second
                secondary = "\(abbreviation) \(first)"
            case let (.some(first), .none):
                primary = first
                secondary = abbreviation
            case let (.none, .some(second)):
                primary = second
                secondary = abbreviation
            case (.none, .none):
                primary = descriptor.displayName.uppercased()
                secondary = nil
            }
        }

        var spoken = primary
        if let secondary {
            spoken += ", \(secondary)"
        }
        spoken += ", \(descriptor.displayName)"

        return KeycapLabel(
            primary: primary,
            secondary: secondary,
            spokenBinding: spoken,
            accessibility: "Key \(position), \(spoken)"
        )
    }

    /// One parameter, rendered by the kind the device declared for it.
    ///
    /// `nil` — meaning "draw nothing for this cell" — for the two cases where a
    /// number would be noise: a parameter the behaviour does not take, and a
    /// `&kp`-style usage of `0`, which is the wire's "no key here".
    private static func render(
        _ value: UInt32,
        kind: BindingParameterKind,
        layerNames: [UInt32: String]
    ) -> String? {
        switch kind {
        case .none:
            return nil
        case .usage:
            return value == 0 ? nil : HIDUsageName.short(value)
        case .layer:
            return layerNames[value] ?? "L\(value)"
        case .number:
            return "\(value)"
        }
    }

    /// The behaviour, in at most four characters: the initials of a multi-word
    /// display name (`Key Press` → `KP`, `Momentary Layer` → `ML`), or the first
    /// three letters of a one-word one (`Bluetooth` → `BLU`).
    ///
    /// A placeholder, plainly: this is the space ticket 11's phrasing replaces.
    /// It exists so a keycap can say *which* behaviour it carries at all — a
    /// canvas that showed only `A` for both `&kp A` and `&sk A` would be wrong
    /// about what the key does.
    static func abbreviate(_ displayName: String) -> String {
        let words = displayName
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return "?" }

        let abbreviation: String
        if words.count > 1 {
            abbreviation = words.compactMap(\.first).map(String.init).joined()
        } else {
            abbreviation = String(words[0].prefix(3))
        }
        return String(abbreviation.prefix(4)).uppercased()
    }
}

/// One keycap's label, ready to draw and to speak.
///
/// Two spoken forms, because a screen reader announces a key twice on purpose: the
/// **identity** and the **binding**. Ticket 22 puts them on the two attributes they
/// belong on — `spokenBinding` is the keycap element's `accessibilityValue`, and the
/// identity is its label (`KeycapAccessibility`) — so a write that relabels a key
/// changes what VoiceOver reads as its state, not what it reads as its name.
/// `accessibility` keeps both in one sentence for the places that need one line on an
/// element that is not the keycap: the canvas footer's selection read-out, and the
/// model's `selectedKeySummary`.
struct KeycapLabel: Equatable, Sendable {
    /// The big line: what the key does.
    let primary: String

    /// The small line above it: how it does it, when there is more to say.
    let secondary: String?

    /// The binding in words, without the key's identity: `Q, KP, Key Press`.
    let spokenBinding: String

    /// The identity and the binding in one sentence: `Key 0, Q, KP, Key Press`.
    let accessibility: String
}

/// How one parameter of a binding is meant to be read, from the behaviour's own
/// metadata.
enum BindingParameterKind: Equatable, Sendable {
    /// The behaviour takes no such parameter.
    case none

    /// A HID usage — the glossary's **Keycode**.
    case usage

    /// A layer id.
    case layer

    /// A bounded number the behaviour interprets itself (a command, a profile,
    /// an output).
    case number
}

/// One behaviour as `behaviors.get_behavior_details` describes it, in the two
/// facts a keycap label needs.
///
/// The device's own display name and its parameter kinds, both read from the
/// metadata rather than from a table of ids — the same rule the Behaviour Picker
/// follows, for the same reason: a keyboard may have behaviours this client has
/// never heard of, and one that hard-coded `&lt`'s id would label the wrong key
/// on a device that numbered them differently.
struct BehaviourDescriptor: Equatable, Sendable {
    /// The behaviour's `local_id` on the wire.
    let id: UInt32

    /// The display name the device reports, e.g. "Mod Tap".
    let displayName: String

    /// The kind of each parameter the behaviour takes, in order. Empty means
    /// the behaviour takes none; a keycap then shows its name alone.
    let parameterKinds: [BindingParameterKind]
}

/// HID usage values, named the way the keymap world names them.
///
/// Two spellings arrive on the wire (see `HIDUsage`): a **page-prefixed** usage,
/// `page << 16 | id`, which is what ZMK firmware sends — `0x70014` for `&kp Q` —
/// and a **bare** id, which is what the Synthetic Temper sends — `0x14` for the
/// same key. Both are read here, and both name the key the same way: the page is
/// decoded from the value and the id inside it is what gets looked up.
///
/// Bare ids are split by page exactly as the protocol's own parameter metadata
/// splits them: at or below `keyboardMax` (0xE7) a usage is on the keyboard page,
/// above it on the consumer page. That split is what keeps `0xE9` (Volume Up,
/// consumer) from being read as a modifier, and it is only needed for the bare
/// spelling — a page-prefixed value says which page it is on.
///
/// Each usage has **two** spellings, and both come from the same table row:
///
/// | spelling | reader | `0x2C` |
/// | --- | --- | --- |
/// | `short` | a keycap label | `SPC` |
/// | `plain` | a plain-English sentence (ticket 11) | `Space` |
///
/// The short forms are what a keymap is written in — `BSPC`, `LGUI`, `VOL+` —
/// because inside a key a monospaced face carries meaning rather than style and a
/// long name does not fit. The plain forms are the words a sentence uses —
/// "Space", "Left GUI", "Volume Up" — and they are a *second column of the same
/// table*, not a second decoder: page, id and the hex fallback all stay here, so
/// a page-prefixed `0x7002C`, a bare `0x2C` and an unknown `0x9F` read identically
/// in both spellings.
enum HIDUsageName {
    /// One usage's two names.
    ///
    /// A row, not two tables: a usage that has a short name has a long one, and
    /// the two cannot drift apart into `SPC` on a keycap and something else
    /// entirely in the sentence beside it.
    struct Spelling: Equatable, Sendable {
        /// The keycap form: `SPC`, `LGUI`, `VOL+`.
        let short: String

        /// The plain-English form: `Space`, `Left GUI`, `Volume Up`.
        let plain: String
    }

    /// The short name for a usage, or its hex value when the table does not know
    /// it. Never invents a name: an unrecognised usage the device sent is shown
    /// as the number it is — the whole value, page prefix included, because that
    /// is what the device sent.
    static func short(_ usage: UInt32) -> String {
        if let spelling = spelling(of: usage) {
            return spelling.short
        }
        return String(format: "0x%02X", usage)
    }

    /// The plain-English name for a usage, with the same page decoding and the
    /// same honest fallback as `short`: an unknown usage is its hex value, never
    /// an empty string and never a guess.
    static func plain(_ usage: UInt32) -> String {
        spelling(of: usage)?.plain ?? short(usage)
    }

    /// Whether the table names this usage at all — for tests, and for anything
    /// that wants to distinguish "named" from "shown as hex".
    static func isNamed(_ usage: UInt32) -> Bool {
        spelling(of: usage) != nil
    }

    /// The table row for `usage`, in whichever spelling the device sent it.
    ///
    /// A page this client has no names for yields nothing rather than a masked
    /// guess: naming `0x10009` from the keyboard page's tables would name a key
    /// the device never sent.
    private static func spelling(of usage: UInt32) -> Spelling? {
        let id = HIDUsage.id(of: usage)
        switch HIDUsage.page(of: usage) {
        case 0:
            // Bare: the id alone, split by the metadata's own page maxima.
            return keyboardSpellings[id] ?? consumerSpellings[id]
        case HIDUsage.keyboardPage:
            return keyboardSpellings[id]
        case HIDUsage.consumerPage:
            return consumerSpellings[id]
        default:
            return nil
        }
    }

    /// One spelling for both readers — a letter or a digit is written the same in
    /// a keycap and in a sentence.
    private static func same(_ name: String) -> Spelling {
        Spelling(short: name, plain: name)
    }

    /// HID Usage Tables, keyboard/keypad page (0x07), as the keycap writes them.
    static var keyboardPage: [UInt32: String] {
        keyboardSpellings.mapValues(\.short)
    }

    /// HID Usage Tables, consumer page (0x0C), as the keycap writes them.
    static var consumerPage: [UInt32: String] {
        consumerSpellings.mapValues(\.short)
    }

    /// HID Usage Tables, keyboard/keypad page (0x07). Only the entries a ZMK
    /// keymap can bind, which is the whole of what `dt-bindings/zmk/keys.h`
    /// names.
    ///
    /// Not `private` because `BehaviourParameterEditor` offers these usages by
    /// name; the keycap-facing dictionaries above are derived from this table so
    /// nothing can list one set of keys and name them from another.
    static let keyboardSpellings: [UInt32: Spelling] = [
        // Letters.
        0x04: same("A"), 0x05: same("B"), 0x06: same("C"), 0x07: same("D"),
        0x08: same("E"), 0x09: same("F"), 0x0A: same("G"), 0x0B: same("H"),
        0x0C: same("I"), 0x0D: same("J"), 0x0E: same("K"), 0x0F: same("L"),
        0x10: same("M"), 0x11: same("N"), 0x12: same("O"), 0x13: same("P"),
        0x14: same("Q"), 0x15: same("R"), 0x16: same("S"), 0x17: same("T"),
        0x18: same("U"), 0x19: same("V"), 0x1A: same("W"), 0x1B: same("X"),
        0x1C: same("Y"), 0x1D: same("Z"),

        // Digits, in keyboard order.
        0x1E: same("1"), 0x1F: same("2"), 0x20: same("3"), 0x21: same("4"),
        0x22: same("5"), 0x23: same("6"), 0x24: same("7"), 0x25: same("8"),
        0x26: same("9"), 0x27: same("0"),

        // Whitespace and editing.
        0x28: .init(short: "ENT", plain: "Enter"),
        0x29: .init(short: "ESC", plain: "Escape"),
        0x2A: .init(short: "BSPC", plain: "Backspace"),
        0x2B: .init(short: "TAB", plain: "Tab"),
        0x2C: .init(short: "SPC", plain: "Space"),
        0x49: .init(short: "INS", plain: "Insert"),
        0x4A: .init(short: "HOME", plain: "Home"),
        0x4B: .init(short: "PGUP", plain: "Page Up"),
        0x4C: .init(short: "DEL", plain: "Delete"),
        0x4D: .init(short: "END", plain: "End"),
        0x4E: .init(short: "PGDN", plain: "Page Down"),

        // Punctuation, named as HID Usage Tables names it rather than as a glyph:
        // a sentence that contained a bare `[` would read as a typo.
        0x2D: .init(short: "-", plain: "Minus"),
        0x2E: .init(short: "=", plain: "Equals"),
        0x2F: .init(short: "[", plain: "Left Bracket"),
        0x30: .init(short: "]", plain: "Right Bracket"),
        0x31: .init(short: "\\", plain: "Backslash"),
        0x32: .init(short: "#", plain: "Number Sign"),
        0x33: .init(short: ";", plain: "Semicolon"),
        0x34: .init(short: "'", plain: "Apostrophe"),
        0x35: .init(short: "`", plain: "Grave Accent"),
        0x36: .init(short: ",", plain: "Comma"),
        0x37: .init(short: ".", plain: "Period"),
        0x38: .init(short: "/", plain: "Slash"),

        // The one lock key a keymap binds.
        0x39: .init(short: "CAPS", plain: "Caps Lock"),

        // Function row and its neighbours.
        0x3A: same("F1"), 0x3B: same("F2"), 0x3C: same("F3"), 0x3D: same("F4"),
        0x3E: same("F5"), 0x3F: same("F6"), 0x40: same("F7"), 0x41: same("F8"),
        0x42: same("F9"), 0x43: same("F10"), 0x44: same("F11"), 0x45: same("F12"),
        0x46: .init(short: "PRTSC", plain: "Print Screen"),
        0x47: .init(short: "SLCK", plain: "Scroll Lock"),
        0x48: .init(short: "PAUSE", plain: "Pause"),

        // Navigation.
        0x4F: .init(short: "RIGHT", plain: "Right Arrow"),
        0x50: .init(short: "LEFT", plain: "Left Arrow"),
        0x51: .init(short: "DOWN", plain: "Down Arrow"),
        0x52: .init(short: "UP", plain: "Up Arrow"),

        // Modifiers — the keyboard page's last entries, and its end (0xE7).
        0xE0: .init(short: "LCTRL", plain: "Left Control"),
        0xE1: .init(short: "LSHFT", plain: "Left Shift"),
        0xE2: .init(short: "LALT", plain: "Left Alt"),
        0xE3: .init(short: "LGUI", plain: "Left GUI"),
        0xE4: .init(short: "RCTRL", plain: "Right Control"),
        0xE5: .init(short: "RSHFT", plain: "Right Shift"),
        0xE6: .init(short: "RALT", plain: "Right Alt"),
        0xE7: .init(short: "RGUI", plain: "Right GUI"),
    ]

    /// HID Usage Tables, consumer page (0x0C), which ZMK binds for media and
    /// brightness.
    static let consumerSpellings: [UInt32: Spelling] = [
        0x6F: .init(short: "BRI+", plain: "Brightness Up"),
        0x70: .init(short: "BRI-", plain: "Brightness Down"),
        0xB5: .init(short: "NEXT", plain: "Next Track"),
        0xB6: .init(short: "PREV", plain: "Previous Track"),
        0xB7: .init(short: "STOP", plain: "Stop"),
        0xCD: .init(short: "PLAY", plain: "Play/Pause"),
        0xE2: .init(short: "MUTE", plain: "Mute"),
        0xE9: .init(short: "VOL+", plain: "Volume Up"),
        0xEA: .init(short: "VOL-", plain: "Volume Down"),
    ]
}
