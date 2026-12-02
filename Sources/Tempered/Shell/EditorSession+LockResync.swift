// MARK: - Noticing an unlock the keyboard never announced

/// The **poll** half of the two ways an unlock is noticed: the re-read itself, and
/// the two arming rules that decide when one is waiting.
///
/// A file of its own because this is one reason to change — "a locked keyboard is
/// asked again, on this interval, until it answers" — and it is the only reason.
/// The state it needs (`phase`, `client`, `isLocked`) it reads; the one thing it
/// owns is the wait, which `LockResync` holds for it.
extension EditorSession {
    /// Re-reads the keyboard's lock state and applies it exactly as an
    /// announcement is applied.
    ///
    /// The announcement is the fast path and stays it. This is the fallback for
    /// the case found on the owner's keyboard (ticket 17 follow-up 1): the
    /// keyboard was unlocked, a fresh handshake straight afterwards reported
    /// `Unlocked`, and the live session never moved — the non-dismissable modal
    /// stood for 240 seconds and the deferred Capability Probes never settled,
    /// because nothing re-read `get_lock_state` on a live session.
    ///
    /// `core.get_lock_state` is one of the three unsecured RPCs, so asking a
    /// locked keyboard is legal and answers. That is what makes a poll
    /// spec-compliant rather than a workaround.
    ///
    /// - Only while locked. Nothing is asked of an unlocked session: there is
    ///   nothing to learn and no modal to close.
    /// - The answer goes through `applyLockState`, so an unlock closes the modal
    ///   *and* settles the deferred probes through the same path the notification
    ///   uses.
    /// - A read that fails changes nothing. The session keeps failing closed on
    ///   "unknown means locked", and the poll continues: it never infers
    ///   `unlocked` from silence.
    func resynchroniseLockState() async {
        // Whatever was waiting is superseded by this read; the arming at the end
        // decides what happens next.
        disarmLockResync()
        guard phase == .connected, isLocked, let client else { return }
        if let state = try? await client.getLockState() {
            applyLockState(state)
        }
        // Re-armed on the same terms it was disarmed by: still locked (or still
        // unknown, which fails closed) and still live. An unlock has already
        // disarmed it from `applyLockState`, so this is a no-op by then.
        armLockResync()
    }

    /// Arms one re-read, if a session is live, the keyboard is locked and nothing
    /// is already waiting.
    func armLockResync() {
        guard phase == .connected, client != nil, isLocked else { return }
        lockResync.arm { [weak self] in
            await self?.resynchroniseLockState()
        }
    }

    /// Stops the re-read: on unlock, when the link dies, and when the session
    /// ends. Cancelling an already-fired wait is harmless, which is why every
    /// stop path can call it unconditionally.
    func disarmLockResync() {
        lockResync.disarm()
    }
}
