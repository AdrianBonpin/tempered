import XCTest
@testable import Tempered

/// The link's one ATT transaction slot, and why it is a test.
///
/// The ticket-15 rule is that a battery read must leave the Studio channel "provably
/// undisturbed". A BLE link has one ATT bearer, and both the Studio channel's writes
/// and a Battery Service read ride it; CoreBluetooth will queue transactions for us,
/// but *queueing* is not a guarantee the app can state — a read issued between two
/// Frame chunks would make the wire order depend on the OS. So the transport takes this
/// gate around each chunk write and around a whole battery read, and the gate is plain
/// Swift concurrency: testable here, with no radio and no wall-clock patience.
final class ATTTransactionGateTests: XCTestCase {
    /// Two transactions are never inside the gate at once.
    func testTwoTransactionsNeverOverlap() async {
        let gate = ATTTransactionGate()
        let counter = Counter()

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await gate.withExclusive {
                        let inside = counter.increment()
                        // Long enough for an overlapping transaction to be seen.
                        try? await Task.sleep(for: .milliseconds(2))
                        counter.record(inside: inside)
                        counter.decrement()
                    }
                }
            }
        }

        XCTAssertEqual(counter.maximumInside, 1, "one ATT transaction at a time, always")
        XCTAssertEqual(counter.completions, 8, "and every transaction still runs")
    }

    /// Turns are handed out in arrival order, so a Frame that queued first is not
    /// overtaken by the battery read that came later. One task holds the slot while
    /// the others queue, then lets go.
    func testTheGateHandsTheTurnOutInArrivalOrder() async {
        let gate = ATTTransactionGate()
        let order = Counter()
        let holding = Signal()
        let release = Signal()

        let holder = Task {
            await gate.withExclusive {
                holding.signal()
                await release.wait()
            }
        }
        await holding.wait()

        var waiters: [Task<Void, Never>] = []
        for label in 0..<5 {
            waiters.append(
                Task {
                    await gate.withExclusive { order.append(label) }
                }
            )
            // Let each waiter reach the gate before the next one is spawned, so the
            // arrival order is the order asked for rather than the scheduler's.
            try? await Task.sleep(for: .milliseconds(10))
        }

        release.signal()
        for waiter in waiters { await waiter.value }
        await holder.value

        XCTAssertEqual(order.appended, [0, 1, 2, 3, 4])
    }

    /// A body that throws still releases the slot: a failed Frame write must not wedge
    /// the battery read out of the link forever.
    func testAThrowingBodyReleasesTheSlot() async {
        struct Boom: Error {}
        let gate = ATTTransactionGate()

        do {
            try await gate.withExclusive { throw Boom() }
            XCTFail("the error must reach the caller")
        } catch {}

        let ran = await gate.withExclusive { true }
        XCTAssertTrue(ran, "the next transaction gets the slot")
    }

    /// A one-shot rendezvous: `wait()` returns once `signal()` has been called (or at
    /// once when it already has). Held in the test only, so the gate itself never needs
    /// a clock.
    private final class Signal: @unchecked Sendable {
        private let lock = NSLock()
        private var signalled = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func signal() {
            lock.lock()
            signalled = true
            let waiters = self.waiters
            self.waiters = []
            lock.unlock()
            for waiter in waiters { waiter.resume() }
        }

        func wait() async {
            if isSignalled { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if enqueue(continuation) { continuation.resume() }
            }
        }

        private var isSignalled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return signalled
        }

        private func enqueue(_ continuation: CheckedContinuation<Void, Never>) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !signalled else { return true }
            waiters.append(continuation)
            return false
        }
    }

    /// A test-side counter, because XCTest assertions cannot be written from a
    /// concurrent child task.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var inside = 0
        private var maximum = 0
        private var total = 0
        private var labels: [Int] = []

        func increment() -> Int {
            lock.lock()
            defer { lock.unlock() }
            inside += 1
            maximum = max(maximum, inside)
            return inside
        }

        func decrement() {
            lock.lock()
            defer { lock.unlock() }
            inside -= 1
        }

        func record(inside: Int) {
            lock.lock()
            defer { lock.unlock() }
            total += 1
        }

        func append(_ label: Int) {
            lock.lock()
            defer { lock.unlock() }
            labels.append(label)
        }

        var maximumInside: Int {
            lock.lock()
            defer { lock.unlock() }
            return maximum
        }

        var completions: Int {
            lock.lock()
            defer { lock.unlock() }
            return total
        }

        var appended: [Int] {
            lock.lock()
            defer { lock.unlock() }
            return labels
        }
    }
}
