import Foundation
import SwiftProtobuf
@testable import Tempered

/// A `Transport` that parks one chosen request at the gate until a test opens it,
/// so "the device has not answered yet" is a state a test can stand in.
///
/// It exists for exactly one interleaving, and that interleaving is the reason the
/// fix behind it exists: the session's behaviour-metadata read is the handshake's
/// last step, and a route's `.task` starts at nearly the same moment, so a catalogue
/// can land **while `KeymapModel.load` / `CombosModel.load` is awaiting
/// `keymap.get_keymap`**. Whether the read or the keymap wins is a race, and a race
/// needs the losing order constructed on purpose rather than hoped for
/// (`fix: keep a catalogue that lands during a route's first load`).
///
/// Holding the **write** rather than the reply is the smallest way to express it:
/// the request never reaches the device (which is answering in microseconds, not
/// slowly), so the model is genuinely suspended in `KeymapLoader.loadKeymap` with no
/// document — which is the state the fix is about. A transport that delayed the
/// reply would leave a document-less model too, but only for as long as a real sleep,
/// which this suite does not do.
///
/// One request at a time: the client has a single writer, so the gate has one held
/// write while it is closed. Nothing is held after `release()` — a second read of the
/// same tag goes straight through, which keeps a test from turning a reload into a
/// hang.
final class HoldingTransport: Transport, @unchecked Sendable {
    private let wrapped: any Transport
    private let holds: @Sendable (Zmk_Studio_Request) -> Bool

    private let lock = NSLock()
    private var isOpen = false
    private var held = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - wrapped: the device this transport speaks to.
    ///   - holds: whether a request is parked until `release()`. Called for every
    ///     frame the client writes; a `false` answer forwards the frame immediately.
    init(
        wrapping wrapped: any Transport,
        holding holds: @escaping @Sendable (Zmk_Studio_Request) -> Bool
    ) {
        self.wrapped = wrapped
        self.holds = holds
    }

    var events: AsyncStream<TransportEvent> { wrapped.events }

    // MARK: - Transport

    func write(_ frame: [UInt8]) async throws {
        if let request = Self.request(in: frame), holds(request) {
            await hold()
        }
        try await wrapped.write(frame)
    }

    // MARK: - The gate, from the test's side

    /// How many writes are parked right now — the fact a test polls for before it
    /// applies the catalogue, so the ordering is proven rather than assumed.
    var heldCount: Int {
        lock.withLock { held }
    }

    /// Opens the gate: every parked write reaches the device, and later ones are not
    /// held at all.
    func release() {
        let parked: [CheckedContinuation<Void, Never>] = lock.withLock {
            isOpen = true
            held = 0
            defer { waiters.removeAll() }
            return waiters
        }
        for waiter in parked {
            waiter.resume()
        }
    }

    // MARK: - Internals

    private func hold() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyOpen: Bool = lock.withLock {
                guard !isOpen else { return true }
                held += 1
                waiters.append(continuation)
                return false
            }
            // Resumed outside the lock, and only once: `release()` owns every
            // continuation that was parked.
            if alreadyOpen {
                continuation.resume()
            }
        }
    }

    private static func request(in frame: [UInt8]) -> Zmk_Studio_Request? {
        guard let payload = (try? FrameCodec.decode(frame))?.first else { return nil }
        return try? Zmk_Studio_Request(serializedBytes: payload)
    }
}

// MARK: - The request a route's load waits on

extension Zmk_Studio_Request {
    /// Whether this request is one `keymap.get_keymap` — the read a route's first
    /// load is suspended in while the session's catalogue can arrive.
    var isGetKeymap: Bool {
        guard case .keymap(let keymap) = subsystem, case .getKeymap? = keymap.requestType else {
            return false
        }
        return true
    }

    /// Whether this request is one `behaviors.list_all_behaviors` — the first write of the
    /// session's behaviour-metadata read, which is the handshake step a session can be left
    /// in the middle of.
    var isListAllBehaviors: Bool {
        guard case .behaviors(let behaviors) = subsystem, case .listAllBehaviors? = behaviors.requestType else {
            return false
        }
        return true
    }
}
