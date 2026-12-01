import SwiftProtobuf

/// Envelopes the Synthetic Device answers with.
///
/// A namespace rather than an extension on `Zmk_Studio_Response`: the tests
/// already extend that generated type with their own builders
/// (`Tests/TemperedTests/Support/ScriptedResponses.swift`), and two modules
/// offering the same member on the same type makes every call site ambiguous.
enum StudioReply {
    /// A `zmk.core` reply carrying `requestID`.
    static func core(_ requestID: UInt32, _ response: Zmk_Core_Response) -> Zmk_Studio_Response {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.core = response
            }
        }
    }

    /// A `zmk.keymap` reply carrying `requestID`.
    static func keymap(_ requestID: UInt32, _ response: Zmk_Keymap_Response) -> Zmk_Studio_Response {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.keymap = response
            }
        }
    }

    /// A `zmk.behaviors` reply carrying `requestID`.
    static func behaviors(_ requestID: UInt32, _ response: Zmk_Behaviors_Response) -> Zmk_Studio_Response {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.behaviors = response
            }
        }
    }

    /// A `zmk.combos` reply carrying `requestID`.
    static func combos(_ requestID: UInt32, _ response: Zmk_Combos_Response) -> Zmk_Studio_Response {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.combos = response
            }
        }
    }

    /// A typed refusal: `zmk.meta.simple_error`, which is how a keyboard says
    /// "not now" (`UNLOCK_REQUIRED`) or "not here" (`RPC_NOT_FOUND`).
    static func error(_ condition: Zmk_Meta_ErrorConditions, requestID: UInt32) -> Zmk_Studio_Response {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.meta = .with { $0.simpleError = condition }
            }
        }
    }

    /// `zmk.meta.no_response`: the request succeeded and carries no data. Used
    /// for requests the protocol has no response message for — `core.lock` is
    /// one — so an acknowledgement still names its `request_id`.
    static func noResponse(_ requestID: UInt32) -> Zmk_Studio_Response {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.meta = .with { $0.noResponse = true }
            }
        }
    }

    /// An unsolicited `core.lock_state_changed`.
    static func lockStateChanged(_ state: Zmk_Core_LockState) -> Zmk_Studio_Response {
        .with {
            $0.notification = .with {
                $0.core = .with { $0.lockStateChanged = state }
            }
        }
    }

    /// An unsolicited `keymap.unsaved_changes_status_changed`. The device sends
    /// it when an edit first puts RAM ahead of NVS, and again when save or
    /// discard catches them up — never on every keystroke of an edit already
    /// pending, and never while nothing has changed.
    static func unsavedChanges(_ hasUnsavedChanges: Bool) -> Zmk_Studio_Response {
        .with {
            $0.notification = .with {
                $0.keymap = .with { $0.unsavedChangesStatusChanged = hasUnsavedChanges }
            }
        }
    }

    /// An unsolicited `combos.unsaved_changes_status_changed` — the combos pool's
    /// own flag, which is a different thing from the keymap's.
    static func combosUnsavedChanges(_ hasUnsavedChanges: Bool) -> Zmk_Studio_Response {
        .with {
            $0.notification = .with {
                $0.combos = .with { $0.unsavedChangesStatusChanged = hasUnsavedChanges }
            }
        }
    }

    /// An unsolicited `behaviors.unsaved_changes_status_changed` — the runtime
    /// behaviour pool's own flag.
    static func behavioursUnsavedChanges(_ hasUnsavedChanges: Bool) -> Zmk_Studio_Response {
        .with {
            $0.notification = .with {
                $0.behaviors = .with { $0.unsavedChangesStatusChanged = hasUnsavedChanges }
            }
        }
    }

    /// The answer to bytes that are not a Studio request at all.
    ///
    /// The `request_id` is 0 because the id was in the bytes that failed to
    /// decode — there is nothing to correlate the refusal with. A client drops
    /// it (0 is nobody's request) and the request that sent those bytes fails on
    /// its own timeout, rather than being handed somebody else's error.
    static func decodeFailure() -> Zmk_Studio_Response {
        error(.msgDecodeFailed, requestID: 0)
    }
}
