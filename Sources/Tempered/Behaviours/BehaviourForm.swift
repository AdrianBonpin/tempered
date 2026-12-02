import Foundation

/// A runtime behaviour's edit form, derived entirely from the keyboard's own
/// `ConfigSchema` — the spec's "no per-behaviour hard-coding".
///
/// The fork reports each config field twice: a current `value` and a `schema`
/// describing how to render and bound it (`behaviors.proto`, `ConfigField`).
/// That is enough to build a form for a behaviour family the client has never
/// heard of, so this file contains **no** list of hold-tap or sticky-key field
/// names, labels, bounds or defaults. Adding a field to a driver's descriptor
/// adds a control here, and nothing in this file changes; the tests prove it by
/// rendering an invented field and an invented kind.
///
/// This file imports nothing but Foundation. The protobuf bridge lives in
/// `BehaviourForm+Protocol.swift`, so the derivation and the validation can be
/// tested as plain values, and a SwiftUI view can never grow logic that a test
/// cannot reach.
///
/// ## The client's side of validation
///
/// The firmware **also** bounds a runtime behaviour's config, against the very
/// same descriptor (`config_field_valid` in `behavior_subsystem.c`) — unlike a
/// combo's `timeout_ms`, which it stores unchecked. So the two validations
/// overlap on purpose:
///
/// - the client's job is the *form's* bound: the keyboard must never receive a
///   frame it is going to refuse, which is the spec's "validate before writing";
/// - the device stays the authority. Its typed refusal
///   (`INVALID_PARAMETERS`/`NOT_FOUND`/`NO_SPACE`) is surfaced to the user by
///   `BehavioursModel`, never swallowed, and this file never pretends its own
///   rules are the last word.
///
/// Concretely, the client refuses: an integer below the schema's `min` or above
/// its `max` (including the `require_prior_idle_ms` floor of **−1**, which is
/// *disabled*, and which must never be clamped up to 0), an enum index past the
/// reported names, more key positions than the schema allows (and never more
/// than the fork's fixed `KeyPositions` array capacity), and a value whose type
/// does not match the schema at all.
///
/// A HID usage is the one *known* value shape this file reads and does not edit.
/// `ConfigValue` carries `hid_usage` and `ConfigSchema` has no variant that
/// bounds one, so an editor would have to invent the bound the firmware would
/// then refuse — which is the defect the picker's page-aware clamp exists to
/// prevent (see `HIDUsage`). The value is named instead, and never written.

// MARK: - Controls

/// How one reported field is edited.
///
/// One case per `ConfigSchema` variant the protocol defines, plus `readOnly` for
/// the variants that have no editor here — a behaviour-reference field (the
/// firmware fixes a runtime behaviour's sub-bindings to the spare it wraps, and
/// does not let them be edited through `set_custom_behavior`) and a degenerate
/// schema (an enum with no names reported) that cannot be rendered honestly as a
/// control.
enum BehaviourFieldControl: Equatable, Sendable {
    /// A bounded integer: the schema's `IntRange`.
    case integer(min: Int32, max: Int32)

    /// Pick one of the schema's `EnumOptions.names`, by index — which is what
    /// the wire carries (`ConfigValue.enum_value`).
    case choice(names: [String])

    /// `BoolSchema`: a switch.
    case toggle

    /// The schema's `KeyPositionArray`: up to `max` key positions.
    case keyPositions(max: Int)

    /// A field this client cannot edit, with the reason it says so.
    case readOnly(BehaviourReadOnlyReason)

    /// Whether the form offers an editor for this field. A read-only field is
    /// displayed and explained, and is **never** sent back to the keyboard.
    var isEditable: Bool {
        if case .readOnly = self { return false }
        return true
    }

    /// One line under the control, in the schema's own terms. This is where the
    /// −1 floor on `require_prior_idle_ms` becomes visible instead of being
    /// silently clamped away.
    var hint: String {
        switch self {
        case .integer(let min, let max):
            "Range \(min)…\(max)"
        case .choice(let names):
            names.count == 1 ? "1 option" : "\(names.count) options"
        case .toggle:
            ""
        case .keyPositions(let max):
            "Up to \(max) key positions, comma separated"
        case .readOnly(let reason):
            reason.explanation
        }
    }
}

/// Why a reported field is shown but not editable.
enum BehaviourReadOnlyReason: String, Equatable, Sendable {
    /// `ConfigSchema.behavior_ref`: a sub-binding. The firmware binds a runtime
    /// behaviour's sub-bindings to the spare's own parent (`&kp`), and
    /// `set_custom_behavior` carries config values only, so there is nothing to
    /// write here even if the client offered an editor.
    case behaviourReference

    /// `EnumOptions` with no names: no option can be chosen, so a picker would
    /// be a lie.
    case noOptionsReported

    /// A value whose variant does not match the schema's — a device bug, or a
    /// newer firmware's variant. Rendering it as a control would corrupt it on
    /// the next save.
    case unrecognisedValue

    /// `ConfigValue.hid_usage`: a HID usage — the glossary's **Keycode** — which
    /// the keyboard reported without a schema that bounds it. A usage is a page
    /// and an id inside it (`HIDUsage`), and the only bound the protocol ever
    /// gives one is a binding cell's metadata (`keyboard_max`, `consumer_max`),
    /// which a config field does not carry. So the value is shown as the key it
    /// names — never clamped, because clamping it against another page's maxima
    /// would turn `0x70014` into a number no page has — and is not written.
    case hidUsage

    /// The sentence the UI shows.
    var explanation: String {
        switch self {
        case .behaviourReference:
            "A sub-binding: the keyboard does not let it be edited here."
        case .noOptionsReported:
            "The keyboard reported no options for this field."
        case .unrecognisedValue:
            "This value is not one Tempered can edit."
        case .hidUsage:
            "A HID usage, which the keyboard reports without bounds, so it is shown and not written."
        }
    }
}

// MARK: - Values

/// A field's current value, in the shape the control edits.
///
/// Deliberately not the protobuf message: keeping the wire type out of the form
/// is what lets the derivation, the validation and the position-list parsing be
/// tested as values.
enum BehaviourFieldValue: Equatable, Sendable {
    /// `ConfigValue.int_value`.
    case integer(Int32)

    /// `ConfigValue.enum_value` — an index into the control's names.
    case choice(index: UInt32)

    /// `ConfigValue.bool_value`.
    case toggle(Bool)

    /// `ConfigValue.positions`.
    case keyPositions([UInt32])

    /// `ConfigValue.behavior_ref`.
    case behaviourReference(UInt32)

    /// `ConfigValue.hid_usage` — a HID usage (the glossary's **Keycode**),
    /// carried exactly as the device sent it: a bare id (`0x14`) on the Synthetic
    /// Temper, or page-prefixed (`0x70014`) on real firmware (`HIDUsage`).
    ///
    /// The number is never re-spelled and never clamped here, for the same reason
    /// the picker stopped doing it: `0x70014` is `Q`, and `min(0x70014, 0x29C)` is
    /// a number that is not a usage on any page, which the firmware's own
    /// `validate_hid_usage` refuses.
    case hidUsage(UInt32)

    /// A `ConfigValue` variant this client has no editor for.
    case unrecognised

    /// Whether this value's shape matches the control that would edit it.
    func matches(_ control: BehaviourFieldControl) -> Bool {
        switch (control, self) {
        case (.integer, .integer), (.choice, .choice), (.toggle, .toggle),
             (.keyPositions, .keyPositions), (.readOnly(.behaviourReference), .behaviourReference),
             (.readOnly(.hidUsage), .hidUsage):
            true
        case (.readOnly(.unrecognisedValue), _):
            true
        case (.readOnly, _):
            false
        default:
            false
        }
    }
}

// MARK: - Fields

/// One row of the form: the reported key and label, the derived control, and the
/// value being edited.
///
/// Identity is the field's `key`, which is the machine key
/// `set_custom_behavior` matches on (`behaviors.proto`: "the firmware matches
/// each by `key`"). Two fields with the same key would be one field, so the
/// derivation drops duplicates rather than rendering two controls that write the
/// same slot.
struct BehaviourFormField: Identifiable, Equatable, Sendable {
    /// The schema key, e.g. `tapping_term_ms`. Never interpreted by this client.
    let key: String

    /// The keyboard's own label, e.g. "Tapping term (ms)".
    let label: String

    /// How the field is edited, derived from its `ConfigSchema`.
    let control: BehaviourFieldControl

    /// The value being edited, seeded from the keyboard's report.
    var value: BehaviourFieldValue

    var id: String { key }

    var isEditable: Bool { control.isEditable }

    /// The range/option hint shown under the control.
    var hint: String { control.hint }

    /// This value in one line, for the read-only variants.
    ///
    /// A usage is named by `HIDUsageName.short`, the one decoder the keycaps and
    /// the Behaviour Picker already use, so the same number reads the same way
    /// everywhere: `0x70014` and a bare `0x14` both read `Q`, `0x0C00E9` reads
    /// `VOL+`, and a usage the table does not know is the hex of the whole value
    /// the device sent — page prefix and all — rather than a shrug.
    ///
    /// `display` is the modifier convention (`ModifierDisplay`), passed in from the
    /// view's environment: a form row that named a modifier `LGUI` while the
    /// keymap beside it drew ⌘ would be ticket 08's disagreement.
    func displayText(display: ModifierDisplay = .appDefault) -> String {
        switch value {
        case .integer(let number): "\(number)"
        case .choice(let index):
            if case .choice(let names) = control, Int(index) < names.count {
                names[Int(index)]
            } else {
                "option \(index)"
            }
        case .toggle(let flag): flag ? "On" : "Off"
        case .keyPositions(let positions): BehaviourPositionList.format(positions)
        case .behaviourReference(let id): "behaviour \(id)"
        case .hidUsage(let usage): HIDUsageName.short(usage, display: display)
        case .unrecognised: "—"
        }
    }

    /// This field's refusal, or `nil` when its value is inside its schema.
    ///
    /// Every case is a *client-side* bound that mirrors one the keyboard also
    /// enforces; a value that passes is sent, and a refusal is shown instead of
    /// being put on the wire.
    func issue() -> BehaviourFormIssue? {
        func refuse(_ reason: BehaviourFormIssue.Reason) -> BehaviourFormIssue? {
            BehaviourFormIssue(key: key, label: label, reason: reason)
        }

        guard value.matches(control) else {
            return refuse(.valueTypeDoesNotMatchTheSchema)
        }

        switch (control, value) {
        case let (.integer(min, max), .integer(entered)):
            if entered < min { return refuse(.belowMinimum(min)) }
            if entered > max { return refuse(.aboveMaximum(max)) }
            return nil

        case let (.choice(names), .choice(index)):
            return Int(index) < names.count ? nil : refuse(.notOneOfTheListedOptions(count: names.count))

        case (.toggle, .toggle), (.readOnly, _):
            return nil

        case let (.keyPositions(max), .keyPositions(positions)):
            // Only the count is refused here. A position is an index into the
            // Physical Layout: unsigned on the wire, and whether a position
            // exists on the keyboard is the canvas's question (ticket 09), not a
            // form's.
            return positions.count <= max
                ? nil
                : refuse(.tooManyPositions(limit: max, given: positions.count))

        default:
            return refuse(.valueTypeDoesNotMatchTheSchema)
        }
    }
}

// MARK: - Issues

/// One refused field, with a sentence a person can act on.
struct BehaviourFormIssue: Equatable, Sendable, Identifiable {
    /// Why the value was refused. The associated values are the schema's own
    /// numbers, so the message cannot drift from the bound it enforces.
    enum Reason: Equatable, Sendable {
        case belowMinimum(Int32)
        case aboveMaximum(Int32)
        case notOneOfTheListedOptions(count: Int)
        case tooManyPositions(limit: Int, given: Int)
        case valueTypeDoesNotMatchTheSchema
    }

    let key: String
    let label: String
    let reason: Reason

    var id: String { key }

    /// The refusal as a sentence, naming the field by the keyboard's label.
    var message: String {
        switch reason {
        case .belowMinimum(let min):
            "\(label) must be at least \(min)."
        case .aboveMaximum(let max):
            "\(label) must be at most \(max)."
        case .notOneOfTheListedOptions(let count):
            "\(label) is not one of the \(count) options the keyboard reported."
        case .tooManyPositions(let limit, let given):
            "\(label) accepts at most \(limit) key positions; \(given) were given."
        case .valueTypeDoesNotMatchTheSchema:
            "\(label) has a value of the wrong kind for its schema, so it cannot be written."
        }
    }
}

// MARK: - The form

/// One runtime behaviour's whole form: its kind, its name, and one row per
/// reported config field, in the order the descriptor reports them.
///
/// A value type, so the editor is a value being edited rather than view state: a
/// test can build a form from a reported behaviour, change a field, and read the
/// refusal without a window server.
struct BehaviourForm: Equatable, Sendable {
    /// The fork's `ZMK_BEHAVIOR_RUNTIME_POSITIONS_MAX`: the fixed size of the
    /// wire `KeyPositions` array (`behaviors.proto`: `.options.in: max_count`).
    ///
    /// The reported schema carries its own `max`, and the effective limit is the
    /// smaller of the two: a keyboard claiming room for 64 positions still cannot
    /// receive the 33rd, because the array that carries them is 32 long. That is
    /// why this is the one number about a field this client keeps of its own.
    static let positionArrayCapacity = 32

    /// The devicetree family, e.g. `hold-tap`. Displayed, never interpreted.
    var kind: String

    /// The instance's name, as the keyboard reports it and `set` may change it.
    var displayName: String

    private(set) var fields: [BehaviourFormField]

    /// The values the keyboard reported, so the write can be what actually
    /// changed.
    ///
    /// `behaviors.proto` describes `config` on a set as "the edited fields", and
    /// the firmware matches each by `key` and leaves the rest of the slot alone —
    /// so re-sending everything would be noise, and on a BLE link noise is bytes
    /// the client's own frame budget has to pay for. A form that was not built
    /// from a report (an invented fixture, say) reports nothing and therefore
    /// sends everything.
    private let reportedValues: [String: BehaviourFieldValue]

    init(
        kind: String,
        displayName: String,
        fields: [BehaviourFormField],
        reportedValues: [String: BehaviourFieldValue] = [:]
    ) {
        self.kind = kind
        self.displayName = displayName
        self.reportedValues = reportedValues
        // First field wins on a duplicate key: the firmware matches each field by
        // `key`, so a repeat can only ever write the one slot.
        var seen: Set<String> = []
        self.fields = fields.filter { seen.insert($0.key).inserted }
    }

    /// The field with this key, or `nil`.
    subscript(key: String) -> BehaviourFormField? {
        fields.first { $0.key == key }
    }

    /// Every refusal, in field order.
    var issues: [BehaviourFormIssue] {
        fields.compactMap { $0.issue() }
    }

    /// Whether the form can be written as it stands.
    var isValid: Bool {
        issues.isEmpty
    }

    /// The fields the client may write: the editable ones, in reported order.
    ///
    /// A read-only field is excluded rather than sent unchanged: the firmware
    /// ignores nothing it understands, so sending a sub-binding value back would
    /// claim to have set it.
    var writableFields: [BehaviourFormField] {
        fields.filter(\.isEditable)
    }

    /// The writable fields whose value differs from what the keyboard reported.
    ///
    /// A field the user did not touch is not written back, because the device
    /// already holds it — the proto's "edited fields". A form with no report to
    /// compare against treats every editable field as edited.
    var changedFields: [BehaviourFormField] {
        writableFields.filter { field in
            guard let reported = reportedValues[field.key] else { return true }
            return reported != field.value
        }
    }

    // MARK: - Editing

    /// Replaces one field's value, keeping the value's shape in step with its
    /// control. An edit aimed at a control of another shape is ignored rather
    /// than stored, so a form cannot be driven into a state the control cannot
    /// render.
    mutating func update(_ key: String, to value: BehaviourFieldValue) {
        guard let index = fields.firstIndex(where: { $0.key == key }),
              value.matches(fields[index].control)
        else { return }
        fields[index].value = value
    }

    /// Convenience for the integer controls.
    mutating func setInteger(_ key: String, _ value: Int32) {
        update(key, to: .integer(value))
    }

    /// Convenience for the enum controls.
    mutating func setChoice(_ key: String, index: UInt32) {
        update(key, to: .choice(index: index))
    }

    /// Convenience for the boolean controls.
    mutating func setToggle(_ key: String, _ value: Bool) {
        update(key, to: .toggle(value))
    }

    /// Convenience for the key-position controls.
    mutating func setPositions(_ key: String, _ positions: [UInt32]) {
        update(key, to: .keyPositions(positions))
    }
}

// MARK: - Key position lists

/// The text form of a `KeyPositionArray`: how a comma-separated list of key
/// positions is read and written.
///
/// A runtime behaviour's trigger positions are key positions, which the canvas
/// will eventually pick by clicking a keycap (ticket 09/20). Until then the form
/// edits them as text, and the parsing lives here — not in the view — so the
/// refusal beyond the 32-position cap is testable without a window.
enum BehaviourPositionList {
    /// Parses `text` into positions, or `nil` when any token is not a whole
    /// non-negative number.
    ///
    /// Tolerant about separators (commas, spaces, semicolons — a pasted list from
    /// anywhere), strict about tokens: a half-read list would silently drop a
    /// position the user meant to keep.
    static func parse(_ text: String) -> [UInt32]? {
        let tokens = text.split(whereSeparator: { ",; \t\n".contains($0) })
        var positions: [UInt32] = []
        for token in tokens {
            guard let value = UInt32(token) else { return nil }
            positions.append(value)
        }
        return positions
    }

    /// The text form of `positions`: `"3, 4, 12"`.
    static func format(_ positions: [UInt32]) -> String {
        positions.map(String.init).joined(separator: ", ")
    }
}
