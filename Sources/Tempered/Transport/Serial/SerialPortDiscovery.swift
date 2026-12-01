import Foundation
import Observation

/// The connect screen's USB serial section: the ports macOS reports, and the one
/// the user picked.
///
/// It is `@MainActor` and `@Observable`, so SwiftUI redraws when a cable appears
/// and the view model is the only thing that touches the driver's state. The
/// driver itself is **created on the first look**, and — unlike the radio — the
/// section may take that look on its own: enumerating the IORegistry and opening
/// a `/dev/cu.*` node needs no consent prompt, so there is nothing to ask the user
/// for and no reason to make them press a button before they know whether a
/// keyboard is plugged in.
///
/// Its decisions are all delegations: which nodes are CDC-ACM ports and what they
/// are called (`SerialPortList`, `SerialPortFilter`), what a failure means and
/// what it offers (`SerialLinkError`, `SerialReconnectPolicy`). What is left here
/// is bookkeeping — list, re-list, hand back a link — which is why this class's
/// own tests need a fake driver and no cable.
@MainActor
@Observable
final class SerialPortDiscovery {
    /// Where the listing is.
    enum State: Equatable, Sendable {
        /// Nothing has been listed yet.
        case idle

        /// A listing is in flight and none has answered yet.
        case listing

        /// The OS answered; `ports` is what it said.
        case listed

        /// The registry could not be enumerated at all; the message says why.
        case failed(String)
    }

    /// The listing's state.
    private(set) var state: State = .idle

    /// The CDC-ACM ports the last look found, by product name.
    private(set) var ports: [SerialPort] = []

    /// The failure the last connect attempt produced, or a live link's death.
    /// Recorded, never acted on: the session owns the decision to report a drop
    /// and to offer a reconnect.
    private(set) var lastError: SerialLinkError?

    /// Whether the OS reported no CDC-ACM port at all.
    var isEmpty: Bool { ports.isEmpty }

    /// Whether the section is looking for ports (and re-looking).
    var isListing: Bool { refreshTask != nil }

    /// The ports driver, built on first look.
    @ObservationIgnored private var driver: (any SerialPortDriving)?

    /// The task reading the driver's events. One per driver.
    @ObservationIgnored private var observer: Task<Void, Never>?

    /// The task re-listing on an interval while the section is on screen.
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// How the driver is built. Injected so tests can drive the section without a
    /// cable; the default is the real one.
    @ObservationIgnored private let makeDriver: @MainActor () -> any SerialPortDriving

    /// How often the registry is re-read while the section is on screen.
    ///
    /// IOKit publishes no hot-plug event for a tty, so a cable plugged in after
    /// the section appeared only shows up because of this poll. Two seconds is a
    /// registry read with no device traffic, and it means plugging the keyboard in
    /// is enough — the section does not have to be left and re-entered.
    @ObservationIgnored private let refreshInterval: Duration

    init(
        makeDriver: @escaping @MainActor () -> any SerialPortDriving = { IOKitSerialDriver() },
        refreshInterval: Duration = .seconds(2)
    ) {
        self.makeDriver = makeDriver
        self.refreshInterval = refreshInterval
    }

    // MARK: - Listing

    /// Starts looking: one listing now, and another every `refreshInterval` while
    /// the section is on screen.
    ///
    /// Idempotent — pressing the section's Refresh button while it is already
    /// looking re-lists immediately rather than starting a second loop.
    func start() {
        _ = ensureDriver()
        refresh()
        guard refreshTask == nil else { return }
        // A zero interval means "list once": the loop would otherwise be a busy
        // spin, and a test can drive the listing by hand.
        guard refreshInterval > .zero else { return }
        let interval = refreshInterval
        refreshTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, self.driver != nil else { return }
                self.refresh()
            }
        }
    }

    /// Stops re-listing. The ports already found stay listed, so stopping does not
    /// make the port the user was about to pick disappear.
    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    /// Asks the OS once. The answer arrives as a `.candidates` event, which is
    /// folded into rows by `SerialPortList`.
    func refresh() {
        if ports.isEmpty { state = .listing }
        _ = ensureDriver()
        driver?.listPorts()
    }

    /// Releases the driver. Called when the app has no further use for the ports.
    func shutDown() {
        stop()
        observer?.cancel()
        observer = nil
        driver?.stop()
        driver = nil
        state = .idle
    }

    @discardableResult
    private func ensureDriver() -> (any SerialPortDriving)? {
        if let driver { return driver }
        let driver = makeDriver()
        self.driver = driver
        observe(driver)
        return driver
    }

    // MARK: - Connecting

    /// Opens a port the listing reported and hands back its `Transport`.
    ///
    /// Never retries and never reconnects: the caller runs one attempt and reports
    /// the failure, and a person decides whether to try again
    /// (`SerialReconnectPolicy` says what to offer).
    func connect(to port: SerialPort) async throws -> any Transport {
        guard let driver else {
            // Only reachable if a caller connects to a port it never listed, which
            // the UI cannot do.
            let error = SerialLinkError.portUnavailable(name: port.name)
            lastError = error
            throw error
        }
        // One attempt, and the reason it failed is kept: the reconnect policy and
        // the connect screen both read this to explain what happened.
        lastError = nil
        do {
            return try await driver.connect(to: port)
        } catch let error as SerialLinkError {
            lastError = error
            throw error
        } catch {
            let mapped = SerialLinkError.openFailed(name: port.name, code: .other)
            lastError = mapped
            throw mapped
        }
    }

    // MARK: - The driver's events

    private func observe(_ driver: any SerialPortDriving) {
        observer?.cancel()
        let events = driver.events
        observer = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.apply(event)
            }
        }
    }

    private func apply(_ event: SerialDriverEvent) {
        switch event {
        case .candidates(let descriptions):
            ports = SerialPortList(descriptions).ports
            state = .listed

        case .enumerationFailed(let failure):
            lastError = failure
            state = .failed(Self.describe(failure))

        case .linkFailed(let failure):
            // A link that dies after the session started. Recorded, not acted on:
            // the session reports the drop and offers the reconnect.
            lastError = failure
        }
    }

    // MARK: - Copy

    /// A listing failure in the user's terms. The typed error stays the source of
    /// truth; this only chooses the sentence.
    nonisolated static func describe(_ error: SerialLinkError) -> String {
        switch error {
        case .enumerationFailed:
            "Tempered could not read the list of serial devices from macOS. Try Refresh; if it keeps failing, reconnect the cable."
        case .permissionDenied(let name):
            "Tempered is not allowed to open \(name)."
        default:
            error.portName.map { "\($0) could not be opened." } ?? "The serial port could not be opened."
        }
    }
}

extension SerialPortDiscovery: SerialPortLinking {}
