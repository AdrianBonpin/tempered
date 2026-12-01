import Foundation
import SwiftProtobuf
@testable import Tempered

/// Builders for the envelopes a scripted keyboard sends back.
///
/// Written out longhand — rather than as a mini protocol implementation — so a
/// test reads as the conversation it scripts, and so a wire-level mistake in the
/// client shows up against envelopes built from the proto field names instead of
/// from the client's own helpers.
extension Zmk_Studio_Response {
    /// A `core.get_device_info` reply carrying `requestID`.
    static func deviceInfo(requestID: UInt32, name: String, serial: [UInt8] = []) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.core = .with {
                    $0.getDeviceInfo = .with {
                        $0.name = name
                        $0.serialNumber = Data(serial)
                    }
                }
            }
        }
    }

    /// A `core.get_lock_state` reply carrying `requestID`.
    static func lockState(requestID: UInt32, state: Zmk_Core_LockState) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.core = .with { $0.getLockState = state }
            }
        }
    }

    /// A `zmk.meta.simple_error` reply for `requestID` — how the keyboard refuses
    /// a request.
    static func metaError(requestID: UInt32, condition: Zmk_Meta_ErrorConditions) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.meta = .with { $0.simpleError = condition }
            }
        }
    }

    /// A `zmk.meta.no_response` reply: the request succeeded and carries no data.
    static func noResponse(requestID: UInt32) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.meta = .with { $0.noResponse = true }
            }
        }
    }

    /// A `combos.get_combos` reply holding `entries`, as the fork answers a
    /// capability probe.
    static func combos(requestID: UInt32, entries: [Zmk_Combos_ComboEntry] = [], maxCombos: UInt32 = 0) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.combos = .with {
                    $0.getCombos = .with {
                        $0.combos = entries
                        $0.maxCombos = maxCombos
                    }
                }
            }
        }
    }

    /// A `behaviors.get_custom_behaviors` reply, as the fork answers a capability
    /// probe.
    static func customBehaviors(requestID: UInt32, behaviors: [Zmk_Behaviors_CustomBehavior] = [], max: UInt32 = 0) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.behaviors = .with {
                    $0.getCustomBehaviors = .with {
                        $0.behaviors = behaviors
                        $0.max = max
                    }
                }
            }
        }
    }

    /// An unsolicited `core.lock_state_changed` notification.
    static func lockStateNotification(_ state: Zmk_Core_LockState) -> Self {
        .with {
            $0.notification = .with {
                $0.core = .with { $0.lockStateChanged = state }
            }
        }
    }

    /// An unsolicited `unsaved_changes_status_changed` notification from one of
    /// the three editable subsystems.
    static func unsavedChangesNotification(_ subsystem: StudioSubsystem, hasUnsavedChanges: Bool) -> Self {
        .with {
            $0.notification = switch subsystem {
            case .keymap:
                .with { $0.keymap = .with { $0.unsavedChangesStatusChanged = hasUnsavedChanges } }
            case .combos:
                .with { $0.combos = .with { $0.unsavedChangesStatusChanged = hasUnsavedChanges } }
            case .behaviors:
                .with { $0.behaviors = .with { $0.unsavedChangesStatusChanged = hasUnsavedChanges } }
            }
        }
    }
}
