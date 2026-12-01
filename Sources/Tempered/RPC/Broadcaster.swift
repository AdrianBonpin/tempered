import Foundation

/// Fans one stream of elements out to any number of subscribers.
///
/// Lock-protected rather than an actor because both ends are used from inside
/// the `StudioClient` actor step: subscribing and `send` never await, so a
/// notification is delivered in the same step that received it. That is what
/// keeps an unsolicited notification from being reordered around the request
/// reply that was decoded just before it.
///
/// Buffering is unbounded on purpose: the client must not silently drop a
/// notification. A subscriber that stops reading keeps its own buffer, and
/// termination of the stream removes it.
final class Broadcaster<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var subscribers: [UUID: AsyncStream<Element>.Continuation] = [:]
    private var isFinished = false

    /// Adds a subscriber. The caller owns the stream; dropping it — or the task
    /// reading it — unsubscribes.
    ///
    /// After `finish()`, a late subscriber gets a stream that is already
    /// finished: the session it asked about is over, so it must not wait for an
    /// element that cannot arrive.
    func subscribe() -> (stream: AsyncStream<Element>, continuation: AsyncStream<Element>.Continuation) {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self)
        let id = UUID()
        lock.lock()
        if isFinished {
            lock.unlock()
            continuation.finish()
            return (stream, continuation)
        }
        subscribers[id] = continuation
        lock.unlock()
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            self.remove(id)
        }
        return (stream, continuation)
    }

    func send(_ element: Element) {
        lock.lock()
        let continuations = Array(subscribers.values)
        lock.unlock()
        for continuation in continuations {
            continuation.yield(element)
        }
    }

    /// Ends every subscriber's stream: the session these events belonged to is
    /// over.
    func finish() {
        lock.lock()
        isFinished = true
        let continuations = Array(subscribers.values)
        subscribers.removeAll()
        lock.unlock()
        for continuation in continuations {
            continuation.finish()
        }
    }

    private func remove(_ id: UUID) {
        lock.lock()
        subscribers[id] = nil
        lock.unlock()
    }
}
