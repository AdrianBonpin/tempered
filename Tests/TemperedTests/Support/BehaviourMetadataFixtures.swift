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

    /// One fixed value. Several of these in one cell is the protocol's
    /// enumeration: a closed set of values with no names.
    static func constant(_ value: UInt32, name: String = "Mode") -> Description {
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

    /// One behaviour's details, mapped through the same initialiser the client
    /// uses on a device's answer.
    static func metadata(
        id: UInt32 = 99,
        name: String,
        param1: [Description] = [],
        param2: [Description] = []
    ) -> BehaviourMetadata {
        BehaviourMetadata(.with {
            $0.id = id
            $0.displayName = name
            $0.metadata = [.with { $0.param1 = param1; $0.param2 = param2 }]
        })
    }
}
