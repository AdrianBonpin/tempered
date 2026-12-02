import SwiftProtobuf

/// The session's everyday reads and its one write, with types.
///
/// `request(_:)` stays the general door — the client must not grow a method per
/// proto tag — and these are the handful of calls a session makes every time:
/// the keymap, the Physical Layouts, the behaviour list and one behaviour's
/// metadata, and a binding write. Naming them keeps every caller from
/// re-implementing the same envelope unpacking and the same
/// `unexpectedResponse` failure, and gives tickets 09–12 one place to extend.
///
/// Each is a thin wrapper: no correlation, gating or retrying happens here. The
/// lock gate, the timeout and the capability probe all live in `StudioClient`
/// itself, so an edit through `setLayerBinding` is refused exactly as any other
/// write is.
extension StudioClient {
    /// `keymap.get_keymap` — every layer the keyboard reports, its bindings, and
    /// the bounds the editor must stay inside.
    ///
    /// The reply's `available_layers` is the keyboard's headroom: how many layers
    /// can still be created, which on a Temper is its Reserved Layers.
    ///
    /// On real firmware this handler is `ZMK_STUDIO_RPC_HANDLER_SECURED`, so a
    /// **locked** keyboard answers `UNLOCK_REQUIRED` and this throws
    /// `.unlockRequired` — the keymap cannot be loaded before the unlock, which
    /// is why the app unlocks first and loads second. The client neither swallows
    /// that error nor retries it: a refusal is the keyboard's answer, and the
    /// caller has to act on it.
    func getKeymap() async throws -> Zmk_Keymap_Keymap {
        let reply = try await request(.with { $0.keymap = .with { $0.getKeymap = true } })
        guard case .keymap(let keymap) = reply.subsystem,
              case .getKeymap(let document) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return document
    }

    /// `keymap.get_physical_layouts` — the geometry the canvas draws against, and
    /// which of the layouts is active.
    ///
    /// Secured, like every keymap handler: refused with `.unlockRequired` while
    /// the keyboard is locked.
    func getPhysicalLayouts() async throws -> Zmk_Keymap_PhysicalLayouts {
        let reply = try await request(.with { $0.keymap = .with { $0.getPhysicalLayouts = true } })
        guard case .keymap(let keymap) = reply.subsystem,
              case .getPhysicalLayouts(let layouts) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return layouts
    }

    /// `behaviors.list_all_behaviors` — the ids to ask about next.
    ///
    /// The one unsecured behaviours tag in the firmware, so this — unlike
    /// `getBehaviorDetails` — answers on a locked keyboard, which is what lets the
    /// Behaviour Picker be populated before the unlock.
    func listAllBehaviors() async throws -> [UInt32] {
        let reply = try await request(
            .with { $0.behaviors = .with { $0.listAllBehaviors = true } }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .listAllBehaviors(let list) = behaviors.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return list.behaviors
    }

    /// `behaviors.get_behavior_details` — a behaviour's display name and the
    /// parameter metadata the Behaviour Picker is generated from.
    ///
    /// Secured, so a locked keyboard answers `.unlockRequired`.
    func getBehaviorDetails(id: UInt32) async throws -> Zmk_Behaviors_GetBehaviorDetailsResponse {
        let reply = try await request(
            .with {
                $0.behaviors = .with {
                    $0.getBehaviorDetails = .with { $0.behaviorID = id }
                }
            }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .getBehaviorDetails(let details) = behaviors.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return details
    }

    /// `keymap.set_layer_binding` — one binding write.
    ///
    /// A refused write still answers: the protocol reports a bad location, an
    /// unknown behaviour or bad parameters as an enum result, not as a meta
    /// error, so the result is returned rather than thrown. Only the transport's
    /// failures, a locked keyboard and the client's own refusals throw.
    @discardableResult
    func setLayerBinding(
        layerID: UInt32,
        keyPosition: Int32,
        binding: Zmk_Keymap_BehaviorBinding
    ) async throws -> Zmk_Keymap_SetLayerBindingResponse {
        let reply = try await request(
            .with {
                $0.keymap = .with {
                    $0.setLayerBinding = .with {
                        $0.layerID = layerID
                        $0.keyPosition = keyPosition
                        $0.binding = binding
                    }
                }
            }
        )
        guard case .keymap(let keymap) = reply.subsystem,
              case .setLayerBinding(let result) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `keymap.set_active_physical_layout` — which Physical Layout the keyboard draws
    /// against, and the geometry the canvas has to be re-read for.
    ///
    /// The keyboard's own operation, not a client-side preference: a layout is
    /// firmware data (the key positions a keymap is numbered by), so the keyboard has
    /// to be the one that switches. A write, so the lock gate refuses it while the
    /// keyboard is locked.
    ///
    /// A refused switch **still answers**: like `set_layer_binding`, the protocol
    /// reports a bad index as `SET_ACTIVE_PHYSICAL_LAYOUT_ERR_INVALID_LAYOUT_INDEX` in
    /// the reply rather than as a meta error, so the result is returned and the
    /// caller names the refusal it was given. Only the transport's failures, a
    /// locked keyboard and the client's own refusals throw.
    @discardableResult
    func setActivePhysicalLayout(index: UInt32) async throws -> Zmk_Keymap_SetActivePhysicalLayoutResponse {
        let reply = try await request(
            .with { $0.keymap = .with { $0.setActivePhysicalLayout = index } }
        )
        guard case .keymap(let keymap) = reply.subsystem,
              case .setActivePhysicalLayout(let result) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `core.reset_settings` — **Restore Stock Settings**: every editable subsystem
    /// back to the firmware's compiled-in configuration.
    ///
    /// The proto has no reset response message: the acknowledgement is `no_response`,
    /// so a call that returns says the keyboard accepted the request and nothing more.
    /// What the keyboard holds afterwards is **read back** — `StockSettingsReadBack`
    /// re-reads the keymap, the Physical Layouts, the combo pool and the
    /// runtime-behaviour pool, and `DocumentRailModel` reports the verdict from what the
    /// keyboard says rather than from this acknowledgement.
    ///
    /// Its deadline is `configuration.resetSettingsTimeout` (30 s), not the everyday
    /// `requestTimeout`: rewriting every subsystem's NVS is legitimately slower than an
    /// everyday read, and the old five-second budget is what reported a successful reset
    /// as a failure.
    ///
    /// A write, so a locked keyboard refuses it before a frame exists.
    func restoreStockSettings() async throws {
        _ = try await request(
            .with { $0.core = .with { $0.resetSettings = true } },
            timeout: configuration.resetSettingsTimeout
        )
    }
}
