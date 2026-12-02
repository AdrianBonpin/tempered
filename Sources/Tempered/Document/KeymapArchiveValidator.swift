import Foundation

/// One thing a document talks about, named the way the user reads it.
///
/// A tag rather than a bare string: a refusal is shown *against* the item it is
/// about (the Behaviours route's `BehaviourFormIssue` shape, and the Combos route's
/// `ComboIssue`), and a message that has to be matched back to its item by its text
/// ends up against the wrong one. It is also what lets Import say exactly which
/// items landed and which did not.
enum KeymapArchiveItem: Equatable, Sendable {
    /// The document as a whole — a version, a file that will not parse.
    case document

    /// A layer, by the id the keyboard addresses it by and the name a person reads.
    case layer(id: UInt32, name: String)

    /// One binding: a layer and a key position.
    case binding(layerID: UInt32, layerName: String, position: Int)

    /// One combo, by its slot index.
    case combo(index: UInt32)

    /// One runtime behaviour, by the family it belongs to, the name it carries and
    /// the slot it occupies.
    case customBehaviour(id: UInt32, kind: String, name: String)

    /// The item in the user's words — "layer 2 (NAV), key 5", "combo slot 3".
    ///
    /// Positions and slots are the keyboard's own numbering (a key position, a pool
    /// index), because that is what a person comparing the screen to the document
    /// has in front of them.
    var label: String {
        switch self {
        case .document:
            return "the document"
        case .layer(let id, let name):
            return name.isEmpty ? "layer \(id)" : "layer \(id) (\(name))"
        case .binding(let layerID, let layerName, let position):
            let layer = KeymapArchiveItem.layer(id: layerID, name: layerName).label
            return "\(layer), key \(position)"
        case .combo(let index):
            return "combo slot \(index)"
        case .customBehaviour(_, let kind, let name):
            return name.isEmpty ? "a \(kind) behaviour" : "\(kind) \"\(name)\""
        }
    }
}

/// One reason a document will not be applied, against the item it is about.
///
/// Every message names the number or name that disagreed, because the person
/// holding the file can only act on "layer 3 is not on this keyboard" — not on "the
/// document is invalid".
struct KeymapArchiveIssue: Equatable, Sendable, Identifiable {
    let item: KeymapArchiveItem

    /// The refusal as a sentence, in the user's words.
    let message: String

    var id: String { "\(item.label): \(message)" }

    /// The item's label with the sentence, for a one-line list.
    var summary: String { "\(item.label) — \(message)" }
}

/// The whole-document check Import runs **before it writes anything**.
///
/// This is the ticket's core rule: "Import validates the whole document against the
/// connected keyboard, and applies nothing while any part of it is refused." A
/// refusal here costs no frame at all, and a refused document leaves the keyboard
/// exactly as it was — which is the one form of atomicity this protocol can actually
/// deliver, because it has no transaction (see `KeymapArchiveApplier`).
///
/// ## What is checked, and against what
///
/// Everything is checked against **this** keyboard's own answers, never against a
/// version or a table:
///
/// | Question | Answer it is checked against |
/// | --- | --- |
/// | Is this a document this build reads? | `KeymapArchive.schemaVersion` |
/// | Does the keyboard have this layer? How many keys has it? Is it called that? | `keymap.get_keymap` |
/// | Is every behaviour a binding fires one the keyboard knows? | `behaviors.list_all_behaviors` plus the document's own runtime behaviours |
/// | Are combos supported at all? Is the slot inside the pool? Is the chord legal? | the Capability Probe's verdict, `combos.get_combos`, and `ComboValidation` — the Combos route's own rules |
/// | Are runtime behaviours supported? Is the kind one this pool holds? Is there room? Do the values fit the schema? | the probe's verdict, `get_custom_behaviors`, `BehaviourSlotBudget`, and each kind's reported `ConfigSchema` |
///
/// ## What is deliberately **not** checked
///
/// A binding's *parameters* are not range-checked. The firmware does not range-check
/// them either (they are the picker's business — clamping a HID usage against the
/// wrong page's maximum is how the picker used to mangle `0x70014`), the client has no
/// metadata for a value's cell without a request per behaviour, and the keyboard's
/// own `INVALID_PARAMETERS` for a write that is refused anyway reaches the outcome
/// per item. Validating them here would either duplicate the picker's rules or refuse
/// documents the keyboard would happily accept.
enum KeymapArchiveValidator {
    /// Everything wrong with applying `archive` to `device`, in reading order —
    /// the document, its layers, their bindings, the combos, the behaviours.
    ///
    /// An empty list is the licence to write. Anything else is a refusal of the
    /// document **whole**: `KeymapArchiveTransfer.importing` returns it and makes no
    /// request, which is what "refused whole, with the reason named" means.
    static func issues(
        in archive: KeymapArchive,
        against device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        layerIssues(in: archive, against: device)
            + bindingIssues(in: archive, against: device)
            + comboIssues(in: archive, against: device)
            + customBehaviourIssues(in: archive, against: device)
    }

    // MARK: - Layers

    /// The layers a document names must be the layers this keymap has, with the same
    /// key positions and the same names.
    ///
    /// Three refusals, each for a different reason:
    ///
    /// - **Unknown id**: a layer id the keyboard does not have. Import never creates
    ///   layers (that is layer management, and a document is not a request to grow a
    ///   keyboard), so a document that outgrew this keyboard is refused by name.
    /// - **Different key count**: the document was written against a keymap with a
    ///   different number of key positions. Bindings are one-per-position, so applying
    ///   it would silently offset every key after the difference.
    /// - **Different name**: the same layer id is called something else here. Layer
    ///   names are validated rather than written (renaming is layer management's
    ///   business, not a file's), so applying the document would leave the keyboard and
    ///   the document disagreeing about the layer, and the next export would show the
    ///   difference as a change nobody made.
    private static func layerIssues(
        in archive: KeymapArchive,
        against device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []

        for layer in archive.layers {
            let item = KeymapArchiveItem.layer(id: layer.id, name: layer.name)
            guard seen.insert(layer.id).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: "The document lists this layer twice, so it does not describe one keymap."
                    )
                )
                continue
            }

            guard let live = device.layer(id: layer.id) else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        This keyboard has no layer \(layer.id) — its layers are \
                        \(names(device.layers)). Import does not create layers.
                        """
                    )
                )
                continue
            }

            if live.bindingCount != layer.bindings.count {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        This keyboard's layer \(layer.id) has \(live.bindingCount) key \
                        positions; the document has \(layer.bindings.count). The document was \
                        written against a different Physical Layout, so applying it would \
                        offset every key after the difference.
                        """
                    )
                )
            }

            if live.name != layer.name {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The document calls this layer "\(layer.name)"; this keyboard calls \
                        layer \(layer.id) "\(live.name)". Import does not rename layers, so \
                        applying it would leave the two disagreeing.
                        """
                    )
                )
            }
        }
        return issues
    }

    // MARK: - Bindings

    /// Every behaviour a binding fires must be one this keyboard knows — its own
    /// built-in table, or a runtime behaviour the document creates.
    ///
    /// A `local_id` is a device fact: the devicetree's table is the firmware's, and a
    /// pool spare's id is handed out at boot. So an id the keyboard never listed is a
    /// binding that would be written into RAM and then do nothing — the firmware would
    /// refuse it, but only after Import had already written everything before it.
    private static func bindingIssues(
        in archive: KeymapArchive,
        against device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        var known = Set(device.behaviourIDs)
        known.formUnion(archive.customBehaviours.map(\.id))

        var issues: [KeymapArchiveIssue] = []
        for layer in archive.layers {
            // A layer the keyboard does not have was already refused, and its
            // bindings cannot be checked against anything; a second complaint about
            // every one of its keys would bury the one that matters.
            guard device.layer(id: layer.id) != nil else { continue }

            for (position, binding) in layer.bindings.enumerated() {
                guard binding.behaviorID >= 0, known.contains(UInt32(binding.behaviorID)) else {
                    issues.append(
                        KeymapArchiveIssue(
                            item: KeymapArchiveItem.binding(
                                layerID: layer.id,
                                layerName: layer.name,
                                position: position
                            ),
                            message: """
                            The binding names behaviour \(binding.behaviorID), which this \
                            keyboard does not report. A behaviour id is the keyboard's own, so a \
                            document from another keyboard can name one that is not here.
                            """
                        )
                    )
                    continue
                }
            }
        }
        return issues
    }

    // MARK: - Combos

    /// The combo pool: supported at all, big enough, and legal by the Combos route's
    /// own rules.
    ///
    /// `ComboValidation` is reused rather than re-stated, so a document that names a
    /// chord wider than the keyboard takes or a layer the keymap does not have is
    /// refused with the sentence the Combos form already shows — there is one opinion
    /// about a combo in this client, not two.
    private static func comboIssues(
        in archive: KeymapArchive,
        against device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        guard !archive.combos.isEmpty else { return [] }

        guard device.supportsCombos else {
            return [
                KeymapArchiveIssue(
                    item: .combo(index: archive.combos[0].index),
                    message: """
                    The document holds \(archive.combos.count) combo(s), and this keyboard \
                    does not implement combos: the request to read them answered \
                    RPC_NOT_FOUND. Nothing was applied.
                    """
                )
            ]
        }

        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []
        let bounds = device.comboBounds

        for combo in archive.combos {
            let item = KeymapArchiveItem.combo(index: combo.index)

            guard seen.insert(combo.index).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: "The document lists this slot twice, so it does not describe one pool."
                    )
                )
                continue
            }

            guard combo.index < device.combos.capacity else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        This keyboard's combo pool has \(device.combos.capacity) slots \
                        (0…\(Int(device.combos.capacity) - 1)); the document uses slot \
                        \(combo.index).
                        """
                    )
                )
                continue
            }

            // The chord, the two millisecond fields and the layer mask: the same rules
            // the Combos form refuses a save by, in the same order.
            let comboIssues = ComboValidation.issues(in: combo.comboValue, bounds: bounds)
            if !comboIssues.isEmpty {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: comboIssues.map(\.message).joined(separator: " ")
                    )
                )
            }
        }
        return issues
    }

    // MARK: - Runtime behaviours

    /// The runtime-behaviour pool: supported at all, the kind is one this pool holds,
    /// there is room for the document's instances, the ids do not collide with a
    /// different kind, and the values fit the keyboard's own schema.
    ///
    /// The kind check is the interesting one. The protocol reports the pool's **total**
    /// and the kinds it has *claimed* — never the partition — so the kinds a keyboard
    /// holds are known only through `BehaviourSlotBudget`'s declared fork partition,
    /// trusted only when it adds up to the reported total. That is the same evidence
    /// the Behaviours route offers a "New hold-tap" on, so a document demanding a
    /// `macro` is refused here for exactly the reason the route would not offer to
    /// create one.
    private static func customBehaviourIssues(
        in archive: KeymapArchive,
        against device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        guard !archive.customBehaviours.isEmpty else { return [] }

        guard device.supportsCustomBehaviours else {
            return [
                KeymapArchiveIssue(
                    item: item(for: archive.customBehaviours[0]),
                    message: """
                    The document holds \(archive.customBehaviours.count) runtime \
                    behaviour(s), and this keyboard does not implement them: the request to \
                    read its pool answered RPC_NOT_FOUND. Nothing was applied.
                    """
                )
            ]
        }

        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []
        let budget = device.behaviourBudget
        var newSlotsByKind: [String: Int] = [:]

        for behaviour in archive.customBehaviours {
            let item = item(for: behaviour)

            guard seen.insert(behaviour.id).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: "The document lists this behaviour twice, so it does not describe one pool."
                    )
                )
                continue
            }

            // A slot this keyboard already holds: it must be the same family. The id
            // is the pool's identity, so a document that calls a hold-tap what this
            // keyboard uses for a sticky key is a document for another pool.
            if let live = device.claimedBehaviour(id: behaviour.id) {
                if live.kind != behaviour.kind {
                    issues.append(
                        KeymapArchiveIssue(
                            item: item,
                            message: """
                            This keyboard's slot \(behaviour.id) holds a \
                            \(live.kind), and the document calls it a \(behaviour.kind). \
                            Import does not replace one behaviour with another.
                            """
                        )
                    )
                    continue
                }
            } else {
                newSlotsByKind[behaviour.kind, default: 0] += 1
            }

            if budget.entry(for: behaviour.kind) == nil {
                let kinds = budget.entries.map(\.kind).joined(separator: ", ")
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        This keyboard's runtime pool holds no \(behaviour.kind) slots — it \
                        holds \(kinds.isEmpty ? "none" : kinds) \
                        (\(device.behaviourPoolTotal) in total). The document was written \
                        against a keyboard with a different pool.
                        """
                    )
                )
                continue
            }

            issues.append(contentsOf: configIssues(for: behaviour, of: item, device: device))
        }

        issues.append(contentsOf: capacityIssues(
            newSlotsByKind: newSlotsByKind,
            archive: archive,
            budget: budget,
            device: device
        ))
        return issues
    }

    /// Whether the pool has room for the instances the document would **create**.
    ///
    /// Only creations are counted: a document behaviour this keyboard already holds
    /// needs no slot, and Import never removes a behaviour, so a slot this document
    /// does not mention is not one it can reuse. Per kind when the keyboard's partition
    /// is reconciled, and against the reported total otherwise — the same fallback
    /// `BehaviourSlotBudget.canCreate` makes.
    private static func capacityIssues(
        newSlotsByKind: [String: Int],
        archive: KeymapArchive,
        budget: BehaviourSlotBudget,
        device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        var issues: [KeymapArchiveIssue] = []
        for kind in newSlotsByKind.keys.sorted() {
            let needed = newSlotsByKind[kind] ?? 0
            let free = budget.free(of: kind) ?? budget.totalFree
            guard needed > free else { continue }

            let held = archive.customBehaviours.filter { $0.kind == kind }
            issues.append(
                KeymapArchiveIssue(
                    item: item(for: held[0]),
                    message: """
                    The document creates \(needed) \(kind) behaviour(s); this keyboard has \
                    \(free) \(kind) slot(s) free of \
                    \(budget.entry(for: kind)?.capacity ?? device.behaviourPoolTotal). \
                    Nothing was applied.
                    """
                )
            )
        }
        return issues
    }

    /// One behaviour's config against the keyboard's own schema for its kind.
    ///
    /// A value is judged by `BehaviourFormField.issue()` — the form's own rule, whose
    /// message already names the keyboard's label and bound — so Import cannot drift
    /// from the Behaviour Picker. Duplicate keys are refused because the firmware
    /// matches by key, so two entries for one key are one write and one silent drop.
    ///
    /// When the keyboard has no claimed instance of the kind it reports no schema
    /// (`get_behavior_details` on an unclaimed spare carries none), so the values are
    /// checked for shape only — a tagged value of a shape no field can hold is refused
    /// here, and a value the keyboard's bounds refuse reaches the outcome per item
    /// instead. That is stated in `KeymapArchiveOutcome`, not hidden.
    private static func configIssues(
        for behaviour: KeymapArchive.CustomBehaviour,
        of item: KeymapArchiveItem,
        device: KeymapArchiveDevice
    ) -> [KeymapArchiveIssue] {
        var issues: [KeymapArchiveIssue] = []
        var seen: Set<String> = []
        let form = device.behaviourForms[behaviour.kind]

        for field in behaviour.config {
            if field.key.isEmpty {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: "A config field has no key, so the keyboard could not match it to anything."
                    )
                )
                continue
            }
            guard seen.insert(field.key).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The config names "\(field.key)" twice. The keyboard matches fields by \
                        key, so one of the two would be silently dropped.
                        """
                    )
                )
                continue
            }

            guard let form else {
                issues.append(contentsOf: shapeIssues(for: field, of: item))
                continue
            }
            guard var probed = form[field.key] else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The document sets "\(field.key)", which this keyboard's \
                        \(behaviour.kind) does not have. Its fields are \
                        \(form.fields.map(\.key).joined(separator: ", ")).
                        """
                    )
                )
                continue
            }

            probed.value = field.value.fieldValue
            if let issue = probed.issue() {
                issues.append(KeymapArchiveIssue(item: item, message: issue.message))
            }
        }
        return issues
    }

    /// What can be said about a value with no schema to check it against: the value's
    /// shape, and the one capacity the wire itself imposes on a key-position array.
    private static func shapeIssues(
        for field: KeymapArchive.ConfigField,
        of item: KeymapArchiveItem
    ) -> [KeymapArchiveIssue] {
        switch field.value {
        case .keyPositions(let positions):
            guard positions.count > BehaviourForm.positionArrayCapacity else { return [] }
            return [
                KeymapArchiveIssue(
                    item: item,
                    message: """
                    "\(field.key)" holds \(positions.count) key positions; the wire's array \
                    carries at most \(BehaviourForm.positionArrayCapacity).
                    """
                )
            ]
        case .integer, .toggle, .choice, .behaviourReference, .hidUsage:
            return []
        }
    }

    // MARK: - Copy

    /// The item a document behaviour is named by.
    private static func item(for behaviour: KeymapArchive.CustomBehaviour) -> KeymapArchiveItem {
        .customBehaviour(id: behaviour.id, kind: behaviour.kind, name: behaviour.displayName)
    }

    /// The keyboard's layers as one clause: `0 (KEY), 1 (CTL)`.
    private static func names(_ layers: [KeymapArchiveDevice.Layer]) -> String {
        guard !layers.isEmpty else { return "none" }
        return layers.map { KeymapArchiveItem.layer(id: $0.id, name: $0.name).label }
            .joined(separator: ", ")
    }
}
