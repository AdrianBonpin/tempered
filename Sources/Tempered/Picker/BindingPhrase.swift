import Foundation

/// What a binding **means**, in plain English: one sentence per binding, derived
/// from the behaviour metadata the keyboard itself reports.
///
/// This is the sentence beside the keycap, not the keycap (`BindingLabel` owns
/// that, and it stays short enough to draw inside a 1u key). "`Layer Tap: Hold =
/// CTL, Tap = Space`" says what the key does; `LT CTL` over `SPC` says which
/// binding it is. Both are read from the same metadata, and neither is a table of
/// behaviour ids — the keyboard may have behaviours this client has never heard
/// of, and one that hard-coded `&lt`'s id would describe the wrong key on a device
/// that numbered its behaviours differently.
///
/// ## The grammar, and where every word of it comes from
///
/// The sentence is composed from three things and nothing else: the behaviour's
/// **display name** (the device's, verbatim), each **parameter's own name** (also
/// the device's — "Key", "Layer", "Modifiers", "Command"), and each **value**,
/// rendered by the domain the device declared for that cell. The shapes below are
/// chosen by the *shape of the metadata*, never by which behaviour it is:
///
/// | shape the metadata has | sentence | e.g. |
/// | --- | --- | --- |
/// | no parameters | the display name | `Studio Unlock` |
/// | one usage | the key's name | `Space` |
/// | one layer | `<name>: <label> = <layer>` | `Momentary Layer: Layer = NAV` |
/// | one number | `<name>: <label> = <value>` | `Output Selection: Output = 2` |
/// | two bindable cells (a key or a layer each) | `<name>: Hold = <first>, Tap = <second>` | `Layer Tap: Hold = NAV, Tap = Space` |
/// | anything else | `<name>: <label1> = <v1>, <label2> = <v2>` | `Bluetooth: Command = 2, Profile = 1` |
///
/// Two of those rules deserve their reasoning written down.
///
/// **Hold and Tap are shape, not identity.** A ZMK binding cell holds one
/// `#binding-cells` value per parameter, and the behaviours that take *two*
/// bindable cells are the hold-tap family: `&mt` (a modifier held, a key tapped),
/// `&lt` (a layer held, a key tapped) and every `zmk,behavior-hold-tap` the
/// runtime pool invents. So "the first cell is what holding does, the second is
/// what tapping does" is a fact about the *shape* the metadata reports, which is
/// why `Bluetooth` — two cells, both numbers — takes the last row instead: its
/// cells are not hold-taps and calling them so would be a lie.
///
/// **A single usage is the key and nothing else.** `&kp Space` and `&sk Space`
/// both read "Space": a binding that carries one key *is* the key it carries, the
/// behaviour's name is already on the keycap's small line, and "Key Press: Space"
/// would be a sentence that says the same thing twice.
///
/// There is deliberately **no** "Hold for …" for a single layer parameter.
/// `&mo`, `&tog`, `&to` and `&sl` all report "one layer, no second cell" and the
/// metadata cannot tell them apart; asserting "Hold" for `Toggle Layer` would be
/// inventing a meaning the device never sent. The sentence says what the
/// parameter is and lets the behaviour's name say which one it is.
///
/// ## Values
///
/// - A **HID usage** renders by its plain name (`Space`, `Left GUI`, `Volume
///   Up`) through `HIDUsageName.sentence`, which decodes the page the same way the
///   keycap label does: `&kp Space` reads `Space` whether the device spelled it
///   `0x2C` (bare, the Synthetic Temper) or `0x7002C` (page-prefixed, real
///   firmware). A usage the catalogue cannot name reads "Unknown usage" — never a
///   bare hex value as the sentence's subject — and its raw value stays available
///   as technical micro copy (`HIDUsageName.technical`) beside it.
/// - A **layer** renders by the display name the keymap reports (`NAV`, `CTL`),
///   falling back to `Layer <id>` when the layer is not in the document — the
///   number is the truth, so it is what is said.
/// - A **number** renders as itself, or as the keyboard's own name for that value where
///   the metadata carried one: `&bt BT_SEL 1` reads `Select Profile` and not `3`, because
///   `BehaviorParameterValueDescription.name` names a constant. A value the keyboard never
///   named is written as its number rather than given a word this app invented.
/// - The **shape** the sentence describes is the binding's own alternative: a `&bt` holding
///   `BT_SEL 1` reads both of its cells ("Command = Select Profile, Profile = 1"), while one
///   holding `BT_CLR` reads the single cell its set declares. The alternatives are
///   `BehaviourMetadata.shape(matching:)`'s question, asked once, here and in the draft.
/// - A usage of **0** is the wire's "no key in this cell". A one-parameter
///   binding then reads as its behaviour's name rather than as a bare hex zero.
enum BindingPhrase {
    /// The sentence for one binding.
    ///
    /// - Parameters:
    ///   - binding: the binding exactly as the layer reported it.
    ///   - behaviours: every behaviour the device described, by local id, at the
    ///     resolution the Behaviour Picker uses. A missing entry means the device
    ///     never answered for that id, and the sentence says `Behaviour #<id>`
    ///     rather than guessing at one.
    ///   - layerNames: layer display names by id, from `keymap.get_keymap`.
    /// `display` is the modifier convention every usage renders in
    /// (`ModifierDisplay`): the same choice the keycap beside this sentence reads,
    /// so "Hold = ⌘" and a keycap reading ⌘ are one decision, not two.
    static func phrase(
        for binding: BindingValue,
        behaviours: [UInt32: BehaviourMetadata],
        layerNames: [UInt32: String],
        display: ModifierDisplay = .appDefault
    ) -> String {
        guard binding.behaviorID >= 0,
              let metadata = behaviours[UInt32(binding.behaviorID)]
        else {
            // Honest, not empty and not a guess: the id is what the device sent
            // and all this client knows about the binding.
            return "Behaviour #\(binding.behaviorID)"
        }

        let shape = metadata.shape(matching: [binding.param1, binding.param2])
        let cells = shape.enumerated().compactMap { index, parameter in
            cell(
                parameter,
                name: name(of: parameter, index: index, behaviour: metadata, shape: shape),
                value: value(at: index, of: binding),
                layerNames: layerNames,
                display: display
            )
        }

        guard !cells.isEmpty else {
            // No bindable cell: the behaviour's name is the whole story
            // (`&none`, `&trans`, `&studio_unlock`).
            return metadata.displayName
        }

        if cells.count == 1, cells[0].kind == .usage {
            return cells[0].value ?? metadata.displayName
        }

        if cells.count == 2, cells.allSatisfy({ $0.kind == .usage || $0.kind == .layer }) {
            let hold = cells[0].value ?? Self.noValue
            let tap = cells[1].value ?? Self.noValue
            return "\(metadata.displayName): Hold = \(hold), Tap = \(tap)"
        }

        let segments = cells.map { cell in
            "\(cell.name) = \(cell.value ?? Self.noValue)"
        }
        if cells.count == 1 {
            return "\(metadata.displayName): \(segments[0])"
        }
        return "\(metadata.displayName): \(segments.joined(separator: ", "))"
    }

    /// What a cell that holds no value is called. Only a usage can be empty (the
    /// wire's zero), and saying so is better than a trailing "= ".
    private static let noValue = "no key"

    // MARK: - Cells

    /// One parameter cell: what it is called, what it holds, and how it is read.
    private struct Cell {
        let kind: BindingParameterKind
        let name: String
        let value: String?
    }

    /// One parameter of `metadata`, or `nil` when the behaviour does not take it
    /// (the metadata's `unspecified`/empty domains) — a cell that takes nothing
    /// contributes no words.
    private static func cell(
        _ parameter: BehaviourParameter,
        name: String,
        value: UInt32,
        layerNames: [UInt32: String],
        display: ModifierDisplay
    ) -> Cell? {
        let kind = parameter.kind
        guard kind != .none else { return nil }
        return Cell(
            kind: kind,
            name: name,
            value: render(value, of: parameter, kind: kind, layerNames: layerNames, display: display)
        )
    }

    /// The value of parameter `index`, or zero for a cell the protocol cannot
    /// carry (a behaviour's parameters are `param1` and `param2`; anything the
    /// metadata describes beyond them has no value on the wire).
    private static func value(at index: Int, of binding: BindingValue) -> UInt32 {
        switch index {
        case 0: binding.param1
        case 1: binding.param2
        default: 0
        }
    }

    /// One parameter, rendered by the domain the device declared for it.
    ///
    /// `nil` means "there is nothing in this cell to name": a usage of zero, which
    /// is the wire's "no key here".
    private static func render(
        _ value: UInt32,
        of parameter: BehaviourParameter,
        kind: BindingParameterKind,
        layerNames: [UInt32: String],
        display: ModifierDisplay
    ) -> String? {
        switch kind {
        case .none:
            return nil
        case .usage:
            return value == 0 ? nil : HIDUsageName.sentence(value, display: display)
        case .layer:
            return layerNames[value] ?? "Layer \(value)"
        case .number:
            // The keyboard's own name for a fixed value, where it sent one; the number
            // itself where it did not, which is the truth and not a placeholder.
            return parameter.valueName(value) ?? "\(value)"
        }
    }

    /// What a parameter is called: the keyboard's own word for the cell when it gave
    /// one, this app's word for a command set it knows, and otherwise a word derived
    /// from the domain it declared — the same resolution `BehaviourMetadata` uses, so a
    /// behaviour listed under "Key" also reads "Key = …".
    private static func name(
        of parameter: BehaviourParameter,
        index: Int,
        behaviour: BehaviourMetadata,
        shape: [BehaviourParameter]
    ) -> String {
        let name = behaviour.parameterName(at: index, in: shape)
        return name.isEmpty ? "Value \(index + 1)" : name
    }
}
