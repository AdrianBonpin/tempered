import Foundation
import XCTest
@testable import Tempered

/// A `BLEDriving` a test scripts by hand: it emits the events CoreBluetooth would
/// and hands back whatever link the test built.
///
/// This is how the BLE connect flow is proven without a radio. A unit test cannot
/// construct a `CBPeripheral`, so everything above the driver is written against
/// `BLEDriving` — which means the scan filter, the keyboard list, the session's
/// handshake and its link-loss handling are all exercised by tests that never ask
/// for Bluetooth permission.
@MainActor
final class FakeBLEDriver: BLEDriving {
    nonisolated let events: AsyncStream<BLEDriverEvent>
    private let inbox: AsyncStream<BLEDriverEvent>.Continuation

    /// What the radio reports once a scan starts. `.ready` by default, because
    /// most tests are about what happens after the scan finds something.
    var reportedAvailability: BLEAvailability = .ready

    /// What `connect(to:)` does. A test that never connects can leave the default.
    var connectResult: Result<any Transport, BLELinkError> =
        .failure(.keyboardUnreachable(name: "no link configured"))

    /// What `retrieveConnected()` reports — the peripherals the OS says are
    /// already connected to this Mac. Each is emitted as `.discovered`, exactly as
    /// `CoreBluetoothDriver` does, so the model treats both sources identically.
    var retrievedPeripherals: [BLEAdvertisement] = []

    private(set) var scanStartCount = 0
    private(set) var scanStopCount = 0
    private(set) var retrieveCount = 0
    private(set) var isStopped = false
    private(set) var connectRequests: [BLEKeyboard] = []

    init() {
        (events, inbox) = AsyncStream.makeStream(of: BLEDriverEvent.self)
    }

    func startScanning() {
        scanStartCount += 1
        inbox.yield(.availability(reportedAvailability))
    }

    func stopScanning() {
        scanStopCount += 1
    }

    func retrieveConnected() {
        retrieveCount += 1
        for candidate in retrievedPeripherals {
            inbox.yield(.discovered(candidate))
        }
    }

    func stop() {
        isStopped = true
    }

    func connect(to keyboard: BLEKeyboard) async throws -> any Transport {
        connectRequests.append(keyboard)
        switch connectResult {
        case .success(let transport): return transport
        case .failure(let error): throw error
        }
    }

    /// Pushes one event at the discovery model, as CoreBluetooth would.
    func emit(_ event: BLEDriverEvent) {
        inbox.yield(event)
    }

    /// Pushes an advertisement for a keyboard.
    func advertise(_ advertisement: BLEAdvertisement) {
        inbox.yield(.discovered(advertisement))
    }
}

// MARK: - Advertisement fixtures

extension BLEAdvertisement {
    /// A keyboard advertising the Studio service — the shape a real Temper
    /// advertises.
    static func studioKeyboard(
        id: UUID = UUID(),
        name: String? = "RanTemper",
        signalStrength: Int = -50,
        isConnectable: Bool = true
    ) -> BLEAdvertisement {
        BLEAdvertisement(
            peripheralID: id,
            advertisedName: name,
            serviceUUIDs: [StudioBLEService.service],
            signalStrength: signalStrength,
            isConnectable: isConnectable
        )
    }

    /// A Bluetooth device that is not a keyboard Tempered can open a session with.
    static func otherDevice(
        id: UUID = UUID(),
        name: String? = "AirPods",
        signalStrength: Int = -60,
        isConnectable: Bool = true
    ) -> BLEAdvertisement {
        BLEAdvertisement(
            peripheralID: id,
            advertisedName: name,
            serviceUUIDs: [BLEUUID("00001101-0000-1000-8000-00805f9b34fb")],
            signalStrength: signalStrength,
            isConnectable: isConnectable
        )
    }
}

// MARK: - Waiting without sleeping on a fixed duration

/// Polls `condition` until it holds or the timeout elapses.
///
/// The scan, the handshake and a link's death are all asynchronous hops through a
/// task and an `AsyncStream`. Polling on the main actor — where every one of them
/// ends up — is deterministic in a way that "sleep for 100 ms and hope" is not,
/// and it fails with the condition's own state rather than a mystery.
///
/// - Returns: whether the condition held before the timeout.
@MainActor
@discardableResult
func waitUntil(
    _ description: String = "condition",
    timeout: Duration = .seconds(5),
    _ condition: () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    if condition() { return true }
    XCTFail("timed out waiting for \(description)")
    return false
}

/// Polls until `condition` holds, for the cases where the state *is* the
/// assertion and a failure should read as one.
@MainActor
func expectEventually(
    _ description: String,
    timeout: Duration = .seconds(5),
    _ condition: () -> Bool
) async {
    _ = await waitUntil(description, timeout: timeout, condition)
}
