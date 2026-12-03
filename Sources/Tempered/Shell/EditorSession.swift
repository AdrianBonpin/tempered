import Foundation
import Observation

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
///
/// ## What lives where
///
/// This file is the session's state machine — what a session is, how one starts,
/// and how one ends — and the read surface the shell binds to. Every other reason
/// to change it has a file of its own:
///
/// | Reason | File |
/// | --- | --- |
/// | what Demo Mode can be started against | `DemoMode.swift` |
/// | how each transport's link is opened | `SessionAttempt.swift` |
/// | the BLE and serial connect calls | `EditorSession+Connect.swift` |
/// | starting Demo Mode, and the synthetic unlock | `EditorSession+DemoMode.swift` |
/// | what a dropped link says | `SessionLink.swift` |
/// | Save, Discard, and ending a session | `SessionEnding.swift` |
/// | the bounded lock-state re-read | `LockResync.swift`, `EditorSession+LockResync.swift` |
/// | what a lock state means | `EditorSession+LockState.swift` |
/// | the behaviour catalogue | `BehaviourMetadataLoader.swift`, `EditorSession+BehaviourMetadata.swift` |
/// | the Session section's battery | `BatteryReadout.swift`, `EditorSession+Battery.swift` |
/// | a failed start, in the user's terms | `EditorSession+FailureCopy.swift` |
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

    // MARK: - What the session knows about its keyboard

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
    ///
    /// Assignable from elsewhere in the module, which is not laxness: the one place
    /// that decides what a lock state means is `EditorSession+LockState.swift`, and
    /// Swift's `private(set)` stops at the file. Nothing else assigns it.
    var lockState: StudioLockState?

    /// What the Capability Probe learned. A fresh session has probed nothing, so
    /// every fork-only route is closed until a probe answers.
    ///
    /// Assignable from `EditorSession+LockState.swift`, which settles the probes a
    /// locked keyboard deferred; the handshake's probe in `begin` is the only other
    /// assignment.
    var capabilities = ProbedCapabilities()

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

    /// The behaviour metadata this session read, and the read that fills it.
    ///
    /// A collaborator rather than three properties here because the catalogue, the
    /// failure and the generation are one fact with three faces
    /// (`BehaviourMetadataLoader`); the session publishes them under the names the
    /// shell reads (`EditorSession+BehaviourMetadata.swift`).
    let behaviourMetadata = BehaviourMetadataLoader()

    /// The Session section's battery, and the reads that fill it.
    ///
    /// A collaborator for the same reason the behaviour catalogue is: the session
    /// kind, the last verdict and the in-flight flag are one fact with three faces
    /// (`BatteryReadout`), and the read-out is where the rule "a read only ever
    /// happens inside a live Bluetooth session" lives rather than in a view. Attached
    /// the moment the session goes live and detached with everything else the session
    /// owned (`EditorSession+Battery.swift`).
    let battery = BatteryReadout()

    // MARK: - What the session is connected to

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
    ///
    /// Readable from `EditorSession+DemoMode.swift`, which is where the one gesture
    /// a Synthetic Device performs on demand lives; settable only here.
    private(set) var synthetic: SyntheticDeviceSession?

    /// How to end the session's link, for a transport that stays open when the
    /// client is dropped (a BLE peripheral is still connected until it is told
    /// not to be). A demo session's link is ended by dropping the synthetic
    /// session, so it has none.
    private var closeLink: (@Sendable () -> Void)?

    /// The task reading the session's lock state, and noticing when the link
    /// dies. One per session.
    private var sessionObserver: Task<Void, Never>?

    // MARK: - Unsaved Changes, and the way out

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
    ///
    /// Raised and resolved by `SessionEnding.swift`: internal so those verbs — and
    /// nothing else — can move it, because only they can answer AppKit.
    var pendingEnding: EndingRequest?

    /// The answer macOS is waiting for, installed by the app delegate for the
    /// duration of one quit question (`requestQuit`). Called with `true` when the
    /// app may terminate and `false` when it must not.
    ///
    /// Internal for the same reason `pendingEnding` is: it belongs to the ending
    /// machinery, which lives in `SessionEnding.swift`.
    var quitDecision: (@MainActor (Bool) -> Void)?

    /// Whether the document rail is collapsed, leaving the canvas the whole width.
    ///
    /// Session state, not a view's: the spec makes the collapse state **per
    /// session**, so a route change, a re-read or an unlock cannot restore a rail
    /// the person put away, and a new session starts with it **collapsed**
    /// (`tearDownLink`) — the canvas is what the editor is for, and the rail is one
    /// toolbar click away.
    private(set) var isDocumentRailCollapsed = true

    /// The one way the rail moves, so the shell never assigns the flag itself.
    func toggleDocumentRail() {
        isDocumentRailCollapsed.toggle()
    }

    // MARK: - The lock-state poll

    /// The bounded re-read of `core.get_lock_state` that notices an unlock the
    /// keyboard never announced. It owns the wait; when to arm it is the session's
    /// (`EditorSession+LockResync.swift`).
    let lockResync: LockResync

    init(
        discovery: BLEKeyboardDiscovery = BLEKeyboardDiscovery(),
        serialPorts: SerialPortDiscovery = SerialPortDiscovery(),
        lockResyncClock: any DeadlineScheduling = SystemDeadlineScheduler(),
        lockResyncInterval: Duration = .seconds(1)
    ) {
        self.discovery = discovery
        self.serialPorts = serialPorts
        self.lockResync = LockResync(clock: lockResyncClock, interval: lockResyncInterval)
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
    var availability: RouteAvailability {
        RouteAvailability(capabilities: capabilities, keyboardTest: keyboardTestOffer)
    }

    /// Whether the Editor section offers **Keyboard Test** in this session.
    ///
    /// Not a capability question: a Synthetic Device has no HID device, so the surface is
    /// *absent* there rather than disabled with a reason (`KeyboardTestOffer` says why). A
    /// live session offers it — over a cable, scoped by the port it connected through, and
    /// over Bluetooth, scoped to the HID node macOS publishes for the keyboard and confirmed by
    /// a press.
    var keyboardTestOffer: KeyboardTestOffer {
        KeyboardTestOffer.of(isDemo: isDemo, link: link)
    }

    /// What the sidebar draws and where a selection may land — the capability gate and the
    /// offer, resolved once (`SidebarRoutes`).
    var sidebarRoutes: SidebarRoutes { SidebarRoutes(availability: availability) }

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

    /// The lock in one word, for the route header.
    ///
    /// `lockSummary` is the Session section's sentence; the header shares its line
    /// with the route's title, so it gets the short form. Unknown fails closed and
    /// says so rather than claiming either state.
    var lockWord: String {
        switch lockState {
        case .locked: "Locked"
        case .unlocked: "Unlocked"
        case nil: "Lock unknown"
        }
    }

    // MARK: - The one connect sequence

    /// Starts a session against whatever the connect screen asked for: one
    /// attempt, over the link that attempt names, through the same handshake every
    /// case gets.
    ///
    /// A transport failure — a radio that refused, a port another program holds —
    /// is reported here, because there is no session yet to report it from. A
    /// failure *inside* the handshake is `begin`'s, which ends the attempt it had
    /// already started.
    func start(_ attempt: SessionAttempt) async {
        leave()
        phase = .connecting(attempt.connectingDevice)
        link = attempt.link

        do {
            let opened = try await attempt.open(discovery: discovery, serialPorts: serialPorts)
            synthetic = opened.synthetic
            await begin(
                transport: opened.transport,
                demo: attempt.demo,
                link: attempt.link,
                closeLink: opened.close,
                batterySource: opened.battery
            )
        } catch {
            phase = .failed(Self.describe(error))
            reconnectTarget = attempt.link
        }
    }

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
        closeLink: (@Sendable () -> Void)?,
        batterySource: (any BatteryReadingSource)?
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
            // The session is live, so the Session section's battery read-out starts:
            // what this link can report, and — for a Bluetooth link — one read of the
            // Battery Service instances it serves. It does not wait for the metadata
            // read below (that is the handshake's longest step and has nothing to do
            // with battery), and it never opens anything: it reads through the link
            // this session already owns (`BatteryReadout`).
            battery.attach(batterySession, source: batterySource)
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
        behaviourMetadata.reset()
        // The battery read-out belonged to the link that just ended: no level, no
        // source to ask, and an answer still in flight is discarded rather than
        // published onto the next session (`BatteryReadout.detach`).
        battery.detach()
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
        // The rail's collapse belonged to the editor that is over; a different
        // keyboard is a different editor, and a layout nobody chose for this one
        // would be inherited silently. The next session starts collapsed, as every
        // session does.
        isDocumentRailCollapsed = true
    }

    // MARK: - Watching the link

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

    /// Publishes "this session can be read now" — the one fact every secured-data
    /// route keys its load on. The only place the generation moves, so it is
    /// monotonic by construction.
    ///
    /// Internal because the two other callers are the two other bumps: an unlock
    /// applied in `EditorSession+LockState.swift` (after the probes settle) and a
    /// discard in `SessionEnding.swift` (the keyboard's RAM is its NVS again).
    func bumpDocumentGeneration() {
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

    /// A live session's link died.
    ///
    /// Visible, terminal and honest: the session is ended, the reason is on
    /// screen, and a Reconnect button appears for the keyboard that dropped.
    /// Nothing reconnects on its own and nothing is left waiting on a reply that
    /// cannot come (`StudioClient` has already failed every request in flight).
    ///
    /// Which sentence is shown is decided by **which link died**
    /// (`SessionLink.reconnectionMessage(for:name:encryptionRequired:)`), because
    /// that is the difference a person needs: a radio that left range and a cable
    /// that came out need the same action and a different explanation. The transport
    /// is not consulted for it — a dropped link's own error can arrive on a second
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

        let encryptionRequired: Bool
        if case .encryptionRequired? = discovery.lastError {
            encryptionRequired = true
        } else {
            encryptionRequired = false
        }
        phase = .failed(
            SessionLink.reconnectionMessage(
                for: link,
                name: name,
                encryptionRequired: encryptionRequired
            )
        )
        reconnectTarget = link
    }
}
