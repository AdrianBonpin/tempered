/// A running Synthetic Device session: the device, its end of the in-process
/// pipe, and the end a client talks to.
///
/// This is what Demo Mode holds (ticket 08):
///
/// ```swift
/// let session = SyntheticDeviceSession(persona: .temper)
/// let client = StudioClient(transport: session.clientTransport)
/// // … the client's handshake, load and edits go over the pipe …
/// await session.simulateUnlockGesture()   // the user pressed studio_unlock
/// session.disconnect()                    // leave Demo Mode
/// ```
///
/// The session owns the pipe for as long as it lives, so **keep it**: dropping
/// it closes the link, and a client on the other end sees a dead transport
/// rather than a keyboard that quietly stopped answering.
final class SyntheticDeviceSession: Sendable {
    /// The device itself — scriptable, and the place to look for what it was
    /// asked and what it holds.
    let device: SyntheticDevice

    /// The end to hand to `StudioClient(transport:)`. It is a `Transport` like
    /// any other: nothing above it can tell an in-process pipe from a BLE link.
    let clientTransport: any Transport

    private let deviceTransport: InMemoryTransport
    private let serving: Task<Void, Never>

    init(persona: SyntheticDevicePersona = .temper) {
        let pair = InMemoryTransportPair.make()
        let device = SyntheticDevice(persona: persona)
        self.device = device
        self.clientTransport = pair.client
        self.deviceTransport = pair.device
        self.serving = Task { await device.serve(pair.device) }
    }

    /// The user performed the keyboard's `studio_unlock` gesture, as scripted by
    /// the persona.
    func simulateUnlockGesture() async {
        await device.simulateUnlockGesture()
    }

    /// Ends the link for both ends, as leaving Demo Mode does. Idempotent.
    func disconnect(_ reason: TransportDisconnectReason = .closed) {
        deviceTransport.disconnect(reason)
        serving.cancel()
    }

    deinit {
        disconnect()
    }
}
