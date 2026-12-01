/// Arms request deadlines: the timeout policy's clock.
///
/// The RPC client does not sleep. When a request goes on the wire it hands the
/// timeout to a `DeadlineScheduling`, which calls back once the deadline has
/// elapsed; the client decides what a missed deadline means. Production uses
/// `SystemDeadlineScheduler` (the real clock); tests use a scheduler they fire
/// by hand, so proving "a stalled peer times out rather than hanging" costs no
/// wall-clock time and no multi-second test sleep.
///
/// `arm` is synchronous on purpose. The client registers the deadline in the
/// same actor step as the request — before the frame is handed to the transport
/// — so no reply can ever arrive before its deadline exists, and a test that
/// waits for the write knows the deadline is already armed.
protocol DeadlineScheduling: Sendable {
    /// Arms `firing` to run once `timeout` has elapsed. `firing` runs at most
    /// once; the returned cancellation stops it happening at all.
    func arm(
        timeout: Duration,
        firing: @Sendable @escaping () async -> Void
    ) -> DeadlineCancellation
}

/// A pending deadline. Cancelling is idempotent, and cancelling one that already
/// fired does nothing.
struct DeadlineCancellation: Sendable {
    private let onCancel: @Sendable () -> Void

    init(onCancel: @Sendable @escaping () -> Void) {
        self.onCancel = onCancel
    }

    func cancel() {
        onCancel()
    }
}

/// Real time, via `Task.sleep` on the Swift concurrency clock.
struct SystemDeadlineScheduler: DeadlineScheduling {
    func arm(
        timeout: Duration,
        firing: @Sendable @escaping () async -> Void
    ) -> DeadlineCancellation {
        let task = Task {
            // A cancelled sleep throws, which is the "deadline disarmed" path.
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            await firing()
        }
        return DeadlineCancellation { task.cancel() }
    }
}
