import Foundation
import SwiftProtobuf
@testable import Tempered

/// A `Transport` that forwards every Frame to the device beneath and **withholds the reply to
/// one chosen request** until a test releases it.
///
/// Restore Stock Settings is the one verb whose *timing* is v2 ticket 04: the device applies
/// the reset **before** it acknowledges, so parking only the acknowledgement is exactly the
/// slow ack a real keyboard produces — the state is already Stock Settings when the read-back
/// runs, and the client has not been told. Releasing it before the deadline models a slow ack;
/// firing the deadline first and releasing afterwards models the acknowledgement that arrives
/// too late for the request that asked for it.
///
/// Nothing else is touched: the handshake, the edit and the read-back all reach the real
/// Synthetic Device, so the test adds only the one thing it is about.
final class DeferredReplyTransport: Transport, @unchecked Sendable {
    /// Inbound events from the device beneath, plus the replies this wrapper released. One
    /// stream, one consumer, exactly like any other transport.
    nonisolated let events: AsyncStream<TransportEvent>

    private let wrapped: any Transport
    private let inbound: AsyncStream<TransportEvent>.Continuation
    private let shouldDefer: @Sendable (Zmk_Studio_Response) -> Bool

    private let lock = NSLock()
    private var deferred: [Zmk_Studio_Response] = []
    private var pumping: Task<Void, Never>?

    /// - Parameters:
    ///   - wrapped: the device this transport speaks to.
    ///   - shouldDefer: whether one of the device's replies is parked until `release()`. Called
    ///     for every reply the device sends; a `false` answer forwards it immediately.
    init(
        wrapping wrapped: any Transport,
        deferring shouldDefer: @escaping @Sendable (Zmk_Studio_Response) -> Bool
    ) {
        self.wrapped = wrapped
        self.shouldDefer = shouldDefer
        let (stream, continuation) = AsyncStream.makeStream(of: TransportEvent.self)
        events = stream
        inbound = continuation
        pumping = nil
        pumping = Task { [weak self] in
            await self?.forward(from: wrapped)
        }
    }

    deinit {
        pumping?.cancel()
        inbound.finish()
    }

    // MARK: - Transport

    func write(_ frame: [UInt8]) async throws {
        try await wrapped.write(frame)
    }

    // MARK: - The gate, from the test's side

    /// How many replies are parked right now — the fact a test polls for before it acts, so an
    /// ordering is proven rather than hoped for.
    var deferredCount: Int {
        lock.withLock { deferred.count }
    }

    /// Sends every parked reply now, in the order the device produced them.
    ///
    /// A released reply carries the `request_id` it always did: if its caller has already given
    /// up, the client drops it, which is exactly what a late acknowledgement must do.
    func release() {
        let parked: [Zmk_Studio_Response] = lock.withLock {
            defer { deferred.removeAll() }
            return deferred
        }
        for response in parked {
            guard let payload: [UInt8] = try? response.serializedBytes() else { continue }
            inbound.yield(.bytes(FrameCodec.encode(payload)))
        }
    }

    // MARK: - Internals

    private func forward(from wrapped: any Transport) async {
        for await event in wrapped.events {
            guard case .bytes(let bytes) = event else {
                inbound.yield(event)
                continue
            }
            // The in-process pipe delivers one Frame per event, so one reply is one decision.
            guard let payload = (try? FrameCodec.decode(bytes))?.first,
                  let response = try? Zmk_Studio_Response(serializedBytes: payload),
                  shouldDefer(response)
            else {
                inbound.yield(.bytes(bytes))
                continue
            }
            lock.withLock { deferred.append(response) }
        }
        inbound.finish()
    }
}

// MARK: - The replies a reset test scripts

extension Zmk_Studio_Response {
    /// Whether this is a `zmk.meta.no_response` acknowledgement — the reply
    /// `core.reset_settings` answers with, because the proto has no reset response message.
    var isResetAcknowledgement: Bool {
        guard case .requestResponse(let reply) = type,
              case .meta(let meta) = reply.subsystem,
              case .noResponse = meta.responseType
        else {
            return false
        }
        return true
    }

    /// Whether this is a `keymap.get_keymap` reply — the first read of the reset's read-back.
    var isKeymapDocumentReply: Bool {
        guard case .requestResponse(let reply) = type,
              case .keymap(let keymap) = reply.subsystem,
              case .getKeymap = keymap.responseType
        else {
            return false
        }
        return true
    }
}

extension Zmk_Studio_Request {
    /// Whether this request is one `keymap.check_unsaved_changes` — the keyboard's own word on
    /// whether its RAM is ahead of its NVS.
    var isKeymapUnsavedChangesCheck: Bool {
        guard case .keymap(let keymap) = subsystem,
              case .checkUnsavedChanges? = keymap.requestType
        else {
            return false
        }
        return true
    }
}

/// A one-way flag a `@Sendable` transport closure can read, so a test can script "defer the ack,
/// then defer the read-back's first reply" without capturing mutable state in the closure.
final class TestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() {
        lock.withLock { value = true }
    }
}
