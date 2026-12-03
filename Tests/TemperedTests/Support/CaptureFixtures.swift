import Foundation
@testable import Tempered

/// An `AccessibilityAccessChecking` a test scripts by hand.
///
/// It answers the same two questions the platform service does, without TCC, and counts the
/// asks — which is how "the pre-flight never prompts" and "the request is made once" are
/// assertions rather than promises. The lock is not ceremony: the model reads it from a
/// detached task so the main thread is never waiting on TCC, and the fake must be safe for
/// that.
final class FakeAccessibilityAccess: AccessibilityAccessChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var storedCurrent: AccessibilityAccess
    private var storedAfterRequest: AccessibilityAccess?
    private var currentCalls = 0
    private var requestCalls = 0

    init(current: AccessibilityAccess = .notDetermined, afterRequest: AccessibilityAccess? = nil) {
        storedCurrent = current
        storedAfterRequest = afterRequest
    }

    /// What the next pre-flight answers. A test can change it between reads, the way a grant
    /// made in System Settings changes the real answer.
    var current: AccessibilityAccess {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedCurrent
        }
        set {
            lock.lock()
            storedCurrent = newValue
            lock.unlock()
        }
    }

    /// What asking answers, when it differs from the pre-flight.
    var afterRequest: AccessibilityAccess? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedAfterRequest
        }
        set {
            lock.lock()
            storedAfterRequest = newValue
            lock.unlock()
        }
    }

    var currentCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return currentCalls
    }

    var requestCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return requestCalls
    }

    func currentAccess() -> AccessibilityAccess {
        lock.lock()
        defer { lock.unlock() }
        currentCalls += 1
        return storedCurrent
    }

    @discardableResult
    func requestAccess() -> AccessibilityAccess {
        lock.lock()
        defer { lock.unlock() }
        requestCalls += 1
        if let storedAfterRequest {
            storedCurrent = storedAfterRequest
        } else if storedCurrent == .notDetermined {
            // The shape macOS has when the prompt is answered: a trust bit, not a tri-state.
            storedCurrent = .denied
        }
        return AccessibilityAccess(isTrusted: storedCurrent == .granted, hasAsked: true)
    }
}

/// A `KeyboardEventTapDriving` a test scripts by hand: it records installs and stops and
/// reports the events the real tap would.
///
/// No test installs a tap or touches TCC (ticket 02). Everything above the seam — when capture
/// may start, what every escape does, what the bar says — runs unchanged against this.
final class FakeEventTap: KeyboardEventTapDriving, @unchecked Sendable {
    nonisolated let events: AsyncStream<KeyboardEventTapEvent>
    private let inbox: AsyncStream<KeyboardEventTapEvent>.Continuation
    private let lock = NSLock()
    private var installs = 0
    private var stops = 0

    init() {
        (events, inbox) = AsyncStream.makeStream(of: KeyboardEventTapEvent.self)
    }

    var installCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return installs
    }

    var stopCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return stops
    }

    func install() async {
        lock.withLock { installs += 1 }
    }

    func stop() async {
        lock.withLock { stops += 1 }
    }

    /// Reports what the real tap would: it installed, it failed, macOS disabled it, or the
    /// always-passed chord was pressed.
    func report(_ event: KeyboardEventTapEvent) {
        inbox.yield(event)
    }
}
