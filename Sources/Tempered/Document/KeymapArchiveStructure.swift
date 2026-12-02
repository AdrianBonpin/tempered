import Foundation

/// The **offline** half of a document's validation: what a document can be refused for
/// without a keyboard to compare it against.
///
/// ## Why there are two halves, and in this order
///
/// A keymap document arrives in Tempered two ways: as a file (**Import**) and as a stored
/// **Profile**'s payload. Import always has a keyboard to ask, so its only question is
/// `KeymapArchiveValidator`'s — *does this document fit the keyboard in front of me?* A
/// Profile can also be read with nothing connected (ticket 14 imports a file into the
/// Profile list offline), and a Profile is applied to whatever keyboard is connected next,
/// which may not be the one it came from.
///
/// So the check splits:
///
/// 1. **This type** — is the document *self-consistent*? Layers that agree on their key
///    count, nothing listed twice, chords that name positions the document has, a version
///    this build reads. No device required, no frame spent.
/// 2. **`KeymapArchiveValidator`** — does everything else fit the keyboard in front of you?
///    Layer ids, layer names, behaviour ids, the combo pool, the runtime-behaviour pool.
///
/// A profile's apply path runs both, in that order, and refuses the whole document on any
/// issue from either. The order matters only for cost: a document that is not
/// self-consistent is refused before a single read.
///
/// ## The boundary is hard, and it is where behaviour ids are
///
/// A binding's `behavior_id` is a **device** fact — the devicetree's table is the
/// firmware's, and a pool spare's id is handed out at boot — so nothing here looks at one.
/// A stored Profile taken from a Temper names its built-in behaviours and describes none of
/// them, which is correct and must not be called dangling; whether the *connected* keyboard
/// has those ids is `KeymapArchiveValidator`'s question, answered against the keyboard's own
/// list. The same reasoning is why the combo pool's capacity and the behaviour pool's
/// partition are not here: both are device facts, and both are checked at apply time.
enum KeymapArchiveStructure {
    /// Everything wrong with the document **as a document**, in reading order: the version,
    /// its layers, then the pools it describes. An empty list means it is self-consistent
    /// and may be compared against a keyboard.
    ///
    /// The version comes first and alone, exactly as it does when the document is decoded:
    /// a newer document may hold fields this build would silently drop on the way back out,
    /// and a half-read document is worse than a refused one.
    static func issues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard archive.schemaVersion == KeymapArchive.schemaVersion else {
            return [
                KeymapArchiveIssue(
                    item: .document,
                    message: """
                    The document is version \(archive.schemaVersion); Tempered reads version \
                    \(KeymapArchive.schemaVersion). Nothing was applied — update Tempered, or use \
                    a document this build wrote.
                    """
                )
            ]
        }

        return layerIssues(in: archive)
            + comboIssues(in: archive)
            + customBehaviourIssues(in: archive)
    }

    /// The number of key positions the document's layers agree on, or `nil` when there are
    /// no layers to agree.
    private static func keyPositionCount(in archive: KeymapArchive) -> Int? {
        archive.layers.first?.bindings.count
    }

    // MARK: - Layers

    /// Every layer is one binding per key position, so the layers must agree on how many
    /// positions there are — and no layer may be the same layer twice.
    ///
    /// A document whose layers disagree was written against a keymap this one is not; the
    /// count that is out of step is named so a reader can see which half is wrong.
    private static func layerIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard let keyCount = keyPositionCount(in: archive) else {
            return [
                KeymapArchiveIssue(
                    item: .document,
                    message: """
                    The document has no layers, so it does not describe a keymap. Nothing was \
                    applied.
                    """
                )
            ]
        }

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

            if layer.bindings.count != keyCount {
                issues.append(
                    KeymapArchiveIssue(
                        item: item,
                        message: """
                        The document gives this layer \(layer.bindings.count) key \
                        \(layer.bindings.count == 1 ? "position" : "positions") and its other \
                        layers \(keyCount). A layer has one binding per key position, so this \
                        document is not self-consistent — it was written against a different \
                        keymap.
                        """
                    )
                )
            }
        }
        return issues
    }

    // MARK: - Combos

    /// The combo pool as a document describes it: each slot once, and each chord naming key
    /// positions the document actually has.
    ///
    /// The chord's *rules* — width, the two millisecond fields, the layer mask — are
    /// `ComboValidation`'s, run at apply time against the keyboard's own bounds, because
    /// those bounds are device facts. What a position beyond the document's own key count
    /// means needs no device: it is a chord on a keyboard this document is not.
    private static func comboIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard !archive.combos.isEmpty else { return [] }

        var issues: [KeymapArchiveIssue] = []
        var seen: Set<UInt32> = []
        let keyCount = keyPositionCount(in: archive)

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

            if let keyCount {
                let strays = combo.keyPositions.filter { $0 < 0 || $0 >= keyCount }
                if let stray = strays.first {
                    issues.append(
                        KeymapArchiveIssue(
                            item: item,
                            message: """
                            The chord names key position \(stray), and the document's layers have \
                            \(keyCount) key \(keyCount == 1 ? "position" : "positions").
                            """
                        )
                    )
                }
            }
        }
        return issues
    }

    // MARK: - Runtime behaviours

    /// Each claimed slot once. The kind, the pool's partition and every config value are
    /// the keyboard's to confirm at apply time.
    private static func customBehaviourIssues(in archive: KeymapArchive) -> [KeymapArchiveIssue] {
        guard !archive.customBehaviours.isEmpty else { return [] }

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
                        message: "The document lists this behaviour twice, so it does not describe one pool."
                    )
                )
                continue
            }
        }
        return issues
    }
}
