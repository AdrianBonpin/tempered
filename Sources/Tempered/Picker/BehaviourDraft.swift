import Foundation

/// One behaviour, chosen, with a value for each of its parameters — the thing the
/// picker shows and the thing an assign writes.
///
/// The parameters are **pre-filled**, and where they are pre-filled from is a
/// rule rather than a guess:
///
/// - Choosing a behaviour the key already carries keeps that binding's own
///   parameters, so opening the picker on `&mt LGUI A` shows `LGUI` and `A`
///   rather than resetting them to defaults the user never chose.
/// - Choosing any other behaviour fills each cell from the metadata: a range's
///   lower bound, an enumeration's lowest value, the keyboard's first layer, the
///   lowest usage its domain admits (see
///   `BehaviourParameterEditor.defaultParameter(layerIDs:usageEncoding:)`).
/// - A keyboard Tempered recognises supplies its own **profile defaults** on top of
///   that (`defaults:`, from `DeviceProfile.pickerDefaults`): the same fill, except
///   where the profile names a value this keyboard is known to want and the
///   metadata's bounds admit it. That is how a Temper's `&mo` is pre-filled with its
///   base layer rather than with whichever layer the keyboard happened to list
///   first.
///
/// Every value **the user sets** is passed through `clamped(_:)`, so a draft cannot
/// send a number the keyboard refused: the firmware does not range-check binding
/// parameters and silently accepts nonsense, so this type is one of the places that
/// keeps it off the wire.
///
/// A parameter the key already carries is kept **exactly as the device spelled
/// it** — a page-prefixed usage stays page-prefixed, and a value outside every
/// alternative set stays that value — because the draft's whole job on that path is
/// to be the binding it started from. Clamping it against the metadata's bounds
/// would invent a different number, which is how re-choosing a key's own behaviour
/// once became a refused write on real firmware; and rewriting a held value would
/// hide the one thing worth showing about a value no set admits.
///
/// ## Which shape is on screen
///
/// A behaviour may report **alternative** parameter sets (`&bt` reports four commands
/// with no profile, and two commands with one). The shape a draft draws is the set its
/// own current values admit — `BehaviourMetadata.shape(matching:)`, the firmware's
/// question — so the editor follows what the binding is: picking Select Profile reveals
/// the profile cell, and picking Clear takes it away. That is why `editors` and
/// `visibleParameters` are derived from `parameters` rather than stored beside them.
struct BehaviourDraft: Equatable, Sendable {
    /// The behaviour being drafted.
    let metadata: BehaviourMetadata

    /// How this device spells a HID usage (see `HIDUsageEncoding`). Carried so a
    /// behaviour's pre-filled parameter is written in the same spelling the rest
    /// of the keymap arrived in.
    let usageEncoding: HIDUsageEncoding

    /// The recognised device profile's pre-fill, when this keyboard has one. `nil`
    /// for a keyboard Tempered does not know, which leaves every cell on the
    /// metadata's own default.
    let defaults: PickerDefaults?

    /// One value per binding cell, in binding order. A binding carries two cells, so a
    /// shape that takes fewer leaves the rest at zero (which is what makes an
    /// unchosen cell's write valid).
    private(set) var parameters: [UInt32]

    /// How many cells a binding carries.
    static let cellCount = 2

    /// One editor per parameter of the shape the current values take, derived from the
    /// metadata — and from **every** alternative's account of the same cell, so a value
    /// that belongs to another alternative is still offerable from this one.
    var editors: [BehaviourParameterEditor] {
        metadata.editors(matching: parameters)
    }

    /// The parameters of the shape currently on screen, in order.
    var shape: [BehaviourParameter] {
        metadata.shape(matching: parameters)
    }

    /// A draft for `metadata`, pre-filled from `prefill` when that binding is
    /// already this behaviour, and from the metadata otherwise — with the profile's
    /// defaults (`defaults:`) where the keyboard has a profile and its bounds admit
    /// them.
    init(
        metadata: BehaviourMetadata,
        layerIDs: [UInt32],
        prefill: BindingValue? = nil,
        usageEncoding: HIDUsageEncoding = .bare,
        defaults: PickerDefaults? = nil
    ) {
        self.metadata = metadata
        self.usageEncoding = usageEncoding
        self.defaults = defaults

        let existing = [prefill?.param1, prefill?.param2]
        let isSameBehaviour = prefill.map { $0.behaviorID == Int32(metadata.id) } ?? false
        let held = isSameBehaviour ? existing.map { $0 ?? 0 } : nil
        let shape = held.map { metadata.shape(matching: $0) } ?? metadata.defaultShape
        let editors = metadata.editors(in: shape)

        self.parameters = (0..<Self.cellCount).map { index in
            guard editors.indices.contains(index) else { return held?[index] ?? 0 }
            if let held { return held[index] }
            return editors[index].preferredParameter(
                from: defaults,
                layerIDs: layerIDs,
                usageEncoding: usageEncoding
            )
        }

        // A fresh binding is written, so it is made self-consistent: a cell the shape its
        // own pre-fill resolves to does not take is zeroed. A **held** binding is not
        // touched — it is the device's, and rewriting it would hide a value no set admits.
        if held == nil {
            zeroCellsTheShapeDoesNotTake()
        }
    }

    /// The binding this draft writes: the behaviour's id and its parameters, with
    /// any cell the behaviour does not take written as zero.
    var binding: BindingValue {
        BindingValue(
            behaviorID: Int32(metadata.id),
            param1: parameters.indices.contains(0) ? parameters[0] : 0,
            param2: parameters.indices.contains(1) ? parameters[1] : 0
        )
    }

    /// Sets one parameter, clamped into what its editor accepts, and re-resolves the
    /// shape — zeroing whatever the shape the new value admits does not take.
    ///
    /// The zeroing is what keeps a pick from producing a binding the keyboard refuses:
    /// choosing `Clear Selected Profile` on a binding that held `Select Profile 3` drops
    /// the profile with the shape that no longer has one, instead of writing a stray
    /// profile beside a command that takes none.
    mutating func setParameter(at index: Int, to value: UInt32) {
        guard parameters.indices.contains(index) else { return }
        let editors = self.editors
        parameters[index] = editors.indices.contains(index) ? editors[index].clamped(value) : value

        zeroCellsTheShapeDoesNotTake()
    }

    /// Zeroes every cell the shape the current values resolve to does not take, so the
    /// binding is one a set admits. A cell the shape leaves out is exactly a cell the
    /// keyboard requires to be zero.
    private mutating func zeroCellsTheShapeDoesNotTake() {
        let shape = self.shape
        for index in parameters.indices
        where index >= shape.count || shape[index].admittedDomains.isEmpty {
            parameters[index] = 0
        }
    }

    /// What the cell at `index` is drawn under: the keyboard's own name where it named the
    /// cell, this app's word for a command set it knows, and a word derived from the shape
    /// last — never one of the cell's values (`&bt`'s row reads `Command`, not "Next
    /// Profile").
    func parameterName(at index: Int) -> String {
        let name = metadata.parameterName(at: index, matching: parameters)
        return name.isEmpty ? "Value \(index + 1)" : name
    }

    /// The parameters that actually need a control on screen.
    var visibleParameters: [VisibleParameter] {
        let editors = self.editors
        return editors.indices.compactMap { index in
            let editor = editors[index]
            guard editor.isVisible else { return nil }
            return VisibleParameter(index: index, editor: editor, value: parameters[index])
        }
    }
}

/// One parameter that has a control: which cell it is, how it is edited, and the
/// value it currently holds. A type rather than a tuple so a `ForEach` can
/// identify it by index.
struct VisibleParameter: Identifiable, Equatable, Sendable {
    let index: Int
    let editor: BehaviourParameterEditor
    let value: UInt32

    var id: Int { index }
}
