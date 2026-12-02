import Foundation

/// The bounded re-read of `core.get_lock_state` that notices an unlock the
/// keyboard never announced.
///
/// The announcement is the fast path and stays it. This is the fallback for the
/// case found on the owner's keyboard (ticket 17 follow-up 1): the keyboard was
/// unlocked, a fresh handshake straight afterwards reported `Unlocked`, and the
/// live session never moved — the non-dismissable modal stood for 240 seconds and
/// the deferred Capability Probes never settled, because nothing re-read
/// `get_lock_state` on a live session.
///
/// `core.get_lock_state` is one of the three unsecured RPCs, so asking a locked
/// keyboard is legal and answers. That is what makes a poll spec-compliant rather
/// than a workaround.
///
/// This type owns only the *waiting*: one outstanding timer, armed on an injected
/// clock, and nothing else. What to ask on a tick, and whether asking makes sense
/// at all, stays with `EditorSession` (`EditorSession+LockResync.swift`), which is
/// the only thing that knows whether a session is live and a keyboard locked.
///
/// The clock is injected for the same reason `StudioClient` injects its deadline
/// clock: a poll that can only be proved by waiting a real second is a poll nobody
/// proves, and a test that sleeps is either slow or flaky.
@MainActor
final class LockResync {
    /// The clock the re-read waits on.
    private let clock: any DeadlineScheduling

    /// How long to wait between lock-state re-reads while the keyboard is locked.
    ///
    /// One second: short enough that the modal closes while the user is still
    /// looking at it, long enough that a locked session is not a busy loop. The
    /// frame is a few bytes on a link that is already up, and the poll exists only
    /// while the keyboard is locked, which is the one state in which the user is
    /// being asked to do something.
    private let interval: Duration

    /// The re-read that is waiting, if one is. `nil` means nothing is polled — the
    /// session is unlocked, or it is over, or a re-read is running right now and
    /// will re-arm itself.
    private var pending: DeadlineCancellation?

    init(clock: any DeadlineScheduling, interval: Duration) {
        self.clock = clock
        self.interval = interval
    }

    /// Arms one re-read, unless one is already waiting.
    ///
    /// `read` runs once `interval` has elapsed and is expected to re-arm (or not)
    /// through `EditorSession.resynchroniseLockState()`, which is why arming twice
    /// is refused rather than queued: one question out at a time.
    func arm(_ read: @escaping @Sendable @MainActor () async -> Void) {
        guard pending == nil else { return }
        pending = clock.arm(timeout: interval) {
            await read()
        }
    }

    /// Stops the re-read: on unlock, when the link dies, and when the session ends.
    /// Cancelling an already-fired wait is harmless, which is why every stop path
    /// can call it unconditionally.
    func disarm() {
        pending?.cancel()
        pending = nil
    }
}
