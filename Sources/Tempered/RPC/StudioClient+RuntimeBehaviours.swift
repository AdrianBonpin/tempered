import SwiftProtobuf

/// The fork's runtime-behaviour RPCs, with types.
///
/// `StudioClient+Surface.swift` holds the calls every session makes (the keymap,
/// the layouts, one binding write); this file holds the four runtime-behaviour
/// requests the Behaviours route makes and nothing else. They are here rather
/// than there because they are ticket 16's surface — a route that owns its
/// requests is a route that can be read in one file — and because the additive
/// helpers leave the shared surface file alone.
///
/// Each is a thin wrapper for the same reason as its neighbours: no correlation,
/// gating or retrying happens here. The lock gate, the timeout and the client's
/// own request-size cap all live in `StudioClient`, so a `setCustomBehavior` on a
/// locked keyboard is refused exactly as any other write is.
///
/// A **refused** write still answers: the protocol reports an unknown id, an
/// out-of-bounds value or a full pool as an enum result, not as a meta error, so
/// the result is returned rather than thrown and the route reads it. Only the
/// transport's failures, a locked keyboard and the client's own refusals throw.
extension StudioClient {
    /// `behaviors.get_custom_behaviors` — the claimed runtime behaviours and the
    /// pool's **total** capacity.
    ///
    /// `max` is one number, not a per-kind split: the client derives per-kind
    /// availability from it plus each behaviour's `kind`
    /// (`BehaviourSlotBudget`).
    func getCustomBehaviors() async throws -> Zmk_Behaviors_CustomBehaviors {
        let reply = try await request(
            .with { $0.behaviors = .with { $0.getCustomBehaviors = true } }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .getCustomBehaviors(let pool) = behaviors.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return pool
    }

    /// `behaviors.get_behavior_details` is `getBehaviorDetails(id:)` in
    /// `StudioClient+Surface.swift` — the detail read is shared with the
    /// Behaviour Picker (ticket 10), so it lives on the everyday surface and this
    /// file adds nothing to it.

    /// `behaviors.add_custom_behavior` — claim the first spare of `kind`, name
    /// it, and seed its config.
    ///
    /// The reply carries the claimed behaviour **with its full schema**, which is
    /// where the route's create form comes from: a spare is invisible until it is
    /// claimed, so the keyboard cannot describe a behaviour that does not exist
    /// yet, and the form is built from the device's answer rather than from a
    /// table of known kinds.
    func addCustomBehavior(
        kind: String,
        displayName: String,
        config: [Zmk_Behaviors_ConfigField] = []
    ) async throws -> Zmk_Behaviors_AddCustomBehaviorResponse {
        let reply = try await request(
            .with {
                $0.behaviors = .with {
                    $0.addCustomBehavior = .with {
                        $0.kind = kind
                        $0.displayName = displayName
                        $0.config = config
                    }
                }
            }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .addCustomBehavior(let result) = behaviors.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `behaviors.set_custom_behavior` — write config fields into one slot, in
    /// place, plus an optional rename.
    ///
    /// `displayName` is the proto's `optional string`: absent means "leave the
    /// name alone", which is what keeps a config-only edit from clearing it.
    func setCustomBehavior(
        id: UInt32,
        config: [Zmk_Behaviors_ConfigField],
        displayName: String? = nil
    ) async throws -> Zmk_Behaviors_SetCustomBehaviorResponse {
        let reply = try await request(
            .with {
                $0.behaviors = .with {
                    $0.setCustomBehavior = .with {
                        $0.id = id
                        $0.config = config
                        if let displayName {
                            $0.displayName = displayName
                        }
                    }
                }
            }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .setCustomBehavior(let result) = behaviors.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `behaviors.remove_custom_behavior` — free a claimed slot back to a spare.
    ///
    /// `NOT_FOUND` means no *claimed* slot has that id, which is the answer to a
    /// double remove as well as to an id the pool never had.
    func removeCustomBehavior(id: UInt32) async throws
        -> Zmk_Behaviors_RemoveCustomBehaviorResponse
    {
        let reply = try await request(
            .with {
                $0.behaviors = .with {
                    $0.removeCustomBehavior = .with { $0.id = id }
                }
            }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .removeCustomBehavior(let result) = behaviors.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }
}
