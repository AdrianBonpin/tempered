import SwiftProtobuf

/// The Synthetic Device: an in-process peer that answers the ZMK Studio RPC
/// surface, modelling a Temper.
///
/// It is the other half of a `Transport` pair — a real peer, not a mock of the
/// client's internals. It decodes the same Frames a keyboard would receive,
/// answers them from `SyntheticDeviceState`, and writes whole Frames back, so the
/// RPC client under test is talking to something shaped like firmware (spec seam
/// 3). Demo Mode (ticket 08) drives the same object; nothing here knows it is
/// being tested.
///
/// ## Serving
///
/// `serve(_:)` is the device's only reader: it consumes one `Transport`'s events
/// until the link closes, exactly as the client does on its side. Because it is
/// an actor, requests are answered one at a time; because writes go out through a
/// `nonisolated` helper, a write in progress never blocks a scripted gesture.
///
/// ## Scripting
///
/// The protocol has no "unlock" request: `studio_unlock` is a key on the
/// keyboard, and the keyboard announces the result. That is why the device offers
/// `simulateUnlockGesture()` — pressing the key, as a persona script would — and
/// why the effect reaches the client as a `lock_state_changed` notification
/// rather than as a reply.
actor SyntheticDevice {
    private var state: SyntheticDeviceState

    /// The end of the wire replies go out on. Set by `serve`, cleared when the
    /// link closes: a notification nobody could receive is not queued.
    private var outbound: (any Transport)?

    /// The requests answered so far, oldest first — bounded diagnostics, and the
    /// evidence a test uses to say "this write never reached the device".
    private var log: [Zmk_Studio_Request] = []

    /// How many requests the log keeps before dropping the oldest.
    private static let logLimit = 512

    init(persona: SyntheticDevicePersona = .temper) {
        state = SyntheticDeviceState(persona: persona)
    }

    /// The persona this device is running.
    var persona: SyntheticDevicePersona { state.persona }

    /// Whether the keyboard will accept writes, as the device knows it.
    var lockState: StudioLockState { state.lockState }

    /// The keymap the device currently holds.
    var keymap: Zmk_Keymap_Keymap { state.keymap() }

    /// The requests answered so far, in arrival order.
    var requestLog: [Zmk_Studio_Request] { log }

    // MARK: - Answering

    /// Answers one request payload — the bytes between a Frame's delimiters — and
    /// returns the envelopes to send, in order.
    ///
    /// Payloads that are not a `zmk.studio.Request` cannot be correlated with
    /// anything, because the `request_id` was in the bytes that failed to parse;
    /// the refusal therefore carries id 0 and the device stays synchronised.
    func receive(_ payload: [UInt8]) -> [Zmk_Studio_Response] {
        guard let request = try? Zmk_Studio_Request(serializedBytes: payload) else {
            return [StudioReply.decodeFailure()]
        }
        record(request)
        return state.respond(to: request)
    }

    /// The user performed the keyboard's `studio_unlock` gesture. The device
    /// flips its lock state and announces it, which is the only way a client
    /// learns the keyboard is open.
    func simulateUnlockGesture() async {
        await send(state.applyUnlockGesture())
    }

    // MARK: - Serving a transport

    /// Reads Frames from `transport` and answers them until the link closes.
    ///
    /// A malformed Frame is dropped and the decoder resynchronises: one bad frame
    /// is not a reason to stop being a keyboard, and the firmware's framing layer
    /// behaves the same way.
    func serve(_ transport: any Transport) async {
        outbound = transport
        var decoder = FrameDecoder()

        for await event in transport.events {
            switch event {
            case .connected:
                break

            case .disconnected:
                outbound = nil
                return

            case .bytes(let bytes):
                for case .frame(let payload) in decoder.feed(bytes) {
                    await Self.write(receive(payload), to: transport)
                }
            }
        }

        // The stream finished without a goodbye: the link is gone all the same.
        outbound = nil
    }

    /// Writes scripted, unsolicited envelopes — the unlock announcement, today —
    /// on the same wire replies use.
    private func send(_ responses: [Zmk_Studio_Response]) async {
        guard let outbound else { return }
        await Self.write(responses, to: outbound)
    }

    /// `nonisolated` so a write never holds the actor: the device stays able to
    /// answer a scripted gesture while a reply is on its way out.
    private nonisolated static func write(
        _ responses: [Zmk_Studio_Response],
        to transport: any Transport
    ) async {
        for response in responses {
            guard let payload: [UInt8] = try? response.serializedBytes() else { continue }
            do {
                try await transport.write(FrameCodec.encode(payload))
            } catch {
                // The link died mid-reply. The serve loop's next event will say
                // so; there is nothing to report from here.
                return
            }
        }
    }

    private func record(_ request: Zmk_Studio_Request) {
        log.append(request)
        if log.count > Self.logLimit {
            log.removeFirst(log.count - Self.logLimit)
        }
    }
}
