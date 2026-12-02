import SwiftUI

/// The radio, as the discovery model needs it.
///
/// Everything the real CoreBluetooth layer does — creating a `CBCentralManager`,
/// scanning, connecting, discovering the Studio characteristic — is behind this
/// small protocol, and every *decision* built on top of it (which advertisements
/// become rows, what the scan's state is, what a failure offers) lives in types
/// that never see CoreBluetooth. The real conformance is `CoreBluetoothDriver`;
/// tests substitute a fake that emits the same events without a radio.
@MainActor
protocol BLEDriving: AnyObject {
    /// Radio-state changes and advertisements, in the order CoreBluetooth
    /// reported them.
    var events: AsyncStream<BLEDriverEvent> { get }

    /// Starts a scan filtered on the Studio service.
    func startScanning()

    /// Stops scanning. Already-listed keyboards stay listed: stopping a scan is
    /// not forgetting what it found.
    func stopScanning()

    /// Asks the radio for keyboards that are **already connected to this Mac** and
    /// expose the Studio service, reporting each as a `.discovered` event.
    ///
    /// A second source of rows, and a necessary one: a keyboard connected to the
    /// Mac as a HID device advertises battery and HID only — the Studio service is
    /// not in its advertising packet, though its GATT server serves it — so
    /// `startScanning()`'s filtered scan can never find it. `retrieveConnected()`
    /// asks the OS for connected peripherals exposing the Studio service instead.
    ///
    /// It is a query, not a stream: the answer is a snapshot, so the caller
    /// re-queries it (on a scan start, on radio recovery, and while scanning).
    ///
    /// A no-op while the radio cannot be used, so a caller can ask at any moment.
    func retrieveConnected()

    /// Connects to a keyboard the scan reported and returns its `Transport`,
    /// ready to carry Frames.
    func connect(to keyboard: BLEKeyboard) async throws -> any Transport

    /// Releases the radio. Called when the app has no further use for a scan.
    func stop()
}

/// One thing the radio told the app.
enum BLEDriverEvent: Equatable, Sendable {
    /// The radio's state, as reported by `CBCentralManager`.
    case availability(BLEAvailability)

    /// A sighting of a keyboard, from either source: an advertisement the scan
    /// received, or a peripheral the radio reported as already connected to this
    /// Mac (`retrieveConnected()`). Both go through the same filter and the same
    /// row, so one keyboard seen by both is one row.
    case discovered(BLEAdvertisement)

    /// A keyboard left range (or stopped advertising).
    case disappeared(UUID)

    /// A live link failed and ended. Carries the typed reason so the connect
    /// screen can explain a drop in the right words (a pairing problem reads
    /// differently from a keyboard that went out of range) instead of guessing
    /// from the fact that bytes stopped.
    case linkFailed(BLELinkError)
}

/// What `EditorSession` needs from a BLE link, and nothing more: a keyboard the
/// user picked, turned into a `Transport`.
///
/// This is the seam that lets the connect flow — handshake, capability probes,
/// link loss, reconnect — be proven in unit tests. `BLEKeyboardDiscovery`
/// conforms; a test can drive the whole flow through a fake driver behind it.
@MainActor
protocol BLEKeyboardLinking: AnyObject {
    func connect(to keyboard: BLEKeyboard) async throws -> any Transport
}

/// The connect screen's BLE section: the scan, the keyboards it found, and the
/// one the user picked.
///
/// It is `@MainActor` and `@Observable`, so SwiftUI redraws when the scan finds
/// something and the view model is the only thing that touches the radio's state.
/// The radio itself is **created on the first scan**, not when the app launches:
/// an app that has not been asked to scan has no business asking for Bluetooth
/// permission, and a first run with no keyboard nearby should show a button, not
/// a permission prompt.
///
/// Its decisions are all delegations: which advertisements are keyboards
/// (`BLEScanFilter`), how many rows and in what order (`BLEKeyboardList`), what a
/// failure means (`BLELinkError`), what to offer afterwards
/// (`BLEReconnectPolicy`). What is left here is bookkeeping, which is why this
/// class's own tests need a fake driver and no hardware.
@MainActor
@Observable
final class BLEKeyboardDiscovery {
    /// Where the scan is.
    enum State: Equatable, Sendable {
        /// Nothing has been scanned, or the scan was stopped.
        case idle

        /// A scan is running.
        case scanning

        /// The radio cannot scan; `BLEAvailability.issue` says why.
        case unavailable(BLEAvailability)

        /// A scan could not be started at all.
        case failed(String)
    }

    /// The scan's state.
    private(set) var state: State = .idle

    /// The keyboards found, by name — one row each, refreshed as they advertise.
    private(set) var keyboards: [BLEKeyboard] = []

    /// The radio's last reported state.
    private(set) var availability: BLEAvailability = .unknown

    /// The failure the last connect attempt produced, if any.
    private(set) var lastError: BLELinkError?

    /// Whether a scan is running.
    var isScanning: Bool { state == .scanning }

    /// Whether a scan can be started, and why not when it cannot.
    var canScan: Bool {
        if case .unavailable = state { return false }
        if case .failed = state { return false }
        return true
    }

    /// The radio, built on first scan so that launching the app costs no
    /// permission prompt.
    @ObservationIgnored private var driver: (any BLEDriving)?

    /// Whether a scan has been asked for. The radio can take a moment — or a trip
    /// through System Settings — to become usable, so the request is remembered:
    /// a scan asked for while Bluetooth was off resumes when it comes back, and
    /// one that was stopped does not start by itself.
    @ObservationIgnored private var wantsScan = false

    /// The task reading the driver's events. One per driver.
    @ObservationIgnored private var observer: Task<Void, Never>?

    /// How the radio is built. Injected so tests can drive the discovery without
    /// CoreBluetooth; the default is the real one.
    @ObservationIgnored private let makeDriver: @MainActor () -> any BLEDriving

    /// How often the already-connected set is re-queried while a scan runs.
    ///
    /// `retrieveConnectedPeripherals` is a snapshot of the OS's connected devices,
    /// not a stream, so a keyboard the owner wakes *after* pressing Scan appears
    /// in no answer we already have. Two seconds is a local query with no radio
    /// traffic, and it means waking the keyboard is enough — the section does not
    /// have to be stopped and started again.
    @ObservationIgnored private let refreshInterval: Duration

    /// The task re-querying the already-connected set while a scan runs.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(
        makeDriver: @escaping @MainActor () -> any BLEDriving = { CoreBluetoothDriver() },
        refreshInterval: Duration = .seconds(2)
    ) {
        self.makeDriver = makeDriver
        self.refreshInterval = refreshInterval
    }

    // MARK: - Scanning

    /// Starts a scan if one is not already running.
    ///
    /// A scan has two sources, and this starts both: the filtered advertisement
    /// scan (a keyboard that is *not* connected to the Mac advertises the Studio
    /// service) and the already-connected query (a keyboard that *is* connected
    /// advertises only battery and HID, so only the OS's connected set knows about
    /// it).
    func startScan() {
        lastError = nil
        wantsScan = true

        guard driver == nil else {
            driver?.startScanning()
            state = availability.canScan ? .scanning : .unavailable(availability)
            retrieveAlreadyConnected()
            startRefresh()
            return
        }

        // First scan: this is where CoreBluetooth is created, and therefore where
        // macOS asks for Bluetooth access — never at launch. Optimistically
        // "scanning", because the radio has not reported its state yet and a
        // disabled-looking section under a freshly pressed button reads as a bug.
        // The already-connected query is made now and again when the radio reports
        // ready, because it cannot answer truthfully before then.
        let driver = makeDriver()
        self.driver = driver
        observe(driver)
        driver.startScanning()
        state = .scanning
        retrieveAlreadyConnected()
        startRefresh()
    }

    /// Stops the scan. The keyboards found stay listed, so stopping a scan does
    /// not make the keyboard the user was about to pick disappear.
    func stopScan() {
        wantsScan = false
        stopRefresh()
        driver?.stopScanning()
        state = availability.canScan ? .idle : .unavailable(availability)
    }

    /// Scan when idle, stop when scanning — what the one button in the BLE
    /// section does.
    func toggleScan() {
        if isScanning { stopScan() } else { startScan() }
    }

    /// Releases the radio. Called when the discovery is of no further use.
    func shutDown() {
        wantsScan = false
        stopRefresh()
        observer?.cancel()
        observer = nil
        driver?.stop()
        driver = nil
        state = .idle
    }

    // MARK: - The already-connected set

    /// Asks the radio which Studio keyboards are already connected to this Mac.
    ///
    /// Called when a scan starts, when the radio reports ready (the first moment
    /// its answer can be truthful), and every `refreshInterval` while scanning. A
    /// keyboard woken after the scan began is only retrievable by a later query —
    /// which is why this is a refresh and not a one-shot call.
    private func retrieveAlreadyConnected() {
        driver?.retrieveConnected()
    }

    private func startRefresh() {
        stopRefresh()
        guard refreshInterval > .zero else { return }
        let interval = refreshInterval
        refreshTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, self.wantsScan else { return }
                self.retrieveAlreadyConnected()
            }
        }
    }

    private func stopRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    // MARK: - Connecting

    /// Connects to a keyboard the scan reported and hands back its `Transport`.
    ///
    /// Never reconnects on its own and never retries: the caller runs one attempt
    /// and reports the failure, and a person decides whether to try again
    /// (`BLEReconnectPolicy` says what to offer).
    func connect(to keyboard: BLEKeyboard) async throws -> any Transport {
        guard let driver else {
            // Only reachable if a caller connects to a keyboard it never scanned
            // for, which the UI cannot do.
            let error = BLELinkError.radioUnavailable(availability)
            lastError = error
            throw error
        }
        stopScan()
        lastError = nil
        do {
            return try await driver.connect(to: keyboard)
        } catch let error as BLELinkError {
            lastError = error
            throw error
        } catch {
            let mapped = BLELinkError.connectFailed(name: keyboard.name, code: .other)
            lastError = mapped
            throw mapped
        }
    }

    // MARK: - The driver's events

    private func observe(_ driver: any BLEDriving) {
        observer?.cancel()
        let events = driver.events
        observer = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.apply(event)
            }
        }
    }

    private func apply(_ event: BLEDriverEvent) {
        switch event {
        case .availability(let availability):
            self.availability = availability
            guard availability.canScan else {
                state = .unavailable(availability)
                return
            }
            // A radio that came back resumes only the scan that was asked for: a
            // stopped scan must not claim to be running.
            state = wantsScan ? .scanning : .idle
            if wantsScan {
                // The connected set can only be asked once the radio is usable —
                // in practice the first answer arrives here, not at the click.
                retrieveAlreadyConnected()
            }

        case .discovered(let advertisement):
            var list = BLEKeyboardList(keyboards)
            guard list.ingest(advertisement) else { return }
            keyboards = list.keyboards

        case .disappeared(let id):
            var list = BLEKeyboardList(keyboards)
            guard list.remove(id: id) else { return }
            keyboards = list.keyboards

        case .linkFailed(let failure):
            // A link that dies after the session started. Recorded, not acted on:
            // the session owns the decision to report the drop and offer a
            // reconnect, and nothing here reconnects on its own.
            lastError = failure
        }
    }
}

extension BLEKeyboardDiscovery: BLEKeyboardLinking {}
