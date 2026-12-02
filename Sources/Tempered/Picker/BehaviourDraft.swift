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
/// Every value is passed through `clamped(_:)` on the way in, so a draft cannot
/// hold a number the keyboard refused: the firmware does not range-check binding
/// parameters and silently accepts nonsense, so this type is one of the places
/// that keeps it off the wire.
///
/// A parameter the key already carries is kept **exactly as the device spelled
/// it** — a page-prefixed usage stays page-prefixed — because the draft's whole
/// job on that path is to be the binding it started from. Clamping it against the
/// metadata's bare-id bounds would invent a different number, which is how
/// re-choosing a key's own behaviour once became a refused write on real
/// firmware.
struct BehaviourDraft: Equatable, Sendable {
    /// The behaviour being drafted.
    let metadata: BehaviourMetadata

    /// One editor per parameter, derived from the metadata.
    let editors: [BehaviourParameterEditor]

    /// How this device spells a HID usage (see `HIDUsageEncoding`). Carried so a
    /// behaviour's pre-filled parameter is written in the same spelling the rest
    /// of the keymap arrived in.
    let usageEncoding: HIDUsageEncoding

    /// The recognised device profile's pre-fill, when this keyboard has one. `nil`
    /// for a keyboard Tempered does not know, which leaves every cell on the
    /// metadata's own default.
    let defaults: PickerDefaults?

    /// One value per editor, in binding order.
    private(set) var parameters: [UInt32]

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
        let editors = metadata.parameters.map(BehaviourParameterEditor.init)
        self.metadata = metadata
        self.editors = editors
        self.usageEncoding = usageEncoding
        self.defaults = defaults

        let existing = [prefill?.param1, prefill?.param2]
        let isSameBehaviour = prefill.map { $0.behaviorID == Int32(metadata.id) } ?? false
        self.parameters = editors.enumerated().map { index, editor in
            guard isSameBehaviour, let value = existing[index] else {
                return editor.preferredParameter(
                    from: defaults,
                    layerIDs: layerIDs,
                    usageEncoding: usageEncoding
                )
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
