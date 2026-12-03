import SwiftProtobuf
@testable import Tempered

/// Behaviour metadata as a device sends it, built by hand.
///
/// The Behaviour Picker is generated from
/// `behaviors.get_behavior_details`, so the honest way to test its genericity is
/// to hand it metadata — including metadata for behaviours no keyboard here has.
/// A fixture built this way goes through `BehaviourMetadata`'s own wire mapping,
/// which is the code path a real answer takes.
enum BehaviourMetadataFixtures {
    typealias Description = Zmk_Behaviors_BehaviorParameterValueDescription

    /// A HID usage parameter, bounded exactly as `&kp`/`&mt` bound theirs.
    static func usage(
        keyboardMax: UInt32 = 0xE7,
        consumerMax: UInt32 = 0x29C,
        name: String = "Key"
    ) -> Description {
        .with {
            $0.name = name
            $0.hidUsage = .with { $0.keyboardMax = keyboardMax; $0.consumerMax = consumerMax }
        }
    }

    /// The modifiers-only usage domain: the keyboard page, no consumer page.
    static func modifiers(name: String = "Modifiers") -> Description {
        usage(keyboardMax: 0xE7, consumerMax: 0, name: name)
    }

    /// A layer-id parameter.
    static func layer(name: String = "Layer") -> Description {
        .with {
            $0.name = name
            $0.layerID = Zmk_Behaviors_BehaviorParameterLayerId()
        }
    }

    /// A bounded integer parameter.
    static func range(_ minimum: Int32, _ maximum: Int32, name: String = "Value") -> Description {
        .with {
            $0.name = name
            $0.range = .with { $0.min = minimum; $0.max = maximum }
        }
    }

    /// One fixed value.
    ///
    /// Several of these in one cell is the protocol's enumeration — and their `name` is
    /// each **value's** name, not the cell's (`behavior_bt.c` sends "Next Profile" on a
    /// constant). Empty is the honest default: a keyboard that named nothing, which is the
    /// case the "only by its number" line exists for.
    static func constant(_ value: UInt32, name: String = "") -> Description {
        .with {
            $0.name = name
            $0.constant = value
        }
    }

    /// `BehaviorParameterNil`: a declared cell that takes nothing.
    static func nothing(name: String = "") -> Description {
        .with {
            $0.name = name
            $0.nil = Zmk_Behaviors_BehaviorParameterNil()
        }
    }

    /// One behaviour's details with **one** parameter set, mapped through the same
    /// initialiser the client uses on a device's answer.
    static func metadata(
        id: UInt32 = 99,
        name: String,
        param1: [Description] = [],
        param2: [Description] = []
    ) -> BehaviourMetadata {
        metadata(id: id, name: name, sets: [(param1: param1, param2: param2)])
    }

    /// One behaviour's details with **several** alternative sets, in the order a device
    /// reports them — `&bt`'s two, for instance.
    static func metadata(
        id: UInt32 = 99,
        name: String,
        sets: [(param1: [Description], param2: [Description])]
    ) -> BehaviourMetadata {
        BehaviourMetadata(.with {
            $0.id = id
            $0.displayName = name
            $0.metadata = sets.map { set in
                .with { $0.param1 = set.param1; $0.param2 = set.param2 }
            }
        })
    }

    /// `&bt` exactly as upstream's `behavior_bt.c` reports it, at the revision this project
    /// pins: **two** alternative sets, values numbered by `dt-bindings/zmk/bt.h`
    /// (`BT_CLR 0`, `BT_NXT 1`, `BT_PRV 2`, `BT_SEL 3`, `BT_CLR_ALL 4`, `BT_DISC 5`) and named
    /// by the firmware's own `display_name`s.
    ///
    /// One fixture for the whole suite, because every surface that reads alternatives reads
    /// this behaviour: a second copy that drifted would test a keyboard nobody has.
    static var bluetooth: BehaviourMetadata {
        metadata(
            id: 10,
            name: "Bluetooth",
            sets: [
                // `no_args_set`.
                (
                    param1: [
                        constant(0, name: "Clear Selected Profile"),
                        constant(1, name: "Next Profile"),
                        constant(2, name: "Previous Profile"),
                        constant(4, name: "Clear All Profiles"),
                    ],
                    param2: []
                ),
                // `profile_index_metadata_set`.
                (
                    param1: [
                        constant(3, name: "Select Profile"),
                        constant(5, name: "Disconnect Profile"),
                    ],
                    param2: [range(0, 5, name: "Profile")]
                ),
            ]
        )
    }
}
