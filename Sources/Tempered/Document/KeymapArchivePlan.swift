import Foundation

/// What applying a document consists of, decided before anything is written.
///
/// The plan is the answer to "which writes, in what order, and what is already true",
/// and it exists as a value for three reasons:
///
/// - **The order is a decision, not an accident of iteration.** Behaviours first (so a
///   binding can name one), then bindings, then combos. A keymap binding and a combo
///   both fire a behaviour, and the ids those behaviours get are the target keyboard's
///   — so the writes that name them have to come after the writes that create them.
/// - **Nothing is written that is already true.** Importing a document onto the
///   keyboard it came from must cost zero writes and say so, which is both the
///   idempotence a person expects and the reason a `git`-tracked document is not
///   churn: two exports are byte-identical, and re-applying one changes nothing.
/// - **A test can read the order without a device.** The planner is a function of two
///   values (`KeymapArchive`, `KeymapArchiveDevice`) and nothing else.
///
/// ## The one thing that is *not* decided here
///
/// A runtime behaviour's id on the target keyboard is not knowable until it is
/// claimed: `add_custom_behavior` takes the first free spare of the kind, and the pool
/// is sparse. So a binding that fires a runtime behaviour carries a **reference** to
/// the document's behaviour rather than an id, and the applier resolves it from the
/// reply (`appliedIDs`). When the target hands out the same ids — the same keyboard, a
/// fresh session — the resolution is the identity, and the bytes written are the
/// document's own.
struct KeymapArchivePlan: Equatable, Sendable {
    /// Where a binding's behaviour id comes from.
    enum BehaviourSource: Equatable, Sendable {
        /// A behaviour the keyboard already knows: a built-in, or a runtime behaviour it
        /// already holds. Written as-is.
        case device(Int32)

        /// A runtime behaviour the document creates. Resolved to the id the keyboard
        /// claimed when the behaviour is created — which on the document's own keyboard
        /// is the id the document names.
        case documentCustomBehaviour(UInt32)

        /// The document's id for this binding's behaviour.
        var documentID: UInt32? {
            switch self {
            case .device(let id): id >= 0 ? UInt32(id) : nil
            case .documentCustomBehaviour(let id): id
            }
        }
    }

    /// One write.
    enum Step: Equatable, Sendable {
        /// Claim a spare of the kind, then name it and write its config in as many
        /// requests as the client's frame budget needs.
        case createCustomBehaviour(
            behaviour: KeymapArchive.CustomBehaviour,
            config: [KeymapArchive.ConfigField]
        )

        /// Write the config (and the name, when it changed) of a runtime behaviour the
        /// keyboard already holds.
        case writeCustomBehaviour(
            behaviour: KeymapArchive.CustomBehaviour,
            config: [KeymapArchive.ConfigField]
        )

        /// Write one binding — `keymap.set_layer_binding`, the same call Quick-assign
        /// makes.
        case writeBinding(
            layerID: UInt32,
            layerName: String,
            position: Int,
            binding: KeymapArchive.Binding,
            source: BehaviourSource
        )

        /// Write one combo — `combos.set_combo`, the same call the Combos route makes,
        /// which creates the combo at that index when the slot is empty.
        case writeCombo(KeymapArchive.Combo)

        /// The item this write is about, in the user's words — what the outcome reports.
        var item: KeymapArchiveItem {
            switch self {
            case .createCustomBehaviour(let behaviour, _),
                 .writeCustomBehaviour(let behaviour, _):
                .customBehaviour(
                    id: behaviour.id,
                    kind: behaviour.kind,
                    name: behaviour.displayName
                )
            case .writeBinding(let layerID, let layerName, let position, _, _):
                .binding(layerID: layerID, layerName: layerName, position: position)
            case .writeCombo(let combo):
                .combo(index: combo.index)
            }
        }
    }

    /// Something the keyboard holds that the document does not describe. Reported, never
    /// removed: Import writes a document, it does not wipe a keyboard.
    struct LeftAlone: Equatable, Sendable {
        let label: String
        let detail: String
    }

    /// The writes, in order.
    let steps: [Step]

    /// The document's items the keyboard already matches, in document order. Importing
    /// a document onto its own keyboard is *all* of these and no steps at all.
    let unchanged: [KeymapArchiveItem]

    /// What the keyboard holds beyond the document.
    let leftAlone: [LeftAlone]

    /// Things a person should know about this particular pairing — a different device
    /// name, a config field the document carries but the keyboard's form does not let a
    /// client write.
    let notes: [String]

    /// Whether applying this plan would change anything.
    var isEmpty: Bool { steps.isEmpty }
}

/// Builds a `KeymapArchivePlan` from a document and what the connected keyboard
/// reported.
///
/// Total and free of I/O: it assumes the document has passed
/// `KeymapArchiveValidator` (a refused document is never planned) and produces an
/// empty plan for one that has not — an unknown layer is skipped rather than written
/// to, because a write aimed at a layer the keyboard does not have is a write the
/// keyboard refuses, and a plan is not the place to discover that.
enum KeymapArchivePlanner {
    /// The writes that make `device` hold `archive`.
    static func plan(_ archive: KeymapArchive, against device: KeymapArchiveDevice) -> KeymapArchivePlan {
        var steps: [KeymapArchivePlan.Step] = []
        var unchanged: [KeymapArchiveItem] = []
        var notes: [String] = []

        if !archive.device.name.isEmpty, archive.device.name != device.deviceName {
            notes.append(
                """
                The document was exported from "\(archive.device.name)"; this keyboard is \
                "\(device.deviceName)". A document is applied to whatever keyboard is \
                connected, so check that this is the one you meant.
                """
            )
        }

        // 1. Runtime behaviours. First, because a binding or a combo may name one.
        let documentBehaviourIDs = Set(archive.customBehaviours.map(\.id))
        for behaviour in archive.customBehaviours {
            let item = KeymapArchiveItem.customBehaviour(
                id: behaviour.id,
                kind: behaviour.kind,
                name: behaviour.displayName
            )
            let config = writableConfig(of: behaviour, device: device, notes: &notes)

            if let live = device.claimedBehaviour(id: behaviour.id), live == behaviour {
                unchanged.append(item)
            } else if device.claimedBehaviour(id: behaviour.id) != nil {
                steps.append(.writeCustomBehaviour(behaviour: behaviour, config: config))
            } else {
                steps.append(.createCustomBehaviour(behaviour: behaviour, config: config))
            }
        }

        // 2. Bindings. One write per binding that differs — the editor's own
        //    `set_layer_binding`.
        for layer in archive.layers {
            guard let live = device.layer(id: layer.id) else { continue }
            for (position, binding) in layer.bindings.enumerated() {
                let item = KeymapArchiveItem.binding(
                    layerID: layer.id,
                    layerName: layer.name,
                    position: position
                )
                if live.bindings.indices.contains(position), live.bindings[position] == binding {
                    unchanged.append(item)
                    continue
                }
                steps.append(
                    .writeBinding(
                        layerID: layer.id,
                        layerName: layer.name,
                        position: position,
                        binding: binding,
                        source: source(of: binding, documentBehaviourIDs: documentBehaviourIDs)
                    )
                )
            }
        }

        // 3. Combos, by slot index.
        for combo in archive.combos {
            let item = KeymapArchiveItem.combo(index: combo.index)
            if device.combo(at: combo.index) == combo {
                unchanged.append(item)
            } else {
                steps.append(.writeCombo(combo))
            }
        }

        return KeymapArchivePlan(
            steps: steps,
            unchanged: unchanged,
            leftAlone: leftAlone(archive, device),
            notes: notes
        )
    }

    // MARK: - Parts

    /// Where a binding's behaviour comes from: the document's own runtime behaviours
    /// are resolved at apply time, everything else is the device's id as written.
    private static func source(
        of binding: KeymapArchive.Binding,
        documentBehaviourIDs: Set<UInt32>
    ) -> KeymapArchivePlan.BehaviourSource {
        guard binding.behaviorID >= 0,
              documentBehaviourIDs.contains(UInt32(binding.behaviorID))
        else {
            return .device(binding.behaviorID)
        }
        return .documentCustomBehaviour(UInt32(binding.behaviorID))
    }

    /// The config fields a write may carry: the document's, minus the two shapes this
    /// client never writes.
    ///
    /// A HID usage and a behaviour reference are reported without a schema that bounds
    /// them (`ConfigSchema` has no variant for either), and the Behaviour Picker shows
    /// them read-only for that reason: a client that wrote one back would be guessing at
    /// a bound the firmware then refuses. Import keeps the same rule rather than
    /// inventing a second one, and says so once per behaviour that has one.
    private static func writableConfig(
        of behaviour: KeymapArchive.CustomBehaviour,
        device: KeymapArchiveDevice,
        notes: inout [String]
    ) -> [KeymapArchive.ConfigField] {
        let unwritable = behaviour.config.filter { !$0.value.isWritable }
        if !unwritable.isEmpty {
            let label = KeymapArchiveItem.customBehaviour(
                id: behaviour.id,
                kind: behaviour.kind,
                name: behaviour.displayName
            ).label
            notes.append(
                """
                \(label) carries \(unwritable.map { "\"\($0.key)\"" }.joined(separator: ", ")), \
                which Tempered never writes (the keyboard reports no bounds for it), so it keeps \
                whatever value this keyboard already has.
                """
            )
        }
        var config = behaviour.config.filter { $0.value.isWritable }

        // A field the keyboard's own form reports as read-only for this kind — an
        // unrenderable value, an enum with no options — is left out for the same reason
        // the form leaves it out: writing it would claim to have set something no
        // editor could have shown.
        if let form = device.behaviourForms[behaviour.kind] {
            let readOnly = config.filter { field in
                guard let probed = form[field.key] else { return false }
                return !probed.isEditable
            }
            if !readOnly.isEmpty {
                notes.append(
                    """
                    \(readOnly.map { "\"\($0.key)\"" }.joined(separator: ", ")) on this \
                    keyboard's \(behaviour.kind) form is read-only, so the document's value \
                    for it was not written.
                    """
                )
                config.removeAll { field in readOnly.contains { $0.key == field.key } }
            }
        }
        return config
    }

    /// What the keyboard holds that the document does not describe.
    ///
    /// Reported because Import never removes anything: a document is a description of a
    /// keyboard, applied over whatever that keyboard already is, and a person told
    /// "3 combo slots this document does not describe were left alone" has the truth,
    /// while one told nothing would think the keyboard now matches the file exactly.
    private static func leftAlone(
        _ archive: KeymapArchive,
        _ device: KeymapArchiveDevice
    ) -> [KeymapArchivePlan.LeftAlone] {
        var extras: [KeymapArchivePlan.LeftAlone] = []

        let documentedLayers = Set(archive.layers.map(\.id))
        for layer in device.layers where !documentedLayers.contains(layer.id) {
            extras.append(
                .init(
                    label: KeymapArchiveItem.layer(id: layer.id, name: layer.name).label,
                    detail: "This layer is not in the document. Import leaves it as it is."
                )
            )
        }

        let documentedComboSlots = Set(archive.combos.map(\.index))
        for slot in device.combos.slots where !documentedComboSlots.contains(slot.index) {
            extras.append(
                .init(
                    label: KeymapArchiveItem.combo(index: slot.index).label,
                    detail: "This slot holds a combo the document does not describe. Import leaves it as it is."
                )
            )
        }

        let documentedBehaviours = Set(archive.customBehaviours.map(\.id))
        for behaviour in device.claimedBehaviours where !documentedBehaviours.contains(behaviour.id) {
            extras.append(
                .init(
                    label: KeymapArchiveItem.customBehaviour(
                        id: behaviour.id,
                        kind: behaviour.kind,
                        name: behaviour.displayName
                    ).label,
                    detail: "This runtime behaviour is not in the document. Import leaves it as it is."
                )
            )
        }

        return extras
    }
}

extension KeymapArchive.ConfigValue {
    /// Whether the editor writes a value of this shape at all.
    ///
    /// `false` for the two variants the Behaviour Picker shows read-only: a HID usage
    /// and a behaviour reference are reported without a schema that bounds them, so
    /// writing one would be a guess the firmware refuses. The rule is the picker's
    /// (`BehaviourReadOnlyReason`), restated here as the one question a plan asks.
    var isWritable: Bool {
        switch self {
        case .integer, .toggle, .choice, .keyPositions: true
        case .behaviourReference, .hidUsage: false
        }
    }
}
