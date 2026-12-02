import SwiftProtobuf

/// The RPC client: one ZMK Studio conversation, over one `Transport`.
///
/// This is spec seam 2. It turns `zmk.studio.Request` messages into Frames,
/// keeps track of which reply belongs to which request, pumps unsolicited
/// notifications as they land, refuses writes while the keyboard is locked,
/// probes for fork-only surface instead of gating on a version (ADR 0002), and
/// fails visibly — with a typed error — when a peer stalls or a link dies.
///
/// ## Concurrency model
///
/// `StudioClient` is an **actor**. Its state — the correlation table, the next
/// `request_id`, the outbox, the decoder, lock state, probed capabilities — is
/// reachable only through actor-isolated methods, so every caller is safe from
/// every task and nothing needs a lock of its own. Callers `await` the result;
/// no call blocks the main thread, which is the spec's "the UI never blocks on
/// RPC I/O" requirement.
///
/// Three tasks exist per session:
///
/// 1. **The caller's own task** suspends on a checked continuation keyed by
///    `request_id`. Several can be suspended at once; each wakes only for its own
///    reply.
/// 2. **The pump** — one task consuming `transport.events`, decoding Frames and
///    dispatching replies and notifications. Because it is the only reader, a
///    notification that arrives between a request and its reply is handled in
///    order and cannot disturb correlation.
/// 3. **The writer** — a single drain loop over the outbox. Frames are written
///    one at a time in queue order, so two concurrent requests can never
///    interleave their bytes on the wire (correlation happens by `request_id`,
///    not by ordering).
///
/// Deadlines are armed through an injected `DeadlineScheduling`, which is what
/// makes timeouts provable in tests without sleeping. Timeout handling is
/// independent of the writer: a request whose frame is stuck in a wedged write
/// still times out for its caller.
///
/// ## Correlation rules
///
/// - Request ids start at 1 and never reuse an id that is still in flight; 0 is
///   proto3's default and would be indistinguishable from an unset field.
/// - A reply is delivered only to the request whose id it carries. A reply for
///   an unknown id — a duplicate, a late answer after a timeout, or a peer
///   talking nonsense — is dropped.
/// - A malformed frame is reported by `FrameDecoder`, which resynchronises; the
///   session continues, and a request whose reply was in that frame times out.
actor StudioClient {
    /// Policy: timeout and request-size cap. Immutable for the session's life.
    nonisolated let configuration: StudioClientConfiguration

    private let transport: any Transport
    private let deadlines: any DeadlineScheduling

    /// Requests that are on the wire and awaiting their reply, by `request_id`.
    private var inFlight: [UInt32: InFlight] = [:]

    /// Next candidate `request_id`.
    private var nextRequestID: UInt32 = 1

    /// Frames ready to write, oldest first. Drained by a single writer.
    private var outbox: [OutboxEntry] = []
    private var isDrainingOutbox = false

    private var decoder = FrameDecoder()
    private var hasStartedPump = false

    /// The link's state as the transport last reported it.
    private var connectionState: StudioConnectionState = .connecting

    /// What the keyboard last said about its lock. `nil` until a
    /// `get_lock_state` reply or a `lock_state_changed` notification arrives —
    /// and "unknown" is treated as locked for writes.
    private var lockState: StudioLockState?

    /// Unsolicited notifications, republished as typed values for the UI.
    private let notificationHub = Broadcaster<StudioNotification>()

    /// Lock-state changes on their own, for a view that wants only that.
    private let lockStateHub = Broadcaster<StudioLockState>()

    /// What the connect-time Capability Probe learned, if it has run.
    private var capabilities: ProbedCapabilities?

    init(
        transport: any Transport,
        deadlines: any DeadlineScheduling = SystemDeadlineScheduler(),
        configuration: StudioClientConfiguration = StudioClientConfiguration()
    ) {
        self.transport = transport
        self.deadlines = deadlines
        self.configuration = configuration
    }

    /// A request waiting for its reply.
    private struct InFlight {
        let continuation: CheckedContinuation<Zmk_Studio_RequestResponse, any Error>
        let deadline: DeadlineCancellation
    }

    /// A frame waiting for the writer.
    private struct OutboxEntry {
        let requestID: UInt32
        let frame: [UInt8]
    }

    // MARK: - Requests

    /// Sends `request` to the keyboard and returns the reply carrying its
    /// `request_id`.
    ///
    /// Never blocks the caller's thread: it suspends until the reply, the
    /// keyboard's typed error, the request's timeout or the link's death, and
    /// throws the matching `StudioError`.
    ///
    /// - Parameter timeout: this one request's budget, when it differs from
    ///   `configuration.requestTimeout`. Only **Restore Stock Settings** has one today
    ///   (`configuration.resetSettingsTimeout`), because a request that rewrites every
    ///   editable subsystem's NVS may legitimately outlive the everyday timeout. Passed to
    ///   the injected `DeadlineScheduling` like the global one, so the policy is provable
    ///   without waiting.
    func request(
        _ request: Zmk_Studio_Request,
        timeout: Duration? = nil
    ) async throws -> Zmk_Studio_RequestResponse {
        startPumpIfNeeded()
        try checkCanSend(request)

        let requestID = allocateRequestID()
        let payload = try encodedPayload(of: request, requestID: requestID)
        guard payload.count <= configuration.maximumRequestBytes else {
            throw StudioError.requestTooLarge(
                bytes: payload.count,
                limit: configuration.maximumRequestBytes
            )
        }
        let frame = FrameCodec.encode(payload)

        return try await withCheckedThrowingContinuation { continuation in
            let budget = timeout ?? configuration.requestTimeout
            let deadline = deadlines.arm(timeout: budget) { [weak self] in
                await self?.expire(requestID, after: budget)
            }
            inFlight[requestID] = InFlight(continuation: continuation, deadline: deadline)
            enqueueWrite(frame, requestID: requestID)
        }
    }

    /// `core.get_device_info` — the handshake's first question.
    func getDeviceInfo() async throws -> Zmk_Core_GetDeviceInfoResponse {
        let reply = try await request(.with { $0.core = .with { $0.getDeviceInfo = true } })
        guard case .core(let core) = reply.subsystem,
              case .getDeviceInfo(let info) = core.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return info
    }

    /// `core.get_lock_state` — the handshake's lock question.
    ///
    /// The reply also seeds the session's lock state, so subsequent writes are
    /// gated without asking again.
    @discardableResult
    func getLockState() async throws -> StudioLockState {
        let reply = try await request(.with { $0.core = .with { $0.getLockState = true } })
        guard case .core(let core) = reply.subsystem,
              case .getLockState(let proto) = core.responseType,
              let state = StudioLockState(proto)
        else {
            throw StudioError.unexpectedResponse
        }
        applyLockState(state)
        return state
    }

    /// The keyboard's lock state, or `nil` if it has not said yet.
    func currentLockState() -> StudioLockState? {
        lockState
    }

    /// Lock-state changes as they happen. The stream starts with the current
    /// state when it is known, so a late subscriber is never out of date.
    func lockStateUpdates() -> AsyncStream<StudioLockState> {
        startPumpIfNeeded()
        let (stream, continuation) = lockStateHub.subscribe()
        if let lockState {
            continuation.yield(lockState)
        }
        return stream
    }

    /// Unsolicited notifications as they land: `lock_state_changed`, and the
    /// unsaved-changes flips from the three editable subsystems.
    func notifications() -> AsyncStream<StudioNotification> {
        startPumpIfNeeded()
        return notificationHub.subscribe().stream
    }

    // MARK: - Capability probing

    /// Runs the connect-time Capability Probe (ADR 0002): ask for the fork-only
    /// surface and read the answer.
    ///
    /// No version is consulted anywhere — support is what the keyboard just
    /// proved. **The rule is one sentence: `RPC_NOT_FOUND` ⇒ unsupported;
    /// `UNLOCK_REQUIRED` ⇒ unprobed, re-probe after unlock; anything else ⇒
    /// propagate.**
    ///
    /// The deferral is not a corner case. Every keymap and combos handler is
    /// tagged `ZMK_STUDIO_RPC_HANDLER_SECURED` — `combos.get_combos` and
    /// `behaviors.get_custom_behaviors` included — and a locked keyboard answers
    /// `UNLOCK_REQUIRED` for a secured tag before the handler runs
    /// (`app/src/studio/rpc.c`, the revision `config/west.yml` pins). So a probe
    /// of a locked Temper learns nothing about the fork surface. That is neither
    /// "unsupported" nor a transient failure: this call does not throw, it
    /// records the capability as `.unprobed`, lists it in
    /// `ProbedCapabilities.deferredUntilUnlock`, and leaves
    /// `probeDeferredCapabilities()` to settle it once the keyboard is unlocked.
    ///
    /// A probe that fails for any other reason propagates: "the keyboard is busy"
    /// is not "the keyboard lacks combos", and recording a verdict on a transient
    /// failure would disable a route for the session.
    ///
    /// Idempotent: asking twice costs the reads again and yields the same answer.
    @discardableResult
    func probeCapabilities() async throws -> ProbedCapabilities {
        var probed = ProbedCapabilities()
        for capability in StudioCapability.allCases {
            probed.record(try await probeSupport(of: capability), for: capability)
        }
        capabilities = probed
        return probed
    }

    /// Settles the probes a locked keyboard deferred, after the unlock gesture.
    ///
    /// The connect sequence a real keyboard allows is: unsecured reads
    /// (`core.get_device_info`, `core.get_lock_state`) → if locked, ask the user
    /// for the `studio_unlock` gesture → **then** probe. A session that probed
    /// first (or a keyboard that locked itself) records the fork surface as
    /// `.unprobed` and calls this when `lock_state_changed(.unlocked)` arrives.
    ///
    /// Asks only for what is still waiting, so a settled capability is never
    /// re-read; a no-op — returning what is already known — when nothing is
    /// deferred or before the first round. A refusal that arrives again keeps the
    /// capability deferred; anything else that fails propagates, exactly as
    /// `probeCapabilities()` does.
    @discardableResult
    func probeDeferredCapabilities() async throws -> ProbedCapabilities {
        guard var probed = capabilities, probed.awaitsUnlock else {
            return capabilities ?? ProbedCapabilities()
        }
        for capability in probed.deferredUntilUnlock {
            probed.record(try await probeSupport(of: capability), for: capability)
        }
        capabilities = probed
        return probed
    }

    /// The probe's answer, or `nil` if it has not run successfully.
    func probedCapabilities() -> ProbedCapabilities? {
        capabilities
    }

    /// One capability's verdict, applying the probe rule above.
    ///
    /// `UNLOCK_REQUIRED` is the deferral: the keyboard refused to answer, so the
    /// rule's "unprobed, re-probe after unlock" applies and `.unprobed` carries
    /// it. Every other error is rethrown — a probe that failed must be visible,
    /// never recorded as a verdict.
    private func probeSupport(of capability: StudioCapability) async throws -> ProbedCapabilities.Support {
        do {
            _ = try await request(capability.probeRequest)
            return .supported
        } catch let error as StudioError {
            switch error {
            case .rpcNotFound:
                // The only "unsupported" the protocol has.
                return .unsupported
            case .unlockRequired:
                // Secured handler, locked keyboard: nothing was learned about the
                // surface itself. `request` has already recorded the lock state.
                return .unprobed
            default:
                throw error
            }
        }
    }

    /// The link's state, as last reported by the transport.
    func currentConnectionState() -> StudioConnectionState {
        connectionState
    }

    // MARK: - Encoding and the outbox

    private func encodedPayload(of request: Zmk_Studio_Request, requestID: UInt32) throws -> [UInt8] {
        var envelope = request
        envelope.requestID = requestID
        do {
            return Array(try envelope.serializedData())
        } catch {
            throw StudioError.messageEncodeFailed
        }
    }

    /// Picks the next unused id. Ids are never reused while in flight, so a
    /// straggler reply cannot be delivered to a later request.
    private func allocateRequestID() -> UInt32 {
        while true {
            let candidate = nextRequestID
            nextRequestID = candidate == UInt32.max ? 1 : candidate + 1
            if inFlight[candidate] == nil {
                return candidate
            }
        }
    }

    private func enqueueWrite(_ frame: [UInt8], requestID: UInt32) {
        outbox.append(OutboxEntry(requestID: requestID, frame: frame))
        guard !isDrainingOutbox else { return }
        isDrainingOutbox = true
        Task { await self.drainOutbox() }
    }

    /// The session's only writer: writes queued frames one at a time, in order,
    /// so concurrent requests never interleave bytes on the wire.
    private func drainOutbox() async {
        while let entry = outbox.first {
            outbox.removeFirst()
            do {
                try await transport.write(entry.frame)
            } catch {
                // A write that failed means the link is gone, not that this one
                // request was unlucky: record the disconnection, which fails
                // every request in flight and stops the writer.
                disconnect(.transportFailure)
                return
            }
        }
        isDrainingOutbox = false
    }

    // MARK: - Inbound pump

    /// Starts the single inbound consumer, once per session.
    private func startPumpIfNeeded() {
        guard !hasStartedPump else { return }
        hasStartedPump = true
        let events = transport.events
        Task { await self.pump(events) }
    }

    private func pump(_ events: AsyncStream<TransportEvent>) async {
        for await event in events {
            switch event {
            case .connected:
                connectionState = .connected
            case .bytes(let bytes):
                for decoded in decoder.feed(bytes) {
                    handle(decoded)
                }
            case .disconnected(let reason):
                disconnect(reason)
                return
            }
        }
        // The stream finished without saying goodbye: the transport died.
        if !connectionState.isDisconnected {
            disconnect(.transportFailure)
        }
    }

    private func handle(_ decoded: FrameDecoder.Event) {
        switch decoded {
        case .frame(let payload):
            handle(payload)
        case .malformed:
            // `FrameDecoder` has already resynchronised. One bad frame must not
            // end the session; a request whose reply it contained times out.
            break
        }
    }

    private func handle(_ payload: [UInt8]) {
        // Bytes that are not a Studio envelope are dropped. There is no id to
        // correlate them with, so nothing can be delivered; a request whose
        // reply they were meant to be times out.
        guard let response = try? Zmk_Studio_Response(serializedBytes: payload) else {
            return
        }
        switch response.type {
        case .requestResponse(let reply)?:
            complete(reply)
        case .notification(let notification)?:
            dispatch(notification)
        case nil:
            break
        }
    }

    private func complete(_ reply: Zmk_Studio_RequestResponse) {
        // A reply for an id nobody is waiting on is dropped: a duplicate, a
        // late answer after a timeout, or a peer inventing ids.
        guard let pending = inFlight.removeValue(forKey: reply.requestID) else { return }
        pending.deadline.cancel()

        if let error = reply.metaError {
            if error == .unlockRequired {
                // The refusal is the freshest evidence there is: the keyboard is
                // locked. Record it so the next write never reaches the wire.
                applyLockState(.locked)
            }
            pending.continuation.resume(throwing: error)
            return
        }
        pending.continuation.resume(returning: reply)
    }

    // MARK: - Notifications and lock state

    /// Republishing one unsolicited frame. Notifications never touch `inFlight`,
    /// which is what keeps them from disturbing correlation.
    private func dispatch(_ notification: Zmk_Studio_Notification) {
        switch notification.subsystem {
        case .core(let core):
            if case .lockStateChanged(let proto)? = core.notificationType,
               let state = StudioLockState(proto) {
                applyLockState(state)
            }

        case .keymap(let keymap):
            if case .unsavedChangesStatusChanged(let hasUnsavedChanges)? = keymap.notificationType {
                notificationHub.send(.unsavedChangesChanged(.keymap, hasUnsavedChanges: hasUnsavedChanges))
            }

        case .combos(let combos):
            if case .unsavedChangesStatusChanged(let hasUnsavedChanges)? = combos.notificationType {
                notificationHub.send(.unsavedChangesChanged(.combos, hasUnsavedChanges: hasUnsavedChanges))
            }

        case .behaviors(let behaviors):
            if case .unsavedChangesStatusChanged(let hasUnsavedChanges)? = behaviors.notificationType {
                notificationHub.send(.unsavedChangesChanged(.behaviors, hasUnsavedChanges: hasUnsavedChanges))
            }

        case nil:
            break
        }
    }

    private func applyLockState(_ state: StudioLockState) {
        guard lockState != state else { return }
        lockState = state
        lockStateHub.send(state)
        notificationHub.send(.lockStateChanged(state))
    }

    // MARK: - Failure

    /// The lock gate: the one place that decides whether a request may be
    /// written at all.
    private func checkCanSend(_ request: Zmk_Studio_Request) throws {
        if connectionState.isDisconnected {
            throw StudioError.transportClosed
        }
        guard request.requiresUnlockedSession else { return }
        // Fail closed: a write while locked — or before the lock state is known
        // — never becomes a frame.
        guard lockState == .unlocked else {
            throw StudioError.unlockRequired
        }
    }

    private func expire(_ requestID: UInt32, after timeout: Duration) async {
        guard let pending = inFlight.removeValue(forKey: requestID) else { return }
        pending.deadline.cancel()
        pending.continuation.resume(throwing: StudioError.timedOut(after: timeout))
    }

    private func disconnect(_ reason: TransportDisconnectReason) {
        connectionState = .disconnected(reason)
        decoder.reset()
        // Nothing more goes on the wire: the queued frames belong to a link that
        // is gone.
        outbox.removeAll()
        let pending = inFlight
        inFlight.removeAll()
        for (_, request) in pending {
            request.deadline.cancel()
            request.continuation.resume(throwing: StudioError.transportClosed)
        }
        // The session's event streams end with the session, so no subscriber
        // waits on a notification that can never come.
        notificationHub.finish()
        lockStateHub.finish()
    }
}
