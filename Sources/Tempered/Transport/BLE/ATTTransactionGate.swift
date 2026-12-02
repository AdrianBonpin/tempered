import Foundation

/// One ATT transaction at a time on a link.
///
/// A BLE link has a single ATT bearer, and two things ride it: the Studio channel's
/// Frame writes (and the indications that answer them) and — in this app — a Battery
/// Service read. CoreBluetooth queues GATT transactions per peripheral on its own, but
/// queueing is the OS's business and not a guarantee the app can point at: a battery
/// read issued between two Frame chunks would put the wire order at the mercy of the
/// system, and the RPC client's correlation assumes it is in control of the link.
///
/// So the transport takes this gate around **each chunk write** and around **a whole
/// battery read**: no Frame write is in flight while the battery is enumerated or a
/// level is read, and no battery read is in flight while a Frame is written. Strict
/// FIFO, so a Frame that queued first is not overtaken, and a read that throws gives
/// the slot back.
///
/// It is a plain value-free Swift concurrency object, which is the point: the
/// sequencing rule the ticket asks to be "explicit and testable rather than incidental"
/// is a type with its own tests (`ATTTransactionGateTests`), not a comment on a
/// delegate callback.
final class ATTTransactionGate: @unchecked Sendable {
    private let lock = NSLock()

    /// Whether some transaction holds the slot. A handed-off slot stays held, so a
    /// new arrival cannot slip in between a release and its waiter's wake-up.
    private var isHeld = false

    private var waiters: [CheckedContinuation<Void, Never>] = []

    init() {}

    /// Runs `body` with the slot held, waiting for it if another transaction holds it.
    ///
    /// The slot is released however `body` ends, including by throwing — a refused
    /// Frame write must not wedge the link.
    func withExclusive<T>(_ body: () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await body()
    }

    private func acquire() async {
        if takeSlotIfFree() { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if waitInLine(continuation) { continuation.resume() }
        }
    }

    private func release() {
        if let next = handOffSlot() { next.resume() }
    }

    // The critical sections are synchronous helpers on purpose: `NSLock` is
    // unavailable in an async context, and a lock held across an `await` would be a
    // different (and much worse) guarantee than the one this type makes. Each helper
    // takes the lock, reads or writes one field, and lets go.

    private func takeSlotIfFree() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isHeld else { return false }
        isHeld = true
        return true
    }

    /// Queues the waiter, or reports that the slot was free after all — a release can
    /// land between the first look and this registration, and a turn already handed on
    /// must not be waited for again.
    private func waitInLine(_ continuation: CheckedContinuation<Void, Never>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard isHeld else {
            isHeld = true
            return true
        }
        waiters.append(continuation)
        return false
    }

    /// Hands the slot to the next waiter, or gives it up. A handed-off slot stays
    /// held, so nobody can barge in before the waiter actually resumes.
    private func handOffSlot() -> CheckedContinuation<Void, Never>? {
        lock.lock()
        defer { lock.unlock() }
        guard !waiters.isEmpty else {
            isHeld = false
            return nil
        }
        return waiters.removeFirst()
    }
}
