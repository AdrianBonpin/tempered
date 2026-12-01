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
            return KeycapLabel(
                primary: unknown,
                secondary: nil,
                accessibility: "Key \(position), unknown behaviour \(binding.behaviorID)"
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

        var spoken = "Key \(position), \(primary)"
        if let secondary {
            spoken += ", \(secondary)"
        }
        spoken += ", \(descriptor.displayName)"

        return KeycapLabel(primary: primary, secondary: secondary, accessibility: spoken)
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
struct KeycapLabel: Equatable, Sendable {
    /// The big line: what the key does.
    let primary: String

    /// The small line above it: how it does it, when there is more to say.
    let secondary: String?

    /// The whole label in words, for the keycap's accessibility element.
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
/// The names are the short forms a keymap is written in — `BSPC`, `LGUI`,
/// `VOL+` — because the keycap label is the one place in the app where a
/// monospaced face carries meaning rather than style, and long names do not fit
/// inside a key.
enum HIDUsageName {
    /// The short name for a usage, or its hex value when the table does not know
    /// it. Never invents a name: an unrecognised usage the device sent is shown
    /// as the number it is — the whole value, page prefix included, because that
    /// is what the device sent.
    static func short(_ usage: UInt32) -> String {
        if let name = name(of: usage) {
            return name
        }
        return String(format: "0x%02X", usage)
    }

    /// Whether the table names this usage at all — for tests, and for anything
    /// that wants to distinguish "named" from "shown as hex".
    static func isNamed(_ usage: UInt32) -> Bool {
        name(of: usage) != nil
    }

    /// The table entry for `usage`, in whichever spelling the device sent it.
    ///
    /// A page this client has no names for yields nothing rather than a masked
    /// guess: naming `0x10009` from the keyboard page's tables would name a key
    /// the device never sent.
    private static func name(of usage: UInt32) -> String? {
        let id = HIDUsage.id(of: usage)
        switch HIDUsage.page(of: usage) {
        case 0:
            // Bare: the id alone, split by the metadata's own page maxima.
            return keyboardPage[id] ?? consumerPage[id]
        case HIDUsage.keyboardPage:
            return keyboardPage[id]
        case HIDUsage.consumerPage:
            return consumerPage[id]
        default:
            return nil
        }
    }

    /// HID Usage Tables, keyboard/keypad page (0x07). Only the entries a ZMK
    /// keymap can bind, which is the whole of what `dt-bindings/zmk/keys.h`
    /// names.
    static let keyboardPage: [UInt32: String] = [
        // Letters.
        0x04: "A", 0x05: "B", 0x06: "C", 0x07: "D", 0x08: "E", 0x09: "F",
        0x0A: "G", 0x0B: "H", 0x0C: "I", 0x0D: "J", 0x0E: "K", 0x0F: "L",
        0x10: "M", 0x11: "N", 0x12: "O", 0x13: "P", 0x14: "Q", 0x15: "R",
        0x16: "S", 0x17: "T", 0x18: "U", 0x19: "V", 0x1A: "W", 0x1B: "X",
        0x1C: "Y", 0x1D: "Z",

        // Digits, in keyboard order.
        0x1E: "1", 0x1F: "2", 0x20: "3", 0x21: "4", 0x22: "5",
        0x23: "6", 0x24: "7", 0x25: "8", 0x26: "9", 0x27: "0",

        // Whitespace and editing.
        0x28: "ENT", 0x29: "ESC", 0x2A: "BSPC", 0x2B: "TAB", 0x2C: "SPC",
        0x49: "INS", 0x4A: "HOME", 0x4B: "PGUP", 0x4C: "DEL", 0x4D: "END",
        0x4E: "PGDN",

        // Punctuation.
        0x2D: "-", 0x2E: "=", 0x2F: "[", 0x30: "]", 0x31: "\\", 0x32: "#",
        0x33: ";", 0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".", 0x38: "/",

        // The one lock key a keymap binds.
        0x39: "CAPS",

        // Function row and its neighbours.
        0x3A: "F1", 0x3B: "F2", 0x3C: "F3", 0x3D: "F4", 0x3E: "F5",
        0x3F: "F6", 0x40: "F7", 0x41: "F8", 0x42: "F9", 0x43: "F10",
        0x44: "F11", 0x45: "F12", 0x46: "PRTSC", 0x47: "SLCK", 0x48: "PAUSE",

        // Navigation.
        0x4F: "RIGHT", 0x50: "LEFT", 0x51: "DOWN", 0x52: "UP",

        // Modifiers — the keyboard page's last entries, and its end (0xE7).
        0xE0: "LCTRL", 0xE1: "LSHFT", 0xE2: "LALT", 0xE3: "LGUI",
        0xE4: "RCTRL", 0xE5: "RSHFT", 0xE6: "RALT", 0xE7: "RGUI",
    ]

    /// HID Usage Tables, consumer page (0x0C), which ZMK binds for media and
    /// brightness.
    static let consumerPage: [UInt32: String] = [
        0x6F: "BRI+", 0x70: "BRI-",
        0xB5: "NEXT", 0xB6: "PREV", 0xB7: "STOP",
        0xCD: "PLAY",
        0xE2: "MUTE", 0xE9: "VOL+", 0xEA: "VOL-",
    ]
}
