/// A **Transport**: the byte path between Tempered and one keyboard — BLE GATT
/// or USB CDC-ACM serial in the app, in process for a synthetic peer — carrying
/// **Frames**.
///
/// The seam exists so the RPC client never learns what the link is (spec seam
/// 2): it talks only to this protocol, which is why a scripted byte stream can
/// drive the whole conversation in tests while the real CoreBluetooth and IOKit
/// implementations (tickets 17 and 19) plug in behind the same contract.
///
/// ## Contract
///
/// - **Writes carry whole Frames.** `write` receives one complete, already
///   encoded Frame (SOF … EOF). A transport may split it into whatever chunks
///   its link requires — a BLE write must stay within `ATT_MTU − 3` — but it
///   must never re-frame, reorder or merge frames. Framing lives in
///   `FrameCodec` once, shared by every transport.
/// - **The client serialises its writes.** The RPC client has a single writer,
///   so at most one `write` is in flight per transport; an implementation does
///   not have to defend against interleaved frames.
/// - **Inbound is one stream, one consumer.** `events` is the single
///   `AsyncStream` the RPC client pumps. Bytes arrive in the order the peer sent
///   them, chunked arbitrarily: a chunk boundary may fall anywhere, including
///   between an ESC and the byte it escapes. The stream finishing means the link
///   is gone.
/// - **Connection state is an event, not a property.** A transport starts at or
///   before `connected`; `disconnected` is terminal for that instance and is
///   followed by the stream finishing. Reconnecting means a new `Transport`.
///
/// A transport is `Sendable`: the stream is created once on the transport's own
/// executor and both members are safe to use from any task.
protocol Transport: Sendable {
    /// Bytes and connection-state events from the keyboard, in arrival order.
    ///
    /// Single-consumer by design: two readers would split one conversation.
    var events: AsyncStream<TransportEvent> { get }

    /// Writes one complete Frame. See the contract above.
    func write(_ frame: [UInt8]) async throws
}

/// One thing a `Transport` learned: bytes, or a change in the link's state.
enum TransportEvent: Sendable, Equatable {
    /// A run of bytes exactly as they arrived. Chunk boundaries carry no meaning
    /// for the frame layer: a Frame may span any number of these.
    case bytes([UInt8])

    /// The link is up and bytes can be written.
    case connected

    /// The link is gone. No bytes follow, and requests in flight will not be
    /// answered.
    case disconnected(TransportDisconnectReason)
}

/// Why a `Transport` stopped.
enum TransportDisconnectReason: Sendable, Equatable {
    /// The peer or the OS ended the link: a keyboard going out of range, a USB
    /// cable pulled. Expected in normal use, not an error.
    case linkLost

    /// The link closed cleanly — either side's deliberate teardown.
    case closed

    /// The transport itself failed: a write or read error from the OS.
    case transportFailure
}
