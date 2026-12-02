import XCTest
@testable import Tempered

/// Criterion 5, as a state machine: battery reads exist **only** inside a live
/// Bluetooth session, and no session ever opens, wakes or re-scans a link to check a
/// level.
///
/// The radio is faked (`FakeBLEDriver`, `FakeSerialDriver`) and the keyboard on the
/// other side is a Synthetic Device, so the whole session — handshake, device
/// recognition, battery read-out — is the code the app runs, with no radio and no
/// hardware. What cannot be proven here is what a real Mac and a real Temper do with a
/// real Battery Service; that is the ticket's hardware line, confirmed by the operator.
@MainActor
final class BatterySessionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    private struct BLEFixture {
        let session: EditorSession
        let driver: FakeBLEDriver
        let device: SyntheticDeviceSession
        let keyboard: BLEKeyboard
        let link: BatteryReportingTransport
    }

    /// A session whose Bluetooth link carries both Frames and a battery channel — the
    /// shape of a real BLE link, with the radio faked.
    private func makeBLEFixture(
        readings: [BatteryReading] = BatteryFixtures.bothHalves()
    ) async -> BLEFixture {
        let device = SyntheticDeviceSession(persona: .temper)
        let link = BatteryReportingTransport(device.clientTransport, readings: readings)
        let driver = FakeBLEDriver()
        driver.connectResult = .success(link)

        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let session = EditorSession(discovery: discovery)

        let id = UUID()
        discovery.startScan()
        driver.advertise(.studioKeyboard(id: id, name: "RanTemper"))
        await expectEventually("the keyboard to be listed") { discovery.keyboards.count == 1 }

        return BLEFixture(
            session: session,
            driver: driver,
            device: device,
            keyboard: BLEKeyboard(id: id, name: "RanTemper", signalStrength: -50),
            link: link
        )
    }

    // MARK: - The home screen

    /// Before anything is connected there is no session, nothing is read, and nothing
    /// is asked of the radio. This is the "never a battery check on the home screen"
    /// half of the ticket — the home screen lists keyboards, it does not read them.
    func testTheHomeScreenNeverReadsBattery() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let session = EditorSession(discovery: discovery)

        XCTAssertEqual(session.batterySession, .none)
        XCTAssertEqual(session.battery.report, .notShown)
        XCTAssertFalse(session.battery.isShown)

        await session.battery.read()

        XCTAssertEqual(session.battery.report, .notShown)
        XCTAssertEqual(driver.connectRequests.count, 0, "a battery read must never open a link")
        XCTAssertEqual(driver.scanStartCount, 0, "…nor start a scan to find one")
    }

    // MARK: - Criterion 1: a live BLE session reads, once

    /// The Session section's level, read on demand inside the session the user started.
    func testALiveBLESessionReadsItsBatteryAndShowsEveryInstance() async {
        let fixture = await makeBLEFixture()

        await fixture.session.connectBLE(fixture.keyboard)
        XCTAssertEqual(fixture.session.batterySession, .bluetooth)

        await expectEventually("the session's first battery read") {
            fixture.session.battery.report.levels.count == 2
        }

        let levels = fixture.session.battery.report.levels
        XCTAssertEqual(levels.map(\.label), ["This keyboard", "Other half"])
        XCTAssertEqual(levels.map(\.levelText), ["87%", "51%"])
        XCTAssertEqual(fixture.link.readCount, 1, "one read for the session, not a poll")
        XCTAssertEqual(fixture.driver.connectRequests, [fixture.keyboard])
    }

    /// The whole point of the sequencing rule: reading battery is something done
    /// **through** the link the session already has. Two more asks do not produce two
    /// more connects, a scan, or a `retrieveConnected` query.
    func testReadingBatteryNeverOpensWakesOrRescansALink() async {
        let fixture = await makeBLEFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        await expectEventually("the first read") { fixture.link.readCount == 1 }

        let connects = fixture.driver.connectRequests.count
        let scans = fixture.driver.scanStartCount
        let retrieves = fixture.driver.retrieveCount

        await fixture.session.battery.read()
        await fixture.session.battery.read()

        XCTAssertEqual(fixture.link.readCount, 3, "each ask is one read of the live link")
        XCTAssertEqual(fixture.driver.connectRequests.count, connects, "no connection is opened to poll")
        XCTAssertEqual(fixture.driver.scanStartCount, scans, "no scan is started to poll")
        XCTAssertEqual(fixture.driver.retrieveCount, retrieves, "no connected-set query is made to poll")
    }

    /// The Studio conversation is untouched by a battery read: the handshake's own
    /// state is exactly what it was, and the session stays live.
    func testABatteryReadLeavesTheStudioSessionUndisturbed() async {
        let fixture = await makeBLEFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        await expectEventually("the first read") { fixture.link.readCount == 1 }

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(fixture.session.deviceName, TemperProfile.deviceName)
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
        // A fourth route exists now: the Keyboard Test, which a Bluetooth session does not
        // offer (ticket 16 scopes it by USB; ticket 17 is the Bluetooth half). So the set is
        // "every route a BLE fork session has", not "every route there is" — the expectation
        // predates the route, and this assertion still proves only what its test names: a
        // battery read leaves the Studio session exactly as the handshake left it.
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.forkWithoutUSB)
    }

    // MARK: - The gate closes with the session

    /// Leaving the session stops the read-out: the next ask is refused, not sent down
    /// a link that is closing.
    func testLeavingTheSessionStopsBatteryReads() async {
        let fixture = await makeBLEFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        await expectEventually("the first read") { fixture.link.readCount == 1 }

        fixture.session.leave()

        XCTAssertEqual(fixture.session.batterySession, .none)
        XCTAssertEqual(fixture.session.battery.report, .notShown)

        await fixture.session.battery.read()
        XCTAssertEqual(fixture.link.readCount, 1, "a session that is over is never read again")
    }

    /// A link that dies mid-read leaves nothing behind: the report is cleared, and the
    /// read that was in flight (if any) can no longer publish.
    func testADroppedLinkStopsBatteryReadsAndShowsNothing() async {
        let fixture = await makeBLEFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        await expectEventually("the first read") { fixture.link.readCount == 1 }

        fixture.device.disconnect(.linkLost)
        await expectEventually("the drop to be reported") { !fixture.session.isConnected }

        XCTAssertEqual(fixture.session.batterySession, .none)
        XCTAssertEqual(fixture.session.battery.report, .notShown)

        await fixture.session.battery.read()
        XCTAssertEqual(fixture.link.readCount, 1, "a dead link is not read")
    }

    // MARK: - Criterion 3, at the session: the serial absence

    /// A USB-serial session names its missing channel and never asks anything: the
    /// absence is a fact about the connection, so the session knows it without a read.
    func testASerialSessionNamesItsMissingChannelAndNeverReads() async {
        let device = SyntheticDeviceSession(persona: .temper)
        let driver = FakeSerialDriver()
        driver.descriptions = [.cdcACMKeyboard()]
        driver.connectResult = .success(device.clientTransport)

        let ports = SerialPortDiscovery(makeDriver: { driver }, refreshInterval: .zero)
        let session = EditorSession(serialPorts: ports)
        ports.start()
        await expectEventually("the port to be listed") { ports.ports.count == 1 }

        await session.connectSerial(ports.ports[0])

        XCTAssertEqual(session.phase, .connected)
        XCTAssertEqual(session.batterySession, .serial)
        XCTAssertEqual(
            session.battery.report,
            .noChannel(.noChannelOverThisConnection),
            "a cable is not a battery channel, and the section says so"
        )
        XCTAssertEqual(driver.connectRequests.count, 1, "one connect, and only to open the session")
    }

    /// Demo Mode must not pretend to have a battery — the same rule that keeps the
    /// Keyboard Test out of a synthetic session.
    func testADemoSessionShowsNoBattery() async {
        let session = EditorSession()
        await session.startDemo(.temper)

        XCTAssertEqual(session.phase, .connected)
        XCTAssertEqual(session.batterySession, .synthetic)
        XCTAssertEqual(session.battery.report, .notShown)
        XCTAssertFalse(session.battery.isShown)
    }

    // MARK: - Criterion 2, at the session: every instance is a row

    /// The Temper after ticket 05's flip serves two Battery Service instances, and the
    /// Session section shows two rows — never the first characteristic's level standing
    /// in for both.
    func testAFirmwareServingTwoInstancesShowsTwoRows() async {
        let fixture = await makeBLEFixture(
            readings: BatteryFixtures.bothHalves(own: 100, other: 0)
        )
        await fixture.session.connectBLE(fixture.keyboard)
        await expectEventually("both readings") { fixture.session.battery.report.levels.count == 2 }

        let levels = fixture.session.battery.report.levels
        XCTAssertEqual(levels.map(\.label), ["This keyboard", "Other half"])
        XCTAssertEqual(levels.map(\.levelText), ["100%", "0%"])
        XCTAssertEqual(levels.map(\.isAmbiguous), [false, true], "the proxied half's 0% is ambiguous")
    }

    /// A stock keyboard that serves no Battery Service reads as the firmware's absence,
    /// which is the same row a Temper had before the flip.
    func testAFirmwareServingNoBatteryShowsTheFirmwareAbsence() async {
        let fixture = await makeBLEFixture(readings: [])
        await fixture.session.connectBLE(fixture.keyboard)
        await expectEventually("the absence to land") {
            fixture.session.battery.report.absenceMessage != nil
        }

        XCTAssertEqual(
            fixture.session.battery.report,
            .noChannel(.notReportedByThisFirmware)
        )
        XCTAssertEqual(
            fixture.session.battery.report.absenceMessage,
            "Battery not reported by this firmware"
        )
        XCTAssertTrue(fixture.session.battery.isShown, "absence is named, not hidden")
    }
}
