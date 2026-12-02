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

/// The keyboard a session's link reaches — or the one a Reconnect button would
/// reach.
///
/// Named per transport rather than flattened to a name, because everything a drop
/// needs to say depends on which cable to talk about: a BLE keyboard that left
/// range and a USB keyboard whose cable came out are different sentences, and
/// reconnecting one is a different call from reconnecting the other.
enum SessionLink: Equatable, Sendable {
    /// A keyboard over Bluetooth LE.
    case bluetooth(BLEKeyboard)

    /// A keyboard over USB CDC-ACM serial.
    case serial(SerialPort)

    /// What the link is to, for the "Connecting to …" and drop copy.
    var name: String {
        switch self {
        case .bluetooth(let keyboard): keyboard.name
        case .serial(let port): port.name
        }
    }
}

/// How a session is being asked to end, when it cannot end yet.
///
/// Two questions with one answer shape: a **quit** (`NSApplication` asked, and
/// macOS is holding the termination) and a **disconnect** (the user left Demo
/// Mode, or a later ticket's Disconnect control) both lose the same thing — the
/// RAM-only edits — so both raise the same warning and offer the same three
/// choices. The copy differs; the decision does not.
enum EndingRequest: Equatable, Sendable {
    /// The user is leaving the session; the app stays running.
    case disconnect

    /// macOS asked to terminate; the app is waiting for the answer.
    case quit

    /// Whether this is the quit question, which is the one macOS is blocked on.
    var isQuit: Bool { self == .quit }
}

/// What the user chose when a session was about to end with unsaved changes.
enum EndingResolution: Equatable, Sendable {
    /// Write every unsaved subsystem to NVS, then end.
    case save

    /// Reload every unsaved subsystem from NVS, then end.
    case discard

    /// Do not end. The session stays exactly as it was — including the edits.
    case cancel
}

/// One editing session: the connect screen's state, the client, and everything
/// the shell reads.
///
/// The view model, not the view, owns the conversation. It is `@MainActor` and
/// `@Observable`, so SwiftUI redraws when a property changes, and every RPC is
/// `await`ed on the `StudioClient` actor — the client's work runs on its own
/// executor and never blocks the main thread (spec: "the UI never blocks on RPC
/// I/O"). No view body performs protocol work.
///
/// ## One connect sequence, two links
///
/// A real keyboard (BLE, ticket 17; USB serial, ticket 19) and a Synthetic Device
/// run the **same** sequence, because it is one method:
///
/// 1. `core.get_device_info` — the only unsecured tag that names the keyboard.
///    The name it reports is also the whole of device-profile recognition: a
///    keyboard called `RanTemper` gets the Temper profile (bundled layout, picker
///    defaults), any other keyboard gets none. Not a version check, and not a
///    capability probe — a model is not a firmware build (ADR 0002).
/// 2. `core.get_lock_state` — also unsecured, and what says whether anything else
///    will answer.
/// 3. The Capability Probe. On a locked keyboard the two fork-only probes are
///    refused with `UNLOCK_REQUIRED` (both are secured handlers, checked before
///    the handler runs), so the client records them as `.unprobed` and lists them
///    in `ProbedCapabilities.deferredUntilUnlock` rather than failing the connect.
/// 4. Then, and only then, the session is live. Route availability follows the
///    probe results and nothing else (ADR 0002).
///
///    The session then reads the keyboard's **behaviour metadata** (`list_all_behaviors`
///    plus one `get_behavior_details` per behaviour) and publishes it
///    (`behaviourCatalog`). That read is part of the handshake, not of a route, because
///    the canvas's keycap labels, the Behaviour Picker and the Combos route's form are
///    all derived from it and a session should pay for it once; it runs **after** the
///    session is live, so the canvas is drawn from the keymap it already has and picks
///    the catalogue up when it lands (`behaviourGeneration`). A refused list — or a list
///    whose every description was refused, which is a locked keyboard's signature, since
///    the list is unsecured and the descriptions are not — is reported, not swallowed:
///    `behaviourCatalogFailure` is what the Keymap route says beside the `#id` labels it
///    leaves behind.
/// 5. When the keyboard reports `.unlocked` — the user did the `studio_unlock`
///    gesture on the hardware, or `runSyntheticUnlock` did it for a demo —
///    `probeDeferredCapabilities()` settles what was deferred, so the Combos and
///    Behaviours routes open without a reconnect.
///
/// Step 5 is the wiring that makes a **locked** keyboard usable at all: without
/// it the connection succeeds but every fork-only route stays at `.notConfirmed`
/// for the session's whole life.
///
/// ## Two ways the unlock is noticed, one way it is applied
///
/// The unsolicited `core.lock_state_changed` announcement is the fast path, and
/// it stays the fast path: it is applied the moment it lands. It is not the only
/// path, because on real hardware it did not arrive — a live session sat on the
/// non-dismissable modal for four minutes after the keyboard was unlocked, while
/// a fresh handshake reported `Unlocked` (ticket 17 follow-up 1).
///
/// So while the session is locked it also **asks**: a bounded re-read of
/// `core.get_lock_state` — one of the three unsecured RPCs, so a locked keyboard
/// answers it — on an injected interval (`resynchroniseLockState`). It stops on
/// unlock, on a dropped link and when the session ends, and it never runs while
/// the session is unlocked. Both paths converge on `applyLockState`, which is the
/// only place that decides what a lock state means.
@MainActor
@Observable
final class EditorSession {
    /// What a session is being started against, so the connect screen can say
    /// which device it is working on while the handshake runs.
    enum ConnectingDevice: Equatable, Sendable {
        /// A Synthetic Device, which is the demo persona's.
        case demo(DemoDeviceOption)

        /// A keyboard over Bluetooth LE.
        case bluetooth(BLEKeyboard)

        /// A keyboard over USB CDC-ACM serial.
        case serial(SerialPort)

        /// The device's name, for the "Connecting to …" copy.
        var name: String {
            switch self {
            case .demo(let option): option.title
            case .bluetooth(let keyboard): keyboard.name
            case .serial(let port): port.name
            }
        }

        /// Whether this attempt is Demo Mode, which is what decides the banner
        /// before the session has connected.
        var isDemo: Bool {
            if case .demo = self { return true }
            return false
        }
    }

    /// Where the app is: nothing connected, a session starting, or a live
    /// session.
    enum Phase: Equatable {
        /// No session. The connect screen is showing.
        case disconnected

        /// A session is being started: the link exists, the handshake and
        /// Capability Probe have not finished.
        case connecting(ConnectingDevice)

        /// A live session. The shell is showing.
        case connected

        /// The last attempt failed, or a live session's link died. The connect
        /// screen shows why.
        case failed(String)
    }

    /// The current phase.
    private(set) var phase: Phase = .disconnected

    /// What `core.get_device_info` reported, once a session is live.
    private(set) var deviceName = ""

    /// The profile that applies to the keyboard this session reached, `nil` for a
    /// keyboard Tempered does not recognise.
    ///
    /// Recognition is a name and nothing else (ADR 0002: a capability is probed,
    /// never inferred from a version — and a *model* is recognised, never inferred
    /// from what answered): `DeviceProfile.applied(toReportedName:)` is the whole
    /// rule, and it runs on the name `core.get_device_info` reported, in `begin`.
    /// A Demo Mode session goes through the same call, because the Synthetic Device
    /// answers with the same name a real Temper reports.
    ///
    /// It is **session state, not app state**: cleared by `tearDownLink()` with
    /// everything else the session owned, so connecting a different keyboard cannot
    /// inherit the previous one's profile.
    private(set) var deviceProfile: DeviceProfile?

    /// The lock state the keyboard last reported, or `nil` when it has not said.
    /// "Unknown" is treated as locked, exactly as the client's write gate does.
    private(set) var lockState: StudioLockState?

    /// What the Capability Probe learned. A fresh session has probed nothing, so
    /// every fork-only route is closed until a probe answers.
    private(set) var capabilities = ProbedCapabilities()

    /// How many times this session has become **readable**: once when it went
    /// live, and once more for each time its keyboard unlocked.
    ///
    /// Every route that reads secured data keys its load on this value
    /// (`.task(id: session.documentGeneration)`), so "this session can be read
    /// now" is one published fact that re-runs every load, rather than an
    /// observer per model. It exists because a load is not a once-per-appearance
    /// event after all: the keymap and the runtime-behaviour pool are **secured**
    /// handlers, so a keyboard that was locked when its route appeared answered
    /// `UNLOCK_REQUIRED`, the route rendered its failure, and the unlock that
    /// fixed the keyboard told nobody who had already asked (ticket 17 follow-up
    /// 2: "the app asked to unlock, I unlocked and the lock modal went away, but
    /// the app still saying 'Keymap could not be read'").
    ///
    /// Monotonic and never reset, so a transition that happened while its route
    /// was off screen cannot be missed by a view that keys on it later. It is
    /// bumped in exactly three places, and all of them mean "the document on screen
    /// is not the keyboard's current state" (see `bumpDocumentGeneration()`):
    ///
    /// - a session became live — first connect and reconnect, once the
    ///   handshake's capabilities are in hand (`observeSession`);
    /// - a locked keyboard unlocked, **after** the deferred Capability Probes
    ///   settle, so a route this unlock opens has its capabilities before its
    ///   load runs;
    /// - **Discard Unsaved Changes** landed, because the keyboard's RAM is what
    ///   its NVS holds again and every document a route is showing describes RAM
    ///   that no longer exists (`discardUnsavedChanges`).
    ///
    /// Not bumped when the keyboard locks again: the document in hand is still the
    /// keyboard's own, and a re-read now would only be refused.
    private(set) var documentGeneration = 0

    /// The behaviour metadata this session read: every behaviour the keyboard
    /// described, with the parameter schemas the Behaviour Picker's editors are
    /// generated from.
    ///
    /// Session state, read **once**, by the handshake (`begin`) — the canvas labels,
    /// the picker and the Combos route's form are three readers of one catalogue, and
    /// each used to fetch it (`ticket 10` follow-up). `nil` until the read lands, and
    /// after a session ends: a route that asks before then draws `#id` labels, which is
    /// the same degradation a keyboard that describes nothing gets.
    private(set) var behaviourCatalog: BehaviourCatalog?

    /// Why the catalogue is absent or incomplete, when the keyboard would not describe
    /// its behaviours.
    ///
    /// Typed and published rather than swallowed, because an empty catalogue has no
    /// other symptom: every keycap keeps saying `#id` and the Behaviour Picker lists
    /// nothing, which reads as a keyboard with no behaviours instead of as a read that
    /// did not land (`KeymapRouteView` says so beside the labels). Cleared by the read
    /// that succeeds — the unlock path re-reads it, because `list_all_behaviors` is a
    /// **secured** handler and a locked keyboard answers `UNLOCK_REQUIRED`.
    private(set) var behaviourCatalogFailure: StudioError?

    /// Moves once per behaviour-metadata read — the "the catalogue changed" fact a
    /// route applies the late arrival on.
    ///
    /// Separate from `documentGeneration` on purpose: that one means "the document on
    /// screen is not the keyboard's state" and re-reads the keymap, which is exactly the
    /// wait this must not impose on the canvas. A route keys a second `.task` on this one
    /// and only applies the metadata.
    private(set) var behaviourGeneration = 0

    /// The demo persona for a live demo session, `nil` otherwise. Its presence is
    /// what makes the demo banner mandatory.
    private(set) var demo: DemoDeviceOption?

    /// The keyboard this session's link reaches, `nil` for a demo session. Its
    /// presence is what makes a failure offer a Reconnect.
    private(set) var link: SessionLink?

    /// The keyboard a **failed** session can be reconnected to, and the only thing
    /// that makes the connect screen offer a Reconnect button.
    ///
    /// Set when a connect fails and when a live link drops; cleared by a new
    /// attempt. It is never acted on automatically: nothing in this class
    /// reconnects, because a session that came back on its own could put an edit
    /// on a keyboard the user believes is disconnected.
    private(set) var reconnectTarget: SessionLink?

    /// Where BLE keyboards are discovered; the connect screen's BLE section reads
    /// it. Owned here rather than by the view so the radio and any live link
    /// outlive the connect screen, which disappears the moment a session starts.
    let discovery: BLEKeyboardDiscovery

    /// Where USB serial ports come from; the connect screen's serial section reads
    /// it. Owned here for the same reason `discovery` is, and it holds the driver
    /// and any live link.
    let serialPorts: SerialPortDiscovery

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

    /// How to end the session's link, for a transport that stays open when the
    /// client is dropped (a BLE peripheral is still connected until it is told
    /// not to be). A demo session's link is ended by dropping the synthetic
    /// session, so it has none.
    private var closeLink: (@Sendable () -> Void)?

    /// The task reading the session's lock state, and noticing when the link
    /// dies. One per session.
    private var sessionObserver: Task<Void, Never>?

    /// **Unsaved Changes**, per subsystem, as the keyboard announces them.
    ///
    /// Session state, not a route's: it has to outlive a route change (the canvas
    /// model comes and goes with the Keymap route, and an edit made there is still
    /// unsaved after a trip to Combos), and the two verbs it offers — Save and
    /// Discard — end or persist the whole session's state, not one pane's.
    ///
    /// It carries no guesswork: every flag moves on the keyboard's own
    /// `unsaved_changes_status_changed` and on nothing else, which is why the
    /// indicator can be trusted and why Save waits for the acknowledgement instead
    /// of clearing it itself.
    let unsavedChanges = UnsavedChanges()

    /// What the session is waiting on before it ends, when it cannot end yet.
    ///
    /// A quit or a disconnect with unsaved changes is an interruption, not a
    /// warning in a log: the app asks first, and this is the state that says which
    /// question is on screen. `nil` when nothing is pending.
    private(set) var pendingEnding: EndingRequest?

    /// The answer macOS is waiting for, installed by the app delegate for the
    /// duration of one quit question (`requestQuit`). Called with `true` when the
    /// app may terminate and `false` when it must not.
    private var quitDecision: (@MainActor (Bool) -> Void)?

    /// The clock the lock-state re-read waits on.
    ///
    /// Injected for the same reason `StudioClient` injects its deadline clock: a
    /// poll that can only be proved by waiting a real second is a poll nobody
    /// proves, and a test that sleeps is either slow or flaky.
    private let lockResyncClock: any DeadlineScheduling

    /// How long to wait between lock-state re-reads while the keyboard is locked.
    ///
    /// One second: short enough that the modal closes while the user is still
    /// looking at it, long enough that a locked session is not a busy loop. The
    /// frame is a few bytes on a link that is already up, and the poll exists only
    /// while the keyboard is locked, which is the one state in which the user is
    /// being asked to do something.
    private let lockResyncInterval: Duration

    /// The re-read that is waiting, if one is. `nil` means nothing is polled —
    /// the session is unlocked, or it is over, or a re-read is running right now
    /// and will re-arm itself.
    private var lockResync: DeadlineCancellation?

    init(
        discovery: BLEKeyboardDiscovery = BLEKeyboardDiscovery(),
        serialPorts: SerialPortDiscovery = SerialPortDiscovery(),
        lockResyncClock: any DeadlineScheduling = SystemDeadlineScheduler(),
        lockResyncInterval: Duration = .seconds(1)
    ) {
        self.discovery = discovery
        self.serialPorts = serialPorts
        self.lockResyncClock = lockResyncClock
        self.lockResyncInterval = lockResyncInterval
    }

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

    /// The failure the connect screen should show, when the last attempt ended
    /// badly. A live session never has one.
    var failureMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    /// The device a start is working on, for "Connecting to …" copy.
    var connectingDevice: ConnectingDevice? {
        if case .connecting(let device) = phase { return device }
        return nil
    }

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
    /// keyboard gets.
    func startDemo(_ option: DemoDeviceOption) async {
        leave()
        phase = .connecting(.demo(option))

        let synthetic = SyntheticDeviceSession(persona: option.persona)
        self.synthetic = synthetic

        await begin(
            transport: synthetic.clientTransport,
            demo: option,
            link: nil,
            closeLink: { synthetic.disconnect() }
        )
    }

    /// The `studio_unlock` gesture, performed on the synthetic device.
    ///
    /// On real hardware the user presses the key bound to `&studio_unlock`; in
    /// Demo Mode there is no keyboard to press, so the modal offers the gesture
    /// itself (honestly labelled). The device announces the change, the client
    /// publishes it, and the session's lock observer applies it here — including
    /// settling whatever the connected keyboard deferred while it was locked.
    ///
    /// The re-read afterwards is deliberate redundancy: the announcement is the
    /// path the app relies on, and a lock state that never arrived must not leave
    /// the non-dismissable modal stuck over a session that is in fact editable.
    /// It goes through `resynchroniseLockState()` rather than re-reading here, so
    /// the demo gesture and the hardware poll are one routine: a demo and a real
    /// keyboard cannot end up disagreeing about what an unlock means.
    func runSyntheticUnlock() async {
        guard let synthetic else { return }
        await synthetic.simulateUnlockGesture()
        await resynchroniseLockState()
    }

    // MARK: - Bluetooth LE

    /// Connects to a keyboard the BLE section found, then runs the same handshake
    /// a demo session does.
    ///
    /// One attempt, no retry: a refusal is reported with what to do about it
    /// (`BLEReconnectPolicy`), and trying again is the user's click. The link
    /// itself is opened by `discovery`, which is the only part of this that knows
    /// CoreBluetooth exists.
    func connectBLE(_ keyboard: BLEKeyboard) async {
        leave()
        phase = .connecting(.bluetooth(keyboard))
        link = .bluetooth(keyboard)

        do {
            let transport = try await discovery.connect(to: keyboard)
            let live = transport
            await begin(
                transport: transport,
                demo: nil,
                link: .bluetooth(keyboard),
                closeLink: { (live as? BLETransport)?.close() }
            )
        } catch {
            phase = .failed(Self.describe(error))
            reconnectTarget = .bluetooth(keyboard)
        }
    }

    // MARK: - USB serial

    /// Connects to a port the serial section listed, then runs the same handshake
    /// a demo session and a BLE keyboard do.
    ///
    /// One attempt, no retry: an unplugged cable or a port another program holds
    /// is reported with what to do about it (`SerialReconnectPolicy`), and trying
    /// again is the user's click. The link itself is opened by `serialPorts`, which
    /// is the only part of this that knows IOKit and the tty exist.
    ///
    /// There is no analogue of BLE's encryption requirement here — a USB link is a
    /// wire — but the port a user picked is the port that is opened: the protocol
    /// cannot recognise a keyboard from a CDC-ACM node, so nothing here second-
    /// guesses the choice.
    func connectSerial(_ port: SerialPort) async {
        leave()
        phase = .connecting(.serial(port))
        link = .serial(port)

        do {
            let transport = try await serialPorts.connect(to: port)
            let live = transport
            await begin(
                transport: transport,
                demo: nil,
                link: .serial(port),
                closeLink: { (live as? SerialTransport)?.close() }
            )
        } catch {
            phase = .failed(Self.describe(error))
            reconnectTarget = .serial(port)
        }
    }

    // MARK: - The one connect sequence

    /// Runs the handshake over any `Transport` and makes the session live.
    ///
    /// The order is the firmware's, not a preference: device info and lock state
    /// are the only unsecured reads (so they answer on a locked keyboard), and
    /// probing before the unlock defers the fork-only capabilities instead of
    /// failing.
    private func begin(
        transport: any Transport,
        demo: DemoDeviceOption?,
        link: SessionLink?,
        closeLink: (@Sendable () -> Void)?
    ) async {
        let client = StudioClient(transport: transport)
        self.client = client
        self.closeLink = closeLink

        do {
            let info = try await client.getDeviceInfo()
            let lock = try await client.getLockState()
            let probed = try await client.probeCapabilities()

            deviceName = info.name
            lockState = lock
            capabilities = probed
            // The one application step: from here on, everything that reads the
            // canvas or the Behaviour Picker sees a session that recognised this
            // keyboard. Applied before the phase flips, because the canvas's load is
            // keyed on the phase becoming live (`documentGeneration`).
            deviceProfile = DeviceProfile.applied(toReportedName: info.name)
            self.demo = demo
            self.link = link
            phase = .connected
            await observeSession(of: client)
            // A keyboard that was locked at connect is polled from here on, so
            // the user's `studio_unlock` is noticed even if the keyboard never
            // announces it.
            armLockResync()
            // The handshake's last read, and the one allowed to be slow: one
            // `get_behavior_details` per behaviour. The session is already live, so
            // the canvas is painting from the keymap while this runs, and a route
            // applies the catalogue through `behaviourGeneration` when it lands.
            await loadBehaviourMetadata()
        } catch {
            tearDownLink()
            phase = .failed(Self.describe(error))
            if let link {
                self.link = link
                reconnectTarget = link
            }
        }
    }

    /// Ends the session — leaving an editor, or giving up on a failed start.
    func leave() {
        sessionObserver?.cancel()
        sessionObserver = nil
        tearDownLink()
        demo = nil
        link = nil
        reconnectTarget = nil
        phase = .disconnected
    }

    /// Releases everything the session owned *except* the phase, so the two
    /// callers that end a session — a deliberate leave, and a link that died —
    /// cannot disagree about what has to be let go.
    private func tearDownLink() {
        // Nothing is re-read on a session that is over, or on a link that is gone.
        disarmLockResync()
        closeLink?()
        closeLink = nil
        synthetic?.disconnect()
        synthetic = nil
        client = nil
        deviceName = ""
        deviceProfile = nil
        lockState = nil
        capabilities = ProbedCapabilities()
        // The metadata described the keyboard this session was talking to; a later
        // session is a different keyboard with a different behaviour table.
        behaviourCatalog = nil
        behaviourCatalogFailure = nil
        // The keyboard this session was describing is gone, so its RAM no longer
        // says anything about what is on screen: a later session is a different
        // keyboard state, and an indicator carried across would be a lie about it.
        unsavedChanges.reset()
        // A quit that was waiting on this session can no longer be answered from
        // it, so it is refused rather than left blocking AppKit forever.
        pendingEnding = nil
        let reply = quitDecision
        quitDecision = nil
        reply?(false)
    }

    // MARK: - Unsaved Changes: save, discard, and ending the session

    /// **Save**: write every unsaved subsystem to the keyboard's NVS.
    ///
    /// The indicator does not clear here, and cannot be made to: `save_changes`
    /// returning means NVS was written, and the keyboard's own
    /// `unsaved_changes_status_changed(false)` is what says so on screen. A device
    /// that answers the save and never announces leaves the bar standing, which is
    /// the truthful picture rather than a hopeful one.
    func saveUnsavedChanges() async {
        guard let client else { return }
        await unsavedChanges.save(using: client)
    }

    /// **Discard Unsaved Changes**: reload every unsaved subsystem from NVS.
    ///
    /// Two consequences beyond the flags, and both matter:
    ///
    /// - Every route's document is now stale — the keyboard's RAM is what its NVS
    ///   holds — so the session publishes a new `documentGeneration` and the canvas
    ///   re-reads (`KeymapRouteView`).
    /// - The undo history described state that no longer exists. The canvas drops it
    ///   as soon as `unsavedChanges.discardGeneration` moves, so ⌘Z cannot resurrect
    ///   a change the user just discarded (`KeymapModel.discardEdits`).
    func discardUnsavedChanges() async {
        guard let client else { return }
        await unsavedChanges.discard(using: client)
        guard unsavedChanges.failure == nil else { return }
        bumpDocumentGeneration()
    }

    /// The user asked to leave the session.
    ///
    /// Ends it immediately when nothing would be lost. When the keyboard is
    /// holding RAM-only edits it raises the warning instead and returns: the caller
    /// is a button, and the answer comes back through `resolveEnding`.
    func requestDisconnect() {
        guard !unsavedChanges.isClean else {
            leave()
            return
        }
        pendingEnding = .disconnect
    }

    /// macOS asked whether Tempered may quit.
    ///
    /// - Returns: `true` when the app may terminate now — nothing is connected, or
    ///   nothing is unsaved — and `false` when the question cannot be answered yet.
    ///   In the second case the warning is raised on screen and `reply` is called
    ///   with the answer once the user has chosen, because AppKit is holding the
    ///   termination open (`.terminateLater`).
    ///
    /// The decision is the session's, not the delegate's: only the session knows
    /// what the keyboard announced, and a delegate that decided for itself would be
    /// a second source of truth about whether work would be lost.
    func requestQuit(_ reply: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard isConnected, !unsavedChanges.isClean else { return true }
        pendingEnding = .quit
        quitDecision = reply
        return false
    }

    /// Answers the pending quit or disconnect with what the user chose.
    ///
    /// A save or discard that did **not** land keeps the session open and shows
    /// why: ending anyway would lose exactly the work the user asked to keep, and a
    /// quit that proceeded on a failed save would be the app discarding edits on the
    /// user's behalf.
    func resolveEnding(_ resolution: EndingResolution) async {
        guard let ending = pendingEnding else { return }

        switch resolution {
        case .cancel:
            pendingEnding = nil
            let reply = quitDecision
            quitDecision = nil
            reply?(false)

        case .save:
            await saveUnsavedChanges()
            guard unsavedChanges.failure == nil else { return }
            finish(ending)

        case .discard:
            await discardUnsavedChanges()
            guard unsavedChanges.failure == nil else { return }
            finish(ending)
        }
    }

    /// Ends the session the way the pending question asked: leaving for a
    /// disconnect, and releasing AppKit for a quit.
    private func finish(_ ending: EndingRequest) {
        pendingEnding = nil
        switch ending {
        case .disconnect:
            leave()
        case .quit:
            let reply = quitDecision
            quitDecision = nil
            reply?(true)
        }
    }

    // MARK: - Lock updates, deferred probes, and the end of a link

    /// Watches the one stream that says both things the session needs: the
    /// keyboard's lock state, and that its link is gone.
    ///
    /// `StudioClient` finishes its event streams when the link dies, so the loop
    /// ending while the session is still live *is* the drop signal — for a BLE
    /// keyboard and for the USB transport ticket 19 will add, with no extra
    /// plumbing per transport. A `leave()` also ends the loop, which is why the
    /// phase is checked rather than assumed.
    private func observeSession(of client: StudioClient) async {
        sessionObserver?.cancel()
        // A live session is a readable one, and its capabilities are already in
        // hand (`begin` probes before it gets here) — so this is where a first
        // connect and every reconnect publish "read now". A view that is already
        // on screen re-runs its load instead of showing the previous session's.
        bumpDocumentGeneration()
        // The Unsaved Changes indicator's only source. A separate subscriber on
        // the same pump the lock stream reads, so a notification arriving between
        // a request and its reply reaches the indicator exactly as it reaches
        // anything else — the pump already proves that ordering
        // (`StudioClientNotificationTests`). Nothing polls
        // `check_unsaved_changes` for it, and nothing clears it locally.
        unsavedChanges.observe(await client.notifications())
        sessionObserver = Task { [weak self] in
            for await state in await client.lockStateUpdates() {
                guard let self else { return }
                self.applyLockState(state)
            }
            guard let self, self.phase == .connected else { return }
            self.reportLinkLoss()
        }
    }

    /// Applies the keyboard's lock state — from an announcement, from a re-read,
    /// from the handshake, or from a refusal that named the lock. The one place
    /// that decides what a lock state means.
    private func applyLockState(_ state: StudioLockState) {
        // Read before the assignment: an unlock is a *transition*, and a repeated
        // `.unlocked` — the announcement, then the poll's re-read of the same
        // answer — is not a second one. One unlock is one reload.
        let wasReadable = !isLocked
        lockState = state
        // …and the one place that decides whether the state is re-read: a locked
        // keyboard is, an unlocked one is not. A keyboard that locks itself
        // mid-session therefore starts being polled, with no extra wiring.
        if state == .unlocked {
            disarmLockResync()
        } else {
            armLockResync()
        }
        guard state == .unlocked, !wasReadable else { return }
        // Not awaited here: this runs inside the lock-state stream, and probing
        // is a conversation of its own whose replies arrive on the client's
        // pump. Blocking the stream on it would delay every later lock change.
        Task {
            await self.settleDeferredProbes()
            // The behaviour metadata is the other read a lock refuses, and it is not a
            // capability: nothing probes for it, so this is the only place that asks
            // again. Only when the first read did not land — a catalogue in hand still
            // describes the same keyboard.
            if self.behaviourCatalogFailure != nil {
                await self.loadBehaviourMetadata()
            }
            // After the probes, never before: a route this unlock opens (Combos,
            // Behaviours) must have its capabilities in hand when the load keyed
            // on the bump runs.
            self.bumpDocumentGeneration()
        }
    }

    /// Publishes "this session can be read now" — the one fact every secured-data
    /// route keys its load on. The only place the generation moves, so it is
    /// monotonic by construction.
    private func bumpDocumentGeneration() {
        documentGeneration += 1
    }

    /// The keyboard's editable state changed **outside** the routes' own models — a keymap
    /// document was imported through the same writes the editor uses
    /// (`KeymapArchiveTransfer`).
    ///
    /// Every route's loaded document is stale after that, and none of them knows it: the
    /// canvas paints the layers it read when it opened, the Combos route the pool it read,
    /// the Behaviours route the pool it read. So this republishes the same fact a connect and
    /// an unlock publish, and every `.task(id: session.documentGeneration)` re-reads without a
    /// reconnect and without a second observer per model.
    ///
    /// Call it **after** an import's writes have finished, never before: a route that re-read
    /// mid-import would paint a half-applied document, which is exactly what
    /// `KeymapArchiveOutcome` exists to report instead.
    func documentStateDidChange() {
        bumpDocumentGeneration()
    }

    // MARK: - Noticing an unlock the keyboard never announced

    /// Re-reads the keyboard's lock state and applies it exactly as an
    /// announcement is applied.
    ///
    /// The announcement is the fast path and stays it. This is the fallback for
    /// the case found on the owner's keyboard (ticket 17 follow-up 1): the
    /// keyboard was unlocked, a fresh handshake straight afterwards reported
    /// `Unlocked`, and the live session never moved — the non-dismissable modal
    /// stood for 240 seconds and the deferred Capability Probes never settled,
    /// because nothing re-read `get_lock_state` on a live session.
    ///
    /// `core.get_lock_state` is one of the three unsecured RPCs, so asking a
    /// locked keyboard is legal and answers. That is what makes a poll
    /// spec-compliant rather than a workaround.
    ///
    /// - Only while locked. Nothing is asked of an unlocked session: there is
    ///   nothing to learn and no modal to close.
    /// - The answer goes through `applyLockState`, so an unlock closes the modal
    ///   *and* settles the deferred probes through the same path the notification
    ///   uses.
    /// - A read that fails changes nothing. The session keeps failing closed on
    ///   "unknown means locked", and the poll continues: it never infers
    ///   `unlocked` from silence.
    func resynchroniseLockState() async {
        // Whatever was waiting is superseded by this read; the arming at the end
        // decides what happens next.
        disarmLockResync()
        guard phase == .connected, isLocked, let client else { return }
        if let state = try? await client.getLockState() {
            applyLockState(state)
        }
        // Re-armed on the same terms it was disarmed by: still locked (or still
        // unknown, which fails closed) and still live. An unlock has already
        // disarmed it from `applyLockState`, so this is a no-op by then.
        armLockResync()
    }

    /// Arms one re-read, if a session is live, the keyboard is locked and nothing
    /// is already waiting.
    private func armLockResync() {
        guard lockResync == nil, phase == .connected, client != nil, isLocked else { return }
        lockResync = lockResyncClock.arm(timeout: lockResyncInterval) { [weak self] in
            guard let self else { return }
            await self.resynchroniseLockState()
        }
    }

    /// Stops the re-read: on unlock, when the link dies, and when the session
    /// ends. Cancelling an already-fired wait is harmless, which is why every
    /// stop path can call it unconditionally.
    private func disarmLockResync() {
        lockResync?.cancel()
        lockResync = nil
    }

    // MARK: - Behaviour metadata

    /// Reads the keyboard's behaviour catalogue, once per session.
    ///
    /// Two requests per behaviour (`list_all_behaviors`, then one
    /// `get_behavior_details` each; the protocol has no batch form), so this is the one
    /// handshake step proportional to the device. Called at the end of `begin` — after
    /// the session is live — and again after an unlock settles, because the two halves of
    /// this read are gated **differently**, and that asymmetry is the whole reason the
    /// re-read exists:
    ///
    /// - `list_all_behaviors` is one of exactly **three unsecured** tags
    ///   (`SyntheticDeviceState.isSecured`, read from `app/src/studio/rpc.c`), so a locked
    ///   keyboard answers it;
    /// - `get_behavior_details` is **secured**, so a locked keyboard refuses it — every
    ///   time, for every behaviour.
    ///
    /// A locked session therefore reads a full list and not one description, and
    /// `KeymapLoader.loadBehaviourCatalog` reports that all-refused catalogue as the
    /// lock's own refusal rather than as an empty success. That is what puts a sentence
    /// beside the `#id` labels, and what makes the post-unlock re-read fire at all
    /// (`applyLockState` only re-reads when `behaviourCatalogFailure` is set).
    ///
    /// A refusal is published, never dropped: `behaviourCatalogFailure` is what the
    /// Keymap route shows, and the next successful read clears it.
    private func loadBehaviourMetadata() async {
        guard let client, phase == .connected else { return }
        do {
            behaviourCatalog = try await KeymapLoader.loadBehaviourCatalog(using: client)
            behaviourCatalogFailure = nil
        } catch let error as StudioError {
            behaviourCatalogFailure = error
        } catch {
            // The loader only throws what the client threw, and the client only throws
            // `StudioError`; anything else is a bug and still not a silent empty catalogue.
            behaviourCatalogFailure = .unexpectedResponse
        }
        behaviourGeneration += 1
    }

    /// Settles the Capability Probes a **locked** keyboard deferred.
    ///
    /// This is the gap the lock fix left open: `StudioClient` records the
    /// deferral, and without this call nothing ever asked again, so a real
    /// keyboard that was locked at connect kept its Combos and Behaviours routes
    /// at "Not confirmed" for the whole session.
    ///
    /// Idempotent by construction: `probeDeferredCapabilities()` asks only for
    /// what is still waiting, and a no-op when nothing is. A probe that fails for
    /// a reason the client does not treat as a verdict leaves the capability
    /// deferred — the route stays visibly "Not confirmed" rather than silently
    /// closing — and the next unlock tries again.
    private func settleDeferredProbes() async {
        guard let client, capabilities.awaitsUnlock else { return }
        guard let probed = try? await client.probeDeferredCapabilities() else { return }
        capabilities = probed
    }

    /// A live session's link died.
    ///
    /// Visible, terminal and honest: the session is ended, the reason is on
    /// screen, and a Reconnect button appears for the keyboard that dropped.
    /// Nothing reconnects on its own and nothing is left waiting on a reply that
    /// cannot come (`StudioClient` has already failed every request in flight).
    ///
    /// Which sentence is shown is decided by **which link died**, because that is
    /// the difference a person needs: a radio that left range and a cable that
    /// came out need the same action and a different explanation. The transport is
    /// not consulted for it — a dropped link's own error can arrive on a second
    /// stream after the session has already ended, so the copy is written from the
    /// one fact that is certain (`link`), and the typed reason stays in
    /// `discovery.lastError` / `serialPorts.lastError`.
    private func reportLinkLoss() {
        let link = self.link
        let name = deviceName.isEmpty ? (link?.name ?? "your keyboard") : deviceName

        sessionObserver?.cancel()
        sessionObserver = nil
        tearDownLink()
        demo = nil
        self.link = nil

        switch link {
        case .bluetooth?:
            if case .encryptionRequired? = discovery.lastError {
                phase = .failed(
                    """
                    The link to \(name) ended because it could not be encrypted. Pair the keyboard again \
                    in System Settings › Bluetooth, then reconnect.
                    """
                )
            } else {
                phase = .failed(
                    "The link to \(name) was lost. Reconnect to keep editing — \(Self.reconnectPolicy)"
                )
            }

        case .serial?:
            phase = .failed(
                """
                The cable to \(name) was disconnected, or the port went away. Reconnect to keep \
                editing — \(Self.reconnectPolicy)
                """
            )

        case nil:
            phase = .failed(
                "The link to \(name) was lost. Reconnect to keep editing — \(Self.reconnectPolicy)"
            )
        }
        reconnectTarget = link
    }

    /// The half of the dropped-link copy that every link shares: what Tempered
    /// does **not** do, and why. One string rather than three, because it is a
    /// policy about not reconnecting behind the user's back, and three copies of a
    /// policy are three policies waiting to disagree. Each branch keeps the
    /// sentence that says *which* link died, and this is the sentence that says
    /// what happens next.
    private static let reconnectPolicy = """
        Tempered will not reconnect on its own, because an edit written to a keyboard \
        you think is disconnected is worse than a session that stops.
        """

    // MARK: - Failure copy

    /// A failed start, in the user's terms. The typed error stays the source of
    /// truth; `StudioError.userFacing(.sessionStart)` chooses the sentence, and the
    /// two transport failures choose their own (`BLELinkError.userFacing`,
    /// `SerialLinkError.userFacing`), because a link that failed before a session
    /// existed is not a Studio error at all.
    nonisolated static func describe(_ error: any Error) -> String {
        if let ble = error as? BLELinkError {
            return ble.userFacing
        }
        if let serial = error as? SerialLinkError {
            return serial.userFacing
        }
        guard let error = error as? StudioError else {
            return "The session could not start. Try again."
        }
        return error.userFacing(.sessionStart)
    }
}

extension BLELinkError {
    /// The keyboard a failure names, when it names one — for copy that has no
    /// other way to know which keyboard it is talking about.
    var keyboardName: String? {
        switch self {
        case .radioUnavailable, .characteristicMissing: nil
        case .keyboardUnreachable(let name): name
        case .encryptionRequired(let name): name
        case .linkLost(let name): name
        case .writeRefused(let name, _): name
        case .connectFailed(let name, _): name
        }
    }
}
