import Foundation

/// What a **connected keyboard** says about itself, in the vocabulary a document
/// is written in — the facts Import validates against and the plan is built from.
///
/// A value type with no protocol and no client in its signature, for the reason
/// `KeymapDocument`, `ComboPool` and `BehaviourSlotBudget` are: the interesting
/// question ("is this document applyable to this keyboard, and in what order?") is a
/// statement about two values, and a test must be able to ask it without a device, a
/// window or a transport. `KeymapArchiveDevice+Reading.swift` is the one place that
/// turns a live session into one of these.
///
/// Every field is something a request answered. Nothing is inferred from a firmware
/// version, and nothing is defaulted: a fact this value does not have is a fact the
/// keyboard did not give (ADR 0002 — absent evidence is not consent).
struct KeymapArchiveDevice: Equatable, Sendable {
    /// One layer as `keymap.get_keymap` reported it: its id, its name, and one binding
    /// per key position. The binding list is the keyboard's key positions, which is
    /// what a document's binding list has to match position for position — and what
    /// the plan compares against to decide a binding is already what the document asks
    /// for.
    struct Layer: Equatable, Sendable, Identifiable {
        let id: UInt32
        let name: String
        let bindings: [KeymapArchive.Binding]

        /// How many key positions the layer has.
        var bindingCount: Int { bindings.count }
    }

    /// `core.get_device_info`'s name.
    let deviceName: String

    /// The **active** Physical Layout's name — the one the key positions on screen
    /// were numbered against.
    let layoutName: String

    /// The keymap's layers, in the keyboard's order.
    let layers: [Layer]

    /// How many key positions the Physical Layout has. `0` for a keyboard that
    /// reported none.
    let keyPositionCount: Int

    /// Whether the keyboard implements the fork's `combos` subsystem. `false` is a
    /// Capability Probe's `RPC_NOT_FOUND`, not a guess.
    let supportsCombos: Bool

    /// The combo pool as `combos.get_combos` reported it (capacity, widest chord,
    /// occupied slots). `ComboPool.empty` when the keyboard has no combos subsystem —
    /// in which case `supportsCombos` is what says so.
    let combos: ComboPool

    /// Whether the keyboard implements runtime-configurable behaviours.
    let supportsCustomBehaviours: Bool

    /// `behaviors.get_custom_behaviors`'s `max`: the pool's **total** slot count,
    /// which is the only capacity the protocol reports.
    let behaviourPoolTotal: Int

    /// Every behaviour id `behaviors.list_all_behaviors` reported — the built-in
    /// table plus every claimed runtime behaviour. A binding may only name one of
    /// these (or a runtime behaviour the document itself creates).
    let behaviourIDs: [UInt32]

    /// The claimed runtime behaviours, in the keyboard's order, as a document
    /// records them (each carries its id, kind, name and reported config).
    let claimedBehaviours: [KeymapArchive.CustomBehaviour]

    /// One reported form per kind, so Import can validate a document's config values
    /// against the keyboard's **own** schema — its bounds, its enum names, its
    /// position capacity — instead of a table of this client's.
    ///
    /// Absent for a kind with no claimed instance: the firmware hides a spare until
    /// it is claimed, and `get_behavior_details` on a spare carries no `ConfigSchema`,
    /// so the keyboard genuinely cannot describe a kind it has not instantiated. A
    /// document that creates the first instance of a kind therefore has its values
    /// judged by the keyboard at write time, and the outcome says so per item.
    let behaviourForms: [String: BehaviourForm]

    /// An empty keyboard: nothing is supported and nothing is reported. A plan built
    /// against it is refused before it is built (every document demands more than
    /// this), which is what makes "no evidence" the same answer as "not supported".
    static let unreachable = KeymapArchiveDevice(
        deviceName: "",
        layoutName: "",
        layers: [],
        keyPositionCount: 0,
        supportsCombos: false,
        combos: .empty,
        supportsCustomBehaviours: false,
        behaviourPoolTotal: 0,
        behaviourIDs: [],
        claimedBehaviours: [],
        behaviourForms: [:]
    )

    // MARK: - Derived facts

    /// The layer ids the keymap reported, in the keyboard's order.
    var layerIDs: [UInt32] { layers.map(\.id) }

    /// The layer with this id, or `nil` when the keymap does not have it.
    func layer(id: UInt32) -> Layer? {
        layers.first { $0.id == id }
    }

    /// The claimed runtime behaviour occupying `id`, if one does.
    func claimedBehaviour(id: UInt32) -> KeymapArchive.CustomBehaviour? {
        claimedBehaviours.first { $0.id == id }
    }

    /// The combo occupying `index`, if the pool holds one.
    func combo(at index: UInt32) -> KeymapArchive.Combo? {
        guard let slot = combos.slot(at: index) else { return nil }
        return KeymapArchive.Combo(slot)
    }

    /// What a combo is validated against, from this keyboard's own answers — the
    /// same `ComboBounds` the Combos route hands its form, so a document and a typed
    /// combo are refused for exactly the same reasons.
    var comboBounds: ComboBounds {
        ComboBounds(
            keyPositionCount: keyPositionCount,
            layerIDs: layerIDs,
            maxKeysPerCombo: combos.maxKeysPerCombo
        )
    }

    /// The runtime pool as the Behaviours route's own arithmetic sees it: the
    /// declared kinds reconciled against the reported total, with the claimed slots
    /// counted per kind.
    ///
    /// This is what makes "a behaviour kind this keyboard lacks" answerable *before*
    /// a write: the total is the keyboard's, the partition is the fork's declared one
    /// and is trusted only when it adds up to that total, and a document naming a kind
    /// outside it is a document for a different keyboard.
    var behaviourBudget: BehaviourSlotBudget {
        BehaviourSlotBudget(
            totalCapacity: behaviourPoolTotal,
            claimedKinds: claimedBehaviours.map(\.kind)
        )
    }
}
