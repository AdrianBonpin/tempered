import SwiftProtobuf

/// An unsolicited message from the keyboard, pumped as it lands.
///
/// Notifications arrive on the same byte path as replies, at any moment —
/// including between a request and its answer — so the client pumps them
/// separately from correlation (see `StudioClient`) and republishes the ones the
/// UI cares about here, as typed values rather than protobuf envelopes.
enum StudioNotification: Sendable, Equatable {
    /// The keyboard's lock flipped: the user did the unlock gesture, or the
    /// keyboard locked itself.
    case lockStateChanged(StudioLockState)

    /// A subsystem's edits moved in or out of **Unsaved Changes** — live in
    /// firmware RAM, not yet in NVS. The UI's Save indicator keys off this
    /// rather than polling `check_unsaved_changes`.
    case unsavedChangesChanged(StudioSubsystem, hasUnsavedChanges: Bool)
}

/// The three editable subsystems, named as the app's routes are.
enum StudioSubsystem: Sendable, Equatable, CaseIterable {
    case keymap
    case combos
    case behaviors
}
