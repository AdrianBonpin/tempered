import XCTest
@testable import Tempered

/// The connect screen's serial section: listing, re-listing, and what it records
/// about a link that failed.
///
/// The driver is faked, so this exercises the code the app actually runs above
/// IOKit — which is everything except the registry walk and the tty calls
/// themselves.
@MainActor
final class SerialPortDiscoveryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func makeSection(
        refreshInterval: Duration = .zero
    ) -> (SerialPortDiscovery, FakeSerialDriver) {
        let driver = FakeSerialDriver()
        let discovery = SerialPortDiscovery(
            makeDriver: { driver },
            refreshInterval: refreshInterval
        )
        return (discovery, driver)
    }

    // MARK: - Criterion 1: the section lists what macOS reports

    func testTheSectionListsThePortsTheRegistryReports() async {
        let (discovery, driver) = makeSection()
        driver.descriptions = [
            .cdcACMKeyboard(node: "usbmodem1101", productName: "RanTemper"),
            .cdcACMKeyboard(node: "usbmodem1201", productName: "Lucky65"),
        ]

        discovery.start()

        await expectEventually("both ports to be listed") { discovery.ports.count == 2 }
        XCTAssertEqual(discovery.ports.map(\.name), ["Lucky65", "RanTemper"])
        XCTAssertEqual(discovery.state, .listed)
        XCTAssertFalse(discovery.isEmpty)
        XCTAssertNil(discovery.lastError)
    }

    /// The device's own product name, not the node it happens to be on.
    func testAPortIsListedByTheProductNameTheDeviceGives() async {
        let (discovery, driver) = makeSection()
        driver.descriptions = [.cdcACMKeyboard(node: "usbmodem14101", productName: "RanTemper")]

        discovery.start()

        await expectEventually("the port to be listed") { discovery.ports.count == 1 }
        XCTAssertEqual(discovery.ports.first?.name, "RanTemper")
        XCTAssertEqual(discovery.ports.first?.devicePath, "/dev/cu.usbmodem14101")
    }

    func testTheSectionSaysWhenThereIsNothingToOpen() async {
        let (discovery, driver) = makeSection()
        driver.descriptions = [.builtIn(node: "Bluetooth-Incoming-Port")]

        discovery.start()

        await expectEventually("the registry's answer") { discovery.state == .listed }
        XCTAssertTrue(discovery.isEmpty, "the only node was macOS's own, so there is no keyboard")
    }

    /// The section degrades honestly rather than pretending: an unreadable
    /// registry is a visible state, not an empty list that looks like "no
    /// keyboard".
    func testAListingFailureIsVisibleAndRecorded() async {
        let (discovery, driver) = makeSection()
        driver.enumerationError = .enumerationFailed

        discovery.start()

        await expectEventually("the failure to be reported") {
            if case .failed = discovery.state { return true }
            return false
        }
        XCTAssertEqual(discovery.lastError, .enumerationFailed)
        guard case .failed(let message) = discovery.state else {
            return XCTFail("expected a failed state, got \(discovery.state)")
        }
        XCTAssertTrue(message.contains("could not read the list"), message)
    }

    // MARK: - A cable plugged in while the section is on screen

    func testTheListIsRefreshedSoACablePluggedInLaterAppears() async {
        let (discovery, driver) = makeSection(refreshInterval: .milliseconds(20))
        driver.descriptions = []

        discovery.start()
        await expectEventually("the first answer") { discovery.state == .listed }
        XCTAssertTrue(discovery.isEmpty)

        // The keyboard is plugged in after the section appeared.
        driver.descriptions = [.cdcACMKeyboard(productName: "RanTemper")]

        await expectEventually("the newly plugged-in port to appear") {
            discovery.ports.count == 1
        }
        XCTAssertEqual(discovery.ports.first?.name, "RanTemper")
        XCTAssertGreaterThan(driver.listCount, 1, "the section re-listed rather than waiting to be re-entered")
    }

    func testStoppingTheSectionStopsItReListing() async {
        let (discovery, driver) = makeSection(refreshInterval: .milliseconds(20))

        discovery.start()
        await expectEventually("the first answer") { discovery.state == .listed }
        try? await Task.sleep(for: .milliseconds(60))
        discovery.stop()
        try? await Task.sleep(for: .milliseconds(60))
        let settled = driver.listCount

        try? await Task.sleep(for: .milliseconds(150))

        XCTAssertEqual(driver.listCount, settled, "a stopped section must not keep asking the registry")
        XCTAssertFalse(discovery.isListing)
    }

    func testShuttingDownReleasesTheDriver() async {
        let (discovery, driver) = makeSection()
        discovery.start()
        await expectEventually("the first answer") { discovery.state == .listed }

        discovery.shutDown()

        XCTAssertTrue(driver.isStopped)
        XCTAssertEqual(discovery.state, .idle)
    }

    // MARK: - Connecting, and what a failure records

    func testAConnectUsesTheDriverAndRecordsNothingWhenItWorks() async throws {
        let (discovery, driver) = makeSection()
        let device = SyntheticDeviceSession(persona: .temper)
        driver.descriptions = [.cdcACMKeyboard(productName: "RanTemper")]
        driver.connectResult = .success(device.clientTransport)

        discovery.start()
        await expectEventually("the port to be listed") { discovery.ports.count == 1 }
        let port = try XCTUnwrap(discovery.ports.first)

        _ = try await discovery.connect(to: port)

        XCTAssertEqual(driver.connectRequests, [port])
        XCTAssertNil(discovery.lastError)
    }

    func testAConnectRefusalIsTypedAndRecorded() async {
        let (discovery, driver) = makeSection()
        driver.descriptions = [.cdcACMKeyboard(productName: "RanTemper")]
        driver.connectResult = .failure(.portBusy(name: "RanTemper"))

        discovery.start()
        await expectEventually("the port to be listed") { discovery.ports.count == 1 }
        let port = discovery.ports[0]

        do {
            _ = try await discovery.connect(to: port)
            XCTFail("a busy port must not produce a link")
        } catch {
            XCTAssertEqual(error as? SerialLinkError, .portBusy(name: "RanTemper"))
        }
        XCTAssertEqual(discovery.lastError, .portBusy(name: "RanTemper"))
    }

    /// A live link's death is recorded, not acted on: nothing here reconnects, and
    /// nothing here drops the rows the user is looking at.
    func testALiveLinksFailureIsRecordedAndNothingReconnects() async {
        let (discovery, driver) = makeSection()
        driver.descriptions = [.cdcACMKeyboard(productName: "RanTemper")]
        discovery.start()
        await expectEventually("the port to be listed") { discovery.ports.count == 1 }
        let connectsBefore = driver.connectRequests.count

        driver.failLink(.unplugged(name: "RanTemper"))
        await expectEventually("the failure to be recorded") {
            discovery.lastError == .unplugged(name: "RanTemper")
        }

        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(driver.connectRequests.count, connectsBefore, "the section never reconnects on its own")
        XCTAssertEqual(discovery.ports.count, 1, "the rows stay; only the OS's next answer may remove one")
    }
}
