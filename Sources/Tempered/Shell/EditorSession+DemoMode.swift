// MARK: - Demo Mode

/// Starting Demo Mode, and the one gesture a Synthetic Device cannot perform for
/// itself.
///
/// A file of its own because Demo Mode is one reason to change — what the personas
/// are (`DemoMode.swift`), how a demo session starts, and the stand-in for
/// `&studio_unlock` — and it is a different reason from "a keyboard over a cable".
/// The session is otherwise transport-blind: `startDemo` is one call into the same
/// connect sequence a BLE or serial keyboard gets, which is what keeps the two in
/// step.
extension EditorSession {
    /// Starts Demo Mode against `option`'s Synthetic Device: device info, lock
    /// state, then the connect-time Capability Probe — the same handshake a real
    /// keyboard gets.
    func startDemo(_ option: DemoDeviceOption) async {
        await start(.demo(option))
    }

    /// The `studio_unlock` gesture, performed on the synthetic device.
    ///
    /// On real hardware the user presses the key bound to `&studio_unlock`; in
    /// Demo Mode there is no keyboard to press, so the modal offers the gesture
    /// itself (honestly labelled). The device announces the change, the client
    /// publishes it, and the session's lock observer applies it here — including
    /// settling whatever the connected keyboard deferred while it was locked.
    ///
    /// The re-read afterwards is deliberate redundancy: the announcement is the
    /// path the app relies on, and a lock state that never arrived must not leave
    /// the non-dismissable modal stuck over a session that is in fact editable.
    /// It goes through `resynchroniseLockState()` rather than re-reading here, so
    /// the demo gesture and the hardware poll are one routine: a demo and a real
    /// keyboard cannot end up disagreeing about what an unlock means.
    func runSyntheticUnlock() async {
        guard let synthetic else { return }
        await synthetic.simulateUnlockGesture()
        await resynchroniseLockState()
    }
}
