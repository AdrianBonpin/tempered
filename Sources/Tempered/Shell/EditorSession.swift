import Foundation
import Observation

/// A Synthetic Device the connect screen can start Demo Mode against.
///
/// Demo Mode is one feature with a persona dimension, not three demo modes: the
/// persona is what the Synthetic Device answers as, and the shell reads only
/// what the device proved (capabilities) or announced (lock state). Offering
/// more than one persona here is what makes the capability-driven routes and the
/// unlock flow reachable without hardware — and reachable in a UI test.
struct DemoDeviceOption: Identifiable, Equatable, Sendable {
    /// Stable identifier, used as the accessibility identifier's suffix.
    let id: String

    /// The label on the option.
    let title: String

    /// One line about what the option demonstrates.
    let detail: String

    /// The persona the Synthetic Device runs.
    let persona: SyntheticDevicePersona

    /// The Temper as it ships, unlocked — the default, because a first-run
    /// visitor wants to edit something, not to hunt for an unlock key.
    static let temper = DemoDeviceOption(
        id: "temper",
        title: "Temper",
        detail: "The ZMK fork the Temper runs: keymap, combos and runtime behaviours, unlocked.",
        persona: .temper
    )

    /// The same keyboard, freshly booted and locked — what a real session usually
    /// starts as, and the only way to see the unlock modal in Demo Mode.
    static let lockedTemper = DemoDeviceOption(
        id: "locked-temper",
        title: "Temper, freshly booted",
        detail: "The same keyboard with its lock engaged, so the studio_unlock flow can be walked through.",
        persona: .lockedTemper
    )

    /// A keyboard on stock ZMK Studio: both fork-only probes answer not found,
    /// which closes the Combos and Behaviours routes.
    static let stockUpstream = DemoDeviceOption(
        id: "stock-zmk",
        title: "Stock ZMK Studio",
        detail: "A keyboard without the fork's combos or runtime behaviours, to see the app degrade gracefully.",
        persona: .stockUpstream
    )

    /// Every option, in the order the connect screen lists them.
    static let all: [DemoDeviceOption] = [temper, lockedTemper, stockUpstream]
}

/// One editing session: the connect screen's state, the client, and everything
/// the shell reads.
///
/// The view model, not the view, owns the conversation. It is `@MainActor` and
/// `@Observable`, so SwiftUI redraws when a property changes, and every RPC is
/// `await`ed on the `StudioClient` actor — the client's work runs on its own
/// executor and never blocks the main thread (spec: "the UI never blocks on RPC
/// I/O"). No view body performs protocol work.
@MainActor
@Observable
final class EditorSession {
    /// Where the app is: nothing connected, a session starting, or a live
    /// session.
    enum Phase: Equatable {
        /// No session. The connect screen is showing.
        case disconnected

        /// A Demo Mode session is being started: the synthetic device exists,
        /// the handshake and Capability Probe have not finished.
        case connecting(DemoDeviceOption)

        /// A live session. The shell is showing.
        case connected

        /// The last attempt failed. The connect screen shows why.
        case failed(String)
    }

    /// The current phase.
    private(set) var phase: Phase = .disconnected

    /// What `core.get_device_info` reported, once a session is live.
    private(set) var deviceName = ""

    /// The lock state the keyboard last reported, or `nil` when it has not said.
    /// "Unknown" is treated as locked, exactly as the client's write gate does.
    private(set) var lockState: StudioLockState?

    /// What the Capability Probe learned. A fresh session has probed nothing, so
    /// every fork-only route is closed until a probe answers.
    private(set) var capabilities = ProbedCapabilities()

    /// The demo persona for a live demo session, `nil` otherwise. Its presence is
    /// what makes the demo banner mandatory.
    private(set) var demo: DemoDeviceOption?

    /// The client, for the duration of one session.
    ///
    /// Readable outside the session — a route's own model talks to it through
    /// `behaviourGateway` — and settable only here, so the session still owns the
    /// session's lifetime. Reading it is not protocol work: every call is
    /// `await`ed on the client's actor.
    private(set) var client: StudioClient?

    /// The synthetic device session — the thing that owns the in-process link.
    /// Kept for the session's life: dropping it closes the link.
    private var synthetic: SyntheticDeviceSession?

    /// The task reading lock-state changes. One per session.
    private var lockObserver: Task<Void, Never>?

    init() {}

    /// The live client, for a route's own loaders.
    ///
    /// The Keymap canvas reads the keymap, the Physical Layouts and the behaviour
    /// metadata through it; tickets 10 and 12 will read and write the same way.
    /// Reads only, and for the session's life: the session owns the client, so a
    /// route must use it inside a task and never hold on to it afterwards.
    var studioClient: StudioClient? { client }

    // MARK: - Derived state the shell reads

    /// Whether a session is live.
    var isConnected: Bool { phase == .connected }

    /// Whether the live session is Demo Mode. The banner keys off this and
    /// nothing else.
    var isDemo: Bool { isConnected && demo != nil }

    /// Which routes may open, from the probed capabilities.
    var availability: RouteAvailability { RouteAvailability(capabilities: capabilities) }

    /// Whether editing is paused by the lock. Unknown counts as locked: the app
    /// must not offer a write the keyboard would refuse.
    var isLocked: Bool { lockState != .unlocked }

    /// The lock, in one line, for the always-visible indicator.
    var lockSummary: String {
        switch lockState {
        case .locked: "Locked — editing is paused"
        case .unlocked: "Unlocked — editing enabled"
        case nil: "Lock state unknown — editing is paused"
        }
    }

    // MARK: - Demo Mode

    /// Starts Demo Mode against `option`'s Synthetic Device: device info, lock
    /// state, then the connect-time Capability Probe — the same handshake a real
    /// keyboard gets (tickets 17/19 reuse this order).
    func startDemo(_ option: DemoDeviceOption) async {
        leave()
        phase = .connecting(option)

        let synthetic = SyntheticDeviceSession(persona: option.persona)
        let client = StudioClient(transport: synthetic.clientTransport)
        self.synthetic = synthetic
        self.client = client

        do {
            let info = try await client.getDeviceInfo()
            let lock = try await client.getLockState()
            let probed = try await client.probeCapabilities()

            deviceName = info.name
            lockState = lock
            capabilities = probed
            demo = option
            phase = .connected
            observeLockState(of: client)
        } catch {
            self.synthetic?.disconnect()
            self.synthetic = nil
            self.client = nil
            phase = .failed(Self.describe(error))
        }
    }

    /// The `studio_unlock` gesture, performed on the synthetic device.
    ///
    /// On real hardware the user presses the key bound to `&studio_unlock`; in
    /// Demo Mode there is no keyboard to press, so the modal offers the gesture
    /// itself (honestly labelled). The device announces the change, the client
    /// publishes it, and `lockObserver` applies it here.
    ///
    /// The re-read afterwards is deliberate redundancy: the announcement is the
    /// path the app relies on, and a lock state that never arrived must not leave
    /// the non-dismissable modal stuck over a session that is in fact editable.
    func runSyntheticUnlock() async {
        guard let synthetic else { return }
        await synthetic.simulateUnlockGesture()
        if let client, let state = try? await client.getLockState() {
            lockState = state
        }
    }

    /// Ends the session — leaving Demo Mode, or giving up on a failed start. The
    /// synthetic device's link is closed by the session it owns.
    func leave() {
        lockObserver?.cancel()
        lockObserver = nil
        synthetic?.disconnect()
        synthetic = nil
        client = nil
        demo = nil
        deviceName = ""
        lockState = nil
        capabilities = ProbedCapabilities()
        phase = .disconnected
    }

    // MARK: - Lock updates

    private func observeLockState(of client: StudioClient) {
        lockObserver?.cancel()
        lockObserver = Task { [weak self] in
            for await state in await client.lockStateUpdates() {
                guard let self else { return }
                self.lockState = state
            }
        }
    }

    // MARK: - Failure copy

    /// A failed start, in the user's terms. The typed error stays the source of
    /// truth; this only chooses the sentence.
    static func describe(_ error: any Error) -> String {
        guard let error = error as? StudioError else {
            return "The session could not start. Try again."
        }
        return switch error {
        case .unlockRequired:
            "The device refused a request because it is locked. Start an unlocked demo, or run the unlock gesture."
        case .rpcNotFound:
            "The device does not implement a request the session needs."
        case .timedOut:
            "The device stopped answering before the session finished starting. Try again."
        case .transportClosed:
            "The link to the device closed before the session started. Try again."
        case .requestTooLarge:
            "A session request was larger than the client allows. This is a bug in Tempered, not in your keyboard."
        case .messageDecodeFailed, .messageEncodeFailed:
            "The device could not read a request the session sent. This is a bug in Tempered."
        case .generic:
            "The device failed a request without saying why. Try again."
        case .unrecognisedErrorCondition:
            "The device reported an error Tempered does not recognise."
        case .unexpectedResponse:
            "The device answered with something the session did not expect. Try again."
        }
    }
}
