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
///
/// A behaviour may report **alternative** parameter shapes, and the kind of a cell
/// is then the held binding's own shape — the one that admits it — and not the
/// behaviour's default. `&bt` reports four commands, and then two commands plus a
/// profile index; rendering the default shape alone said `BLUETOOTH / 3` for
/// `BT_SEL 0`, `BT_SEL 1` and `BT_SEL 2` alike, dropping the profile the device was
/// holding. `BehaviourDescriptor.parameterKinds(matching:)` is that question, asked
/// exactly as `BehaviourMetadata.shape(matching:)` answers it.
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
    ///   - display: the modifier convention a usage parameter renders in
    ///     (`ModifierDisplay`) — the Settings pane's one choice, so a keycap and
    ///     the sentence beside it cannot disagree.
    static func keycap(
        for binding: BindingValue,
        position: Int,
        behaviours: [UInt32: BehaviourDescriptor],
        layerNames: [UInt32: String],
        display: ModifierDisplay = .appDefault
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

        // The shape this binding holds — not the behaviour's default one. A behaviour
        // that reports alternatives says different things about the same cell in each
        // (see `parameterKinds(matching:)`), and a keycap drawn from the wrong shape
        // says less than the device did.
        let kinds = descriptor.parameterKinds(matching: [binding.param1, binding.param2])
        let firstKind = kinds.count > 0 ? kinds[0] : BindingParameterKind.none
        let secondKind = kinds.count > 1 ? kinds[1] : BindingParameterKind.none
        let first = render(binding.param1, kind: firstKind, layerNames: layerNames, display: display)
        let second = render(binding.param2, kind: secondKind, layerNames: layerNames, display: display)
        let abbreviation = abbreviate(descriptor.displayName)

        // A usage the catalogue cannot name is "Unknown usage" on the big line and
        // its raw value on the small one — hex is never the primary label, and the
        // value the device sent is never lost.
        let technicalDetail = [
            (binding.param1, firstKind),
            (binding.param2, secondKind),
        ]
        .compactMap { value, kind in
            kind == .usage && value != 0 ? HIDUsageName.technical(value) : nil
        }
        .joined(separator: " ")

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

        var spoken = technicalDetail.isEmpty ? primary : "\(primary) \(technicalDetail)"
        if let secondary {
            spoken += ", \(secondary)"
        }
        spoken += ", \(descriptor.displayName)"

        return KeycapLabel(
            primary: primary,
            secondary: secondary,
            technicalDetail: technicalDetail.isEmpty ? nil : technicalDetail,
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
        layerNames: [UInt32: String],
        display: ModifierDisplay
    ) -> String? {
        switch kind {
        case .none:
            return nil
        case .usage:
            return value == 0 ? nil : HIDUsageName.label(value, display: display)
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

    /// The raw value of a usage the catalogue cannot name — `0xA5`, `0x700A5` —
    /// for the technical micro copy beside "Unknown usage". `nil` whenever every
    /// usage in the binding has a name, which is the ordinary case.
    ///
    /// A `var` with a default so a label that carries no such value needs no
    /// argument for it.
    var technicalDetail: String? = nil

    /// The small line, in full: the behaviour beside the technical detail when
    /// there is one (`KP 0x700A5`), and `nil` when the key has nothing to say there.
    /// This is the one line a keycap draws under the big one.
    var microCopy: String? {
        let parts = [secondary, technicalDetail].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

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

/// One behaviour as `behaviors.get_behavior_details` describes it, in the facts a
/// keycap label needs: which behaviour it is, how it is named, and what its
/// parameter cells hold.
///
/// The device's own display name and its parameter kinds, both read from the
/// metadata rather than from a table of ids — the same rule the Behaviour Picker
/// follows, for the same reason: a keyboard may have behaviours this client has
/// never heard of, and one that hard-coded `&lt`'s id would label the wrong key
/// on a device that numbered them differently.
///
/// Kinds are not quite enough on their own, because a keyboard may describe **one
/// behaviour in several shapes** (`&bt` reports four commands, then two commands and a
/// profile). `parameterKinds` is the default shape's summary; `parameterSets` carries the
/// alternatives, and `parameterKinds(matching:)` is the question a keycap asks.
struct BehaviourDescriptor: Equatable, Sendable {
    /// The behaviour's `local_id` on the wire.
    let id: UInt32

    /// The display name the device reports, e.g. "Mod Tap".
    let displayName: String

    /// The kind of each parameter the behaviour's **default shape** takes, in order:
    /// the first alternative that declares a cell (`BehaviourMetadata.defaultShape`).
    /// Empty means the behaviour takes none; a keycap then shows its name alone.
    ///
    /// The default shape's, and not simply "the shape a key holds": a behaviour with
    /// alternatives has several, and `&bt`'s default is the no-argument command set.
    /// The question about one binding is `parameterKinds(matching:)`.
    let parameterKinds: [BindingParameterKind]

    /// Every alternative shape the device reported, in the order it reported them — the
    /// same sets `BehaviourMetadata` keeps at full resolution, carried so a keycap can
    /// ask the keyboard's own question about the binding it is drawing
    /// (`parameterKinds(matching:)`).
    ///
    /// Empty for a descriptor built from a list of kinds alone: a fixture, and any
    /// device that reported one shape. `parameterKinds` is then the whole answer, which
    /// is what one shape means anyway.
    let parameterSets: [BehaviourParameterSet]

    init(
        id: UInt32,
        displayName: String,
        parameterKinds: [BindingParameterKind],
        parameterSets: [BehaviourParameterSet] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.parameterKinds = parameterKinds
        self.parameterSets = parameterSets
    }
}

extension BehaviourDescriptor {
    /// The kinds of the shape that **admits** `values` — the firmware's own question
    /// (`zmk_behavior_check_params_match_metadata`, which ZMK answers as
    /// `BehaviourMetadata.shape(matching:)`) asked about one binding instead of about
    /// the behaviour.
    ///
    /// The difference is the whole of this method. `&bt` reports four commands and then
    /// two commands plus a profile index, so its command cell carries four values in one
    /// shape and two in the other, and the cell beside it carries nothing in the first
    /// and a profile in the second. Rendering a keycap from the default shape gave
    /// `BT_SEL 0`, `BT_SEL 1` and `BT_SEL 2` the same label — `BLUETOOTH` over `3` —
    /// which is the profile the device is holding, dropped. Three different bindings
    /// that read alike are three bindings a person cannot tell apart.
    ///
    /// A value **no** alternative admits answers the default shape, exactly as
    /// `BehaviourMetadata.shape(matching:)` does: the binding's own value is left as the
    /// device sent it, and it is drawn by number rather than being read as something the
    /// keyboard never described.
    func parameterKinds(matching values: [UInt32]) -> [BindingParameterKind] {
        guard let shape = parameterSets.first(where: { $0.admits(values) })?.shape else {
            return parameterKinds
        }
        return shape.map(\.kind)
    }
}

/// HID usage values, named the way the keymap world names them.
///
/// A keycode arrives on the wire in three spellings (see `HIDUsage`), and all
/// three are read here:
///
/// | spelling | example | what writes it |
/// | --- | --- | --- |
/// | page-prefixed | `0x70014` for `&kp Q` | ZMK firmware |
/// | bare | `0x14` for the same key | the Synthetic Temper |
/// | modifier-wrapped | `0x0207001E` for `&kp EXCL` | any keymap using `LS(…)` |
///
/// The tables themselves are `KeycodeCatalogue`: one row per keycode ZMK
/// publishes, with a short and a plain spelling. This type is the lookup in front
/// of them — it decides what a value *means* — and it does three things the
/// tables cannot do on their own.
///
/// **It decodes the page.** A page-prefixed value says where it lives; a bare one
/// does not, and ZMK's pages overlap (`0xE2` is Left Alt and Mute, `0x70` is F21
/// and Brightness Down, `0xE9` is ZMK's Stop extension and Volume Up). A bare id
/// is therefore resolved against the flat numbering's own consumer ids
/// (`KeycodeCatalogue.bareConsumerIDs`) and the keyboard page otherwise — never
/// by "whichever table happens to have it", which would read a bare `0xE9` as
/// Stop once the keyboard page carries ZMK's full set.
///
/// **It decodes the modifiers.** ZMK wraps a keycode in modifier bits above the
/// page (`APPLY_MODS`), and publishes 24 shifted aliases — `EXCLAMATION` *is*
/// `LS(NUMBER_1)`. Shift plus a key the tables have an alias for reads as the
/// character it types (`!`, `Exclamation Mark`); any other wrapping reads as the
/// keymap's own form (`LS(1)`) and as words (`Left Shift + 1`).
///
/// **It says so when it cannot name a usage.** An unnamed usage is "Unknown
/// usage" — never a bare hex value as the primary label — with the value the
/// device sent kept as the *technical* spelling (`technical(_:)`), which is what
/// a tooltip or a micro-copy line shows beside it. `short`/`plain` still return
/// that hex, because they are the technical spelling rather than the label;
/// `label`/`sentence` are the two readers' forms and never hex.
///
/// Each usage has **two** spellings, and both come from the same catalogue row:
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
/// table*, not a second decoder: page, id and the fallback all stay here, so a
/// page-prefixed `0x7002C`, a bare `0x2C` and a wrapped `0x0207002C` read
/// identically in both spellings.
///
/// **The eight modifier keys are the one row the reader chooses for.** Their
/// spellings come from `ModifierDisplay` — macOS glyphs by default, the Windows
/// convention, or v1's literal text — and the choice is a `display` argument on
/// every reader, so one Settings preference decides what a keycap *and* the
/// sentence beside it say. Everything else about the usage (its page, its group,
/// whether it is named at all) is this table's answer, not the convention's.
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

    /// What a usage the catalogue cannot name is called, in every place a label
    /// is drawn or spoken. The raw value rides beside it as technical micro copy
    /// (`technical(_:)`); hex is never the primary label.
    static let unknownUsage = "Unknown usage"

    /// The short name for a usage, or its hex value when the catalogue does not
    /// know it. Never invents a name: an unrecognised usage the device sent is
    /// shown as the number it is — the whole value, page prefix included, because
    /// that is what the device sent.
    ///
    /// This is the **technical** spelling. A label draws `label(_:display:)`
    /// instead.
    ///
    /// `display` is `ModifierDisplay`: a modifier key reads as the convention the
    /// user chose (⌘, ⊞ or `LGUI`), and nothing else about the name changes.
    static func short(_ usage: UInt32, display: ModifierDisplay = .appDefault) -> String {
        if let spelling = spelling(of: usage, display: display) {
            return spelling.short
        }
        return hex(usage)
    }

    /// The plain-English name for a usage, with the same page decoding and the
    /// same honest fallback as `short`: an unknown usage is its hex value, never
    /// an empty string and never a guess.
    static func plain(_ usage: UInt32, display: ModifierDisplay = .appDefault) -> String {
        spelling(of: usage, display: display)?.plain ?? hex(usage)
    }

    /// What a **keycap** calls this usage: its short name, or `unknownUsage` when
    /// the catalogue cannot name it. Never hex — a keycap reading `0x700E8` is
    /// the defect this catalogue exists to end.
    static func label(_ usage: UInt32, display: ModifierDisplay = .appDefault) -> String {
        spelling(of: usage, display: display)?.short ?? unknownUsage
    }

    /// What a **sentence** calls this usage: its plain name, or `unknownUsage`
    /// when the catalogue cannot name it. Never hex, for the same reason.
    static func sentence(_ usage: UInt32, display: ModifierDisplay = .appDefault) -> String {
        spelling(of: usage, display: display)?.plain ?? unknownUsage
    }

    /// The value the device sent, when the catalogue cannot name it, and `nil`
    /// when it can — the technical micro copy that rides beside `label(_:)` and
    /// never replaces it.
    static func technical(_ usage: UInt32) -> String? {
        spelling(of: usage, display: .appDefault) == nil ? hex(usage) : nil
    }

    /// Whether the catalogue names this usage at all — for tests, and for
    /// anything that wants to distinguish "named" from "shown as hex".
    static func isNamed(_ usage: UInt32) -> Bool {
        spelling(of: usage, display: .appDefault) != nil
    }

    /// The catalogue row for `usage`, in whichever spelling the device sent it:
    /// page-prefixed, bare, or modifier-wrapped, rendered in `display`'s
    /// convention.
    ///
    /// A page this client has no names for yields nothing rather than a masked
    /// guess: naming `0x10009` from the keyboard page's tables would name a key
    /// the device never sent.
    private static func spelling(of usage: UInt32, display: ModifierDisplay) -> Spelling? {
        let modifiers = HIDUsage.modifiers(of: usage)
        let base = HIDUsage.strippingModifiers(usage)

        guard modifiers != 0 else {
            guard let entry = KeycodeCatalogue.entry(for: base) else { return nil }
            // A modifier key is the one row the convention renames. Everything
            // else — its page, its group, its aliases — stays the catalogue's.
            if let modifier = modifierKey(of: entry) {
                return display.spelling(of: modifier)
            }
            return entry.spelling
        }

        // Shift plus a key ZMK publishes a shifted alias for *is* that alias:
        // `LS(NUMBER_1)` and `EXCLAMATION` are one keycode in ZMK's own headers,
        // so it reads as `!` rather than as `LS(1)` — in every convention, because
        // the character it types is not a modifier's spelling.
        if modifiers == HIDModifier.leftShift.rawValue,
           let alias = KeycodeCatalogue.shifted[HIDUsage.id(of: base)] {
            return alias
        }

        // Any other wrapping reads as the wrapping plus the key it wraps, in the
        // convention's own composition (`LC(A)`, `⌃A`, `Ctrl+A`).
        guard let wrapped = KeycodeCatalogue.entry(for: base)?.spelling else {
            return nil
        }
        return display.composed(modifiers: modifiers, key: wrapped)
    }

    /// The modifier key a catalogue row is, when it is one of the eight: only an
    /// unwrapped keyboard-page row names a modifier, so a page-prefixed `0x0C00E2`
    /// (Mute) is never renamed.
    private static func modifierKey(of entry: KeycodeCatalogue.Entry) -> HIDModifier? {
        guard entry.page == HIDUsage.keyboardPage, HIDUsage.modifiers(of: entry.usage) == 0 else {
            return nil
        }
        return HIDModifier.keyboardPageKey(id: entry.id)
    }

    /// The whole value as the device sent it, upper-case and page prefix
    /// included: `0x9F`, `0x7009F`, `0x10009`.
    private static func hex(_ usage: UInt32) -> String {
        String(format: "0x%02X", usage)
    }

    /// HID Usage Tables, keyboard/keypad page (0x07), as the keycap writes them.
    static var keyboardPage: [UInt32: String] {
        keyboardSpellings.mapValues(\.short)
    }

    /// HID Usage Tables, consumer page (0x0C), as the keycap writes them.
    static var consumerPage: [UInt32: String] {
        consumerSpellings.mapValues(\.short)
    }

    /// HID Usage Tables, keyboard/keypad page (0x07), by id — the whole of what
    /// ZMK's `dt-bindings/zmk/keys.h` names on it, including the keypad, F13–F24,
    /// the locks, and ZMK's own 0xE8–0xFB extensions.
    ///
    /// Not `private` because `BehaviourParameterEditor` offers these usages by
    /// name; the keycap-facing dictionaries above are derived from this table so
    /// nothing can list one set of keys and name them from another.
    static let keyboardSpellings: [UInt32: Spelling] = KeycodeCatalogue.keyboardSpellings

    /// HID Usage Tables, consumer page (0x0C), which ZMK binds for media,
    /// brightness, and the consumer-page controls it names.
    static let consumerSpellings: [UInt32: Spelling] = KeycodeCatalogue.consumerSpellings
}
