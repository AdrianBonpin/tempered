import SwiftProtobuf
@testable import Tempered

/// A `Transport` that lets a test answer one request itself while every other
/// request still reaches the device underneath.
///
/// It exists for the **shape of a refusal** on real firmware.
/// `keymap.set_layer_binding` answers with an enum result —
/// `SET_LAYER_BINDING_RESP_INVALID_PARAMETERS` — never with a meta error, and
/// the Synthetic Temper has no way to say that: it refuses an impossible
/// location and an unknown behaviour, and accepts any parameter at all. So a
/// test that wants to pin "the client shows a refusal when the keyboard really
/// refuses" has to supply that answer, and this wrapper is the smallest way to
/// supply exactly that one and nothing else.
///
/// Everything an unanswered request needs — the handshake, the keymap, the
/// behaviour metadata — comes from the device beneath, so a test writes only the
/// answer it is about.
final class InterceptingTransport: Transport, @unchecked Sendable {
    /// Inbound events from the device beneath, plus the answers this wrapper
    /// injected. One stream, one consumer, exactly like any other transport.
    let events: AsyncStream<TransportEvent>

    private let wrapped: any Transport
    private let inbound: AsyncStream<TransportEvent>.Continuation
    private let answer: @Sendable (Zmk_Studio_Request) -> Zmk_Studio_Response?
    private let pumping: Task<Void, Never>

    /// - Parameters:
    ///   - wrapped: the device this transport speaks to.
    ///   - answer: called for every frame the client writes. Returning a response
    ///     sends it to the client **instead of** forwarding the frame; returning
    ///     `nil` forwards the frame as usual.
    init(
        wrapping wrapped: any Transport,
        answering answer: @escaping @Sendable (Zmk_Studio_Request) -> Zmk_Studio_Response?
    ) {
        self.wrapped = wrapped
        self.answer = answer
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        events = stream
        inbound = continuation
        pumping = Task {
            for await event in wrapped.events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    deinit {
        pumping.cancel()
        inbound.finish()
    }

    // MARK: - Transport

    func write(_ frame: [UInt8]) async throws {
        if let request = Self.request(in: frame), let response = answer(request) {
            let payload: [UInt8] = try response.serializedBytes()
            inbound.yield(.bytes(FrameCodec.encode(payload)))
            return
        }
        try await wrapped.write(frame)
    }

    /// The request a frame carries, or `nil` for bytes this client did not frame.
    private static func request(in frame: [UInt8]) -> Zmk_Studio_Request? {
        guard let payload = (try? FrameCodec.decode(frame))?.first else { return nil }
        return try? Zmk_Studio_Request(serializedBytes: payload)
    }
}

// MARK: - The answers a test scripts

extension Zmk_Studio_Request {
    /// Whether this request is one `keymap.set_layer_binding`.
    var isSetLayerBinding: Bool {
        guard case .keymap(let keymap) = subsystem, case .setLayerBinding? = keymap.requestType else {
            return false
        }
        return true
    }
}

extension Zmk_Studio_Response {
    /// How real firmware answers one binding write: the enum result the protocol
    /// defines, carrying this request's id. Never a meta error, which is why the
    /// client maps it to its own sentence rather than to a transport failure.
    static func setLayerBinding(
        requestID: UInt32,
        _ result: Zmk_Keymap_SetLayerBindingResponse
    ) -> Self {
        StudioReply.keymap(requestID, .with { $0.setLayerBinding = result })
    }
}
