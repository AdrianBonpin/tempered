import XCTest
@testable import Tempered

/// A USB serial connect, end to end, through the shell — with IOKit faked and a
/// Synthetic Device on the other end of the link.
///
/// This is where ticket 19's acceptance criteria 1–3 are pinned:
///
/// - a port the section listed, picked by product name, connects (1);
/// - the handshake runs — device info, lock state, Capability Probes — and the
///   routes open from what the keyboard proved, exactly as over BLE (2);
/// - a pulled cable surfaces as a visible error with reconnect offered, the app
///   never hangs and never reconnects on its own, and a second connect after the
///   drop runs the whole handshake again (3);
/// - a busy or absent port explains itself instead of spinning (3).
///
/// IOKit is the one thing not exercised: a unit test cannot attach a USB device.
/// Everything from `SerialPortDriving` upwards is the code the app actually runs,
/// the same way `BLEKeyboardDiscovery`'s tests run the BLE code above CoreBluetooth.
@MainActor
final class SerialSessionConnectTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A session whose serial link is `device` — the "keyboard" on the other end of
    /// the fake cable — with `port` already listed.
    private struct Fixture {
        let session: EditorSession
        let driver: FakeSerialDriver
        let device: SyntheticDeviceSession
        let port: SerialPort
    }

    private func makeFixture(
        persona: SyntheticDevicePersona = .temper,
        productName: String = "RanTemper"
    ) async -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let driver = FakeSerialDriver()
        driver.descriptions = [.cdcACMKeyboard(productName: productName)]
        driver.connectResult = .success(device.clientTransport)

        let discovery = SerialPortDiscovery(makeDriver: { driver }, refreshInterval: .zero)
        let session = EditorSession(serialPorts: discovery)

        discovery.start()
        await expectEventually("\(productName) to be listed") { discovery.ports.count == 1 }
        let port = discovery.ports[0]

        return Fixture(session: session, driver: driver, device: device, port: port)
    }

    // MARK: - Criterion 1: a listed port, by product name, connects

    func testChoosingAListedPortByNameConnectsIt() async {
        let fixture = await makeFixture()
        XCTAssertEqual(fixture.session.serialPorts.ports.map(\.name), ["RanTemper"])

        await fixture.session.connectSerial(fixture.port)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertTrue(fixture.session.isConnected)
        XCTAssertEqual(fixture.driver.connectRequests, [fixture.port])
        XCTAssertFalse(fixture.session.isDemo, "a real keyboard is never banner-marked as a demo")
        XCTAssertEqual(fixture.session.link, .serial(fixture.port))
        XCTAssertNil(fixture.session.reconnectTarget, "a live session has nothing to reconnect")
        XCTAssertNil(fixture.session.failureMessage)
    }

    // MARK: - Criterion 2: the same handshake, lock and probe flow as BLE

    func testTheHandshakeReportsDeviceInfoLockStateAndProbedCapabilities() async {
        let fixture = await makeFixture()
        await fixture.session.connectSerial(fixture.port)

        // `core.get_device_info`: the keyboard's own name, not the port's.
        XCTAssertEqual(fixture.session.deviceName, TemperProfile.deviceName)
        // `core.get_lock_state`.
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        XCTAssertFalse(fixture.session.isLocked)
        // The Capability Probe, and only the probe, decides the fork-only routes.
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .supported)
        XCTAssertEqual(
            fixture.session.availability.enabledRoutes,
            ExpectedRoutes.forkOverUSB,
            "routes enable identically over the cable"
        )
    }

    func testAKeyboardWithoutTheForkClosesTheForkOnlyRoutes() async {
        let fixture = await makeFixture(persona: .stockUpstream, productName: "Lucky65")
        await fixture.session.connectSerial(fixture.port)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(fixture.session.capabilities.combos, .unsupported)
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .unsupported)
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.stockOverUSB)
        XCTAssertEqual(
            fixture.session.availability.unavailability(of: .combos),
            .notOnThisKeyboard,
            "the app degrades over a cable exactly as it does over the air"
        )
    }

    /// A locked keyboard is the case the firmware's `SECURED` handlers create, and
    /// it must behave the same on a cable: connect on the unsecured reads, defer
    /// the fork probes, and settle them when the keyboard reports unlocked.
    func testALockedKeyboardStillConnectsAndSettlesItsProbesAfterTheUnlock() async {
        let fixture = await makeFixture(persona: .faithfulLockedTemper)
        await fixture.session.connectSerial(fixture.port)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(fixture.session.lockState, .locked)
        XCTAssertTrue(fixture.session.capabilities.awaitsUnlock)
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.stockOverUSB)

        await fixture.device.simulateUnlockGesture()

        await expectEventually("the deferred probes to be settled after the unlock") {
            fixture.session.capabilities.combos == .supported
        }
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.forkOverUSB)
    }

    // MARK: - Criterion 3: an unplug is visible, with reconnect offered

    func testAnUnplugIsAVisibleFailureWithReconnectOffered() async {
        let fixture = await makeFixture()
        await fixture.session.connectSerial(fixture.port)
        XCTAssertTrue(fixture.session.isConnected)

        // The cable is pulled.
        fixture.device.disconnect(.linkLost)

        await expectEventually("the session to report the drop") {
            !fixture.session.isConnected
        }
        let message = fixture.session.failureMessage ?? ""
        XCTAssertTrue(message.contains("cable"), "an unplug is named as the cable it is: \(message)")
        XCTAssertTrue(
            message.contains("will not reconnect"),
            "the copy says the app will not reconnect on its own: \(message)"
        )

        // Reconnect is offered, for the port that dropped.
        XCTAssertEqual(fixture.session.reconnectTarget, .serial(fixture.port))

        // And the session holds nothing that pretends to be live.
        XCTAssertEqual(fixture.session.deviceName, "")
        XCTAssertNil(fixture.session.lockState)
        XCTAssertNil(fixture.session.link)
        XCTAssertEqual(fixture.session.capabilities, ProbedCapabilities())
        XCTAssertTrue(fixture.session.isLocked, "unknown lock state fails closed")
    }

    func testTheAppNeverReconnectsOnItsOwn() async {
        let fixture = await makeFixture()
        await fixture.session.connectSerial(fixture.port)
        fixture.device.disconnect(.linkLost)
        await expectEventually("the drop to be reported") { !fixture.session.isConnected }

        // Long enough that an automatic retry would have run.
        try? await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(
            fixture.driver.connectRequests.count,
            1,
            "one attempt, and only because the user picked the port"
        )
        XCTAssertFalse(fixture.session.isConnected)
        XCTAssertNotNil(fixture.session.failureMessage)
    }

    func testReconnectingAfterAnUnplugRunsTheWholeHandshakeAgain() async {
        let fixture = await makeFixture()
        await fixture.session.connectSerial(fixture.port)
        fixture.device.disconnect(.linkLost)
        await expectEventually("the drop to be reported") { !fixture.session.isConnected }

        // The Reconnect button: the same port, one more attempt. A reconnect is a
        // new link — the `Transport` contract says a dead one is terminal — so the
        // keyboard on the other end of the new cable is a new session.
        let reconnected = SyntheticDeviceSession(persona: .temper)
        fixture.driver.connectResult = .success(reconnected.clientTransport)

        await fixture.session.connectSerial(fixture.port)

        XCTAssertEqual(fixture.driver.connectRequests.count, 2)
        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertNil(fixture.session.reconnectTarget, "a live session has nothing to reconnect")
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
        XCTAssertEqual(fixture.session.deviceName, TemperProfile.deviceName)
    }

    // MARK: - Criterion 3: a port that cannot be opened explains itself

    func testABusyPortExplainsItselfAndStillOffersThePort() async {
        let fixture = await makeFixture()
        fixture.driver.connectResult = .failure(.portBusy(name: fixture.port.name))

        await fixture.session.connectSerial(fixture.port)

        let message = fixture.session.failureMessage ?? ""
        XCTAssertFalse(fixture.session.isConnected)
        XCTAssertTrue(
            message.contains("another program"),
            "a busy port must name the program holding it, not tell the user to retry: \(message)"
        )
        XCTAssertEqual(fixture.session.reconnectTarget, .serial(fixture.port))
        XCTAssertEqual(SerialReconnectPolicy.offer(after: .portBusy(name: fixture.port.name)), .chooseAnotherPort)
    }

    func testAPortThatIsGoneExplainsItself() async {
        let fixture = await makeFixture()
        fixture.driver.connectResult = .failure(.portUnavailable(name: fixture.port.name))

        await fixture.session.connectSerial(fixture.port)

        let message = fixture.session.failureMessage ?? ""
        XCTAssertFalse(fixture.session.isConnected)
        XCTAssertTrue(
            message.contains("not connected any more"),
            "a cable pulled between listing and click must say so: \(message)"
        )
        XCTAssertEqual(fixture.session.reconnectTarget, .serial(fixture.port))
    }

    func testAFailedHandshakeEndsTheSessionVisiblyAndOffersReconnect() async {
        let fixture = await makeFixture()
        // A port that opens but answers nothing: the client's deadline is what
        // turns "stalled" into a sentence instead of a spinner.
        await fixture.device.disconnect(.linkLost)

        await fixture.session.connectSerial(fixture.port)

        XCTAssertFalse(fixture.session.isConnected)
        XCTAssertNotNil(fixture.session.failureMessage)
        XCTAssertEqual(fixture.session.reconnectTarget, .serial(fixture.port))
    }

    // MARK: - Leaving

    func testLeavingALiveSerialSessionClearsTheReconnectOffer() async {
        let fixture = await makeFixture()
        await fixture.session.connectSerial(fixture.port)
        XCTAssertTrue(fixture.session.isConnected)

        fixture.session.leave()

        XCTAssertEqual(fixture.session.phase, .disconnected)
        XCTAssertNil(fixture.session.reconnectTarget)
        XCTAssertNil(fixture.session.link)
        XCTAssertEqual(fixture.session.capabilities, ProbedCapabilities())
    }

    // MARK: - Copy

    func testTheConnectingPhaseNamesThePort() async {
        let fixture = await makeFixture()
        XCTAssertNil(fixture.session.connectingDevice)

        await fixture.session.connectSerial(fixture.port)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(EditorSession.ConnectingDevice.serial(fixture.port).name, "RanTemper")
        XCTAssertFalse(EditorSession.ConnectingDevice.serial(fixture.port).isDemo)
    }

    /// A serial drop must not look like a Bluetooth one: the reconnect offered is
    /// the port, not a peripheral.
    func testASerialDropOffersASerialReconnectAndNotABluetoothOne() async {
        let fixture = await makeFixture()
        await fixture.session.connectSerial(fixture.port)
        fixture.device.disconnect(.linkLost)
        await expectEventually("the drop to be reported") { !fixture.session.isConnected }

        guard case .serial(let port)? = fixture.session.reconnectTarget else {
            return XCTFail("expected a serial reconnect target, got \(String(describing: fixture.session.reconnectTarget))")
        }
        XCTAssertEqual(port, fixture.port)
        XCTAssertEqual(fixture.session.serialPorts.lastError, nil, "an in-memory drop never went through IOKit")
    }
}
