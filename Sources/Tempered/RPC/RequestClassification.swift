import SwiftProtobuf

/// Which requests the firmware treats as writes.
///
/// The lock gate lives in the client, not the UI: a write attempted while the
/// keyboard is locked is refused here, before a frame exists, so no route can
/// accidentally offer an edit the keyboard would reject. Reads — device info,
/// keymap, combos, behaviour metadata, physical layouts, the unsaved-changes
/// check — are always allowed, which is what makes the editor readable while
/// locked.
///
/// The classification is by request *tag*, from the vendored protos, not by
/// remembering which calls the UI happens to make today: a tag added to a proto
/// is either listed here as a write or it is not, and an unrecognised request
/// (no subsystem case at all) is not a write.
///
/// `core.lock` is deliberately not a write: locking the keyboard must never
/// require it to be unlocked first.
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
