import SwiftProtobuf
@testable import Tempered

/// Behaviour protos built from the Synthetic Device's own descriptors, so a form
/// test derives its controls from the schema the keyboard actually serves rather
/// than from a second copy of it written in the test.
///
/// A test that invented a field or a bound would build a form the real keyboard
/// cannot accept — which is the failure mode ticket 16 exists to prevent — so the
/// fixtures come from `TemperCustomBehaviourKind` and the invented cases are
/// clearly invented, on purpose.
extension TemperCustomBehaviourKind {
    /// A claimed slot of this kind, as `get_custom_behaviors` reports it: every
    /// descriptor field in order, at its devicetree default.
    var reportedBehaviour: Zmk_Behaviors_CustomBehavior {
        reportedBehaviour(id: TemperProfile.customBehaviourLocalIDs.first ?? 15)
    }

    func reportedBehaviour(id: UInt32) -> Zmk_Behaviors_CustomBehavior {
        .with {
            $0.id = id
            $0.displayName = "Spare \(rawValue)"
            $0.kind = rawValue
            $0.config = fields.map(\.reportedField)
        }
    }
}

extension TemperConfigFieldDescriptor {
    /// This descriptor as the response carries it: key, label, current value and
    /// schema — the four things a form is built from.
    var reportedField: Zmk_Behaviors_ConfigField {
        .with {
            $0.key = key
            $0.displayName = displayName
            $0.value = defaultValue
            $0.schema = schema
        }
    }
}

extension Zmk_Behaviors_ConfigField {
    /// A field as a `get_custom_behaviors` reply would carry it.
    static func reported(
        key: String,
        label: String,
        value: Zmk_Behaviors_ConfigValue,
        schema: Zmk_Behaviors_ConfigSchema
    ) -> Zmk_Behaviors_ConfigField {
        .with {
            $0.key = key
            $0.displayName = label
            $0.value = value
            $0.schema = schema
        }
    }
}

extension Zmk_Behaviors_ConfigSchema {
    static func integer(min: Int32, max: Int32) -> Zmk_Behaviors_ConfigSchema {
        .with { $0.intRange = .with { $0.min = min; $0.max = max } }
    }

    static func choice(_ names: [String]) -> Zmk_Behaviors_ConfigSchema {
        .with { $0.enumOptions = .with { $0.names = names } }
    }

    static var toggle: Zmk_Behaviors_ConfigSchema {
        .with { $0.boolSchema = Zmk_Behaviors_BoolSchema() }
    }

    static func positions(max: UInt32) -> Zmk_Behaviors_ConfigSchema {
        .with { $0.positions = .with { $0.max = max } }
    }

    static var behaviourReference: Zmk_Behaviors_ConfigSchema {
        .with { $0.behaviorRef = Zmk_Behaviors_BehaviorRefSchema() }
    }
}

extension Zmk_Behaviors_ConfigValue {
    static func integer(_ value: Int32) -> Zmk_Behaviors_ConfigValue {
        .with { $0.intValue = value }
    }

    static func choice(_ index: UInt32) -> Zmk_Behaviors_ConfigValue {
        .with { $0.enumValue = index }
    }

    static func toggle(_ value: Bool) -> Zmk_Behaviors_ConfigValue {
        .with { $0.boolValue = value }
    }

    static func positions(_ positions: [UInt32]) -> Zmk_Behaviors_ConfigValue {
        .with { $0.positions = .with { $0.positions = positions } }
    }

    static func behaviourReference(_ id: UInt32) -> Zmk_Behaviors_ConfigValue {
        .with { $0.behaviorRef = .with { $0.behaviorID = id } }
    }
}
