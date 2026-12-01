import SwiftProtobuf

/// Everything a Synthetic Device holds and every answer it gives: the whole
/// device-side state machine, with no transport in sight.
///
/// Keeping the wire out of here is what makes the device scriptable. `respond`
/// takes one decoded request and returns the envelopes it produces — usually one
/// reply, sometimes a reply plus an unsolicited notification — so a persona can
/// be driven by a test byte for byte, by the session's serve loop, or by Demo
/// Mode's scripted gesture, with identical results.
///
/// Fidelity rules this file follows:
///
/// - **The upstream surface answers as the firmware does.** Device info, lock
///   state, behaviour listing and details, the Physical Layouts, and the keymap
///   with its layer operations. A tag the proto has but this device does not
///   implement answers `RPC_NOT_FOUND`, which is exactly what a stock keyboard
///   says about a fork-only tag.
/// - **No validation the firmware does not have.** A binding is checked for a
///   known layer, a real key position and a behaviour the device knows — the
///   three things the firmware resolves — and nothing else. Parameter ranges,
///   layer masks and hold-tap timings are the *client's* business (the firmware
///   does not range-check them), so an edit carrying an odd parameter is stored,
///   not second-guessed. Where the firmware *does* bound something — a combo's
///   key count and positions, a runtime behaviour's config against its schema —
///   so does this device, and each check says which file it came from.
/// - **Layer bounds are the firmware's.** `available_layers` is how many layers
///   can still be created — the Reserved Layers, which are declared with no
///   bindings and are not reported as layers. A created layer claims the lowest
///   free slot, and removing one frees its slot again.
/// - **The lock gate has two settings, and the persona picks one.** In the
///   firmware every keymap and combos handler — and
///   `behaviors.get_behavior_details` / `get_custom_behaviors` — is
///   `ZMK_STUDIO_RPC_HANDLER_SECURED`, and a secured handler answers
///   `UNLOCK_REQUIRED` whenever the lock state is not unlocked, *before* the
///   handler runs (`app/src/studio/rpc.c`). So a locked Temper refuses even
///   `get_keymap` and `get_combos`, and it refuses a secured tag before it can
///   answer `RPC_NOT_FOUND` for it. `SyntheticDevicePersona.LockGate.writesOnly`
///   is ticket 07's simplification — reads always answer — and stays the default
///   so its tests keep meaning what they meant. `.securedHandlers` reproduces the
///   firmware's rule exactly (see `isSecured`), which is what makes the locked
///   connect sequence provable (`SyntheticDevicePersona.faithfulLockedTemper`).
struct SyntheticDeviceState: Sendable {
    /// How this device behaves: firmware family and starting lock state.
    let persona: SyntheticDevicePersona

    /// Whether the keyboard will accept writes.
    private(set) var lockState: StudioLockState

    /// The layers the keymap reports, in order. Every entry has a unique `id`.
    private var layers: [TemperLayer]

    /// Layer ids not in use: the Reserved Layers of the devicetree, plus any slot
    /// a remove freed.
    private var freeLayerIDs: [UInt32]

    /// Layers removed during this session, kept so `restore_layer` — the undo
    /// path a remove goes through — has something to put back.
    private var removedLayers: [UInt32: TemperLayer]

    /// What NVS holds: the state `discard_changes` reloads RAM from.
    private var savedKeymap: KeymapSnapshot

    /// **Unsaved Changes**: RAM differs from NVS. Per subsystem, because the
    /// firmware tracks a dirty bit per editable thing and each subsystem reports
    /// its own status: the keymap's flag says nothing about the combos'.
    private(set) var hasUnsavedChanges = false

    /// Which Physical Layout is active. The Temper declares one, so this is
    /// always 0 unless a client asks for something impossible.
    private(set) var activeLayoutIndex: UInt32 = 0

    /// The combos the pool holds, by slot index.
    ///
    /// Sparse by construction: a missing index is an **empty slot** (glossary:
    /// *Slot*), which `get_combos` never reports and `set_combo` can create. The
    /// Temper ships no combos (`config/temper.keymap` declares none), so this
    /// starts empty and `get_combos` reports capacity with nothing in it.
    private(set) var combos: [UInt32: Zmk_Combos_Combo] = [:]

    /// What NVS holds for the combos: what `save_changes` writes and
    /// `discard_changes` reloads.
    private var savedCombos: [UInt32: Zmk_Combos_Combo] = [:]

    /// **Unsaved Changes** for the combos subsystem.
    private(set) var combosHaveUnsavedChanges = false

    /// The runtime-behaviour pool: 8 hold-tap spares then 4 sticky-key spares.
    ///
    /// All twelve boot **unclaimed**, because the fork's pool declares no
    /// `runtime-default-active` node, so a fresh Temper has no custom behaviours
    /// to list and its whole pool is a spare (ticket 14).
    private(set) var customBehaviourPool: [TemperCustomBehaviourSlot]

    /// What NVS holds for the custom-behaviour pool.
    private var savedCustomBehaviourPool: [TemperCustomBehaviourSlot]

    /// **Unsaved Changes** for the behaviours subsystem.
    private(set) var behavioursHaveUnsavedChanges = false

    init(persona: SyntheticDevicePersona) {
        let layers = TemperProfile.stockLayers()
        let behaviourPool = Self.makeCustomBehaviourPool()
        self.persona = persona
        self.lockState = persona.initialLockState
        self.layers = layers
        self.freeLayerIDs = TemperProfile.reservedLayerIDs
        self.removedLayers = [:]
        self.savedKeymap = KeymapSnapshot(
            layers: layers,
            freeLayerIDs: TemperProfile.reservedLayerIDs,
            removedLayers: [:]
        )
        self.customBehaviourPool = behaviourPool
        self.savedCustomBehaviourPool = behaviourPool
    }

    /// The pool as the firmware boots it: every spare unclaimed, its config at
    /// the devicetree defaults, local ids handed out after the built-in behaviour
    /// table in `behaviors.dtsi` order — `runtime_hold_tap.dtsi`'s eight spares,
    /// then `runtime_sticky_key.dtsi`'s four.
    private static func makeCustomBehaviourPool() -> [TemperCustomBehaviourSlot] {
        var nextID = (TemperProfile.behaviours.map(\.localID).max() ?? 0) + 1
        var slots: [TemperCustomBehaviourSlot] = []
        for kind in TemperForkPool.customBehaviourKinds {
            for spare in 1...kind.spareCount {
                slots.append(
                    TemperCustomBehaviourSlot(
                        id: nextID,
                        kind: kind,
                        spareName: "\(kind.spareNamePrefix) \(spare)"
                    )
                )
                nextID += 1
            }
        }
        return slots
    }

    // MARK: - Requests

    /// Answers one decoded request with the envelopes it produces, in order.
    mutating func respond(to request: Zmk_Studio_Request) -> [Zmk_Studio_Response] {
        let requestID = request.requestID

        // The device's own lock gate. Not the client's
        // `requiresUnlockedSession`: a peer that quoted the client's rule could
        // never show the client being wrong about which tags write.
        if lockState != .unlocked, refusesWhileLocked(request) {
            return [StudioReply.error(.unlockRequired, requestID: requestID)]
        }

        switch request.subsystem {
        case .core(let core):
            return respond(to: core, requestID: requestID)
        case .keymap(let keymap):
            return respond(to: keymap, requestID: requestID)
        case .behaviors(let behaviors):
            return respond(to: behaviors, requestID: requestID)
        case .combos(let combos):
            return respond(to: combos, requestID: requestID)
        case nil:
            // `zmk.studio.Request` with no subsystem set, or a subsystem a newer
            // firmware added. The firmware's dispatch has the same answer for
            // both: there is no such request here.
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    /// The keymap as the protocol reports it.
    func keymap() -> Zmk_Keymap_Keymap {
        .with {
            $0.layers = layers.map(\.proto)
            $0.availableLayers = UInt32(freeLayerIDs.count)
            $0.maxLayerNameLength = TemperProfile.maxLayerNameLength
        }
    }

    /// The user performed the keyboard's `studio_unlock` gesture, which the
    /// protocol has no RPC for: it is done on the keyboard itself and announced.
    ///
    /// Returns the notification to send, or nothing if the keyboard was already
    /// unlocked — and nothing either when the persona is `.silent`, which models a
    /// lock change no client is told about (ticket 17 follow-up 1). The state
    /// changes in both cases; only the announcement is withheld, which is exactly
    /// the device a client has to re-read to understand.
    mutating func applyUnlockGesture() -> [Zmk_Studio_Response] {
        guard lockState != .unlocked else { return [] }
        lockState = .unlocked
        return announceLock(.zmkStudioCoreLockStateUnlocked)
    }

    /// The announcement for a lock change, if this persona makes one.
    ///
    /// The lock state itself has already been changed by the caller: this decides
    /// only whether the client hears about it, and `.silent` is the hardware case
    /// in which it does not.
    private func announceLock(_ state: Zmk_Core_LockState) -> [Zmk_Studio_Response] {
        guard persona.lockAnnouncement == .announces else { return [] }
        return [StudioReply.lockStateChanged(state)]
    }

    // MARK: - core

    private mutating func respond(to request: Zmk_Core_Request, requestID: UInt32) -> [Zmk_Studio_Response] {
        switch request.requestType {
        case .getDeviceInfo?:
            return [StudioReply.core(requestID, .with {
                $0.getDeviceInfo = .with {
                    $0.name = TemperProfile.deviceName
                    $0.serialNumber = TemperProfile.serialNumber
                }
            })]

        case .getLockState?:
            return [StudioReply.core(requestID, .with { $0.getLockState = lockState.proto })]

        case .lock?:
            // The proto has no `lock` response message, because locking changes
            // state rather than returning any: the acknowledgement is
            // `no_response` and the change travels as a notification, which is
            // what the client's `lock_state_changed` pump reads. A `.silent`
            // persona locks without announcing it, like the unlock case above.
            var responses = [StudioReply.noResponse(requestID)]
            if lockState != .locked {
                lockState = .locked
                responses.append(contentsOf: announceLock(.zmkStudioCoreLockStateLocked))
            }
            return responses

        case .resetSettings?:
            // **Stock Settings**, for every editable subsystem — see
            // `restoreStockSettings` for what the firmware's per-subsystem reset
            // hooks do.
            let responses = restoreStockSettings()
            return [StudioReply.noResponse(requestID)] + responses

        case nil:
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    // MARK: - keymap

    private mutating func respond(to request: Zmk_Keymap_Request, requestID: UInt32) -> [Zmk_Studio_Response] {
        switch request.requestType {
        case .getKeymap?:
            return [StudioReply.keymap(requestID, .with { $0.getKeymap = keymap() })]

        case .getPhysicalLayouts?:
            return [StudioReply.keymap(requestID, .with {
                $0.getPhysicalLayouts = .with {
                    $0.activeLayoutIndex = activeLayoutIndex
                    $0.layouts = [TemperLayout.physicalLayout]
                }
            })]

        case .checkUnsavedChanges?:
            return [StudioReply.keymap(requestID, .with {
                $0.checkUnsavedChanges = hasUnsavedChanges
            })]

        case .saveChanges?:
            savedKeymap = snapshot()
            return [StudioReply.keymap(requestID, .with {
                $0.saveChanges = .with { $0.ok = true }
            })] + clearUnsavedChanges()

        case .discardChanges?:
            apply(savedKeymap)
            return [StudioReply.keymap(requestID, .with { $0.discardChanges = true })]
                + clearUnsavedChanges()

        case .setLayerBinding(let edit)?:
            return editLayer(with: edit, requestID: requestID)

        case .setActivePhysicalLayout(let index)?:
            // One declared layout, so index 0 is the only valid request.
            guard index == 0 else {
                return [StudioReply.keymap(requestID, .with {
                    $0.setActivePhysicalLayout = .with {
                        $0.err = .setActivePhysicalLayoutErrInvalidLayoutIndex
                    }
                })]
            }
            activeLayoutIndex = index
            return [StudioReply.keymap(requestID, .with {
                $0.setActivePhysicalLayout = .with { $0.ok = keymap() }
            })]

        case .moveLayer(let move)?:
            return moveLayer(with: move, requestID: requestID)

        case .addLayer?:
            return addLayer(requestID: requestID)

        case .removeLayer(let removal)?:
            return removeLayer(with: removal, requestID: requestID)

        case .restoreLayer(let restore)?:
            return restoreLayer(with: restore, requestID: requestID)

        case .setLayerProps(let props)?:
            return setLayerProps(with: props, requestID: requestID)

        case nil:
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    private mutating func editLayer(
        with edit: Zmk_Keymap_SetLayerBindingRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard let index = layers.firstIndex(where: { $0.id == edit.layerID }),
              edit.keyPosition >= 0,
              Int(edit.keyPosition) < layers[index].bindings.count
        else {
            // Unknown layer, or a position this keymap does not have.
            return [StudioReply.keymap(requestID, .with {
                $0.setLayerBinding = .setLayerBindingRespInvalidLocation
            })]
        }
        // Any behaviour the keyboard knows: a built-in, or a runtime pool slot
        // (claimed or not — the firmware's local-id map holds the spares from
        // boot). Whether a *spare* is a sensible thing to bind is the client's
        // business; the device's is whether it resolves.
        guard TemperProfile.isKnownBehaviour(localID: edit.binding.behaviorID) else {
            return [StudioReply.keymap(requestID, .with {
                $0.setLayerBinding = .setLayerBindingRespInvalidBehavior
            })]
        }

        layers[index].bindings[Int(edit.keyPosition)] = edit.binding
        return [StudioReply.keymap(requestID, .with {
            $0.setLayerBinding = .setLayerBindingRespOk
        })] + markUnsavedChanges()
    }

    private mutating func moveLayer(
        with move: Zmk_Keymap_MoveLayerRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        let start = Int(move.startIndex)
        let destination = Int(move.destIndex)
        guard layers.indices.contains(start) else {
            return [StudioReply.keymap(requestID, .with {
                $0.moveLayer = .with { $0.err = .moveLayerErrInvalidLayer }
            })]
        }
        guard layers.indices.contains(destination) else {
            return [StudioReply.keymap(requestID, .with {
                $0.moveLayer = .with { $0.err = .moveLayerErrInvalidDestination }
            })]
        }

        // Indexes are positions in the reported keymap; a layer keeps its id as
        // it moves, and the reply is the whole keymap so no caller has to guess
        // what the order became.
        layers.insert(layers.remove(at: start), at: destination)
        return [StudioReply.keymap(requestID, .with {
            $0.moveLayer = .with { $0.ok = keymap() }
        })] + markUnsavedChanges()
    }

    private mutating func addLayer(requestID: UInt32) -> [Zmk_Studio_Response] {
        guard let layerID = freeLayerIDs.first else {
            return [StudioReply.keymap(requestID, .with {
                $0.addLayer = .with { $0.err = .addLayerErrNoSpace }
            })]
        }

        freeLayerIDs.removeFirst()
        // Claiming a slot invalidates a pending restore of whatever held it.
        removedLayers[layerID] = nil

        let layer = TemperLayer(
            id: layerID,
            name: "",
            bindings: TemperProfile.emptyLayerBindings
        )
        layers.append(layer)

        return [StudioReply.keymap(requestID, .with {
            $0.addLayer = .with {
                $0.ok = .with {
                    $0.index = UInt32(layers.count - 1)
                    $0.layer = layer.proto
                }
            }
        })] + markUnsavedChanges()
    }

    private mutating func removeLayer(
        with removal: Zmk_Keymap_RemoveLayerRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        let index = Int(removal.layerIndex)
        // Slot 0 is the base layer: the firmware does not let it go, and a keymap
        // with no layer at all is not a keymap.
        guard layers.indices.contains(index), index > 0 else {
            return [StudioReply.keymap(requestID, .with {
                $0.removeLayer = .with { $0.err = .removeLayerErrInvalidIndex }
            })]
        }

        let layer = layers.remove(at: index)
        removedLayers[layer.id] = layer
        freeLayerIDs = (freeLayerIDs + [layer.id]).sorted()

        return [StudioReply.keymap(requestID, .with {
            $0.removeLayer = .with { $0.ok = Zmk_Keymap_RemoveLayerOk() }
        })] + markUnsavedChanges()
    }

    private mutating func restoreLayer(
        with restore: Zmk_Keymap_RestoreLayerRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard let layer = removedLayers[restore.layerID] else {
            return [StudioReply.keymap(requestID, .with {
                $0.restoreLayer = .with { $0.err = .restoreLayerErrInvalidID }
            })]
        }
        let index = Int(restore.atIndex)
        guard index <= layers.count else {
            return [StudioReply.keymap(requestID, .with {
                $0.restoreLayer = .with { $0.err = .restoreLayerErrInvalidIndex }
            })]
        }

        layers.insert(layer, at: index)
        removedLayers[layer.id] = nil
        freeLayerIDs.removeAll { $0 == layer.id }

        return [StudioReply.keymap(requestID, .with {
            $0.restoreLayer = .with { $0.ok = layer.proto }
        })] + markUnsavedChanges()
    }

    private mutating func setLayerProps(
        with props: Zmk_Keymap_SetLayerPropsRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard let index = layers.firstIndex(where: { $0.id == props.layerID }) else {
            return [StudioReply.keymap(requestID, .with {
                $0.setLayerProps = .setLayerPropsRespErrInvalidID
            })]
        }
        guard props.name.unicodeScalars.count <= Int(TemperProfile.maxLayerNameLength) else {
            return [StudioReply.keymap(requestID, .with {
                $0.setLayerProps = .setLayerPropsRespErrGeneric
            })]
        }

        layers[index].name = props.name
        return [StudioReply.keymap(requestID, .with {
            $0.setLayerProps = .setLayerPropsRespOk
        })] + markUnsavedChanges()
    }

    // MARK: - behaviors

    private mutating func respond(
        to request: Zmk_Behaviors_Request,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        switch request.requestType {
        case .listAllBehaviors?:
            return [StudioReply.behaviors(requestID, .with {
                $0.listAllBehaviors = .with { $0.behaviors = reportedBehaviourIDs }
            })]

        case .getBehaviorDetails(let details)?:
            return behaviourDetails(details, requestID: requestID)

        case .getCustomBehaviors?, .setCustomBehavior?, .addCustomBehavior?,
             .removeCustomBehavior?, .checkUnsavedChanges?, .saveChanges?, .discardChanges?:
            return respondToRuntimeBehaviourSurface(for: request, requestID: requestID)

        case nil:
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    /// The ids `list_all_behaviors` reports: the built-in table, plus every
    /// **claimed** pool slot.
    ///
    /// An unclaimed spare is a behaviour device that nothing can bind yet, and the
    /// firmware hides it (`runtime_local_id_hidden` in
    /// `app/src/studio/behavior_subsystem.c`) until `add_custom_behavior` claims
    /// it. Claiming is therefore visible in two places at once, which is what
    /// makes a created runtime behaviour selectable in the Behaviour Picker.
    private var reportedBehaviourIDs: [UInt32] {
        TemperProfile.behaviours.map(\.localID) + customBehaviourPool.filter(\.isClaimed).map(\.id)
    }

    private func behaviourDetails(
        _ details: Zmk_Behaviors_GetBehaviorDetailsRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        if let behaviour = TemperBehaviour(rawValue: details.behaviorID) {
            return [StudioReply.behaviors(requestID, .with {
                $0.getBehaviorDetails = .with {
                    $0.id = behaviour.localID
                    $0.displayName = behaviour.displayName
                    $0.metadata = behaviour.metadata
                }
            })]
        }

        // A pool slot answers whether or not it is claimed: the spare devices are
        // in the firmware's local-id map from boot, and only the two listing
        // calls hide the unclaimed ones. Its metadata comes from the `&kp` it
        // wraps, which is how a client can show the sub-bindings it is fixed to.
        if let slot = customBehaviourPool.first(where: { $0.id == details.behaviorID }) {
            return [StudioReply.behaviors(requestID, .with {
                $0.getBehaviorDetails = .with {
                    $0.id = slot.id
                    $0.displayName = slot.displayName
                    $0.metadata = slot.kind.parameterMetadata
                }
            })]
        }

        return [StudioReply.error(.rpcNotFound, requestID: requestID)]
    }

    /// The fork's runtime-behaviour pool: twelve spare instances — eight
    /// hold-taps, four sticky keys — of which none is claimed on a freshly booted
    /// Temper.
    ///
    /// `max` is the pool's **total** (`STRUCT_SECTION_COUNT(zmk_behavior_runtime_slot)`
    /// in the firmware), and deliberately not pre-split per kind: the fork reports
    /// one number and lists claimed slots carrying their `kind`, and the client
    /// derives per-kind availability from that total plus the instances it can
    /// see (ticket 16). Pre-splitting here would hand the client an answer the
    /// firmware never gives.
    private mutating func respondToRuntimeBehaviourSurface(
        for request: Zmk_Behaviors_Request,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard persona.firmware == .temperFork else {
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }

        switch request.requestType {
        case .getCustomBehaviors?:
            return [StudioReply.behaviors(requestID, .with {
                $0.getCustomBehaviors = .with {
                    $0.behaviors = customBehaviourPool.filter(\.isClaimed).map(\.proto)
                    $0.max = TemperForkPool.customBehaviourCapacity
                }
            })]

        case .setCustomBehavior(let edit)?:
            return setCustomBehaviour(edit, requestID: requestID)

        case .addCustomBehavior(let addition)?:
            return addCustomBehaviour(addition, requestID: requestID)

        case .removeCustomBehavior(let removal)?:
            return removeCustomBehaviour(removal, requestID: requestID)

        case .checkUnsavedChanges?:
            return [StudioReply.behaviors(requestID, .with {
                $0.checkUnsavedChanges = behavioursHaveUnsavedChanges
            })]

        case .saveChanges?:
            savedCustomBehaviourPool = customBehaviourPool
            return [StudioReply.behaviors(requestID, .with {
                $0.saveChanges = .with { $0.ok = true }
            })] + clearBehavioursUnsavedChanges()

        case .discardChanges?:
            customBehaviourPool = savedCustomBehaviourPool
            return [StudioReply.behaviors(requestID, .with { $0.discardChanges = true })]
                + clearBehavioursUnsavedChanges()

        case .listAllBehaviors?, .getBehaviorDetails?, nil:
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    /// `behaviors.set_custom_behavior` — write fields into one slot's RAM config.
    ///
    /// Two passes, validate then apply, so a bad field leaves nothing
    /// half-applied: the firmware's own shape, and the reason a rejected edit is
    /// atomic.
    private mutating func setCustomBehaviour(
        _ edit: Zmk_Behaviors_SetCustomBehaviorRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        // Found by local_id alone, claimed or not — the firmware's
        // `find_runtime_slot` does not ask, so a write aimed at an unclaimed spare
        // is accepted and stored invisibly rather than answering NOT_FOUND. Only
        // an id that is no pool slot at all is NOT_FOUND.
        guard let index = customBehaviourPool.firstIndex(where: { $0.id == edit.id }) else {
            return [StudioReply.behaviors(requestID, .with {
                $0.setCustomBehavior = .setCustomBehaviorRespNotFound
            })]
        }

        // Pass 1 — validate. A `key` the kind's schema does not contain is skipped
        // here and in pass 2: the firmware ignores unknown keys on purpose
        // (forward-compatibility), so they are neither stored nor rejected.
        for field in edit.config {
            guard let descriptor = customBehaviourPool[index].kind.field(field.key) else { continue }
            guard descriptor.accepts(field.value) else {
                return [StudioReply.behaviors(requestID, .with {
                    $0.setCustomBehavior = .setCustomBehaviorRespInvalidParameters
                })]
            }
        }

        // Pass 2 — apply.
        for field in edit.config {
            guard let descriptor = customBehaviourPool[index].kind.field(field.key) else { continue }
            customBehaviourPool[index].values[descriptor.key] = field.value
        }

        // The optional rename. Absent means "leave the name alone", which is what
        // keeps a config-only edit from clearing it.
        if edit.hasDisplayName {
            customBehaviourPool[index].name = edit.displayName
        }

        return [StudioReply.behaviors(requestID, .with {
            $0.setCustomBehavior = .setCustomBehaviorRespOk
        })] + markBehavioursUnsavedChanges()
    }

    /// `behaviors.add_custom_behavior` — claim the first free spare of `kind`.
    private mutating func addCustomBehaviour(
        _ addition: Zmk_Behaviors_AddCustomBehaviorRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        // No unclaimed spare of that kind answers NO_SPACE — including for a
        // `kind` that names no pooled family at all. `behaviors.proto` claims
        // INVALID_PARAMETERS for that case, but the firmware's loop simply finds
        // no slot and says NO_SPACE; the fixture follows the firmware, because a
        // client that trusted the comment would report a typo'd kind as a bad
        // value.
        guard let index = customBehaviourPool.firstIndex(where: {
            !$0.isClaimed && $0.kind.rawValue == addition.kind
        }) else {
            return [StudioReply.behaviors(requestID, .with {
                $0.addCustomBehavior = .with { $0.err = .addCustomBehaviorErrNoSpace }
            })]
        }

        // The seed config is validated before anything is claimed, so a rejected
        // add leaves the pool exactly as it was.
        for field in addition.config {
            guard let descriptor = customBehaviourPool[index].kind.field(field.key) else { continue }
            guard descriptor.accepts(field.value) else {
                return [StudioReply.behaviors(requestID, .with {
                    $0.addCustomBehavior = .with { $0.err = .addCustomBehaviorErrInvalidParameters }
                })]
            }
        }

        customBehaviourPool[index].isClaimed = true
        customBehaviourPool[index].name = addition.displayName
        for field in addition.config {
            guard let descriptor = customBehaviourPool[index].kind.field(field.key) else { continue }
            customBehaviourPool[index].values[descriptor.key] = field.value
        }

        let claimed = customBehaviourPool[index]
        return [StudioReply.behaviors(requestID, .with {
            $0.addCustomBehavior = .with {
                $0.ok = .with {
                    $0.id = claimed.id
                    $0.behavior = claimed.proto
                }
            }
        })] + markBehavioursUnsavedChanges()
    }

    /// `behaviors.remove_custom_behavior` — free a claimed slot back to a spare.
    private mutating func removeCustomBehaviour(
        _ removal: Zmk_Behaviors_RemoveCustomBehaviorRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard let index = customBehaviourPool.firstIndex(where: {
            $0.id == removal.id && $0.isClaimed
        }) else {
            return [StudioReply.behaviors(requestID, .with {
                $0.removeCustomBehavior = .with { $0.err = .removeCustomBehaviorErrNotFound }
            })]
        }

        // Freed, not reset: the firmware leaves the slot's config RAM alone (an
        // unclaimed slot is hidden, so it is harmless) and a later claim seeds only
        // the fields it is given. The name does go, because it belonged to the
        // instance that was deleted.
        customBehaviourPool[index].isClaimed = false
        customBehaviourPool[index].name = ""

        return [StudioReply.behaviors(requestID, .with {
            $0.removeCustomBehavior = .with { $0.ok = Zmk_Behaviors_RemoveCustomBehaviorOk() }
        })] + markBehavioursUnsavedChanges()
    }

    // MARK: - combos

    /// The fork's `combos` subsystem.
    ///
    /// A stock keyboard has no such subsystem, so every tag in it — including the
    /// read the Capability Probe uses — answers `RPC_NOT_FOUND` (ADR 0002: that is
    /// the only "unsupported" the protocol has).
    private mutating func respond(
        to request: Zmk_Combos_Request,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard persona.firmware == .temperFork, let requestType = request.requestType else {
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }

        switch requestType {
        case .getCombos:
            return [StudioReply.combos(requestID, .with { $0.getCombos = comboPool() })]

        case .setCombo(let edit):
            return setCombo(edit, requestID: requestID)

        case .addCombo(let addition):
            return addCombo(addition, requestID: requestID)

        case .removeCombo(let removal):
            return removeCombo(removal, requestID: requestID)

        case .checkUnsavedChanges:
            return [StudioReply.combos(requestID, .with {
                $0.checkUnsavedChanges = combosHaveUnsavedChanges
            })]

        case .saveChanges:
            savedCombos = combos
            return [StudioReply.combos(requestID, .with {
                $0.saveChanges = .with { $0.ok = true }
            })] + clearCombosUnsavedChanges()

        case .discardChanges:
            combos = savedCombos
            return [StudioReply.combos(requestID, .with { $0.discardChanges = true })]
                + clearCombosUnsavedChanges()
        }
    }

    /// The pool as `get_combos` reports it: the occupied slots, each with its own
    /// index, and the two capacity numbers.
    ///
    /// Empty slots are **absent**, not present-and-empty (glossary: *Slot*), and
    /// the entries are ordered by index so a client can render a list without
    /// sorting it again.
    private func comboPool() -> Zmk_Combos_Combos {
        .with {
            $0.combos = combos.sorted { $0.key < $1.key }.map { index, combo in
                .with {
                    $0.index = index
                    $0.combo = combo
                }
            }
            $0.maxCombos = TemperForkPool.comboCapacity
            $0.maxKeysPerCombo = TemperForkPool.comboMaxKeys
        }
    }

    /// What the firmware's `combo_from_proto` decided about a wire combo.
    private enum ComboResolution {
        case resolved(Zmk_Combos_Combo)
        case rejected(Zmk_Combos_SetComboResponse)
    }

    /// The bounds the firmware applies to a combo, in its order, and **nothing
    /// else**.
    ///
    /// The gaps this function deliberately reproduces are what makes the fixture
    /// useful, so they are listed rather than left to be discovered:
    ///
    /// - `timeout_ms`, `require_prior_idle_ms`, `layers` and `slow_release` are
    ///   copied into the slot exactly as sent. `combo_from_proto` assigns them
    ///   straight through and `zmk_combos_set` never looks at them, so an
    ///   out-of-range timeout, a prior-idle value below its −1 floor or a layer
    ///   mask naming layers the keyboard does not have is **stored, not refused**.
    ///   Tickets 15/20 own that validation, and a test pins this so a later agent
    ///   cannot "helpfully" add it here.
    /// - duplicate key positions are accepted: each position is bounded, the set
    ///   is never checked.
    ///
    /// What IS checked: the wire array's capacity (`ZMK_COMBO_MAX_KEYS`), that a
    /// binding is present, that the behaviour is one this keyboard knows, the
    /// per-combo key count, and each key position against the keymap's length.
    ///
    /// One further difference from the firmware, stated so it is not mistaken for
    /// the same kind of oversight: the firmware also runs
    /// `zmk_behavior_validate_binding`, which compares the binding's parameters
    /// with the behaviour's metadata and can answer `INVALID_PARAMETERS`. This
    /// device does not model HID-usage or layer-id parameter ranges anywhere — the
    /// keymap path has not since ticket 07 — so that code is never produced.
    private static func resolve(_ combo: Zmk_Combos_Combo) -> ComboResolution {
        guard combo.keyPositions.count <= TemperForkPool.comboKeyPositionLimit else {
            return .rejected(.setComboRespInvalidLocation)
        }
        guard combo.hasBinding else {
            return .rejected(.setComboRespInvalidBehavior)
        }
        guard TemperProfile.isKnownBehaviour(localID: combo.binding.behaviorID) else {
            return .rejected(.setComboRespInvalidBehavior)
        }
        guard combo.keyPositions.count >= 1,
              combo.keyPositions.count <= Int(TemperForkPool.comboMaxKeys)
        else {
            return .rejected(.setComboRespInvalidLocation)
        }
        let keyPositions = Int32(TemperProfile.keyPositionCount)
        guard combo.keyPositions.allSatisfy({ $0 >= 0 && $0 < keyPositions }) else {
            return .rejected(.setComboRespInvalidLocation)
        }
        return .resolved(combo)
    }

    /// `combos.set_combo` — write the combo occupying `index`, creating it there if
    /// the slot is empty.
    private mutating func setCombo(
        _ edit: Zmk_Combos_SetComboRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard edit.hasCombo else {
            return [StudioReply.combos(requestID, .with {
                $0.setCombo = .setComboRespInvalidLocation
            })]
        }

        let combo: Zmk_Combos_Combo
        switch Self.resolve(edit.combo) {
        case .resolved(let resolved):
            combo = resolved
        case .rejected(let code):
            return [StudioReply.combos(requestID, .with { $0.setCombo = code })]
        }

        guard edit.index < TemperForkPool.comboCapacity else {
            return [StudioReply.combos(requestID, .with {
                $0.setCombo = .setComboRespInvalidLocation
            })]
        }

        // On an empty slot this CREATES the combo at that index — the firmware's
        // `zmk_combos_set` marks the slot used — which is what lets a client fill
        // a sparse pool rather than only append to it.
        combos[edit.index] = combo

        return [StudioReply.combos(requestID, .with { $0.setCombo = .setComboRespOk })]
            + markCombosUnsavedChanges()
    }

    /// `combos.add_combo` — claim the lowest free slot.
    private mutating func addCombo(
        _ addition: Zmk_Combos_AddComboRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        // Every conversion failure becomes INVALID_PARAMETERS here: `add_combo`
        // flattens `combo_from_proto`'s three codes into its own single "bad
        // request" code (the firmware's `add_combo` does exactly that), so a
        // 5-key combo and an unknown behaviour are indistinguishable to an add.
        guard addition.hasCombo,
              case .resolved(let combo) = Self.resolve(addition.combo)
        else {
            return [StudioReply.combos(requestID, .with {
                $0.addCombo = .with { $0.err = .addComboErrInvalidParameters }
            })]
        }

        guard let index = (0..<TemperForkPool.comboCapacity).first(where: { combos[$0] == nil }) else {
            return [StudioReply.combos(requestID, .with {
                $0.addCombo = .with { $0.err = .addComboErrNoSpace }
            })]
        }

        combos[index] = combo

        return [StudioReply.combos(requestID, .with {
            $0.addCombo = .with {
                $0.ok = .with {
                    $0.index = index
                    // The reply echoes the combo as sent, which is what the
                    // firmware returns (`resp.result.ok.combo = add_req->combo`).
                    $0.combo = addition.combo
                }
            }
        })] + markCombosUnsavedChanges()
    }

    /// `combos.remove_combo` — free a slot. Out of range and already-empty both
    /// answer INVALID_INDEX, because the firmware maps `-EINVAL` and `-ENOENT` to
    /// the same code.
    private mutating func removeCombo(
        _ removal: Zmk_Combos_RemoveComboRequest,
        requestID: UInt32
    ) -> [Zmk_Studio_Response] {
        guard removal.index < TemperForkPool.comboCapacity,
              combos.removeValue(forKey: removal.index) != nil
        else {
            return [StudioReply.combos(requestID, .with {
                $0.removeCombo = .with { $0.err = .removeComboErrInvalidIndex }
            })]
        }

        return [StudioReply.combos(requestID, .with {
            $0.removeCombo = .with { $0.ok = Zmk_Combos_RemoveComboOk() }
        })] + markCombosUnsavedChanges()
    }

    // MARK: - Changes and stock settings

    /// Flips **Unsaved Changes** on and says so, once.
    private mutating func markUnsavedChanges() -> [Zmk_Studio_Response] {
        guard !hasUnsavedChanges else { return [] }
        hasUnsavedChanges = true
        return [StudioReply.unsavedChanges(true)]
    }

    /// Flips **Unsaved Changes** off and says so, once.
    private mutating func clearUnsavedChanges() -> [Zmk_Studio_Response] {
        guard hasUnsavedChanges else { return [] }
        hasUnsavedChanges = false
        return [StudioReply.unsavedChanges(false)]
    }

    /// Flips the combos subsystem's **Unsaved Changes** on and says so, once.
    ///
    /// Once per flip, not once per edit: the firmware raises the notification on
    /// every write, but a client that is already showing "unsaved" learns nothing
    /// from a repeat, and the keymap path here has reported flips since ticket 07.
    /// The flag itself is what `check_unsaved_changes` answers.
    private mutating func markCombosUnsavedChanges() -> [Zmk_Studio_Response] {
        guard !combosHaveUnsavedChanges else { return [] }
        combosHaveUnsavedChanges = true
        return [StudioReply.combosUnsavedChanges(true)]
    }

    private mutating func clearCombosUnsavedChanges() -> [Zmk_Studio_Response] {
        guard combosHaveUnsavedChanges else { return [] }
        combosHaveUnsavedChanges = false
        return [StudioReply.combosUnsavedChanges(false)]
    }

    /// Flips the behaviours subsystem's **Unsaved Changes** on and says so, once.
    private mutating func markBehavioursUnsavedChanges() -> [Zmk_Studio_Response] {
        guard !behavioursHaveUnsavedChanges else { return [] }
        behavioursHaveUnsavedChanges = true
        return [StudioReply.behavioursUnsavedChanges(true)]
    }

    private mutating func clearBehavioursUnsavedChanges() -> [Zmk_Studio_Response] {
        guard behavioursHaveUnsavedChanges else { return [] }
        behavioursHaveUnsavedChanges = false
        return [StudioReply.behavioursUnsavedChanges(false)]
    }

    /// **Stock Settings**: the compiled-in keymap, written to NVS rather than left
    /// pending, so nothing is unsaved afterwards.
    ///
    /// The firmware's `core.reset_settings` calls every subsystem's settings-reset
    /// hook too, which empties the combo pool (`zmk_combos_reset_settings` deletes
    /// the persisted records and reseeds from the devicetree — and this keymap
    /// declares no combos) and returns the behaviour pool to twelve unclaimed
    /// spares (`zmk_behavior_runtime_reset_settings`; the pool has no
    /// `runtime-default-active` nodes to reseed).
    private mutating func restoreStockSettings() -> [Zmk_Studio_Response] {
        let stock = TemperProfile.stockLayers()
        layers = stock
        freeLayerIDs = TemperProfile.reservedLayerIDs
        removedLayers = [:]
        activeLayoutIndex = 0
        savedKeymap = KeymapSnapshot(
            layers: stock,
            freeLayerIDs: TemperProfile.reservedLayerIDs,
            removedLayers: [:]
        )

        combos = [:]
        savedCombos = [:]

        let behaviourPool = Self.makeCustomBehaviourPool()
        customBehaviourPool = behaviourPool
        savedCustomBehaviourPool = behaviourPool

        return clearUnsavedChanges()
            + clearCombosUnsavedChanges()
            + clearBehavioursUnsavedChanges()
    }

    private mutating func apply(_ snapshot: KeymapSnapshot) {
        layers = snapshot.layers
        freeLayerIDs = snapshot.freeLayerIDs
        removedLayers = snapshot.removedLayers
    }

    private func snapshot() -> KeymapSnapshot {
        KeymapSnapshot(layers: layers, freeLayerIDs: freeLayerIDs, removedLayers: removedLayers)
    }

    /// What NVS holds, for `save_changes` to write and `discard_changes` to
    /// reload.
    private struct KeymapSnapshot: Sendable {
        var layers: [TemperLayer]
        var freeLayerIDs: [UInt32]
        var removedLayers: [UInt32: TemperLayer]
    }
}

// MARK: - Which requests a locked keyboard refuses

extension SyntheticDeviceState {
    /// Whether this persona's lock gate refuses `request` while the keyboard is
    /// locked.
    ///
    /// The one place the persona's `LockGate` is read, so the two rules cannot
    /// drift apart: `.writesOnly` asks `isWrite`, `.securedHandlers` asks
    /// `isSecured`.
    func refusesWhileLocked(_ request: Zmk_Studio_Request) -> Bool {
        switch persona.lockGate {
        case .writesOnly: Self.isWrite(request)
        case .securedHandlers: Self.isSecured(request)
        }
    }

    /// Which requests the firmware tags `ZMK_STUDIO_RPC_HANDLER_SECURED`, and so
    /// refuse with `UNLOCK_REQUIRED` while the keyboard is locked — **read from
    /// the firmware's handler table, not from which calls happen to write**
    /// (`app/src/studio/rpc.c` at the revision `config/west.yml` pins, where the
    /// lock check runs before dispatch, so it also pre-empts `RPC_NOT_FOUND`).
    ///
    /// Three tags are unsecured: `core.get_device_info`, `core.get_lock_state`,
    /// and `behaviors.list_all_behaviors` — the only unsecured behaviours tag.
    /// Everything else is secured, `core.lock` and `core.reset_settings`
    /// included; that is why locking an already-locked keyboard answers
    /// `UNLOCK_REQUIRED` rather than the no-op acknowledgement, which is odd and
    /// faithful.
    ///
    /// A tag this device does not know is **not** secured: the firmware has no
    /// handler entry to read a flag from, so it answers `RPC_NOT_FOUND` whatever
    /// the lock says (the same reasoning as `isWrite`).
    static func isSecured(_ request: Zmk_Studio_Request) -> Bool {
        switch request.subsystem {
        case .core(let core):
            switch core.requestType {
            case .getDeviceInfo?, .getLockState?: false
            case .lock?, .resetSettings?: true
            case nil: false
            }

        case .keymap(let keymap):
            switch keymap.requestType {
            case .getKeymap?, .getPhysicalLayouts?, .checkUnsavedChanges?,
                 .setLayerBinding?, .saveChanges?, .discardChanges?,
                 .setActivePhysicalLayout?, .moveLayer?, .addLayer?,
                 .removeLayer?, .restoreLayer?, .setLayerProps?: true
            case nil: false
            }

        case .behaviors(let behaviors):
            switch behaviors.requestType {
            case .listAllBehaviors?: false
            case .getBehaviorDetails?, .getCustomBehaviors?, .setCustomBehavior?,
                 .addCustomBehavior?, .removeCustomBehavior?, .checkUnsavedChanges?,
                 .saveChanges?, .discardChanges?: true
            case nil: false
            }

        case .combos(let combos):
            switch combos.requestType {
            case .getCombos?, .setCombo?, .addCombo?, .removeCombo?,
                 .checkUnsavedChanges?, .saveChanges?, .discardChanges?: true
            case nil: false
            }

        case nil:
            false
        }
    }

    /// Which requests change what the device holds, and so need an unlocked
    /// session.
    ///
    /// Read from the vendored protos rather than from the client's own
    /// classification: `core.lock` is here as a *read* of that rule, because
    /// locking a keyboard must never require it to be unlocked first, and a tag
    /// the device does not know is not a write either — it answers
    /// `RPC_NOT_FOUND` whatever the lock says.
    ///
    /// This is the `.writesOnly` gate, and it is deliberately *not* the
    /// firmware's own rule: the firmware's handler table tags `core.lock` and
    /// every keymap read as secured too. That rule is `isSecured`, and
    /// `refusesWhileLocked` is what picks between them.
    static func isWrite(_ request: Zmk_Studio_Request) -> Bool {
        switch request.subsystem {
        case .core(let core):
            switch core.requestType {
            case .resetSettings?: true
            case .getDeviceInfo?, .getLockState?, .lock?: false
            case nil: false
            }

        case .keymap(let keymap):
            switch keymap.requestType {
            case .setLayerBinding?, .saveChanges?, .discardChanges?, .setActivePhysicalLayout?,
                 .moveLayer?, .addLayer?, .removeLayer?, .restoreLayer?, .setLayerProps?: true
            case .getKeymap?, .checkUnsavedChanges?, .getPhysicalLayouts?: false
            case nil: false
            }

        case .behaviors(let behaviors):
            switch behaviors.requestType {
            case .setCustomBehavior?, .addCustomBehavior?, .removeCustomBehavior?,
                 .saveChanges?, .discardChanges?: true
            case .listAllBehaviors?, .getBehaviorDetails?, .getCustomBehaviors?,
                 .checkUnsavedChanges?: false
            case nil: false
            }

        case .combos(let combos):
            switch combos.requestType {
            case .setCombo?, .addCombo?, .removeCombo?, .saveChanges?, .discardChanges?: true
            case .getCombos?, .checkUnsavedChanges?: false
            case nil: false
            }

        case nil:
            false
        }
    }
}
