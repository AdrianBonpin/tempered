// MARK: - Behaviour metadata

/// The three facts a session publishes about the keyboard's behaviour metadata,
/// read through to the loader that owns them (`BehaviourMetadataLoader`), and the
/// one read that publishes them.
///
/// The names are the session's because the shell reads them from the session: the
/// canvas's keycap labels, the Behaviour Picker and the Combos route's form all key
/// off `behaviourCatalog` and `behaviourGeneration`, and the Keymap route says
/// `behaviourCatalogFailure` beside the `#id` labels it leaves behind.
extension EditorSession {
    /// The behaviour metadata this session read: every behaviour the keyboard
    /// described, with the parameter schemas the Behaviour Picker's editors are
    /// generated from.
    ///
    /// Session state, read **once**, by the handshake (`begin`) — the canvas labels,
    /// the picker and the Combos route's form are three readers of one catalogue, and
    /// each used to fetch it (`ticket 10` follow-up). `nil` until the read lands, and
    /// after a session ends: a route that asks before then draws `#id` labels, which is
    /// the same degradation a keyboard that describes nothing gets.
    var behaviourCatalog: BehaviourCatalog? { behaviourMetadata.catalog }

    /// Why the catalogue is absent or incomplete, when the keyboard would not describe
    /// its behaviours.
    ///
    /// Typed and published rather than swallowed, because an empty catalogue has no
    /// other symptom: every keycap keeps saying `#id` and the Behaviour Picker lists
    /// nothing, which reads as a keyboard with no behaviours instead of as a read that
    /// did not land (`KeymapRouteView` says so beside the labels). Cleared by the read
    /// that succeeds — the unlock path re-reads it, because `list_all_behaviors` is a
    /// **secured** handler and a locked keyboard answers `UNLOCK_REQUIRED`.
    var behaviourCatalogFailure: StudioError? { behaviourMetadata.failure }

    /// Moves once per behaviour-metadata read — the "the catalogue changed" fact a
    /// route applies the late arrival on.
    ///
    /// Separate from `documentGeneration` on purpose: that one means "the document on
    /// screen is not the keyboard's state" and re-reads the keymap, which is exactly the
    /// wait this must not impose on the canvas. A route keys a second `.task` on this one
    /// and only applies the metadata.
    var behaviourGeneration: Int { behaviourMetadata.generation }

    /// Reads the keyboard's behaviour catalogue, once per session.
    ///
    /// Called at the end of `begin` — after the session is live — and again after an
    /// unlock settles, because the two halves of this read are gated differently
    /// (`BehaviourMetadataLoader`). The session is the only thing that knows whether
    /// it is still live and who its client is, so the guard and the commit are here;
    /// the read and the published facts are the loader's.
    ///
    /// A refusal is published, never dropped: `behaviourCatalogFailure` is what the
    /// Keymap route shows, and the next successful read clears it.
    ///
    /// The last word is the liveness check, and it has to be the last word: this read is
    /// the handshake's longest and a session can end in the middle of it. Checked once
    /// before the `await` it only proves the session was live when the read started —
    /// and by the time the answer lands, `tearDownLink()` has cleared the catalogue and
    /// the failure for a session that is over. A completion that wrote them back would
    /// republish a catalogue for a keyboard that is no longer there, and bump
    /// `behaviourGeneration` for a route that has nothing to apply it to.
    func loadBehaviourMetadata() async {
        guard let client, phase == .connected else { return }
        let read = await BehaviourMetadataLoader.read(using: client)
        guard phase == .connected else { return }
        behaviourMetadata.apply(read)
    }
}
