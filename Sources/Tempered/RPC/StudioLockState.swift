import SwiftProtobuf

/// Whether the keyboard will accept writes.
///
/// Derived from `core.get_lock_state` and kept current by the unsolicited
/// `core.lock_state_changed` notification, so the UI can show the lock and the
/// client can refuse writes without asking again.
///
/// A two-case type instead of the proto enum on purpose: the proto has an
/// `UNRECOGNIZED` case, and a lock state that is neither locked nor unlocked
/// must not exist in the app's model. An unrecognised value fails closed —
/// `StudioLockState.init?(proto)` returns `nil`, and the client treats "unknown"
/// as locked for writes.
enum StudioLockState: Sendable, Equatable {
    /// The keyboard refuses writes until its `studio_unlock` gesture is done.
    case locked

    /// Writes are accepted.
    case unlocked

    /// `nil` for a value this client does not understand — a newer firmware's
    /// third state. Callers fail closed.
    init?(_ proto: Zmk_Core_LockState) {
        switch proto {
        case .zmkStudioCoreLockStateLocked: self = .locked
        case .zmkStudioCoreLockStateUnlocked: self = .unlocked
        case .UNRECOGNIZED: return nil
        }
    }

    /// The wire value, for a peer that has to report the state — a Synthetic
    /// Device answering `get_lock_state`, or announcing a change.
    var proto: Zmk_Core_LockState {
        switch self {
        case .locked: .zmkStudioCoreLockStateLocked
        case .unlocked: .zmkStudioCoreLockStateUnlocked
        }
    }
}
