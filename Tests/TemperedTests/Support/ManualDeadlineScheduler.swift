import Foundation
@testable import Tempered

/// A `DeadlineScheduling` a test fires by hand.
///
/// The client arms a real timeout through this and never sleeps itself, so
/// "a stalled peer times out into a typed error" is proven instantly: the test
/// waits for the frame to be written (which happens after the deadline is
/// armed), then fires the deadline.
///
/// Lock-protected rather than an actor so `arm` — which the client calls from its
/// own actor step — can register synchronously: no reply can arrive before its
/// deadline exists, and `armedTimeouts` is readable at any point in a test.
final class ManualDeadlineScheduler: DeadlineScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var armed: [UUID: ArmedDeadline] = [:]
    private var order: [UUID] = []

    private struct ArmedDeadline {
        let timeout: Duration
        let firing: @Sendable () async -> Void
    }

    /// The timeouts of the deadlines still armed, in the order they were armed.
    var armedTimeouts: [Duration] {
        lock.withLock { order.compactMap { armed[$0]?.timeout } }
    }

    var armedCount: Int {
        lock.withLock { armed.count }
    }

    func arm(
        timeout: Duration,
        firing: @Sendable @escaping () async -> Void
    ) -> DeadlineCancellation {
        let id = UUID()
        lock.withLock {
            armed[id] = ArmedDeadline(timeout: timeout, firing: firing)
            order.append(id)
        }
        return DeadlineCancellation { [weak self] in
            self?.remove(id)
        }
    }

    /// Fires every armed deadline, as though its timeout had elapsed.
    func fireAll() async {
        let handlers = lock.withLock { () -> [@Sendable () async -> Void] in
            defer {
                armed.removeAll()
                order.removeAll()
            }
            return order.compactMap { armed[$0]?.firing }
        }
        for handler in handlers {
            await handler()
        }
    }

    private func remove(_ id: UUID) {
        lock.withLock {
            armed[id] = nil
            order.removeAll { $0 == id }
        }
    }
}
