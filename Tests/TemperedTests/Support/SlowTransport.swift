import Foundation
@testable import Tempered

/// A `Transport` that forwards frames unchanged but can be made slow, so a test
/// can observe a write **while it is in flight**.
///
/// A real BLE indication takes long enough that "in flight" is a visible state;
/// an in-process pipe answers in microseconds, which would make a test that
/// asserts `isWriting` a race. Delaying only the writes (and only when asked)
/// keeps the handshake fast and turns the in-flight window into something a test
/// can stand in.
final class SlowTransport: Transport, @unchecked Sendable {
    private let wrapped: any Transport
    private let lock = NSLock()
    private var delay: Duration?

    init(wrapping wrapped: any Transport) {
        self.wrapped = wrapped
    }

    var events: AsyncStream<TransportEvent> { wrapped.events }

    func write(_ frame: [UInt8]) async throws {
        let delay = lock.withLock { self.delay }
        if let delay {
            try await Task.sleep(for: delay)
        }
        try await wrapped.write(frame)
    }

    /// Makes every subsequent write take `delay` before it reaches the device.
    func setDelay(_ delay: Duration?) {
        lock.withLock { self.delay = delay }
    }
}
