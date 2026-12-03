import Foundation

/// One choice in a generated parameter editor: the value that goes on the wire
/// and the words the picker shows for it.
struct BehaviourParameterOption: Equatable, Sendable, Identifiable {
    /// The value a binding cell holds.
    let value: UInt32

    /// What the option is called — a HID usage's key name, a layer's display
    /// name, the keyboard's own name for a fixed value, or a number the keyboard
    /// never named.
    let label: String

    /// The keyboard's own name for a fixed value, or `nil` when it sent none.
    ///
    /// Kept beside `label` because the two are different claims: `label` is what a
    /// control draws, while this is what the *device* said — and the "the keyboard
    /// names this option only by its number" line must be said only when this is
    /// `nil`, never when a control fell back for some other reason.
    var deviceName: String? = nil

    var id: UInt32 { value }
}

/// How one parameter of a behaviour is edited — **derived from the metadata and
/// nothing else**.
///
/// This is the whole genericity argument of the Behaviour Picker, in one enum:
/// there is no case for `&mt`, no case for `&bt`, no table of behaviour ids, and
/// nothing keyed on a display name. A behaviour the keyboard describes with a
/// bounded integer gets a bounded-integer editor; one it describes with HID
/// usages gets a usage list; a shape this client has never seen still lands in
/// one of these four because these four are the shapes the protocol can express.
/// The unit tests pin that with a behaviour that exists only in a test's
/// metadata.
///
/// The editors carry the metadata's bounds, not options resolved against a
/// document: a layer editor needs the keymap's layers and a usage editor needs
/// the HID name table, both of which belong to the *session*, not to one
/// behaviour. `options(layerIDs:layerNames:)` is where the two meet, so a
/// behaviour description stays a pure function of what the device said.
enum BehaviourParameterEditor: Equatable, Sendable {
    /// No editor: the cell takes no parameter, and zero is what is written.
    case hidden

    /// A bounded integer. `minimum`/`maximum` are the metadata's own bounds,
    /// normalised (a device that sent them inverted still yields a usable
    /// editor) and clamped into what a binding cell can hold (`UInt32`).
    case range(minimum: Int32, maximum: Int32)

    /// A closed set of values. The editor carries a label per value: the keyboard's
    /// own name where it sent one (`BehaviorParameterValueDescription.name` on a
    /// `constant`), and the value's number where it did not.
    case enumeration(options: [BehaviourParameterOption])

    /// A layer id, offered by the layer display names the keymap reported.
    case layer

    /// A HID usage, offered by name and bounded exactly as the keyboard bounded
    /// it: `consumerMax == 0` means the keyboard page only.
    case hidUsage(keyboardMax: UInt32, consumerMax: UInt32)
}

extension BehaviourParameterEditor {
    /// Derives the editor for one parameter from its domains.
    ///
    /// One domain of one kind is the common case and maps one-to-one. A cell that
    /// admits several kinds (the proto's `repeated` description) takes the
    /// **broadest** domain — a usage beats a layer beats a range beats a constant
    /// — because an editor that could only offer the narrowest half of what the
    /// keyboard accepts would refuse writes the keyboard allows. A cell of
    /// constants only is the protocol's enumeration.
    init(_ parameter: BehaviourParameter) {
        let domains = parameter.admittedDomains
        guard !domains.isEmpty else {
            self = .hidden
            return
        }

        if let usage = domains.compactMap(\.hidUsageBounds).first {
            self = .hidUsage(keyboardMax: usage.keyboardMax, consumerMax: usage.consumerMax)
            return
        }
        if domains.contains(.layerID) {
            self = .layer
            return
        }
        let ranges = domains.compactMap(\.rangeBounds)
        if !ranges.isEmpty {
            self = .range(
                minimum: ranges.map(\.minimum).min() ?? 0,
                maximum: ranges.map(\.maximum).max() ?? 0
            )
            return
        }

        let constants = domains.compactMap(\.constantValue)
        self = .enumeration(
            options: constants.sorted().map { value in
                let name = parameter.valueName(value)
                return BehaviourParameterOption(
                    value: value,
                    label: name ?? "\(value)",
                    deviceName: name
                )
            }
        )
    }

    /// Whether this parameter needs a control on screen.
    var isVisible: Bool { self != .hidden }

    /// The value a freshly chosen behaviour starts with on a keyboard whose profile
    /// supplies a preference: `defaultParameter`'s answer, unless the profile names a
    /// value this editor — and therefore the keyboard — actually admits.
    ///
    /// The two rules, which are what keep a profile from ever being authoritative:
    ///
    /// - **A layer default must be a layer the keyboard reported.** A profile's layer
    ///   id that the keymap does not have is not a default; it is a number
    ///   `set_layer_props`-style validation would refuse, so the metadata's own answer
    ///   (the first layer listed) stands.
    /// - **A usage default must be inside the domain's keyboard-page bound.** A
    ///   parameter bounded to the consumer page only declares no keyboard page (its
    ///   `keyboardMax` is below the page's first usage), so the profile's keyboard-page
    ///   usage is not offered there and the metadata's floor — the lowest named
    ///   consumer usage — stands.
    ///
    /// Everything else — a range's lower bound, an enumeration's lowest value — is the
    /// behaviour's own shape, where a profile has no opinion to offer and none is
    /// invented.
    func preferredParameter(
        from defaults: PickerDefaults?,
        layerIDs: [UInt32],
        usageEncoding: HIDUsageEncoding = .bare
    ) -> UInt32 {
        let metadataDefault = defaultParameter(layerIDs: layerIDs, usageEncoding: usageEncoding)
        guard let defaults else { return metadataDefault }

        switch self {
        case .layer:
            guard layerIDs.contains(defaults.layerID) else { return metadataDefault }
            return defaults.layerID
        case let .hidUsage(keyboardMax, _):
            guard keyboardMax >= HIDUsageName.firstKeyboardUsage,
                  defaults.keyboardUsageID >= HIDUsageName.firstKeyboardUsage,
                  defaults.keyboardUsageID <= keyboardMax
            else { return metadataDefault }
            return clamped(
                usageEncoding.encoded(
                    id: defaults.keyboardUsageID,
                    in: HIDUsage.keyboardPage
                )
            )
        case .hidden, .range, .enumeration:
            return metadataDefault
        }
    }

    /// The value a freshly chosen behaviour starts with — **from the metadata**,
    /// never from a favourite of ours — and **in the encoding the device uses**.
    ///
    /// - A range starts at its own lower bound (clamped into `UInt32`: a binding
    ///   cell cannot hold a negative number, and the firmware accepts no negative
    ///   binding parameter).
    /// - An enumeration starts at its lowest value.
    /// - A layer starts at the first layer the keyboard listed, which is its base
    ///   layer.
    /// - A usage starts at the lowest *bindable* usage its domain admits: 0x04,
    ///   the HID keyboard page's first assigned usage, when the keyboard page is
    ///   part of the domain, and otherwise the lowest named consumer usage inside
    ///   the bound. The metadata bounds the domain but names no default, so the
    ///   honest pre-fill is the domain's floor rather than a favourite key.
    ///
    /// `usageEncoding` is the session's (see `HIDUsageEncoding`): a keyboard that
    /// reports `0x70014` for `&kp Q` is pre-filled with `0x70004` and not with a
    /// bare `0x04`, which its own validation would refuse as page 0.
    func defaultParameter(
        layerIDs: [UInt32],
        usageEncoding: HIDUsageEncoding = .bare
    ) -> UInt32 {
        switch self {
        case .hidden:
            return 0
        case let .range(minimum, _):
            return UInt32(clamping: Int64(max(0, minimum)))
        case let .enumeration(options):
            return options.first?.value ?? 0
        case .layer:
            return layerIDs.first ?? 0
        case let .hidUsage(keyboardMax, consumerMax):
            if keyboardMax >= HIDUsageName.firstKeyboardUsage {
                return usageEncoding.encoded(
                    id: HIDUsageName.firstKeyboardUsage,
                    in: HIDUsage.keyboardPage
                )
            }
            let named = HIDUsageName.consumerPage.keys.filter {
                $0 <= consumerMax
                    && Self.canBeWritten(id: $0, on: HIDUsage.consumerPage, as: usageEncoding)
            }
            return usageEncoding.encoded(id: named.min() ?? 0, in: HIDUsage.consumerPage)
        }
    }

    /// `value` brought inside what this editor — and therefore the keyboard —
    /// accepts. The firmware does not range-check a binding parameter, so this is
    /// the gate that keeps an invalid number off the wire.
    ///
    /// A usage is clamped **within its own page**, because the metadata's bounds
    /// are ids inside a page and not whole values. A page-prefixed value is
    /// therefore kept (`0x70014` stays `0x70014`, and an over-large id is pulled
    /// down to `0x700E7`, not to `0x29C`), a bare id is clamped exactly as the
    /// bounds describe, and a page this client cannot bound is left exactly as
    /// the device sent it — rewriting it against another page's maxima is what
    /// turned re-choosing a behaviour into a refused parameter.
    func clamped(_ value: UInt32) -> UInt32 {
        switch self {
        case .hidden:
            return 0
        case let .range(minimum, maximum):
            let lower = UInt64(clamping: Int64(max(0, minimum)))
            let upper = UInt64(clamping: Int64(max(0, maximum)))
            return UInt32(clamping: min(max(UInt64(value), lower), max(lower, upper)))
        case let .enumeration(options):
            guard let first = options.first else { return 0 }
            guard !options.contains(where: { $0.value == value }) else { return value }
            return first.value
        case .layer:
            return value
        case let .hidUsage(keyboardMax, consumerMax):
            let page = HIDUsage.page(of: value)
            let id = HIDUsage.id(of: value)
            let modifiers = HIDUsage.modifiers(of: value)
            switch page {
            case 0:
                // The bare spelling: the id alone, bounded by both page maxima.
                return min(id, max(keyboardMax, consumerMax))
            case HIDUsage.keyboardPage:
                // **No upper bound, and the wrapping is kept.** `keyboard_max` is the
                // key *report's* range (`ZMK_HID_KEYBOARD_MAX_USAGE`), not the page's
                // bound: the firmware's own binding validation accepts a keyboard
                // usage by page and id and refuses only id 0, so ZMK's published
                // keyboard-page extensions (`K_PP` = 0xE8 and its siblings) are
                // writable even though they sit above the report's range. Clamping
                // them to 0xE7 turned a pick of Play/Pause into Right GUI, and
                // stripping the modifier bits turned `&kp EXCL` (0x0207001E) into
                // `&kp NUMBER_1` — both were the client inventing a key.
                return HIDUsage.wrapping(HIDUsage.usage(page: page, id: id), in: modifiers)
            case HIDUsage.consumerPage:
                // The consumer page's bound *is* real: the firmware refuses a consumer
                // id above the report's usage range (`0xFF` with
                // `ZMK_HID_CONSUMER_REPORT_USAGES_BASIC`, which the Temper sets).
                return HIDUsage.wrapping(
                    HIDUsage.usage(page: page, id: min(id, consumerMax)),
                    in: modifiers
                )
            default:
                // A page this client has no bounds for. Left as sent.
                return value
            }
        }
    }

    /// The options a control offers, resolved against the session's own facts.
    ///
    /// `layerIDs` and `layerNames` come from `keymap.get_keymap`; a usage parameter's
    /// keycodes come from `KeycodeCatalogue` — the one table every label in the app is
    /// drawn from — projected onto what this keyboard will actually take. Empty for a
    /// range, which is a stepper rather than a list.
    ///
    /// `modifierDisplay` is the convention an option is **labelled** in
    /// (`ModifierDisplay`), taken from the same document the keycaps read. It is a
    /// labelling concern and never an identity one: the guard below says which
    /// catalogue row a value decodes to and therefore compares in `.text`, while the
    /// label the user reads follows this. An option list that spelled `LGUI` while the
    /// keycap beside it drew ⌘ would be two surfaces disagreeing about one key.
    ///
    /// ## Why a usage's list is the catalogue
    ///
    /// A row is offered when the value this device's spelling would write is the row
    /// itself — the domain admits it unchanged (`clamped(value) == value`), the page
    /// is one the keyboard's own binding validation accepts (`admits(_:)`), and it
    /// reads back under its own name
    /// (`HIDUsageName.label(value, display: .text) == entry.short`). Together they are
    /// what keep the list honest:
    ///
    /// - **The keyboard page is not bounded by `keyboard_max`.** That number is the
    ///   key *report's* range, and the firmware's validation accepts a keyboard usage
    ///   by page and id — so ZMK's published extensions above it (`K_PP`, `K_NEXT`, …)
    ///   are offered and written as themselves, instead of being silently clamped to
    ///   Right GUI.
    /// - **The consumer page is bounded by `consumer_max`**, because there the number
    ///   is the firmware's own bound: it refuses a consumer id above the report's
    ///   usage range.
    /// - **A bare spelling cannot name everything.** 0x6F is Brightness Up in the flat
    ///   numbering, so the keyboard page's F20 is not offered bare; offering a value
    ///   that reads back as a different key would be the same class of lie as a hex
    ///   keycap.
    func options(
        layerIDs: [UInt32],
        layerNames: [UInt32: String],
        usageEncoding: HIDUsageEncoding = .bare,
        modifierDisplay: ModifierDisplay = .appDefault
    ) -> [BehaviourParameterOption] {
        switch self {
        case .hidden, .range:
            return []
        case let .enumeration(options):
            return options
        case .layer:
            return layerIDs.map {
                BehaviourParameterOption(value: $0, label: layerNames[$0] ?? "L\($0)")
            }
        case let .hidUsage(keyboardMax, consumerMax):
            let domain = Self.hidUsage(keyboardMax: keyboardMax, consumerMax: consumerMax)
            var seen: Set<UInt32> = []
            return KeycodeCatalogue.entries
                .compactMap { entry -> BehaviourParameterOption? in
                    let value = switch usageEncoding {
                    case .bare: entry.id
                    case .pagePrefixed: entry.usage
                    }
                    guard domain.clamped(value) == value,
                          domain.admits(entry, as: usageEncoding),
                          HIDUsageName.label(value, display: .text) == entry.short,
                          seen.insert(value).inserted
                    else { return nil }
                    return BehaviourParameterOption(
                        value: value,
                        label: HIDUsageName.label(value, display: modifierDisplay)
                    )
                }
                .sorted { $0.value < $1.value }
        }
    }

    /// Whether a keyboard's binding validation accepts a usage on this row's **page**.
    ///
    /// ZMK validates every binding a Studio write sends
    /// (`zmk_behavior_validate_binding` → `validate_hid_usage` in `app/src/behavior.c`),
    /// and its rule is per page, not per bound:
    ///
    /// | Page | The keyboard accepts |
    /// | --- | --- |
    /// | keyboard `0x07` | any non-zero id — including ZMK's extensions above the report range |
    /// | consumer `0x0C` | any id up to the consumer report's range (the `consumer_max` bound) |
    /// | every other page | **nothing**: "Unsupported HID usage page" |
    ///
    /// So the three generic-desktop power keys (`SYSTEM_POWER` and its siblings, page
    /// `0x01`) are ZMK keycodes that no ZMK keyboard will accept as a *runtime*
    /// binding; offering them would be a row whose every click is a refusal.
    private func admits(
        _ entry: KeycodeCatalogue.Entry,
        as encoding: HIDUsageEncoding
    ) -> Bool {
        switch encoding {
        case .bare:
            // The flat numbering carries no page bits, so the read-back check in
            // `clamped(value) == value` and the label check are the whole test.
            return true
        case .pagePrefixed:
            switch entry.page {
            case HIDUsage.keyboardPage: return HIDUsage.id(of: entry.usage) != 0
            case HIDUsage.consumerPage: return true
            default: return false
            }
        }
    }
}

// MARK: - What a device's spelling can express

extension BehaviourParameterEditor {
    /// Whether a usage on `page` can be **written** in this device's spelling
    /// without becoming a different key.
    ///
    /// A page-prefixed device says which page every value is on, so everything it
    /// is offered round-trips. A bare device does not: its value carries the id
    /// alone, and the flat numbering spends `KeycodeCatalogue.bareConsumerIDs` on
    /// the consumer page. A keyboard-page `F20` (0x6F) written bare would come
    /// back as Brightness Up, and a consumer `C_POWER` (0x30) written bare would
    /// come back as `]` — so neither is offered. Offering a value that reads back
    /// as a different key would be the same class of lie as a hex keycap.
    private static func canBeWritten(id: UInt32, on page: UInt32, as encoding: HIDUsageEncoding) -> Bool {
        switch encoding {
        case .pagePrefixed:
            return true
        case .bare:
            let isConsumerID = KeycodeCatalogue.bareConsumerIDs.contains(id)
            return page == HIDUsage.consumerPage ? isConsumerID : !isConsumerID
        }
    }
}

// MARK: - Domain accessors

extension BehaviourParameterValueDomain {
    /// The HID usage bounds, when this is a usage domain.
    var hidUsageBounds: (keyboardMax: UInt32, consumerMax: UInt32)? {
        if case let .hidUsage(keyboardMax, consumerMax) = self {
            return (keyboardMax, consumerMax)
        }
        return nil
    }

    /// The bounds, when this is a range domain.
    var rangeBounds: (minimum: Int32, maximum: Int32)? {
        if case let .range(minimum, maximum) = self {
            return (minimum, maximum)
        }
        return nil
    }

    /// The value, when this is a constant domain.
    var constantValue: UInt32? {
        if case let .constant(value) = self {
            return value
        }
        return nil
    }
}

extension HIDUsageName {
    /// HID Usage Tables 0x04 — `A` on the keyboard/keypad page (0x07), and the
    /// page's first *assigned* usage: 0x00 is reserved and 0x01–0x03 are the
    /// page's error and rollover codes, so 0x04 is the lowest usage a keymap can
    /// bind. Used as the floor a usage parameter is pre-filled with.
    static let firstKeyboardUsage: UInt32 = 0x04
}
