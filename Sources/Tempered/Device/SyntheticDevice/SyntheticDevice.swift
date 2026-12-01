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
///
/// ## Nothing the device emits is silently discarded
///
/// The device can act before the serve loop is pumping: Demo Mode's unlock
/// button, or a persona script that presses `studio_unlock` the instant the
/// session exists. So the outbox below exists from construction, before there is
/// any wire: an announcement made while the link is not yet attached is
/// **buffered, in order, and flushed by `serve`** rather than dropped. The
/// invariant is
///
/// > every envelope the device produces is either delivered or counted;
/// > it is never silently discarded.
///
/// The only case that cannot be delivered is a link that has already closed, and
/// that is counted in `undeliveredResponses` — which is zero in a healthy
/// session. This is not a test-only concern: a dropped `lock_state_changed`
/// leaves a client showing a keyboard as locked after the user unlocked it, and
/// a client *waiting* for that notification looks exactly like one still waiting.
actor SyntheticDevice {
    private var state: SyntheticDeviceState

    /// Where the device's envelopes wait their turn, oldest first.
    ///
    /// It exists from construction, which is the whole point: `serve` cannot run
    /// at construction time (the session starts it in a task), so without a queue
    /// an announcement emitted first would have nowhere to go. Replies join it
    /// too, so the outbound wire carries one ordered stream rather than two.
    private var outbox: [Zmk_Studio_Response] = []

    /// One drainer at a time, so envelopes reach the wire in the order they were
    /// produced even while a write is in flight.
    private var isDrainingOutbox = false

    /// The wire, once `serve` has attached one.
    private var link: Link = .unattached

    /// How many envelopes never reached a wire because the link had already
    /// closed. Zero in a healthy session; a non-zero value names a real loss
    /// instead of hiding it.
    private(set) var undeliveredResponses = 0

    /// The device's relationship to a wire. "Not attached yet" and "closed" are
    /// different states, and conflating them is what lost notifications: the
    /// first queues, the second cannot deliver at all.
    private enum Link {
        case unattached
        case open(any Transport)
        case closed
    }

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

    /// The combos the device currently holds, by slot index.
    ///
    /// Sparse: a missing index is an empty slot. This is the device's own state,
    /// for asserting what a write did without asking it again over the wire.
    var combos: [UInt32: Zmk_Combos_Combo] { state.combos }

    /// The twelve-slot runtime-behaviour pool, claimed and unclaimed alike.
    var customBehaviours: [TemperCustomBehaviourSlot] { state.customBehaviourPool }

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
    ///
    /// Announcing before the serve loop is ready is allowed and does not lose
    /// the notification: the envelope is queued and flushed when the wire
    /// arrives.
    func simulateUnlockGesture() async {
        enqueue(state.applyUnlockGesture())
        await drainOutbox()
    }

    // MARK: - Serving a transport

    /// Reads Frames from `transport` and answers them until the link closes.
    ///
    /// A malformed Frame is dropped and the decoder resynchronises: one bad frame
    /// is not a reason to stop being a keyboard, and the firmware's framing layer
    /// behaves the same way.
    ///
    /// One reader and one writer per device: a second `serve` would put two loops
    /// on one link and answer every request twice, so it is refused.
    func serve(_ transport: any Transport) async {
        guard case .unattached = link else { return }
        link = .open(transport)

        // Anything the persona scripted before this loop was pumping goes out
        // first, in the order it was emitted, so the client sees the device's
        // history as it happened rather than as the loop happened to start.
        await drainOutbox()

        var decoder = FrameDecoder()

        for await event in transport.events {
            switch event {
            case .connected:
                break

            case .disconnected:
                closeLink()
                return

            case .bytes(let bytes):
                for case .frame(let payload) in decoder.feed(bytes) {
                    enqueue(receive(payload))
                    await drainOutbox()
                }
            }
        }

        // The stream finished without a goodbye: the link is gone all the same.
        closeLink()
    }

    /// Marks the wire gone and counts whatever never made it, because an
    /// envelope queued for a closed link is a loss the session should be able to
    /// name rather than infer.
    private func closeLink() {
        link = .closed
        guard !outbox.isEmpty else { return }
        undeliveredResponses += outbox.count
        outbox.removeAll()
    }

    /// Puts envelopes in the queue, or counts them if there is no link left to
    /// put them on.
    private func enqueue(_ responses: [Zmk_Studio_Response]) {
        guard !responses.isEmpty else { return }
        if case .closed = link {
            undeliveredResponses += responses.count
            return
        }
        outbox.append(contentsOf: responses)
    }

    /// Writes queued envelopes, oldest first, on the open link.
    private func drainOutbox() async {
        guard !isDrainingOutbox, case .open(let transport) = link else { return }
        isDrainingOutbox = true
        defer { isDrainingOutbox = false }

        while let response = outbox.first {
            outbox.removeFirst()
            guard await Self.write(response, to: transport) else {
                // The link died mid-write. What is still queued belongs to a link
                // that is gone, so it is counted rather than deleted quietly.
                undeliveredResponses += 1 + outbox.count
                outbox.removeAll()
                return
            }
        }
    }

    /// `nonisolated` so a write never holds the actor: the device stays able to
    /// answer a scripted gesture while a reply is on its way out. Returns whether
    /// the envelope reached the wire.
    private nonisolated static func write(
        _ response: Zmk_Studio_Response,
        to transport: any Transport
    ) async -> Bool {
        // A message that will not encode is not a link failure, and the generated
        // messages always encode; there is nothing here for the wire to carry.
        guard let payload: [UInt8] = try? response.serializedBytes() else { return true }
        do {
            try await transport.write(FrameCodec.encode(payload))
            return true
        } catch {
            // The link died mid-write. The serve loop's next event will say so;
            // the caller counts the loss.
            return false
        }
    }

    private func record(_ request: Zmk_Studio_Request) {
        log.append(request)
        if log.count > Self.logLimit {
            log.removeFirst(log.count - Self.logLimit)
        }
    }
}
