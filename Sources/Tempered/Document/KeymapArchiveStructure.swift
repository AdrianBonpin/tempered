import Foundation

/// The **offline** half of a document's validation: everything wrong with a document that
/// can be decided without a keyboard.
///
/// ## Two questions, two validators
///
/// `KeymapArchiveValidator` asks *does this fit this keyboard* — layer ids the keymap
/// reports, the key count the layout has, the behaviour table the firmware holds, the
/// combo pool's capacity, the schema of each reported config form. Every answer it needs
/// comes from a connected device.
///
/// This type asks *is this one keymap at all*, and two code paths need that answer:
///
/// - **Apply** (`ProfileApplyModel`) runs it first, because a document that is not
///   self-consistent is not worth a single read, and a refusal here costs no frame at all.
/// - **Import** runs it alone, because the file it reads is checked against itself and nothing
///   else ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)): the keyboard's own
///   answers are not asked for on that path, whatever else is connected.
///
/// Both call this one function, so the two paths cannot disagree about what a document must
/// be before it is either stored or written to a keyboard.
///
/// | Question | Answered against |
/// | --- | --- |
/// | Is this a document this build reads? | `KeymapArchive.schemaVersion` |
/// | Does it have layers at all, and are they distinct? | the document's own list of layer ids |
/// | Do its layers agree on how many key positions a keymap has, and bind something? | every layer's binding count |
/// | Do its behaviour references point at something a document could contain? | the wire's own rules (a behaviour id is never negative; config keys are unique) |
/// | Are its combos in slots of their own, on keys and layers it actually has, with a chord and a window this client will write? | the document's key count and layer ids, and `ComboBounds` |
/// | Do its runtime behaviours occupy distinct slots, with a kind and one entry per config key? | the document's own pool |
///
/// ## The version, first and alone
///
/// A document at a version this build does not read is refused whole, naming the version it
/// found, before anything else is looked at: a newer document may hold fields this build
/// would silently drop on the way back out, and a half-read document is worse than a refused
/// one. Import usually reaches the same verdict earlier, in the decoder
/// (`ProfileFileReadError.unsupportedDocumentSchemaVersion` says it in the file's own words);
/// this restates the rule where a document that did not come from bytes — a stored payload —
/// is checked.
///
/// ## What it deliberately does not decide, and why that is honest
///
/// Everything a keyboard has to answer: whether the keyboard has these layers, whether its
/// pool holds these behaviour kinds, whether a chord fits its `max_keys_per_combo`, whether
/// a config value fits the schema it reports. **None of that is guessed at here.** A file
/// that passes this mode is *structurally* sound and nothing more, and the copy that offers
/// Import says so in as many words (`ProfileSectionCopy.importNote`) — an offline path that
/// implied more safety than it has would be worse than no offline path.
///
/// One consequence is worth stating because it looks like an omission: a binding naming a
/// behaviour id cannot be checked here. A devicetree behaviour's id is the keyboard's own,
/// and a document that names one is legal against any keyboard that holds it — so the only
/// offline question about a behaviour reference is whether a document could contain it at
/// all, which is what the negative-id rule answers (`set_layer_binding` takes a `uint32`).
///
/// The combo rails are the one place this file checks something the firmware would store
/// anyway: `ComboBounds` is the *client's* rule, so a document carrying a 90-second chord
/// window is refused here for the same reason the Combos form refuses to save one — nothing
/// invalid reaches the wire, and nothing invalid is stored either.
///
/// ## Refusal is whole
///
/// As with the device validator, a non-empty list is a refusal of the document **whole**:
/// `ProfileFile` refuses it and creates nothing, `ProfileApplyModel` refuses it before a
/// write, and `KeymapArchiveTransfer` is never reached. `[]` is the licence to *store* the
/// document as a Profile — never a claim that it will apply.
enum KeymapArchiveStructure {
    /// Everything structurally wrong with `archive`, in reading order — the version, the
    /// layers, their bindings, the combos, the runtime behaviours. `[]` when it is one
    /// self-consistent keymap of a version this build reads.
    ///
    /// The version comes first and alone: see the type's own note.
    static func issues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard archive.schemaVersion == KeymapArchive.schemaVersion else {
            return [
                KeymapArchiveIssue(
                    item: .document,
                    message: """
                    The document is version \(archive.schemaVersion); Tempered reads version \
                    \(KeymapArchive.schemaVersion). Nothing was applied, and nothing was imported — \
                    update Tempered, or use a document this build wrote.
                    """
                )
            ]
        }

        return layerIssues(in: archive) + bindingIssues(in: archive) + comboIssues(in: archive)
            + customBehaviourIssues(in: archive)
    }

    // MARK: - Layers

    /// The document must have layers, they must be distinct, they must agree on one key
    /// count, and each must bind something.
    ///
    /// The first layer's count is the keymap's key count, which is what a combo's positions
    /// are then checked against (`comboIssues`). When the layers disagree there is no key
    /// count to use, so the combination is refused and the count is the widest — a chord on
    /// a position one layer has and another does not is a chord that fires on nothing.
    private static func layerIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard !archive.layers.isEmpty else {
            return [
                KeymapArchiveIssue(
                    item: .document,
                    message: """
                    The document has no layers, so there is nothing for a key to be bound on. A \
                    keymap document holds at least one layer.
                    """
                )
            ]
        }

        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []
        let expected = archive.layers[0].bindings.count

        for layer in archive.layers {
            let item = KeymapArchiveItem.layer(id: layer.id, name: layer.name)

            guard seen.insert(layer.id).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The document lists this layer twice, so it does not describe one keymap. A \
                        layer is addressed by its id, so the second one would silently replace the \
                        first.
                        """
                    )
                )
                continue
            }

            guard !layer.bindings.isEmpty else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        This layer has no key positions, so nothing on the keymap is bound on it. A \
                        layer holds one binding per key position.
                        """
                    )
                )
                continue
            }

            if layer.bindings.count != expected {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        This layer has \(layer.bindings.count) key positions; the document's first \
                        layer, \(KeymapArchiveItem.layer(id: archive.layers[0].id, name: archive.layers[0].name).label), \
                        has \(expected). Layers of one keymap hold one binding per key position, so \
                        layers that disagree were written against different Physical Layouts.
                        """
                    )
                )
            }
        }
        return issues
    }

    // MARK: - Bindings

    /// A binding's behaviour reference must be one a document could carry: `set_layer_binding`
    /// takes a `uint32`, so a negative id is a reference nothing can resolve.
    ///
    /// Nothing else about a binding is checked offline: its parameters are the Behaviour
    /// Picker's business, and whether the keyboard holds the behaviour is the device
    /// validator's question at apply time.
    private static func bindingIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        var issues: [KeymapArchiveIssue] = []
        for layer in archive.layers {
            for (position, binding) in layer.bindings.enumerated() where binding.behaviorID < 0 {
                issues.append(
                    KeymapArchiveIssue(
                        item: .binding(layerID: layer.id, layerName: layer.name, position: position),
                        message: """
                        The document names behaviour \(ComboBounds.spell(binding.behaviorID)), and a \
                        behaviour id is never negative — the keyboard's own id is written as a \
                        uint32. No keyboard can resolve this reference.
                        """
                    )
                )
            }
        }
        return issues
    }

    // MARK: - Combos

    /// A document's combos must occupy distinct slots, on key positions and layers the
    /// document itself has, with a chord the wire can carry and a window this client will
    /// write.
    ///
    /// The slot and the chord are self-consistency: a position past the keymap's last key, or
    /// a layer mask naming a layer the document does not hold, is a combo that could never
    /// fire. The two millisecond fields are not: they are the client's own rails
    /// (`ComboBounds`), the firmware stores either value unchecked, and a document carrying a
    /// 90-second chord window is refused here for the same reason the Combos form refuses to
    /// save one — nothing invalid reaches the wire, and nothing invalid is stored either.
    ///
    /// The widest chord is the wire's fixed array (`ComboBounds.wireKeyPositionCapacity`),
    /// which is a protocol fact rather than a device setting; the keyboard's own
    /// `max_keys_per_combo` is smaller and is checked at apply time.
    private static func comboIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard !archive.combos.isEmpty else { return [] }

        let keyCount = archive.layers.map(\.bindings.count).max() ?? 0
        let bounds = ComboBounds(
            keyPositionCount: keyCount,
            layerIDs: archive.layers.map(\.id),
            maxKeysPerCombo: ComboBounds.wireKeyPositionCapacity
        )

        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []

        for combo in archive.combos {
            let item = KeymapArchiveItem.combo(index: combo.index)

            guard seen.insert(combo.index).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The document lists this slot twice, so it does not describe one pool. A combo \
                        is addressed by its slot index, so the second one would silently replace the \
                        first.
                        """
                    )
                )
                continue
            }

            if combo.binding.behaviorID < 0 {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The combo fires behaviour \(ComboBounds.spell(combo.binding.behaviorID)), and a \
                        behaviour id is never negative — the keyboard's own id is written as a \
                        uint32. No keyboard can resolve this reference.
                        """
                    )
                )
            }

            issues.append(contentsOf: chordIssues(for: combo, of: item, bounds: bounds))
            issues.append(contentsOf: timingIssues(for: combo, of: item))
            issues.append(contentsOf: maskIssues(for: combo, of: item, bounds: bounds, layers: archive.layers))
        }
        return issues
    }

    /// The chord: at least one key, no more than the wire's array carries, and every position
    /// on the keymap the document describes.
    private static func chordIssues(
        for combo: KeymapArchive.Combo,
        of item: KeymapArchiveItem,
        bounds: ComboBounds
    ) -> [KeymapArchiveIssue] {
        if combo.keyPositions.isEmpty {
            return [
                KeymapArchiveIssue(
                    item: item,
                    message: """
                    The combo holds no key positions, so nothing would make it fire. A chord is at \
                    least one key.
                    """
                )
            ]
        }

        var issues: [KeymapArchiveIssue] = []
        if combo.keyPositions.count > bounds.maximumKeyCount {
            issues.append(
                KeymapArchiveIssue(
                    item: item,
                    message: """
                    The combo holds \(combo.keyPositions.count) key positions; a combo on the wire \
                    carries at most \(bounds.maximumKeyCount).
                    """
                )
            )
        }

        if let offKeymap = combo.keyPositions.first(where: { $0 < 0 || $0 >= bounds.keyPositionCount }) {
            issues.append(
                KeymapArchiveIssue(
                    item: item,
                    message: """
                    The combo holds key position \(offKeymap), and this document's keymap has \
                    \(bounds.keyPositionCount) key positions (0…\(bounds.keyPositionCount - 1)). A \
                    position past the last key is a chord no key can complete.
                    """
                )
            )
        }
        return issues
    }

    /// The two millisecond fields against the client's rails, in the Combos form's own
    /// spelling.
    private static func timingIssues(
        for combo: KeymapArchive.Combo,
        of item: KeymapArchiveItem
    ) -> [KeymapArchiveIssue] {
        var issues: [KeymapArchiveIssue] = []
        if !ComboBounds.timeoutMsRange.contains(combo.timeoutMs) {
            issues.append(
                KeymapArchiveIssue(
                    item: item,
                    message: """
                    The combo's chord window is \(ComboBounds.spell(combo.timeoutMs)) ms; it must be \
                    \(ComboBounds.describe(ComboBounds.timeoutMsRange)) ms. The keyboard stores this \
                    field unchecked, so Tempered refuses it first.
                    """
                )
            )
        }
        if !ComboBounds.requirePriorIdleMsRange.contains(combo.requirePriorIdleMs) {
            issues.append(
                KeymapArchiveIssue(
                    item: item,
                    message: """
                    The combo's require-prior-idle is \
                    \(ComboBounds.spell(combo.requirePriorIdleMs)) ms; it must be \
                    \(ComboBounds.describe(ComboBounds.requirePriorIdleMsRange)) ms, where −1 means \
                    disabled.
                    """
                )
            )
        }
        return issues
    }

    /// The layer mask: `0` means every layer and is always legal; any other mask may only
    /// name layers the document holds. A bit for a layer that is not in the document is a
    /// combo that fires on nothing.
    ///
    /// A mask is 32 bits wide, so a document numbering a layer 32 or above has an id no mask
    /// can name — the same limit `ComboBounds.maskableLayerIDs` states for the Combos form,
    /// and the reason the sentence names the document's layers rather than counting them.
    private static func maskIssues(
        for combo: KeymapArchive.Combo,
        of item: KeymapArchiveItem,
        bounds: ComboBounds,
        layers: [KeymapArchive.Layer]
    ) -> [KeymapArchiveIssue] {
        guard combo.layers != 0 else { return [] }
        let unknown = combo.layers & ~bounds.knownLayerMask
        guard unknown != 0 else { return [] }

        let unknownIDs = (0..<32).filter { unknown & (UInt32(1) << $0) != 0 }
        let named = unknownIDs.map { KeymapArchiveItem.layer(id: UInt32($0), name: "").label }
            .joined(separator: " and ")
        let held = layers
            .map { KeymapArchiveItem.layer(id: $0.id, name: $0.name).label }
            .joined(separator: ", ")
        return [
            KeymapArchiveIssue(
                item: item,
                message: """
                The combo's layer mask (0x\(String(combo.layers, radix: 16, uppercase: true))) names \
                \(named), which this document does not hold — it holds \(held). 0 means every layer; \
                any other mask may only name the document's own layers, or a combo on it could never \
                fire.
                """
            )
        ]
    }

    // MARK: - Runtime behaviours

    /// A document's runtime behaviours must occupy distinct slots, carry a kind, and name
    /// each config field once.
    ///
    /// The kind is not interpreted — it is the keyboard's word (`hold-tap`, `sticky-key`) —
    /// but a behaviour with no kind belongs to no part of any pool. A field's *value* is not
    /// checked: its bounds are the schema the keyboard reports for that kind, which is a
    /// device fact and is validated at apply time.
    private static func customBehaviourIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []

        for behaviour in archive.customBehaviours {
            let item = KeymapArchiveItem.customBehaviour(
                id: behaviour.id,
                kind: behaviour.kind,
                name: behaviour.displayName
            )

            guard seen.insert(behaviour.id).inserted else {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The document lists this behaviour twice, so it does not describe one pool. A \
                        runtime behaviour is addressed by its slot, so the second one would silently \
                        replace the first.
                        """
                    )
                )
                continue
            }

            if behaviour.kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The behaviour has no kind, so no keyboard's runtime pool could hold it: a pool \
                        is partitioned by kind (hold-tap, sticky-key, …).
                        """
                    )
                )
            }

            var keys: Set<String> = []
            for field in behaviour.config {
                if field.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(
                        KeymapArchiveIssue(
                            item: item,
                            message: "A config field has no key, so the keyboard could not match it to anything."
                        )
                    )
                    continue
                }
                guard keys.insert(field.key).inserted else {
                    issues.append(
                        KeymapArchiveIssue(
                            item: item,
                            message: """
                            The config names "\(field.key)" twice. The keyboard matches fields by key, \
                            so one of the two would be silently dropped.
                            """
                        )
                    )
                    continue
                }
            }
        }
        return issues
    }
}
