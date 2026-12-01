import Foundation
@testable import Tempered

/// A `Transport` that counts the Frames a client writes, and forwards them
/// unchanged.
///
/// The point is the Keymap canvas's load discipline: one read of the device when
/// the route opens, and none afterwards — no per-frame calls, no per-layer calls.
/// A count of writes is the cheapest honest evidence of that, and it is taken at
/// the seam the app ships (the client's own transport), not from a mock of the
/// loader.
final class CountingTransport: Transport, @unchecked Sendable {
    private let wrapped: any Transport
    private let lock = NSLock()
    private var frames = 0

    init(wrapping wrapped: any Transport) {
        self.wrapped = wrapped
    }

    var events: AsyncStream<TransportEvent> { wrapped.events }

    func write(_ frame: [UInt8]) async throws {
        lock.withLock { frames += 1 }
        try await wrapped.write(frame)
    }

    /// Frames written since the last `reset()`.
    var writeCount: Int {
        lock.withLock { frames }
    }

    /// Zeroes the count — so a test can measure one operation rather than a
    /// session's whole handshake.
    func reset() {
        lock.withLock { frames = 0 }
    }
}
