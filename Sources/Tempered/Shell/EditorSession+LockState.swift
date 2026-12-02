// MARK: - What a lock state means

/// Applying the keyboard's lock state — however the session learned it — and
/// settling what a locked keyboard deferred.
///
/// A file of its own because it is one reason to change: what `Locked` and
/// `Unlocked` mean for this app, and what an unlock has to settle before the routes
/// that unlock opens are allowed to load. The announcement, the poll, the handshake
/// and a refusal that named the lock all converge here; none of them decides
/// anything for itself.
extension EditorSession {
    /// Applies the keyboard's lock state — from an announcement, from a re-read,
    /// from the handshake, or from a refusal that named the lock. The one place
    /// that decides what a lock state means.
    func applyLockState(_ state: StudioLockState) {
        // Read before the assignment: an unlock is a *transition*, and a repeated
        // `.unlocked` — the announcement, then the poll's re-read of the same
        // answer — is not a second one. One unlock is one reload.
        let wasReadable = !isLocked
        lockState = state
        // …and the one place that decides whether the state is re-read: a locked
        // keyboard is, an unlocked one is not. A keyboard that locks itself
        // mid-session therefore starts being polled, with no extra wiring.
        if state == .unlocked {
            disarmLockResync()
        } else {
            armLockResync()
        }
        guard state == .unlocked, !wasReadable else { return }
        // Not awaited here: this runs inside the lock-state stream, and probing
        // is a conversation of its own whose replies arrive on the client's
        // pump. Blocking the stream on it would delay every later lock change.
        Task {
            await self.settleDeferredProbes()
            // The behaviour metadata is the other read a lock refuses, and it is not a
            // capability: nothing probes for it, so this is the only place that asks
            // again. Only when the first read did not land — a catalogue in hand still
            // describes the same keyboard.
            if self.behaviourCatalogFailure != nil {
                await self.loadBehaviourMetadata()
            }
            // After the probes, never before: a route this unlock opens (Combos,
            // Behaviours) must have its capabilities in hand when the load keyed
            // on the bump runs.
            self.bumpDocumentGeneration()
        }
    }

    /// Settles the Capability Probes a **locked** keyboard deferred.
    ///
    /// This is the gap the lock fix left open: `StudioClient` records the
    /// deferral, and without this call nothing ever asked again, so a real
    /// keyboard that was locked at connect kept its Combos and Behaviours routes
    /// at "Not confirmed" for the whole session.
    ///
    /// Idempotent by construction: `probeDeferredCapabilities()` asks only for
    /// what is still waiting, and a no-op when nothing is. A probe that fails for
    /// a reason the client does not treat as a verdict leaves the capability
    /// deferred — the route stays visibly "Not confirmed" rather than silently
    /// closing — and the next unlock tries again.
    private func settleDeferredProbes() async {
        guard let client, capabilities.awaitsUnlock else { return }
        guard let probed = try? await client.probeDeferredCapabilities() else { return }
        capabilities = probed
    }
}
