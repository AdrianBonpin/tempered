import SwiftProtobuf

/// What a runtime behaviour's **sub-bindings** are, as the keyboard describes
/// them — displayed read-only, with an explanation.
///
/// A runtime behaviour slot is not a free-standing behaviour: it wraps a
/// devicetree parent (`&kp` for both of the fork's pooled kinds), and the
/// `BehaviorBindingParametersSet` its `get_behavior_details` reply carries
/// describes the cells that parent takes. The firmware derives those descriptions
/// from the wrapped node (`hold_tap_parameter_metadata`,
/// `sticky_key_parameter_domains`), which is exactly why a client can *show* them
/// and cannot *edit* them: `set_custom_behavior` carries config values, not
/// sub-bindings, and the values themselves come from the keymap binding that uses
/// the behaviour.
///
/// So this type is read-only by construction: it has no setter, and the route's
/// UI says why in `explanatoryNote`.
struct BehaviourSubBindings: Equatable, Sendable {
    /// One parameter cell the behaviour's parent takes.
    struct Cell: Equatable, Sendable, Identifiable {
        /// 1 or 2 — the position in the binding (`#binding-cells` counts them).
        let index: Int

        /// The keyboard's own name for the cell, e.g. "Key".
        let name: String

        /// What the cell may hold.
        let domain: BehaviourParameterDomain

        var id: Int { index }

        /// The cell in one line: "Cell 1 — Key (a HID usage)".
        var label: String {
            "Cell \(index) — \(name) (\(domain.explanation))"
        }
    }

    /// The cells, in binding order. Empty for a behaviour that takes none.
    let cells: [Cell]

    /// Builds the display from a `get_behavior_details` reply's metadata.
    ///
    /// The metadata is a list of *sets*: alternative parameter shapes for the same
    /// behaviour (the proto's way of describing `&bt CMD PROFILE` and `&bt CMD`,
    /// for instance). A pooled runtime behaviour reports exactly one set, and the
    /// first set is the one the binding the picker creates will use, so that is
    /// the one displayed.
    init(metadata: [Zmk_Behaviors_BehaviorBindingParametersSet]) {
        guard let set = metadata.first else {
            self.cells = []
            return
        }
        var cells: [Cell] = []
        if let first = Self.cell(1, from: set.param1) { cells.append(first) }
        if let second = Self.cell(2, from: set.param2) { cells.append(second) }
        self.cells = cells
    }

    private static func cell(
        _ index: Int,
        from descriptions: [Zmk_Behaviors_BehaviorParameterValueDescription]
    ) -> Cell? {
        // An empty list means "this cell takes nothing", which is a real answer
        // (a sticky key's second cell), not a missing one.
        guard let description = descriptions.first else { return nil }
        return Cell(
            index: index,
            name: description.name.isEmpty ? "Parameter" : description.name,
            domain: BehaviourParameterDomain(description)
        )
    }

    /// How many cells a binding of this behaviour carries.
    var cellCount: Int { cells.count }

    var isEmpty: Bool { cells.isEmpty }

    /// The sub-bindings in one sentence, for a row in the list.
    var summary: String {
        switch cells.count {
        case 0:
            "Takes no binding cells."
        case 1:
            "Takes 1 binding cell: \(cells[0].name) (\(cells[0].domain.explanation))."
        default:
            "Takes \(cells.count) binding cells: "
                + cells.map { "\($0.name) (\($0.domain.explanation))" }.joined(separator: ", ")
                + "."
        }
    }

    /// Why the route shows these instead of offering an editor.
    ///
    /// Says what is true rather than what is convenient: the values belong to the
    /// keymap binding that uses the behaviour, and this milestone's protocol
    /// surface has no request that writes them.
    static let explanatoryNote =
        "Sub-bindings are fixed by the devicetree node a runtime behaviour wraps, and the "
        + "keymap binding that uses it supplies the values. The keyboard has no request that "
        + "edits them here, so they are shown read-only."
}

/// What one binding cell may hold, as the keyboard describes it.
enum BehaviourParameterDomain: Equatable, Sendable {
    /// A HID usage — the glossary's **Keycode** — up to the two page maxima the
    /// description reports.
    case keyUsage(keyboardMax: UInt32, consumerMax: UInt32)

    /// A layer id.
    case layer

    /// A bounded integer.
    case range(min: Int32, max: Int32)

    /// One fixed value.
    case constant(UInt32)

    /// The cell takes nothing (`BehaviorParameterNil`).
    case nothing

    /// A description this client does not recognise: named, never guessed at.
    case unknown(String)

    init(_ description: Zmk_Behaviors_BehaviorParameterValueDescription) {
        switch description.valueType {
        case .hidUsage(let usage)?:
            self = .keyUsage(keyboardMax: usage.keyboardMax, consumerMax: usage.consumerMax)
        case .layerID?:
            self = .layer
        case .range(let range)?:
            self = .range(min: range.min, max: range.max)
        case .constant(let value)?:
            self = .constant(value)
        case .some(.`nil`):
            self = .nothing
        case nil:
            self = .unknown("unrecognised parameter type")
        }
    }

    /// The domain in a few words, for a cell's line.
    var explanation: String {
        switch self {
        case .keyUsage(let keyboardMax, let consumerMax):
            consumerMax > 0
                ? "a HID usage, up to 0x\(String(keyboardMax, radix: 16, uppercase: true)) or 0x\(String(consumerMax, radix: 16, uppercase: true))"
                : "a HID usage, up to 0x\(String(keyboardMax, radix: 16, uppercase: true))"
        case .layer:
            "a layer"
        case .range(let min, let max):
            "a number from \(min) to \(max)"
        case .constant(let value):
            "the fixed value \(value)"
        case .nothing:
            "nothing"
        case .unknown(let description):
            description
        }
    }
}
