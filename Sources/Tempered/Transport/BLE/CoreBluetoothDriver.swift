import CoreBluetooth
import Foundation

/// The real radio: CoreBluetooth, and nothing that decides anything.
///
/// Everything interesting about a BLE connect — which advertisement is a
/// keyboard, how a Frame is chunked, when an indication may be followed by
/// another, what a failure offers — lives in the pure types beside this file.
/// What is left here is the state machine CoreBluetooth itself imposes: create a
/// central manager, filter the scan on the Studio service, connect, discover the
/// characteristic, hand the link to a `BLETransport`, and report a drop.
///
/// Three decisions about this class are deliberate:
///
/// - **The central manager is created lazily, by `BLEKeyboardDiscovery` on the
///   first scan.** Constructing a `CBCentralManager` asks macOS for Bluetooth
///   access, and an app that has not been asked to scan has no business prompting.
/// - **Every callback is dispatched on the main queue** (`queue: .main`), which is
///   what makes the `@MainActor` isolation of this class true rather than aspirational
///   — the `@preconcurrency` conformances below say exactly that.
/// - **A connect has a deadline.** CoreBluetooth will happily wait forever for a
///   keyboard that went to sleep mid-connect; a 15-second cap turns that into a
///   visible failure instead of a spinner.
@MainActor
final class CoreBluetoothDriver: NSObject, BLEDriving {
    /// Events for `BLEKeyboardDiscovery`.
    nonisolated let events: AsyncStream<BLEDriverEvent>

    private let inbox: AsyncStream<BLEDriverEvent>.Continuation

    /// How long a connect may take before it is abandoned as unreachable.
    private let connectTimeout: Duration

    private var central: CBCentralManager?
    private var wantsScan = false
    private var availability: BLEAvailability = .unknown

    /// Peripherals the scan reported, by identifier — what a connect addresses.
    private var peripherals: [UUID: CBPeripheral] = [:]

    /// Live links, so a disconnect reported to the central reaches its transport.
    private var links: [UUID: BLETransport] = [:]

    /// Connects in flight, with the timeout that will abandon them.
    private var attempts: [UUID: Attempt] = [:]

    private struct Attempt {
        let keyboard: BLEKeyboard
        let continuation: CheckedContinuation<any Transport, any Error>
        let deadline: Task<Void, Never>
    }

    init(connectTimeout: Duration = .seconds(15)) {
        self.connectTimeout = connectTimeout
        (events, inbox) = AsyncStream.makeStream(of: BLEDriverEvent.self)
        super.init()
    }

    // MARK: - Scanning

    func startScanning() {
        wantsScan = true
        if central == nil {
            // The permission prompt, if there is one, happens here — inside an
            // explicit Scan, never at launch.
            central = CBCentralManager(delegate: self, queue: .main)
        }
        guard availability.canScan else { return }
        beginScan()
    }

    func stopScanning() {
        wantsScan = false
        central?.stopScan()
    }

    func stop() {
        stopScanning()
        for (identifier, attempt) in attempts {
            attempt.deadline.cancel()
            if let peripheral = peripherals[identifier] {
                central?.cancelPeripheralConnection(peripheral)
            }
            attempt.continuation.resume(
                throwing: BLELinkError.keyboardUnreachable(name: attempt.keyboard.name)
            )
        }
        attempts.removeAll()
        for link in links.values {
            link.close()
        }
        links.removeAll()
        peripherals.removeAll()
        central = nil
    }

    private func beginScan() {
        // Filtered where CoreBluetooth can do it, and filtered again in
        // `BLEScanFilter` — the rule is testable there, and a future edit to this
        // call cannot quietly turn the screen into an all-Bluetooth-devices list.
        central?.scanForPeripherals(
            withServices: [CBUUID(string: StudioBLEService.service.value)],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    /// Asks the OS for keyboards that are already connected to this Mac and expose
    /// the Studio service.
    ///
    /// This is not a redundancy, it is the only way to find a keyboard that is
    /// **already connected**: while a ZMK keyboard is connected to the Mac as a HID
    /// device its advertisement packet carries battery (180F) and HID (1812) and
    /// nothing else, so the Studio service UUID is absent from the advertising data
    /// even though the GATT server serves it. `scanForPeripherals(withServices:)`
    /// therefore never reports it — the OS matches advertised services only — while
    /// `retrieveConnectedPeripherals(withServices:)` returns exactly the connected
    /// peripherals that expose the Studio service, which is what this asks for. A
    /// keyboard that is *not* connected to the Mac advertises the Studio service
    /// normally and still comes from the scan, so both sources are needed.
    ///
    /// Each answer is reported as `.discovered`, so it goes through the same filter
    /// and the same row as an advertisement and one keyboard seen twice is one row.
    func retrieveConnected() {
        guard availability.canScan, let central else { return }
        for peripheral in central.retrieveConnectedPeripherals(
            withServices: [CBUUID(string: StudioBLEService.service.value)]
        ) {
            let identifier = peripheral.identifier
            // Kept, because a connect addresses peripherals by identifier and this
            // is the object a connect (and a reconnect) needs.
            peripherals[identifier] = peripheral
            inbox.yield(
                .discovered(
                    .alreadyConnected(peripheralID: identifier, name: peripheral.name)
                )
            )
        }
    }

    // MARK: - Connecting

    func connect(to keyboard: BLEKeyboard) async throws -> any Transport {
        guard availability.canScan else {
            throw BLELinkError.radioUnavailable(availability)
        }
        guard let peripheral = peripherals[keyboard.id] else {
            // A keyboard picked from a list that has since gone away: it went to
            // sleep, or out of range.
            throw BLELinkError.keyboardUnreachable(name: keyboard.name)
        }
        stopScanning()

        if let stale = links.removeValue(forKey: keyboard.id) {
            stale.close()
        }

        peripheral.delegate = self

        return try await withCheckedThrowingContinuation { continuation in
            let deadline = Task { [weak self] in
                let timeout = self?.connectTimeout ?? .seconds(15)
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.abandonConnect(keyboard.id)
            }
            attempts[keyboard.id] = Attempt(
                keyboard: keyboard,
                continuation: continuation,
                deadline: deadline
            )
            central?.connect(peripheral, options: nil)
        }
    }

    /// Resolves one connect attempt — once. A late delegate callback for an
    /// attempt that already ended changes nothing.
    private func finish(_ identifier: UUID, with result: Result<any Transport, any Error>) {
        guard let attempt = attempts.removeValue(forKey: identifier) else { return }
        attempt.deadline.cancel()
        switch result {
        case .success:
            break
        case .failure:
            if let peripheral = peripherals[identifier] {
                central?.cancelPeripheralConnection(peripheral)
            }
        }
        attempt.continuation.resume(with: result)
    }

    /// A connect that never answered: CoreBluetooth does not impose a deadline of
    /// its own, and a keyboard asleep in a bag must not become a spinner.
    private func abandonConnect(_ identifier: UUID) {
        let name = attempts[identifier]?.keyboard.name ?? BLEKeyboard.unnamed
        finish(identifier, with: .failure(BLELinkError.keyboardUnreachable(name: name)))
    }

    private func report(_ failure: BLELinkError) {
        inbox.yield(.linkFailed(failure))
    }

    private func keyboardName(for identifier: UUID) -> String {
        attempts[identifier]?.keyboard.name
            ?? links[identifier]?.keyboardName
            ?? BLEKeyboard.unnamed
    }
}

// MARK: - Central manager callbacks

extension CoreBluetoothDriver: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        availability = Self.availability(for: central.state)
        inbox.yield(.availability(availability))
        if availability.canScan, wantsScan {
            beginScan()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let identifier = peripheral.identifier
        peripherals[identifier] = peripheral

        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
            .map { BLEUUID($0.uuidString) }
        let isConnectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true

        inbox.yield(
            .discovered(
                BLEAdvertisement(
                    peripheralID: identifier,
                    advertisedName: localName ?? peripheral.name,
                    serviceUUIDs: services,
                    signalStrength: RSSI.intValue,
                    isConnectable: isConnectable
                )
            )
        )
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        // **Every** service, not just Studio's. The two GATT channels this app reads
        // are different services: the Studio profile (frames) and the Bluetooth SIG
        // Battery Service (a level, read on demand inside the session). Discovering
        // all of them costs one round trip at connect and is what lets the transport
        // enumerate battery later without a second service discovery — and a firmware
        // that serves no Battery Service simply contributes nothing to the list.
        peripheral.discoverServices(nil)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        let code = error.map { CoreBluetoothFailure.code(of: $0) } ?? .connectionFailed
        finish(
            peripheral.identifier,
            with: .failure(
                BLEFailureMapping.connectError(
                    name: keyboardName(for: peripheral.identifier),
                    code: code
                )
            )
        )
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: (any Error)?
    ) {
        let identifier = peripheral.identifier
        let code = error.map { CoreBluetoothFailure.code(of: $0) } ?? .peerDisconnected

        if attempts[identifier] != nil {
            finish(
                identifier,
                with: .failure(
                    BLEFailureMapping.connectError(name: keyboardName(for: identifier), code: code)
                )
            )
            return
        }

        guard let link = links.removeValue(forKey: identifier) else { return }
        link.linkLost(
            failure: BLEFailureMapping.lossError(name: link.keyboardName, code: code)
        )
    }

    static func availability(for state: CBManagerState) -> BLEAvailability {
        switch state {
        case .poweredOn: .ready
        case .poweredOff: .poweredOff
        case .unauthorized: .unauthorized
        case .unsupported: .unsupported
        case .resetting: .resetting
        case .unknown: .unknown
        @unknown default: .unknown
        }
    }
}

// MARK: - Peripheral callbacks

extension CoreBluetoothDriver: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        if let error {
            finish(
                peripheral.identifier,
                with: .failure(
                    BLEFailureMapping.connectError(
                        name: keyboardName(for: peripheral.identifier),
                        code: CoreBluetoothFailure.code(of: error)
                    )
                )
            )
            return
        }

        guard let service = peripheral.services?.first(where: {
            StudioBLEService.isStudioService(BLEUUID($0.uuid.uuidString))
        }) else {
            finish(
                peripheral.identifier,
                with: .failure(
                    BLELinkError.characteristicMissing(name: keyboardName(for: peripheral.identifier))
                )
            )
            return
        }

        peripheral.discoverCharacteristics(
            [CBUUID(string: StudioBLEService.characteristic.value)],
            for: service
        )
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        let identifier = peripheral.identifier
        let name = keyboardName(for: identifier)

        if let error {
            finish(
                identifier,
                with: .failure(
                    BLEFailureMapping.connectError(
                        name: name,
                        code: CoreBluetoothFailure.code(of: error)
                    )
                )
            )
            return
        }

        guard let characteristic = service.characteristics?.first(where: {
            StudioBLEService.isStudioCharacteristic(BLEUUID($0.uuid.uuidString))
        }), characteristic.properties.contains(.indicate) || characteristic.properties.contains(.notify) else {
            // The keyboard is reachable but not serving Studio on this link — a
            // serial Studio build, or Studio disabled in the firmware. Saying so is
            // more useful than a connect that hangs.
            finish(identifier, with: .failure(BLELinkError.characteristicMissing(name: name)))
            return
        }

        let transport = BLETransport(
            peripheral: peripheral,
            characteristic: characteristic,
            keyboardName: name,
            onFailure: { [weak self] failure in
                Task { @MainActor [weak self] in self?.report(failure) }
            }
        )
        links[identifier] = transport
        transport.begin()
        finish(identifier, with: .success(transport))
    }
}
