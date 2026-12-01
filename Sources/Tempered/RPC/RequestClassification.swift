import SwiftProtobuf

/// Which requests the firmware treats as writes.
///
/// The lock gate lives in the client, not the UI: a write attempted while the
/// keyboard is locked is refused here, before a frame exists, so no route can
/// accidentally offer an edit the keyboard would reject.
///
/// This is **the client's** rule, and deliberately not the firmware's whole
/// answer to "what does a locked keyboard refuse". The firmware refuses every
/// handler tagged `ZMK_STUDIO_RPC_HANDLER_SECURED` — the keymap, combos and
/// behaviour-detail *reads* included — so a locked keyboard answers
/// `UNLOCK_REQUIRED` to `get_keymap` no matter what this classification says
/// (`SyntheticDeviceState.isSecured` reproduces that table; see also the
/// Capability Probe's deferral in `ProbedCapabilities.deferredUntilUnlock`).
/// This gate exists so a write never becomes a frame; it is not a promise that
/// the reads below will be answered while locked — only device info, lock state
/// and `list_all_behaviors` are.
///
/// The classification is by request *tag*, from the vendored protos, not by
/// remembering which calls the UI happens to make today: a tag added to a proto
/// is either listed here as a write or it is not, and an unrecognised request
/// (no subsystem case at all) is not a write.
///
/// `core.lock` is deliberately not a write: this gate must never be what stops a
/// lock from reaching the keyboard, because locking an unlocked keyboard is
/// always allowed. (The firmware's own secured table does refuse it while
/// locked; that refusal is the keyboard's business, not this gate's.)
extension Zmk_Studio_Request {
    var requiresUnlockedSession: Bool {
        return switch subsystem {
        case .core(let request):
            switch request.requestType {
            case .resetSettings?: true
            case .getDeviceInfo?, .getLockState?, .lock?: false
            case nil: false
            }

        case .keymap(let request):
            switch request.requestType {
            case .setLayerBinding?, .saveChanges?, .discardChanges?,
                 .setActivePhysicalLayout?, .moveLayer?, .addLayer?,
                 .removeLayer?, .restoreLayer?, .setLayerProps?: true
            case .getKeymap?, .checkUnsavedChanges?, .getPhysicalLayouts?: false
            case nil: false
            }

        case .combos(let request):
            switch request.requestType {
            case .setCombo?, .saveChanges?, .discardChanges?,
                 .addCombo?, .removeCombo?: true
            case .getCombos?, .checkUnsavedChanges?: false
            case nil: false
            }

        case .behaviors(let request):
            switch request.requestType {
            case .setCustomBehavior?, .addCustomBehavior?, .removeCustomBehavior?,
                 .saveChanges?, .discardChanges?: true
            case .listAllBehaviors?, .getBehaviorDetails?, .getCustomBehaviors?,
                 .checkUnsavedChanges?: false
            case nil: false
            }

        case nil:
            false
        }
    }
}
