import Foundation

/// Everything the Keyboard Test knows, as one value — the whole state machine, folded
/// from `HIDObserverEvent`s and nothing else.
///
/// It is a plain `struct` on purpose: every transition is a `mutating func` a test can
/// call forty times a second without a run loop, an observer, or a device, and the
/// presentation is a pure function of it. The model above it (`KeyboardTestModel`) only
/// owns an observer and publishes this; the driver below it only reports facts.
///
/// The order the states are consulted in is the order the surface must respect, and it
/// is the reason this is one value rather than four flags:
///
/// 1. **consent** — nothing is watched until Input Monitoring is on, so consent is asked
///    for in context and its answer gates everything;
/// 2. **scoping** — which HID interface is this keyboard (or: why that cannot be said);
/// 3. **capture** — is anything being observed (or: seized, not permitted, failed);
/// 4. **what is pressed** — the glow, and the layer inferred from it.
struct KeyTestState: Equatable, Sendable {
    /// What this session offers, and the USB identity its HID interfaces are joined by.
    var offer: KeyboardTestOffer = .absentDemoMode

    /// Whether the pre-flight has answered. Before it does, the surface says it is
    /// checking rather than claiming a consent state it has not read.
    var hasCheckedAccess = false

    /// macOS's last answer about Input Monitoring.
    var access: InputMonitoringAccess = .notDetermined

    /// Whether this surface has asked. Kept so the surface can say "asked — waiting for
    /// macOS" instead of re-raising a prompt on every redraw.
    var hasRequestedAccess = false

    /// Whether the registry has been listed at least once.
    var hasListedInterfaces = false

    /// Every HID interface the registry last reported, unfiltered.
    var interfaces: [HIDDeviceDescription] = []

    /// How the observation is going.
    var capture: KeyTestCaptureState = .idle

    /// How **capture mode** is going: the optional event tap that holds keys back from the
    /// app behind the window. Distinct from `capture`, which is the observer reading the
    /// keyboard's own HID interface (ADR 0007 names the difference: one reads, one holds
    /// back). It is a value so every transition is a unit test without a tap or a TCC.
    var captureMode = KeyTestCaptureMachine()

    /// The usages currently down, in press order.
    var pressed: [KeyTestUsage] = []

    /// The layer the person chose to look at, or `nil` for the keymap's own first layer.
    var pinnedLayerID: UInt32?

    /// The interface confirmed by a press, when the join needed confirming.
    var confirmedInterfaceID: UInt64?

    init(offer: KeyboardTestOffer = .absentDemoMode) {
        self.offer = offer
    }

    // MARK: - Folding the driver's events

    /// Applies one event.
    mutating func apply(_ event: HIDObserverEvent) {
        switch event {
        case .access(let access):
            hasCheckedAccess = true
            self.access = access

        case .interfaces(let interfaces):
            hasListedInterfaces = true
            self.interfaces = interfaces

        case .capture(let capture):
            self.capture = capture
            if !capture.isObserving {
                // A capture that is not running observes nothing: keeping the last
                // presses would leave a keycap glowing under a message that says the
                // test stopped.
                pressed = []
            }
            // Capture mode is offered only while a keyboard is watched, and it ends when
            // the observation does (the test closing, the session ending, a seized device).
            captureMode.apply(capture.isObserving ? .observationStarted : .observationEnded)

        case .pressed(let usages):
            pressed = usages

        case .confirmed(let registryID):
            confirmedInterfaceID = registryID

        case .failed(let message):
            // The observer could not do its job at all; the surface says so with the OS's own
            // words in the technical micro copy, and stops claiming to observe.
            capture = .failed(code: message)
            pressed = []
        }
    }

    /// Records that the request was made. The answer still arrives as `.access`.
    mutating func requestedAccess() {
        hasRequestedAccess = true
    }

    /// Folds one capture-mode event into the machine beside the observation.
    mutating func apply(_ event: KeyTestCaptureEvent) {
        captureMode.apply(event)
    }

    /// Pins the layer to look at. `nil` returns to the keymap's own first layer.
    mutating func pin(layerID: UInt32?) {
        pinnedLayerID = layerID
    }

    // MARK: - The two decisions the state carries

    /// Which HID interfaces are the keyboard being edited, or why that cannot be said.
    ///
    /// The keyboard's link decides how the registry is joined: a USB-serial session has the
    /// port's USB identity, and a Bluetooth session has no join key at all, so its candidates
    /// are the Bluetooth keyboard nodes and a press settles them (ticket 17).
    ///
    /// A confirmed interface settles a join the registry could not: the person pressed a
    /// key, and the interface that reported it is the keyboard (see
    /// `HIDObserverEvent.confirmed`).
    var scoping: HIDScoping {
        let resolved = HIDScoping.resolve(join: offer.device?.join, interfaces: interfaces)
        guard case .needsConfirmation(let candidates) = resolved,
              let confirmedInterfaceID,
              let confirmed = candidates.first(where: { $0.registryID == confirmedInterfaceID })
        else { return resolved }
        return .scoped([confirmed])
    }

    /// The consent the surface shows.
    var consent: InputMonitoringConsent {
        InputMonitoringConsent(stage: InputMonitoringConsent.Stage(access))
    }
}
