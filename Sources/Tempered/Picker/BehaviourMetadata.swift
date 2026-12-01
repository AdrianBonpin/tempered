import Foundation
import SwiftProtobuf

/// One domain a behaviour's parameter accepts: the keyboard's own account of
/// what may go in one binding cell.
///
/// This is `behaviors.get_behavior_details`'s `BehaviorParameterValueDescription`
/// with the protobuf runtime left at the door, exactly as `BindingParameterKind`
/// is its one-word summary. The difference is granularity: a keycap label only
/// needs to know *how* to read a number, while the Behaviour Picker needs every
/// bound the keyboard declared, so a generated editor can offer them and refuse
/// anything outside them (the firmware does not range-check binding parameters;
/// the client owns that validation).
///
/// A cell may hold more than one domain — the proto's `param1` is a `repeated`
/// description — so this is one entry in a list rather than the cell itself.
enum BehaviourParameterValueDomain: Equatable, Sendable {
    /// A HID usage (the glossary's **Keycode**). Usages up to `keyboardMax` are
    /// on the keyboard page; usages up to `consumerMax` are on the consumer page.
    /// `consumerMax == 0` means the consumer page is not part of the domain —
    /// which is how the firmware describes a modifiers-only parameter.
    case hidUsage(keyboardMax: UInt32, consumerMax: UInt32)

    /// A layer id. The device bounds the *set* of layers through
    /// `keymap.get_keymap`; the parameter itself declares no numeric range.
    case layerID

    /// A bounded integer the behaviour interprets itself.
    case range(minimum: Int32, maximum: Int32)

    /// One fixed value, which is the only thing the cell may hold. A cell that
    /// lists several constants is an enumeration in the only sense this protocol
    /// has: a closed set of values with no names.
    case constant(UInt32)

    /// `BehaviorParameterNil`: the keyboard declared a cell and said it takes
    /// nothing meaningful. Treated as "no domain" rather than as a bound of zero,
    /// so it never renders an editor.
    case unspecified
}

/// One parameter of a behaviour, in the keyboard's words.
struct BehaviourParameter: Equatable, Sendable {
    /// What the keyboard calls this parameter — "Key", "Layer", "Modifiers",
    /// "Command". Empty when it named none, in which case the picker falls back
    /// to a word derived from the domains.
    let name: String

    /// Every domain the metadata admits, in the order the keyboard declared
    /// them. Empty means the cell takes no parameter.
    let domains: [BehaviourParameterValueDomain]
}

extension BehaviourParameter {
    /// The parameter's domains, with `unspecified` and duplicates removed: what
    /// an editor is actually derived from.
    var admittedDomains: [BehaviourParameterValueDomain] {
        var seen: [BehaviourParameterValueDomain] = []
        for domain in domains where domain != .unspecified && !seen.contains(domain) {
            seen.append(domain)
        }
        return seen
    }

    /// How a keycap label should read this cell — the same one-word summary
    /// `BehaviourDescriptor.parameterKinds` carries, derived from the same
    /// domains so the two cannot disagree.
    ///
    /// The precedence is the label's, not the editor's: a usage is read as a key
    /// name, a layer as a layer name, and anything else as the number it is.
    var kind: BindingParameterKind {
        let domains = admittedDomains
        if domains.contains(where: { if case .hidUsage = $0 { true } else { false } }) {
            return .usage
        }
        if domains.contains(.layerID) {
            return .layer
        }
        if domains.contains(where: { if case .range = $0 { true } else { false } })
            || domains.contains(where: { if case .constant = $0 { true } else { false } }) {
            return .number
        }
        return .none
    }
}

/// One behaviour as the Behaviour Picker needs it: the display name the device
/// reports and the full parameter metadata its editors are generated from.
///
/// Deliberately a **different type** from `BehaviourDescriptor`, which is the
/// keycap label's two facts. The label does not care what a parameter's bounds
/// are, and the picker does not care how the label abbreviates a name; keeping
/// them apart is what stops either from growing the other's concerns.
struct BehaviourMetadata: Equatable, Sendable, Identifiable {
    /// The behaviour's `local_id` on the wire.
    let id: UInt32

    /// The display name the device reports — what the picker lists.
    let displayName: String

    /// One entry per binding cell the behaviour takes, in order. Empty means the
    /// behaviour takes no parameters (it is still a behaviour worth binding).
    let parameters: [BehaviourParameter]

    /// The one-word summary a keycap label uses, so the two descriptions of the
    /// same metadata cannot drift.
    var parameterKinds: [BindingParameterKind] {
        parameters.map(\.kind)
    }
}

// MARK: - Wire mapping

extension BehaviourMetadata {
    /// A behaviour as `behaviors.get_behavior_details` describes it.
    ///
    /// Only the first parameter set is read: that is the shape the firmware sends
    /// for the bindings a keymap can carry, and the one `BindingLabel` already
    /// reads. Trailing cells with no domain are dropped, so `parameters.count` is
    /// the number of cells the behaviour actually takes rather than always two.
    init(_ details: Zmk_Behaviors_GetBehaviorDetailsResponse) {
        let set = details.metadata.first
        var parameters = [
            BehaviourParameter(cell: set?.param1 ?? []),
            BehaviourParameter(cell: set?.param2 ?? []),
        ]
        while parameters.last?.admittedDomains.isEmpty == true {
            parameters.removeLast()
        }

        self.init(id: details.id, displayName: details.displayName, parameters: parameters)
    }
}

extension BehaviourParameter {
    /// One parameter cell, from the descriptions the keyboard sent for it.
    ///
    /// The name is the first non-empty one the cell carries — the firmware writes
    /// it on each description it names, and an unnamed description simply does
    /// not contribute.
    init(cell descriptions: [Zmk_Behaviors_BehaviorParameterValueDescription]) {
        self.init(
            name: descriptions.first(where: { !$0.name.isEmpty })?.name ?? "",
            domains: descriptions.map(BehaviourParameterValueDomain.init)
        )
    }
}

extension BehaviourParameterValueDomain {
    /// One description's domain.
    init(_ description: Zmk_Behaviors_BehaviorParameterValueDescription) {
        switch description.valueType {
        case .hidUsage(let usage)?:
            self = .hidUsage(keyboardMax: usage.keyboardMax, consumerMax: usage.consumerMax)
        case .layerID?:
            self = .layerID
        case .range(let range)?:
            self = .range(minimum: range.min, maximum: range.max)
        case .constant(let value)?:
            self = .constant(value)
        case .nil?, nil:
            self = .unspecified
        }
    }
}
