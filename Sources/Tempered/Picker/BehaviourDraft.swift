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
///   `BehaviourParameterEditor.defaultParameter(layerIDs:)`).
///
/// Every value is passed through `clamped(_:)` on the way in, so a draft cannot
/// hold a number the keyboard refused: the firmware does not range-check binding
/// parameters and silently accepts nonsense, so this type is one of the places
/// that keeps it off the wire.
struct BehaviourDraft: Equatable, Sendable {
    /// The behaviour being drafted.
    let metadata: BehaviourMetadata

    /// One editor per parameter, derived from the metadata.
    let editors: [BehaviourParameterEditor]

    /// One value per editor, in binding order.
    private(set) var parameters: [UInt32]

    /// A draft for `metadata`, pre-filled from `prefill` when that binding is
    /// already this behaviour, and from the metadata otherwise.
    init(metadata: BehaviourMetadata, layerIDs: [UInt32], prefill: BindingValue? = nil) {
        let editors = metadata.parameters.map(BehaviourParameterEditor.init)
        self.metadata = metadata
        self.editors = editors

        let existing = [prefill?.param1, prefill?.param2]
        let isSameBehaviour = prefill.map { $0.behaviorID == Int32(metadata.id) } ?? false
        self.parameters = editors.enumerated().map { index, editor in
            guard isSameBehaviour, let value = existing[index] else {
                return editor.defaultParameter(layerIDs: layerIDs)
            }
            return editor.clamped(value)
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

    /// Sets one parameter, clamped into what its editor accepts.
    mutating func setParameter(at index: Int, to value: UInt32) {
        guard parameters.indices.contains(index) else { return }
        parameters[index] = editors[index].clamped(value)
    }

    /// The parameters that actually need a control on screen.
    var visibleParameters: [VisibleParameter] {
        editors.indices.compactMap { index in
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
