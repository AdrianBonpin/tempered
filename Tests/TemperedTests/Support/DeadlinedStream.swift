import XCTest

/// An `AsyncStream` read with a deadline.
///
/// A lost notification and a pending one are indistinguishable to a reader, so an
/// unbounded `next()` turns a device defect into a hung suite: every thread parks
/// in `XCTWaiter` and nothing says why. This reader gives up after a bounded wait
/// and says which of three things happened — an element arrived, the stream
/// finished, or the deadline passed — and `nextElement(from:awaited:)` turns the
/// last two into a named failure. That is the difference a lost notification
/// needs: "nothing arrived" and "the link is gone" are failures, not silence.
///
/// The wait is bounded rather than slept: a test that expects an element pays
/// that element's latency, and only a missing one costs the deadline.
actor DeadlinedStream<Element: Sendable> {
    /// What a read found.
    enum Outcome {
        /// The next element, in order.
        case element(Element)

        /// The stream ended. The session that produced it is over, so this is
        /// not "still waiting": the element can never arrive.
        case finished

        /// Nothing arrived within the deadline, on a stream that is still open.
        case timedOut(Duration)
    }

    /// The stream's iterator, in a reference of its own.
    ///
    /// `next()` is a mutating, suspending call, so it cannot be made straight on
    /// an actor's stored property (the mutation would have to cross a
    /// suspension). Holding it in one small, single-reader object keeps the read
    /// on a value the actor owns outright, and the deadline race below never
    /// shares it: the read child and the timeout child each touch only their own
    /// thing.
    private final class Reader: @unchecked Sendable {
        private var iterator: AsyncStream<Element>.AsyncIterator

        init(_ stream: AsyncStream<Element>) {
            iterator = stream.makeAsyncIterator()
        }

        func next() async -> Element? {
            await iterator.next()
        }
    }

    private let reader: Reader
    private let timeout: Duration
    private var isExhausted = false

    /// Reads `stream` with a per-read deadline. Five seconds is generous for an
    /// in-process peer: a notification the device emitted on a live link arrives
    /// in microseconds, so the deadline only ever fires when something is wrong.
    init(_ stream: AsyncStream<Element>, timeout: Duration = .seconds(5)) {
        reader = Reader(stream)
        self.timeout = timeout
    }

    /// The next element, the end of the stream, or the deadline — whichever comes
    /// first.
    ///
    /// A finished or timed-out stream is not read again: a caller that keeps
    /// waiting after either is waiting for something that cannot arrive, so it
    /// gets `.finished` immediately instead of another deadline.
    func next() async -> Outcome {
        guard !isExhausted else { return .finished }

        let outcome = await withTaskGroup(of: Outcome.self) { group in
            group.addTask { [reader] in
                guard let element = await reader.next() else { return .finished }
                return .element(element)
            }
            group.addTask { [timeout] in
                // A cancelled sleep throws, which is the element-won path.
                try? await Task.sleep(for: timeout)
                return .timedOut(timeout)
            }
            let first = await group.next() ?? .finished
            // Whichever child is still running can no longer decide this read.
            // Cancelling the read child finishes the stream, which is why the
            // stream is not read again afterwards.
            group.cancelAll()
            return first
        }

        if case .element = outcome { return outcome }
        isExhausted = true
        return outcome
    }
}

extension DeadlinedStream.Outcome: Equatable where Element: Equatable {}

extension XCTestCase {
    /// The next element of `stream`, failing the test — not hanging it — when none
    /// arrives. `awaited` names what was expected ("the unlock notification"), so
    /// a missing element reads as a missing thing rather than as `nil`.
    ///
    /// Returns `nil` after recording the failure, so the caller stops instead of
    /// asserting against a value that never existed.
    func nextElement<Element: Sendable & Equatable>(
        from stream: DeadlinedStream<Element>,
        awaited description: String
    ) async -> Element? {
        switch await stream.next() {
        case .element(let element):
            return element

        case .finished:
            XCTFail("\(description) can never arrive: the stream finished, so the link is gone")
            return nil

        case .timedOut(let timeout):
            XCTFail("no \(description) within \(timeout): it was emitted onto a live link and lost, or never emitted")
            return nil
        }
    }
}
