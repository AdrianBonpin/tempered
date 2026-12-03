import Foundation
import Observation

/// The Keyboard Test's model: the one place that owns an observer, and the only place
/// that decides *when* to ask for permission.
///
/// It is deliberately thin. Every decision it could make is in a value beside it —
/// `HIDScoping`, `InputMonitoringConsent`, `KeyTestCaptureDecision`, `KeyTestGlow`,
/// `KeyTestLayerChoice`, `KeyTestReporter` — and all this class does is own the driver,
/// fold its events into `KeyTestState`, and publish. That split is what lets every
/// verdict the surface can render be proven with the IOKit driver absent (`FakeHIDObserver`
/// in the tests), which is the ticket's seam.
///
/// ## Permission is asked here, and only here
///
/// `open()` is called when the **Keyboard Test route appears** — not when the app
/// launches, not when a session connects, not when the sidebar is built. Nothing else in
/// Tempered calls `requestAccess()`, which is the whole of "Input Monitoring is requested
/// only when the test opens" (spec, ADR 0004). The pre-flight (`checkAccess()`) never
/// prompts, so the surface can say what the state is before it asks for anything.
///
/// ## Nothing is watched twice
///
/// The driver is created once per model and stopped when the surface closes, and the
/// interfaces are opened exactly once per join (`observingRequested`). A HID report
/// arrives many times a second; a listing is a snapshot; neither should re-open anything.
@MainActor
@Observable
final class KeyboardTestModel {
    /// The machine's state — consent, scope, capture, presses.
    private(set) var state = KeyTestState()

    /// The keymap, classified for the test. `nil` until it has been read.
    private(set) var index: KeyTestBindingIndex?

    /// The keymap as it was read — the document the surface's canvas draws its keycaps
    /// and labels from (`index` is what the *decisions* need; this is what the paint
    /// needs).
    private(set) var loadedDocument: KeymapDocument?

    /// Why the keymap could not be read, when it could not.
    private(set) var keymapFailure: String?

    /// Bumped when there is something new to say out loud, so a view can post the
    /// announcement once per press rather than once per redraw.
    private(set) var announcementToken = 0

    /// The sentence to announce, beside `announcementToken`.
    private(set) var announcement = ""

    /// Whether the keymap has been read at all — a load that has not run is not a
    /// failure, and the surface says the difference.
    private(set) var hasLoadedKeymap = false

    /// The observer, built on the first `open()` so that opening the route is the only
    /// thing that can ask macOS for anything.
    @ObservationIgnored private var observer: (any HIDObserverDriving)?

    /// The task reading the observer's events. One per observer.
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    /// Whether the joined interfaces have been opened, so a repeated listing cannot open
    /// them twice.
    @ObservationIgnored private var observingRequested = false

    /// How the observer is built. Injected so a test can drive the whole surface without
    /// a keyboard; the default is the real one.
    @ObservationIgnored private let makeObserver: @MainActor () -> any HIDObserverDriving

    /// How the capture tap is built. Injected for the same reason as the observer: the whole
    /// capture machine is proven without installing a tap or touching TCC.
    @ObservationIgnored private let makeTap: @MainActor () -> any KeyboardEventTapDriving

    /// How Accessibility is read and asked for. Injected so no unit test trips a consent
    /// prompt; the default is the one platform service.
    @ObservationIgnored private let accessibility: any AccessibilityAccessChecking

    /// The capture tap, built on the first start so that opening the route is the only thing
    /// that can install anything.
    @ObservationIgnored private var tap: (any KeyboardEventTapDriving)?

    /// The task reading the tap's events. One per tap.
    @ObservationIgnored private var tapEventTask: Task<Void, Never>?

    /// The in-flight Accessibility read, cancelled when a newer one starts.
    @ObservationIgnored private var accessibilityTask: Task<Void, Never>?

    init(
        makeObserver: @escaping @MainActor () -> any HIDObserverDriving = { IOKitHIDObserver() },
        makeTap: @escaping @MainActor () -> any KeyboardEventTapDriving = { CoreGraphicsEventTap() },
        accessibility: any AccessibilityAccessChecking = SystemAccessibilityAccess()
    ) {
        self.makeObserver = makeObserver
        self.makeTap = makeTap
        self.accessibility = accessibility
    }

    /// What the surface draws and says, right now.
    ///
    /// The modifier convention is the loaded document's — the session's own choice, carried
    /// from the Settings pane through the keymap load — so the sentences this surface
    /// composes and the keycaps it lights spell a modifier the same way. A test that has not
    /// read a keymap yet has no document to ask, and a first-run default is the right answer
    /// for copy that names no modifier anyway.
    var presentation: KeyTestPresentation {
        KeyTestReporter.present(
            state: state,
            index: index,
            display: loadedDocument?.modifierDisplay ?? .appDefault
        )
    }

    /// Whether the test is offered at all in this session.
    var isOffered: Bool { state.offer.isOffered }

    // MARK: - The keymap

    /// Reads the keymap the test needs: the layers, their bindings and the behaviour
    /// names.
    ///
    /// This is the only protocol work the surface does, and it is a read — the same
    /// document the canvas draws. Nothing in the test *asks the keyboard which layer is
    /// on*: the protocol has no such request, and the inferred layer exists because of
    /// that (ADR 0004).
    /// - Parameter modifierDisplay: the Settings pane's convention, carried into the
    ///   document so this surface names modifiers the way every other one does (the editor
    ///   passes the same value to the same loader). It is the caller's environment value, and
    ///   deliberately **not** a default, for the reason GLOSSARY's *Modifier display* gives:
    ///   one choice, every surface. The signature refuses the omission that made this surface
    ///   the one that read macOS glyphs whatever the person had chosen.
    func loadKeymap(using client: StudioClient, modifierDisplay: ModifierDisplay) async {
        do {
            let document = try await KeymapLoader.load(
                using: client,
                profile: nil,
                modifierDisplay: modifierDisplay
            )
            loadedDocument = document
            index = document.keyTestBindings
            keymapFailure = nil
        } catch {
            index = nil
            loadedDocument = nil
            keymapFailure = (error as? StudioError)?.userFacing(.action("read the keymap for the test"))
                ?? "Tempered could not read the keymap for the test. Try opening the test again."
        }
        hasLoadedKeymap = true
    }

    /// The same document the canvas already loaded, applied without a second read.
    func apply(document: KeymapDocument) {
        loadedDocument = document
        index = document.keyTestBindings
        keymapFailure = nil
        hasLoadedKeymap = true
    }

    /// The Settings pane's choice, applied to a test that is already on screen.
    ///
    /// A copy, not a reload — the same rule the canvas keeps: the keyboard said nothing new,
    /// and re-reading a keymap to rename a modifier would be a request the person did not ask
    /// for. The keycaps and the sentences both come from `loadedDocument`, so one copy keeps
    /// them from disagreeing.
    func applyModifierDisplay(_ display: ModifierDisplay) {
        guard let document = loadedDocument else { return }
        loadedDocument = document.withModifierDisplay(display)
    }

    // MARK: - Opening and closing

    /// Opens the test for a session: pre-flight the consent, then list and join.
    ///
    /// Idempotent: opening the surface twice (a route re-appearing, a redraw) does not
    /// build a second observer or ask for permission twice.
    func open(offer: KeyboardTestOffer) {
        state.offer = offer
        guard offer.isOffered else { return }

        // The silent pre-flight for capture's consent, alongside the observer's. It never
        // prompts, so the capture bar can say what macOS currently thinks before anything is
        // asked for — and it is read when the test opens, never at launch.
        refreshAccessibility()

        guard observer == nil else {
            // Already open: re-state the offer, and re-join if the listener has not yet
            // been opened (a view that appeared before the access was granted).
            if !observingRequested { advance() }
            return
        }

        let driver = makeObserver()
        observer = driver
        observe(driver)
        // The pre-flight first: it never prompts, so the surface can say what macOS
        // currently thinks before anything is asked for.
        driver.checkAccess()
        advance()
    }

    /// Asks macOS for Input Monitoring — the one call that can raise the prompt.
    ///
    /// Only reachable from the consent card's button, which is only on screen while the
    /// surface is open. Nothing else in the app calls this.
    func requestConsent() {
        guard let observer, !state.hasRequestedAccess else { return }
        state.requestedAccess()
        observer.requestAccess()
    }

    /// Opens System Settings' Input Monitoring pane.
    func settingsURL() -> URL? {
        URL(string: InputMonitoringConsent.settingsURLString)
    }

    /// Pins the layer to look at, or returns to the keymap's own first layer.
    func pin(layerID: UInt32?) {
        state.pin(layerID: layerID)
    }

    /// Closes the surface: stops observing and releases every interface. Called when the
    /// route disappears, so nothing is watched while the person edits something else.
    ///
    /// Capture ends here too — before the observer is torn down, so a tap can never outlive
    /// the surface it belongs to (ADR 0007).
    func close() {
        state.captureMode.apply(.observationEnded)
        stopTap()

        eventTask?.cancel()
        eventTask = nil
        observer?.stop()
        observer = nil
        observingRequested = false
        accessibilityTask?.cancel()
        accessibilityTask = nil
        tapEventTask?.cancel()
        tapEventTask = nil
        tap = nil
        state = KeyTestState(offer: state.offer)
    }

    // MARK: - Capture mode

    /// What the capture bar says and offers, right now.
    var capture: KeyTestCaptureSurface {
        KeyTestCaptureSurface.make(machine: state.captureMode, deviceName: state.offer.device?.name)
    }

    /// The System Settings pane a refused Accessibility consent needs.
    var accessibilitySettingsURL: URL? {
        URL(string: AccessibilityConsent.settingsURLString)
    }

    /// Carries out one thing the capture bar offers.
    ///
    /// `windowIsFrontmost` is passed in rather than read here: the model is not the window,
    /// and the guard it enforces — no capture while another app is frontmost — has to be
    /// testable without an `NSApplication`. `openSettings` is passed in for the same reason:
    /// the model knows the URL, not how this app opens one.
    func performCapture(
        _ action: KeyTestCaptureAction,
        windowIsFrontmost: Bool,
        openSettings: (URL) -> Void
    ) {
        switch action {
        case .requestAccessibility:
            requestAccessibilityConsent()

        case .openAccessibilitySettings:
            if let url = accessibilitySettingsURL { openSettings(url) }

        case .startCapture:
            startCapture(windowIsFrontmost: windowIsFrontmost)

        case .stopCapture:
            stopCapture()
        }
    }

    /// Pre-flights Accessibility **without prompting** and folds the answer in.
    ///
    /// The platform call runs off the main actor, because a TCC read is not a main-thread
    /// computation; the surface sees the machine's in-flight answer, never a frozen window.
    func refreshAccessibility() {
        accessibilityTask?.cancel()
        let checker = accessibility
        accessibilityTask = Task { [weak self] in
            let access = await Task.detached(priority: .userInitiated) {
                checker.currentAccess()
            }.value
            guard let self, !Task.isCancelled else { return }
            self.applyAccessibility(access)
        }
    }

    /// Asks macOS for Accessibility — the one call that can raise the prompt.
    ///
    /// Only reachable from the capture bar's button, which is only on screen while the test
    /// is open. Nothing else in the app calls this.
    func requestAccessibilityConsent() {
        guard state.captureMode.mode == .needsConsent else { return }
        guard !state.captureMode.hasRequestedAccess else { return }
        state.captureMode.apply(.consentRequested)

        let checker = accessibility
        Task { [weak self] in
            let access = await Task.detached(priority: .userInitiated) {
                checker.requestAccess()
            }.value
            guard let self else { return }
            self.applyAccessibility(access)
        }
    }

    /// Installs the tap, if the machine says this request may.
    func startCapture(windowIsFrontmost: Bool) {
        state.captureMode.apply(.enableRequested(windowIsFrontmost: windowIsFrontmost))
        guard state.captureMode.shouldInstallTap else { return }

        if tap == nil {
            let driver = makeTap()
            tap = driver
            observe(tap: driver)
        }
        guard let tap else { return }
        Task { await tap.install() }
    }

    /// The visible Stop control: release capture and let keys through again.
    func stopCapture() {
        state.captureMode.apply(.stopRequested)
        stopTap()
    }

    /// The window lost focus. Keys must never be swallowed while another app is frontmost.
    func windowLostFocus() {
        state.captureMode.apply(.windowResigned)
        stopTap()
    }

    /// Whether capture is running, for a view that reports the state elsewhere.
    var isCapturing: Bool { state.captureMode.mode.isCapturing }

    private func applyAccessibility(_ access: AccessibilityAccess) {
        let wasCapturing = state.captureMode.mode.isCapturing
        state.captureMode.apply(.consentChecked(access))
        if wasCapturing && !access.allowsCapture {
            stopTap()
        }
    }

    private func stopTap() {
        guard let tap else { return }
        Task { await tap.stop() }
    }

    private func observe(tap driver: any KeyboardEventTapDriving) {
        tapEventTask?.cancel()
        let events = driver.events
        tapEventTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.apply(tap: event)
            }
        }
    }

    private func apply(tap event: KeyboardEventTapEvent) {
        switch event {
        case .installed:
            state.captureMode.apply(.installSucceeded)

        case .failed(let reason):
            state.captureMode.apply(.installFailed(reason: reason))
            stopTap()

        case .disabledBySystem(let reason):
            state.captureMode.apply(.tapDisabledBySystem(reason: reason))
            stopTap()

        case .escapeChord:
            // The driver already let the chord through; this is the report that ends capture.
            state.captureMode.apply(.stopRequested)
            stopTap()
        }
    }

    // MARK: - The driver's events

    private func observe(_ driver: any HIDObserverDriving) {
        eventTask?.cancel()
        let events = driver.events
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.apply(event)
            }
        }
    }

    private func apply(_ event: HIDObserverEvent) {
        state.apply(event)

        switch event {
        case .access(.granted):
            advance()

        case .interfaces:
            advance()

        case .confirmed:
            // The press confirmed which interface is the keyboard; observe only it.
            observingRequested = false
            advance()

        case .pressed(let usages):
            announce(for: usages)

        case .access, .capture, .failed:
            // The observation ending takes capture with it: a tap must not outlive the
            // keyboard it was capturing for. The machine's own state was folded by
            // `KeyTestState.apply`; this is the platform-side release.
            if case .capture(let capture) = event, !capture.isObserving {
                stopTap()
            }
            if case .failed = event {
                stopTap()
            }
        }
    }

    /// Moves the machine on as far as the state allows: list the interfaces once the
    /// permission is there, and open the joined interfaces once they are known.
    ///
    /// Everything it decides on is a value beside it, so this is the only place the
    /// order lives: consent → listing → join → observation.
    private func advance() {
        guard let observer else { return }

        guard state.access.allowsObservation else { return }

        guard state.hasListedInterfaces else {
            observer.listInterfaces()
            return
        }

        guard !observingRequested else { return }

        switch state.scoping {
        case .scoped(let interfaces):
            observingRequested = true
            observer.observe(interfaces, confirming: false)

        case .needsConfirmation(let candidates):
            // The designed fallback: open the candidates observer-only and let the first
            // one that reports a keystroke confirm itself.
            observingRequested = true
            observer.observe(candidates, confirming: true)

        case .noInterface, .noBluetoothInterface, .cannotIdentifyPort:
            break
        }
    }

    /// Posts a sentence the first time a usage resolves, and not again while it stays
    /// down: a HID report repeats, and a screen reader that repeated a key once a second
    /// would be unusable.
    private func announce(for usages: [KeyTestUsage]) {
        guard let presentation = presentation.observation else { return }
        let announced = usages.filter { usage in
            presentation.glows.contains { $0.usage == usage }
        }
        guard let newest = announced.last else { return }
        guard newest != lastAnnouncedUsage else { return }
        lastAnnouncedUsage = newest
        announcement = presentation.announcement(for: newest) ?? ""
        announcementToken += 1
    }

    /// The usage last spoken, so holding a key does not repeat it.
    @ObservationIgnored private var lastAnnouncedUsage: KeyTestUsage?
}
