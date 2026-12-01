import SwiftProtobuf
@testable import Tempered

/// A `Transport` a test scripts by hand: it records every Frame the client
/// writes and lets the test push whatever the "keyboard" says back, in order.
///
/// This is the ticket's scripted peer (spec seam 2 — scripted byte streams, no
/// real CoreBluetooth/IOKit). It lives in the test target rather than the app
/// module because nothing in the app replays bytes: the real transports (tickets
/// 17 and 19) own a live link, and Demo Mode's Synthetic Device (ticket 07)
/// answers requests in process. A replayer shipped in the app would be dead code
/// that could drift away from the seam it pretends to be.
///
/// Two properties make the tests deterministic without sleeping:
///
/// - `waitForWrites(_:)` suspends until the client has written that many frames,
///   so a test acts at an exact point in the conversation.
/// - Nothing is answered automatically. A reply exists only because the test
///   pushed it, so "a stalled peer" is simply a test that never pushes.
actor ScriptedTransport: Transport {
    nonisolated let events: AsyncStream<TransportEvent>
    private let inbound: AsyncStream<TransportEvent>.Continuation

    /// Every Frame the client wrote, in order — encoded exactly as it went out.
    private(set) var writtenFrames: [[UInt8]] = []

    /// The requests those frames carried, decoded, so a test can correlate by
    /// the `request_id` the client chose.
    private(set) var requests: [Zmk_Studio_Request] = []

    /// When set, `write` throws this instead of recording the frame — a wedged
    /// or failed link.
    private var writeError: (any Error)?

    private var writeWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// - Parameter connected: whether the link announces itself as up. `false`
    ///   models a transport created before the handshake finished.
    init(connected: Bool = true) {
        (events, inbound) = AsyncStream.makeStream(of: TransportEvent.self)
        if connected {
            inbound.yield(.connected)
        }
    }

    // MARK: - Transport

    func write(_ frame: [UInt8]) async throws {
        if let writeError {
            throw writeError
        }
        writtenFrames.append(frame)
        requests.append(try decodeRequest(frame))
        resumeWriteWaiters()
    }

    // MARK: - Scripting what the keyboard says

    /// Pushes one serialized response envelope to the client.
    func send(_ response: Zmk_Studio_Response) throws {
        let payload: [UInt8] = try response.serializedBytes()
        inbound.yield(.bytes(FrameCodec.encode(payload)))
    }

    /// Pushes a bare protobuf payload, already framed by the transport's codec —
    /// for asserting on decoder behaviour rather than on well-formed replies.
    func send(payload: [UInt8]) {
        inbound.yield(.bytes(FrameCodec.encode(payload)))
    }

    /// Pushes raw bytes exactly as given: a chunk boundary in the middle of a
    /// frame, garbage before a frame, or an unterminated frame.
    func send(bytes: [UInt8]) {
        inbound.yield(.bytes(bytes))
    }

    /// Ends the link, as the OS or the peer would.
    func disconnect(_ reason: TransportDisconnectReason = .linkLost) {
        inbound.yield(.disconnected(reason))
    }

    /// Makes every subsequent write fail, modelling a link that is up enough to
    /// accept a call but cannot carry a frame.
    func failWrites(with error: any Error) {
        writeError = error
    }

    // MARK: - Observing what the client wrote

    /// Suspends until the client has written at least `count` frames.
    func waitForWrites(_ count: Int) async {
        while writtenFrames.count < count {
            await withCheckedContinuation { writeWaiters.append((count, $0)) }
        }
    }

    /// The `request_id` of the request written at `index`.
    func requestID(at index: Int) -> UInt32? {
        requests.indices.contains(index) ? requests[index].requestID : nil
    }

    // MARK: - Internals

    private func decodeRequest(_ frame: [UInt8]) throws -> Zmk_Studio_Request {
        let payloads = try FrameCodec.decode(frame)
        guard let payload = payloads.first else {
            throw ScriptedTransportError.emptyFrame
        }
        return try Zmk_Studio_Request(serializedBytes: payload)
    }

    private func resumeWriteWaiters() {
        let ready = writeWaiters.filter { $0.count <= writtenFrames.count }
        writeWaiters.removeAll { $0.count <= writtenFrames.count }
        for waiter in ready {
            waiter.continuation.resume()
        }
    }
}

enum ScriptedTransportError: Error {
    /// A frame with no payload — the client wrote nothing between SOF and EOF.
    case emptyFrame
}
