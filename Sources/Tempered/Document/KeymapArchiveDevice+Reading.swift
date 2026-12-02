import SwiftProtobuf

/// Reading a live keyboard into the facts a document is validated against — the one
/// place in this folder that knows the protocol exists.
///
/// Everything else here (`KeymapArchive`, the validator, the planner, the outcome) is
/// Foundation and plain values, which is what lets the interesting questions be asked by
/// a test without a device. The boundary is deliberately one file wide, and it is the same
/// boundary `BehaviourForm+Protocol.swift` draws for the Behaviours route.
///
/// ## The reads, and what each one is for
///
/// | Read | Answers |
/// | --- | --- |
/// | `core.get_device_info` | the keyboard's name, which an export records |
/// | `keymap.get_physical_layouts` + `keymap.get_keymap` | the active layout's **name**, the layers, their names and their bindings — `KeymapLoader.loadKeymap`, the canvas's own load |
/// | `combos.get_combos` | whether combos exist at all, the pool's capacity, the widest chord, and the occupied slots |
/// | `behaviors.get_custom_behaviors` | whether runtime behaviours exist, the pool's total, and each claimed slot with its kind and reported config schema |
/// | `behaviors.list_all_behaviors` | every behaviour id a binding may name |
///
/// The two fork-only reads are **Capability Probes by construction** (ADR 0002): each is
/// asked, and `RPC_NOT_FOUND` is read as "this keyboard does not have it". No version is
/// consulted, and no capability flag is taken on trust from an earlier connect — a
/// keyboard that answers `UNLOCK_REQUIRED` (rather than `RPC_NOT_FOUND`) is a locked
/// keyboard, and that error is left to propagate so the caller can offer the unlock
/// instead of silently exporting an empty file.
extension KeymapArchiveDevice {
    /// Everything a document is validated against and exported from, read from `client`.
    static func read(using client: StudioClient) async throws -> KeymapArchiveDevice {
        let info = try await client.getDeviceInfo()
        let keymap = try await KeymapLoader.loadKeymap(using: client)

        let capability = try await readCapabilities(using: client)

        return KeymapArchiveDevice(
            deviceName: info.name,
            layoutName: keymap.layoutName,
            layers: keymap.layers.map { layer in
                Layer(
                    id: layer.id,
                    name: layer.name,
                    bindings: layer.bindings.map(KeymapArchive.Binding.init)
                )
            },
            keyPositionCount: keymap.geometry.keycaps.count,
            supportsCombos: capability.combos != nil,
            combos: capability.combos ?? .empty,
            supportsCustomBehaviours: capability.behaviours != nil,
            behaviourPoolTotal: Int(capability.behaviours?.max ?? 0),
            behaviourIDs: try await client.listAllBehaviors(),
            claimedBehaviours: (capability.behaviours?.behaviors ?? [])
                .map(KeymapArchive.CustomBehaviour.init(reporting:)),
            behaviourForms: Self.forms(of: capability.behaviours?.behaviors ?? [])
        )
    }

    /// The two fork-only reads, with "not found" as a verdict rather than a failure.
    ///
    /// `nil` means the keyboard does not implement that subsystem; anything else that
    /// throws — a locked keyboard, a dead link, a timeout — is the caller's problem and is
    /// rethrown, because "this keyboard has no combos" and "this keyboard would not answer"
    /// are different sentences and a document must not be judged on the wrong one.
    private static func readCapabilities(
        using client: StudioClient
    ) async throws -> (
        combos: ComboPool?,
        behaviours: Zmk_Behaviors_CustomBehaviors?
    ) {
        var combos: ComboPool?
        do {
            combos = ComboPool(try await client.getCombos())
        } catch StudioError.rpcNotFound {
            combos = nil
        }

        var behaviours: Zmk_Behaviors_CustomBehaviors?
        do {
            behaviours = try await client.getCustomBehaviors()
        } catch StudioError.rpcNotFound {
            behaviours = nil
        }

        return (combos, behaviours)
    }

    /// One reported form per kind, from the claimed behaviours that carry a schema.
    ///
    /// A claimed slot is the only thing the firmware will describe: `get_behavior_details`
    /// on an unclaimed spare carries parameter metadata but no `ConfigSchema` (the spare is
    /// hidden until it is claimed, so there is nothing to render). So a keyboard that has
    /// never instantiated a kind cannot describe it, and a document creating the first
    /// instance of one has its values judged by the keyboard at write time instead.
    private static func forms(
        of behaviours: [Zmk_Behaviors_CustomBehavior]
    ) -> [String: BehaviourForm] {
        var forms: [String: BehaviourForm] = [:]
        for behaviour in behaviours where forms[behaviour.kind] == nil {
            forms[behaviour.kind] = BehaviourForm(reported: behaviour)
        }
        return forms
    }
}

extension KeymapArchive.CustomBehaviour {
    /// A claimed runtime behaviour as a document records it: the slot it occupies, its
    /// kind, the name the keyboard reports, and every config field in descriptor order.
    ///
    /// The values come through `BehaviourForm`, which is the conversion the Behaviours
    /// route already trusts: a field whose value this client cannot read at all is dropped
    /// (it has no document shape), and everything else keeps the number the keyboard sent,
    /// unclamped and un-re-spelled.
    init(reporting behaviour: Zmk_Behaviors_CustomBehavior) {
        let form = BehaviourForm(reported: behaviour)
        self.init(
            id: behaviour.id,
            kind: behaviour.kind,
            displayName: behaviour.displayName,
            config: form.fields.compactMap { field in
                guard let value = KeymapArchive.ConfigValue(field.value) else { return nil }
                return KeymapArchive.ConfigField(key: field.key, value: value)
            }
        )
    }
}
