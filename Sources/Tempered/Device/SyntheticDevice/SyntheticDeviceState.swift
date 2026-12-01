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
///   not second-guessed.
/// - **Layer bounds are the firmware's.** `available_layers` is how many layers
///   can still be created — the Reserved Layers, which are declared with no
///   bindings and are not reported as layers. A created layer claims the lowest
///   free slot, and removing one frees its slot again.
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

    /// **Unsaved Changes**: RAM differs from NVS.
    private(set) var hasUnsavedChanges = false

    /// Which Physical Layout is active. The Temper declares one, so this is
    /// always 0 unless a client asks for something impossible.
    private(set) var activeLayoutIndex: UInt32 = 0

    init(persona: SyntheticDevicePersona) {
        let layers = TemperProfile.stockLayers()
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
    }

    // MARK: - Requests

    /// Answers one decoded request with the envelopes it produces, in order.
    mutating func respond(to request: Zmk_Studio_Request) -> [Zmk_Studio_Response] {
        let requestID = request.requestID

        // The device's own lock gate. Not the client's
        // `requiresUnlockedSession`: a peer that quoted the client's rule could
        // never show the client being wrong about which tags write.
        if Self.isWrite(request), lockState != .unlocked {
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
    /// unlocked.
    mutating func applyUnlockGesture() -> [Zmk_Studio_Response] {
        guard lockState != .unlocked else { return [] }
        lockState = .unlocked
        return [StudioReply.lockStateChanged(.zmkStudioCoreLockStateUnlocked)]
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
            // what the client's `lock_state_changed` pump reads.
            var responses = [StudioReply.noResponse(requestID)]
            if lockState != .locked {
                lockState = .locked
                responses.append(StudioReply.lockStateChanged(.zmkStudioCoreLockStateLocked))
            }
            return responses

        case .resetSettings?:
            // **Stock Settings**: the compiled-in keymap. This one is written to
            // NVS rather than left pending, so nothing is unsaved afterwards.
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
        guard edit.binding.behaviorID >= 0,
              TemperBehaviour(rawValue: UInt32(edit.binding.behaviorID)) != nil
        else {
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
                $0.listAllBehaviors = .with {
                    $0.behaviors = TemperProfile.behaviours.map(\.localID)
                }
            })]

        case .getBehaviorDetails(let details)?:
            guard let behaviour = TemperBehaviour(rawValue: details.behaviorID) else {
                return [StudioReply.error(.rpcNotFound, requestID: requestID)]
            }
            return [StudioReply.behaviors(requestID, .with {
                $0.getBehaviorDetails = .with {
                    $0.id = behaviour.localID
                    $0.displayName = behaviour.displayName
                    $0.metadata = behaviour.metadata
                }
            })]

        case .getCustomBehaviors?, .setCustomBehavior?, .addCustomBehavior?,
             .removeCustomBehavior?, .checkUnsavedChanges?, .saveChanges?, .discardChanges?:
            return respondToRuntimeBehaviourSurface(for: request, requestID: requestID)

        case nil:
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    /// The fork's runtime-behaviour pool.
    ///
    /// Ticket 14 fills this pool with real, editable instances. Until then it
    /// exists — which is what the Capability Probe needs — but reports zero
    /// capacity and answers writes the way a pool with no slots must: nothing to
    /// edit (`NOT_FOUND`), nowhere to add (`NO_SPACE`), nothing to remove
    /// (`NOT_FOUND`). Inventing slots here would make tickets 15 and 16 build
    /// against a fixture that lies.
    private func respondToRuntimeBehaviourSurface(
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
                    $0.behaviors = []
                    $0.max = 0
                }
            })]
        case .setCustomBehavior?:
            return [StudioReply.behaviors(requestID, .with {
                $0.setCustomBehavior = .setCustomBehaviorRespNotFound
            })]
        case .addCustomBehavior?:
            return [StudioReply.behaviors(requestID, .with {
                $0.addCustomBehavior = .with { $0.err = .addCustomBehaviorErrNoSpace }
            })]
        case .removeCustomBehavior?:
            return [StudioReply.behaviors(requestID, .with {
                $0.removeCustomBehavior = .with { $0.err = .removeCustomBehaviorErrNotFound }
            })]
        case .checkUnsavedChanges?:
            return [StudioReply.behaviors(requestID, .with { $0.checkUnsavedChanges = false })]
        case .saveChanges?:
            return [StudioReply.behaviors(requestID, .with {
                $0.saveChanges = .with { $0.ok = true }
            })]
        case .discardChanges?:
            return [StudioReply.behaviors(requestID, .with { $0.discardChanges = true })]
        case .listAllBehaviors?, .getBehaviorDetails?, nil:
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }
    }

    // MARK: - combos

    /// The fork's `combos` subsystem.
    ///
    /// Like the runtime-behaviour pool: present, and empty until ticket 14 gives
    /// it content. A stock keyboard answers `RPC_NOT_FOUND` for every tag in the
    /// subsystem, which is the capability the probe is asking about.
    private func respond(to request: Zmk_Combos_Request, requestID: UInt32) -> [Zmk_Studio_Response] {
        guard persona.firmware == .temperFork, let requestType = request.requestType else {
            return [StudioReply.error(.rpcNotFound, requestID: requestID)]
        }

        switch requestType {
        case .getCombos:
            return [StudioReply.combos(requestID, .with {
                $0.getCombos = .with {
                    $0.combos = []
                    $0.maxCombos = 0
                    $0.maxKeysPerCombo = 0
                }
            })]
        case .setCombo:
            return [StudioReply.combos(requestID, .with {
                $0.setCombo = .setComboRespInvalidLocation
            })]
        case .addCombo:
            return [StudioReply.combos(requestID, .with {
                $0.addCombo = .with { $0.err = .addComboErrNoSpace }
            })]
        case .removeCombo:
            return [StudioReply.combos(requestID, .with {
                $0.removeCombo = .with { $0.err = .removeComboErrInvalidIndex }
            })]
        case .checkUnsavedChanges:
            return [StudioReply.combos(requestID, .with { $0.checkUnsavedChanges = false })]
        case .saveChanges:
            return [StudioReply.combos(requestID, .with {
                $0.saveChanges = .with { $0.ok = true }
            })]
        case .discardChanges:
            return [StudioReply.combos(requestID, .with { $0.discardChanges = true })]
        }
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
        return clearUnsavedChanges()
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

// MARK: - Which requests write

extension SyntheticDeviceState {
    /// Which requests change what the device holds, and so need an unlocked
    /// session.
    ///
    /// Read from the vendored protos rather than from the client's own
    /// classification: `core.lock` is here as a *read* of that rule, because
    /// locking a keyboard must never require it to be unlocked first, and a tag
    /// the device does not know is not a write either — it answers
    /// `RPC_NOT_FOUND` whatever the lock says.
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
