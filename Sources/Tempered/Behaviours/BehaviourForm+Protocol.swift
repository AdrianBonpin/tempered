import SwiftProtobuf

/// The bridge between the keyboard's reported `ConfigSchema` and the form the
/// route renders.
///
/// Everything the form knows comes from a `Zmk_Behaviors_CustomBehavior` the
/// device actually sent — a `get_custom_behaviors` entry or the `ok` details of
/// an `add_custom_behavior`. Nothing here knows what a hold-tap is: there is no
/// table of keys, labels, bounds or defaults in this file, which is what makes
/// "adding a field to a driver's schema renders a control with no code change"
/// true rather than aspirational (proved by
/// `BehaviourFormTests.testANewSchemaFieldRendersWithoutCodeChanges`).
///
/// The reverse direction builds the `[ConfigField]` a `set_custom_behavior`
/// carries: the field's `key` and its `value`, and nothing else. `behaviors.proto`
/// is explicit that `schema` and `display_name` are response-only on a set (and
/// that the firmware ignores an unknown key rather than refusing it).
extension BehaviourForm {
    /// The form for a behaviour the keyboard reported.
    ///
    /// Fields keep the reported order, which is the order the driver's descriptor
    /// lists them in — the firmware iterates `desc->fields`, so a form that
    /// sorted them would be showing a different shape from the device's.
    init(reported behavior: Zmk_Behaviors_CustomBehavior) {
        var reportedValues: [String: BehaviourFieldValue] = [:]
        for field in behavior.config where reportedValues[field.key] == nil {
            reportedValues[field.key] = Self.value(from: field.value)
        }
        self.init(
            kind: behavior.kind,
            displayName: behavior.displayName,
            fields: behavior.config.map(Self.field(from:)),
            reportedValues: reportedValues
        )
    }

    /// One reported field as a form row.
    static func field(from config: Zmk_Behaviors_ConfigField) -> BehaviourFormField {
        var control = control(for: config.schema)
        let value = value(from: config.value)

        // A HID usage carries no schema that bounds it — `ConfigSchema` is
        // documented as "one variant per ConfigValue variant" and has none for
        // `hid_usage` — so there is nothing to build an editor from, and a
        // second-best bound would be the wrong one: a usage's real bound is a
        // page and an id inside it (`HIDUsage`), and clamping `0x70014` against a
        // bare maximum produces a number no page has. It is shown, named, and
        // left out of the write.
        if case .hidUsage = value {
            control = .readOnly(.hidUsage)
        } else if control.isEditable, !value.matches(control) {
            // A value whose shape does not match its schema cannot be rendered as
            // an editor without corrupting it on the next save — so it is shown,
            // and explained, and left out of the write. This is the one place the
            // client overrules the device, and it overrules it by refusing to
            // guess.
            control = .readOnly(.unrecognisedValue)
        }

        return BehaviourFormField(
            key: config.key,
            label: config.displayName,
            control: control,
            value: value
        )
    }

    /// The control a schema variant calls for.
    static func control(for schema: Zmk_Behaviors_ConfigSchema) -> BehaviourFieldControl {
        switch schema.s {
        case .intRange(let range)?:
            return .integer(min: range.min, max: range.max)

        case .enumOptions(let options)?:
            return options.names.isEmpty ? .readOnly(.noOptionsReported) : .choice(names: options.names)

        case .boolSchema?:
            return .toggle

        case .positions(let array)?:
            return .keyPositions(max: positionCapacity(reported: array.max))

        case .behaviorRef?:
            // A sub-binding. The fork's pooled kinds register no such field
            // (sub-binding editing is a later milestone), and
            // `set_custom_behavior` carries config values only, so there is no
            // editor to offer.
            return .readOnly(.behaviourReference)

        case nil:
            // A `ConfigField` with no schema at all: nothing describes how to
            // render it, and guessing a type would put a wrong value on the wire.
            return .readOnly(.unrecognisedValue)
        }
    }

    /// The number of key positions a `KeyPositionArray` field will accept.
    ///
    /// The smaller of the schema's own `max` and the wire array's fixed capacity,
    /// because a keyboard that reports room for 64 still cannot receive the 33rd:
    /// `KeyPositions` is a nanopb static array sized by
    /// `ZMK_BEHAVIOR_RUNTIME_POSITIONS_MAX`. A reported `max` of 0 is proto3's
    /// unset default rather than "no positions allowed", so it falls back to the
    /// capacity instead of closing the field.
    static func positionCapacity(
        reported: UInt32,
        wireCapacity: Int = BehaviourForm.positionArrayCapacity
    ) -> Int {
        guard reported > 0 else { return wireCapacity }
        return min(Int(reported), wireCapacity)
    }

    /// The reported value, in the shape the form edits.
    static func value(from value: Zmk_Behaviors_ConfigValue) -> BehaviourFieldValue {
        switch value.v {
        case .intValue(let number)?: .integer(number)
        case .boolValue(let flag)?: .toggle(flag)
        case .enumValue(let index)?: .choice(index: index)
        case .positions(let positions)?: .keyPositions(positions.positions)
        case .behaviorRef(let reference)?: .behaviourReference(reference.behaviorID)
        // The usage travels exactly as the device spelled it — bare or
        // page-prefixed — because naming it is a read, and re-spelling it is how
        // the picker used to mangle a value the firmware then refused.
        case .hidUsage(let usage)?: .hidUsage(usage)
        case nil: .unrecognised
        }
    }

    /// The config fields a `set_custom_behavior` (or a seeded `add`) carries for
    /// this form: the fields whose value changed, each as `key` + `value`.
    ///
    /// Only what changed, because `behaviors.proto` says `config` on a set is the
    /// *edited* fields and the firmware leaves an absent key alone. An untouched
    /// form therefore writes nothing but its name, and a one-field edit costs one
    /// field's bytes — which is what keeps a behaviour write inside the client's
    /// deliberately small frame budget.
    func configFields() -> [Zmk_Behaviors_ConfigField] {
        changedFields.map { field in
            .with {
                $0.key = field.key
                $0.value = field.value.proto
            }
        }
    }
}

extension BehaviourFieldValue {
    /// This value as the wire carries it.
    var proto: Zmk_Behaviors_ConfigValue {
        switch self {
        case .integer(let number):
            .with { $0.intValue = number }
        case .choice(let index):
            .with { $0.enumValue = index }
        case .toggle(let flag):
            .with { $0.boolValue = flag }
        case .keyPositions(let positions):
            .with { $0.positions = .with { $0.positions = positions } }
        case .behaviourReference(let id):
            .with { $0.behaviorRef = .with { $0.behaviorID = id } }
        case .hidUsage(let usage):
            // Never reached for a writable field — a usage has no schema that
            // bounds it, so it is read-only (see `BehaviourReadOnlyReason.hidUsage`).
            // It carries the number the device sent, unchanged, so that a future
            // seam that does write one cannot re-spell it into a refused value.
            .with { $0.hidUsage = usage }
        case .unrecognised:
            // Never reached for a writable field — `writableFields` excludes a
            // value the client cannot read — but an empty `ConfigValue` is what
            // "nothing to send" has to look like.
            Zmk_Behaviors_ConfigValue()
        }
    }
}
