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
    /// has: a closed set of values.
    case constant(UInt32)

    /// `BehaviorParameterNil`: the keyboard declared a cell and said it takes
    /// nothing meaningful. Treated as "no domain" rather than as a bound of zero,
    /// so it never renders an editor.
    case unspecified
}

extension BehaviourParameterValueDomain {
    /// Whether a cell holding `value` is inside this domain — the firmware's own
    /// question, `check_param_matches_value` in `app/src/behavior.c`.
    ///
    /// This is what decides which of a behaviour's **alternative** parameter sets a
    /// held binding belongs to, so it is deliberately the same test the keyboard
    /// applies when it validates a write: the client must not be more or less
    /// generous than the device it is describing.
    func admits(_ value: UInt32) -> Bool {
        switch self {
        case let .constant(constant):
            return value == constant

        case let .range(minimum, maximum):
            // Normalised the way `BehaviourParameterEditor.range` is: a device that
            // sent its bounds inverted still yields a usable bound.
            let lower = Int64(clamping: Int64(max(0, minimum)))
            let upper = Int64(clamping: Int64(max(0, maximum)))
            return Int64(value) >= lower && Int64(value) <= max(lower, upper)

        case .layerID:
            // The firmware also bounds a layer id by the keymap's length, which is the
            // *session's* fact rather than the metadata's. A layer cell therefore admits
            // what it is given, and the write path checks it against the keymap it holds.
            return true

        case let .hidUsage(keyboardMax, consumerMax):
            // The firmware's `validate_hid_usage`: the keyboard page takes any id but 0
            // (including ZMK's extensions above the report's range), the consumer page
            // takes an id up to the report's range, and no other page is bindable at run
            // time. The bare spelling carries no page bits, so it is read against both
            // maxima — the same reading `BehaviourParameterEditor.clamped` uses.
            let id = HIDUsage.id(of: value)
            switch HIDUsage.page(of: value) {
            case HIDUsage.keyboardPage: return id != 0
            case HIDUsage.consumerPage: return id <= consumerMax
            case 0: return id != 0 && id <= max(keyboardMax, consumerMax)
            default: return false
            }

        case .unspecified:
            return false
        }
    }
}

/// One parameter of a behaviour, in the keyboard's words.
struct BehaviourParameter: Equatable, Sendable {
    /// What the keyboard calls this parameter — "Key", "Layer", "Modifiers",
    /// "Profile".
    ///
    /// **A cell's name, never a value's.** The proto puts one `name` field on every
    /// `BehaviorParameterValueDescription`, and the firmware fills it with two
    /// different things: a `constant` description carries the *value's* display name
    /// ("Next Profile"), while every other kind carries the *cell's* ("Profile").
    /// Reading the first non-empty name as the cell's is what labelled a `&bt`
    /// parameter row "Next Profile"; the value names now live in `valueNames`, and
    /// this is empty when the keyboard named the cell nothing.
    let name: String

    /// Every domain the metadata admits, in the order the keyboard declared
    /// them. Empty means the cell takes no parameter.
    let domains: [BehaviourParameterValueDomain]

    /// The keyboard's own name for each fixed value it named, by value. Empty when
    /// it named none — which is the real case the honest "the keyboard names this
    /// option only by its number" line exists for.
    let valueNames: [UInt32: String]

    init(
        name: String,
        domains: [BehaviourParameterValueDomain],
        valueNames: [UInt32: String] = [:]
    ) {
        self.name = name
        self.domains = domains
        self.valueNames = valueNames
    }

    /// The keyboard's name for one of this cell's fixed values, or `nil` when it
    /// named nothing for it.
    func valueName(_ value: UInt32) -> String? {
        guard let name = valueNames[value], !name.isEmpty else { return nil }
        return name
    }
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

    /// Whether this cell admits `value`.
    ///
    /// A cell that declares nothing admits **only 0**, which is the firmware's own
    /// rule (`zmk_behavior_check_params_match_metadata`: a set that declares no values
    /// for a cell accepts the cell only when it is zero). That is what keeps
    /// `&bt BT_CLR 3` — a command that takes no profile, carrying a stray profile —
    /// from matching the set it plainly does not belong to.
    func admits(_ value: UInt32) -> Bool {
        let domains = admittedDomains
        guard !domains.isEmpty else { return value == 0 }
        return domains.contains { $0.admits(value) }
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

    /// A word for the cell derived from the **shape** of what it admits (`Key`,
    /// `Layer`, `Choice`, `Number`), for a keyboard that named the cell nothing.
    ///
    /// It is never used in place of a value's own name: this names the cell, and the
    /// cell's name is what a parameter row's label reads.
    var derivedName: String {
        switch BehaviourParameterEditor(self) {
        case .hidden: ""
        case .range: "Number"
        case .enumeration: "Choice"
        case .layer: "Layer"
        case .hidUsage: "Key"
        }
    }
}

/// One complete shape a behaviour's binding can take — the proto's
/// `BehaviorBindingParametersSet`.
///
/// A behaviour reports a **list** of these, and they are alternatives rather than a
/// prefix: ZMK's `&bt` registers two, one for the four commands that take no
/// profile and one for the two that take one plus the profile itself. A binding is
/// valid when **any** set admits it (`zmk_behavior_check_params_match_metadata`), which
/// is why modelling only the first set made Select Profile and Disconnect Profile
/// impossible to choose.
struct BehaviourParameterSet: Equatable, Sendable {
    /// Every cell the set declares, in binding order — including a trailing cell it
    /// declares nothing for, because "this shape requires that cell to be zero" is
    /// part of the shape (`admits`).
    let parameters: [BehaviourParameter]

    init(parameters: [BehaviourParameter]) {
        self.parameters = parameters
    }

    /// The cells a control draws: every declared cell that takes something, with the
    /// trailing ones the set declares nothing for dropped, so a shape's height is what
    /// it asks for rather than always two.
    var shape: [BehaviourParameter] {
        var cells = parameters
        while cells.last.map({ $0.admittedDomains.isEmpty }) == true {
            cells.removeLast()
        }
        return cells
    }

    /// Whether this shape admits the whole binding — param1 and param2 together, the
    /// question the firmware asks before it accepts a write.
    ///
    /// A cell the set declares nothing for admits only 0; a set that declares nothing
    /// at all (`&none`) admits only zeroes. A binding cell beyond the ones the
    /// protocol carries reads as 0, since nothing can be written there anyway.
    func admits(_ values: [UInt32]) -> Bool {
        parameters.indices.allSatisfy { index in
            parameters[index].admits(values.indices.contains(index) ? values[index] : 0)
        }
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

    /// Every alternative shape the keyboard reported, in the order it reported them.
    /// Empty means the behaviour takes no parameters (it is still a behaviour worth
    /// binding); one entry means it has no alternatives.
    let parameterSets: [BehaviourParameterSet]

    /// A behaviour with the one shape a caller has already resolved.
    init(id: UInt32, displayName: String, parameters: [BehaviourParameter]) {
        self.init(
            id: id,
            displayName: displayName,
            parameterSets: [BehaviourParameterSet(parameters: parameters)]
        )
    }

    init(id: UInt32, displayName: String, parameterSets: [BehaviourParameterSet]) {
        self.id = id
        self.displayName = displayName
        self.parameterSets = parameterSets
    }

    /// The shape a binding with no value to match takes: the first set that has a cell
    /// to fill (`defaultShape`), which is the shape a fresh assign is pre-filled from.
    /// For `&bt` that is the no-argument command set, so a new `&bt` is `Clear`.
    var parameters: [BehaviourParameter] { defaultShape }

    /// The first set that admits a value at all. A behaviour with no set, or one whose
    /// every set declares nothing (`&none`), has no cells — which is the same answer.
    var defaultShape: [BehaviourParameter] {
        parameterSets.first { set in
            set.shape.contains { $0.admittedDomains.isEmpty == false }
        }?.shape ?? parameterSets.first?.shape ?? []
    }

    /// The shape a binding with `values` takes — **the one rule**, in one place.
    ///
    /// The first set that admits the whole binding is the shape it belongs to, which
    /// is the firmware's own question; when no set admits it (a value outside every
    /// alternative, which a device is free to hold) the default shape is drawn, and
    /// the value then shows as "not one of the options this keyboard reports" rather
    /// than being silently rewritten.
    func shape(matching values: [UInt32]) -> [BehaviourParameter] {
        parameterSets.first { $0.admits(values) }?.shape ?? defaultShape
    }

    /// The cell at `index` **as every alternative describes it**: the drawn shape's own
    /// cell, widened with the domains and value names every other set gives that same
    /// cell.
    ///
    /// The widening is what keeps nothing unofferable. `&bt`'s first set lists four
    /// commands and its second lists two more, so a menu drawn from one set alone could
    /// not reach Select Profile and the second cell could never be revealed. Reading
    /// the union is honest: every value offered is one the keyboard reported for that
    /// cell, and the write path still clamps into it.
    func admittedParameter(cell index: Int, in shape: [BehaviourParameter]) -> BehaviourParameter {
        let base = shape.indices.contains(index)
            ? shape[index]
            : BehaviourParameter(name: "", domains: [])

        var domains = base.domains
        var valueNames = base.valueNames
        for set in parameterSets where set.parameters.indices.contains(index) {
            let cell = set.parameters[index]
            for domain in cell.domains where !domains.contains(domain) {
                domains.append(domain)
            }
            for (value, name) in cell.valueNames where valueNames[value] == nil {
                valueNames[value] = name
            }
        }
        return BehaviourParameter(name: base.name, domains: domains, valueNames: valueNames)
    }

    /// The same cell, for the shape a binding with `values` draws.
    func admittedParameter(cell index: Int, matching values: [UInt32]) -> BehaviourParameter {
        admittedParameter(cell: index, in: shape(matching: values))
    }

    /// One editor per cell of `shape`, each derived from every alternative's account of
    /// that cell.
    func editors(in shape: [BehaviourParameter]) -> [BehaviourParameterEditor] {
        shape.indices.map {
            BehaviourParameterEditor(admittedParameter(cell: $0, in: shape))
        }
    }

    /// One editor per cell of the shape `values` take.
    func editors(matching values: [UInt32]) -> [BehaviourParameterEditor] {
        editors(in: shape(matching: values))
    }

    /// One editor per cell of the shape a fresh assign is pre-filled from.
    var defaultEditors: [BehaviourParameterEditor] {
        editors(in: defaultShape)
    }

    /// What the cell at `index` is drawn under: the keyboard's own name for it where it
    /// gave one, this app's word for a command set it knows beside it (the same table
    /// whose notes explain those commands), and a word derived from the cell's own shape
    /// last.
    ///
    /// A cell is named for **what it is**, never for one of its values: `&bt`'s command
    /// cell reads `Command`, not "Next Profile".
    func parameterName(at index: Int, in shape: [BehaviourParameter]) -> String {
        guard shape.indices.contains(index) else { return "" }
        let cell = shape[index]
        if !cell.name.isEmpty { return cell.name }
        // A known command set describes the behaviour's **first** cell; every other cell
        // is named by the device or derived from its shape.
        if index == 0, let authored = BehaviourChoiceNotes.parameterName(behaviour: displayName) {
            return authored
        }
        return cell.derivedName
    }

    /// What the cell at `index` of the shape `values` take is called.
    func parameterName(at index: Int, matching values: [UInt32]) -> String {
        parameterName(at: index, in: shape(matching: values))
    }

    /// The one-word summary a keycap label uses, so the two descriptions of the
    /// same metadata cannot drift.
    var parameterKinds: [BindingParameterKind] {
        parameters.map(\.kind)
    }
}

// MARK: - Wire mapping

extension BehaviourMetadata {
    /// A behaviour as `behaviors.get_behavior_details` describes it — **every**
    /// alternative set it reported, in its own order.
    init(_ details: Zmk_Behaviors_GetBehaviorDetailsResponse) {
        self.init(
            id: details.id,
            displayName: details.displayName,
            parameterSets: details.metadata.map(BehaviourParameterSet.init)
        )
    }
}

extension BehaviourParameterSet {
    /// One set as the proto carries it: its param1 and param2 cells, each a list of the
    /// descriptions the keyboard sent for it.
    init(_ set: Zmk_Behaviors_BehaviorBindingParametersSet) {
        self.init(
            parameters: [
                BehaviourParameter(cell: set.param1),
                BehaviourParameter(cell: set.param2),
            ]
        )
    }
}

extension BehaviourParameter {
    /// One parameter cell, from the descriptions the keyboard sent for it.
    ///
    /// The two kinds of `name` are sorted apart here, which is the whole of this
    /// initialiser's job: a `constant` description's name is that **value's** display
    /// name ("Next Profile"), and every other kind's names the **cell** ("Profile",
    /// "Key"). `behavior_subsystem.c` writes each description's `display_name` into
    /// `name` and does not say which is which; the value type does.
    init(cell descriptions: [Zmk_Behaviors_BehaviorParameterValueDescription]) {
        var valueNames: [UInt32: String] = [:]
        var cellName = ""
        for description in descriptions where !description.name.isEmpty {
            if case .constant(let value)? = description.valueType {
                valueNames[value] = description.name
            } else if cellName.isEmpty {
                cellName = description.name
            }
        }
        self.init(
            name: cellName,
            domains: descriptions.map(BehaviourParameterValueDomain.init),
            valueNames: valueNames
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
