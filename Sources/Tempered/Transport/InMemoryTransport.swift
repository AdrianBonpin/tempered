import Foundation

/// Two matched `Transport`s joined by an in-process pipe: what one end writes
/// arrives, Frame for Frame, in the other end's `events`, and vice versa.
///
/// This is the byte path a Synthetic Device talks over. It exists so Demo Mode
/// uses the same seam a keyboard does: the RPC client is handed one end and
/// cannot tell it from a BLE link, and the device is handed the other and reads
/// real Frames out of a real `Transport` (spec seam 3, and the fixture for seam
/// 2). It lives in the app module rather than the test target because Demo Mode
/// ships it — unlike `ScriptedTransport`, which replays bytes a test wrote by
/// hand and therefore belongs to the tests.
///
/// ## What it does, and what it deliberately does not
///
/// - **Whole Frames, in order.** `write` receives one complete Frame and
///   delivers it as one `.bytes` event. No MTU applies in process, so there is
///   nothing to chunk, and the link never re-frames, merges or reorders: framing
///   stays in `FrameCodec`, once, exactly as the contract requires.
/// - **Both ends are up immediately.** A pair starts connected — both ends
///   receive `.connected` before any byte — because an in-process link has no
///   handshake to complete.
/// - **Disconnecting is terminal and symmetric.** One end closing ends both:
///   each side receives `.disconnected` and then its stream finishes, and a
///   later `write` throws `InMemoryTransportError.linkClosed`. Reconnecting
///   means a new pair, as the `Transport` contract says.
/// - **Bytes written before the peer reads are kept.** `AsyncStream` buffers,
///   so the device may answer before the client's pump is running and every
///   byte is still delivered, in order.
struct InMemoryTransportPair: Sendable {
    /// The end the RPC client talks to.
    let client: InMemoryTransport

    /// The end the peer — a Synthetic Device — talks to.
    let device: InMemoryTransport

    /// Builds a connected pair.
    static func make() -> InMemoryTransportPair {
        let (clientEvents, clientInbox) = AsyncStream.makeStream(of: TransportEvent.self)
        let (deviceEvents, deviceInbox) = AsyncStream.makeStream(of: TransportEvent.self)
        let link = InMemoryLink(clientInbox: clientInbox, deviceInbox: deviceInbox)

        let pair = InMemoryTransportPair(
            client: InMemoryTransport(events: clientEvents, side: .client, link: link),
            device: InMemoryTransport(events: deviceEvents, side: .device, link: link)
        )
        link.announceConnected()
        return pair
    }
}

/// One end of an `InMemoryTransportPair`.
///
/// A value, so handing it to a client and to the peer cannot share mutable
/// state: the two ends are distinct values over one link.
struct InMemoryTransport: Transport {
    /// Which end this is, which decides where a write lands.
    fileprivate enum Side: Sendable {
        case client
        case device
    }

    /// Bytes and connection-state events from the other end.
    let events: AsyncStream<TransportEvent>

    fileprivate let side: Side
    fileprivate let link: InMemoryLink

    /// Delivers one complete Frame to the other end.
    func write(_ frame: [UInt8]) async throws {
        try link.deliver(frame, from: side)
    }

    /// Ends the link for both ends, as a peer going away would. Not part of
    /// `Transport` — the client never closes its own link — so it is called by
    /// whoever owns the session: Demo Mode's teardown, or a test.
    func disconnect(_ reason: TransportDisconnectReason = .closed) {
        link.disconnect(reason)
    }
}

/// The shared pipe under a pair. Both directions are served by one lock so a
/// Frame is delivered whole and in the order it was written; `AsyncStream`
/// already buffers, so no reader ever blocks a writer.
private final class InMemoryLink: @unchecked Sendable {
    private let lock = NSLock()
    private let clientInbox: AsyncStream<TransportEvent>.Continuation
    private let deviceInbox: AsyncStream<TransportEvent>.Continuation
    private var isClosed = false

    init(
        clientInbox: AsyncStream<TransportEvent>.Continuation,
        deviceInbox: AsyncStream<TransportEvent>.Continuation
    ) {
        self.clientInbox = clientInbox
        self.deviceInbox = deviceInbox
    }

    func announceConnected() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        clientInbox.yield(.connected)
        deviceInbox.yield(.connected)
    }

    func deliver(_ frame: [UInt8], from side: InMemoryTransport.Side) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { throw InMemoryTransportError.linkClosed }
        inbox(for: side.peer).yield(.bytes(frame))
    }

    func disconnect(_ reason: TransportDisconnectReason) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        for inbox in [clientInbox, deviceInbox] {
            inbox.yield(.disconnected(reason))
            inbox.finish()
        }
    }

    private func inbox(for side: InMemoryTransport.Side) -> AsyncStream<TransportEvent>.Continuation {
        switch side {
        case .client: clientInbox
        case .device: deviceInbox
        }
    }
}

private extension InMemoryTransport.Side {
    /// Where bytes written from this end go.
    var peer: InMemoryTransport.Side {
        switch self {
        case .client: .device
        case .device: .client
        }
    }
}

/// What an in-process write can go wrong with: the link is already gone.
enum InMemoryTransportError: Error, Equatable {
    /// The link was closed — by either end — before this Frame was written.
    case linkClosed
}
