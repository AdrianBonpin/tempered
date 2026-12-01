import XCTest
@testable import Tempered

/// The connect screen's BLE section, driven through a fake radio.
///
/// These are the decisions the ticket asks to be provable without hardware: the
/// radio is created only when the user asks to scan, only Studio keyboards become
/// rows (by name), stopping a scan does not forget them, and a radio that cannot
/// scan says so instead of pretending. CoreBluetooth itself is the one thing here
/// that is not tested — it is the thin adapter behind `BLEDriving`.
@MainActor
final class BLEKeyboardDiscoveryTests: XCTestCase {
    func testTheRadioIsNotCreatedUntilTheUserScans() {
        var builds = 0
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: {
            builds += 1
            return driver
        })

        // Constructing the discovery (and the app) must not touch CoreBluetooth:
        // no radio means no permission prompt on launch.
        XCTAssertEqual(builds, 0)
        XCTAssertEqual(discovery.state, .idle)
        XCTAssertTrue(discovery.keyboards.isEmpty)
        XCTAssertEqual(discovery.availability, .unknown)

        discovery.startScan()

        XCTAssertEqual(builds, 1)
        XCTAssertEqual(discovery.state, .scanning)
        XCTAssertEqual(driver.scanStartCount, 1)
    }

    func testAScanListsOnlyStudioKeyboardsByTheirAdvertisedName() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        let keyboardID = UUID()
        driver.advertise(.otherDevice(name: "AirPods"))
        driver.advertise(.studioKeyboard(id: keyboardID, name: "RanTemper"))
        driver.advertise(.otherDevice(name: "Mouse"))

        await expectEventually("the Studio keyboard to be listed") {
            discovery.keyboards.count == 1
        }
        XCTAssertEqual(discovery.keyboards.first?.name, "RanTemper")
        XCTAssertEqual(discovery.keyboards.first?.id, keyboardID)
    }

    func testStoppingAScanKeepsTheKeyboardsItFound() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()
        driver.advertise(.studioKeyboard(name: "RanTemper"))
        await expectEventually("the keyboard to be listed") { discovery.keyboards.count == 1 }

        discovery.stopScan()

        XCTAssertEqual(discovery.state, .idle)
        XCTAssertEqual(driver.scanStopCount, 1)
        XCTAssertEqual(
            discovery.keyboards.map(\.name),
            ["RanTemper"],
            "stopping a scan is not forgetting what it found"
        )
    }

    func testTheOneButtonScansAndStops() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })

        discovery.toggleScan()
        XCTAssertTrue(discovery.isScanning)

        discovery.toggleScan()
        XCTAssertFalse(discovery.isScanning)
        XCTAssertEqual(driver.scanStartCount, 1)
        XCTAssertEqual(driver.scanStopCount, 1)
    }

    func testARadioThatCannotScanSaysWhyAndOffersNothing() async {
        let driver = FakeBLEDriver()
        driver.reportedAvailability = .poweredOff
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        await expectEventually("the radio's complaint") {
            discovery.state == .unavailable(.poweredOff)
        }
        XCTAssertFalse(discovery.canScan, "a scan that cannot run must not be offered")
        XCTAssertFalse(discovery.isScanning)
        XCTAssertNotNil(
            BLEAvailability.poweredOff.issue,
            "the section explains itself rather than showing an empty list"
        )
    }

    func testARadioThatComesBackResumesTheScanThatWasAskedFor() async {
        let driver = FakeBLEDriver()
        driver.reportedAvailability = .poweredOff
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()
        await expectEventually("the radio's complaint") {
            discovery.state == .unavailable(.poweredOff)
        }

        // Bluetooth switched on in Control Centre while the section was open.
        driver.emit(.availability(.ready))

        await expectEventually("the scan to resume") { discovery.isScanning }
        XCTAssertTrue(discovery.canScan)
    }

    func testARadioThatComesBackDoesNotStartAScanThatWasStopped() async {
        let driver = FakeBLEDriver()
        driver.reportedAvailability = .poweredOff
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()
        await expectEventually("the radio's complaint") {
            discovery.state == .unavailable(.poweredOff)
        }

        // The user stopped a scan that could not run; the radio recovering must
        // not turn it back on behind their back.
        discovery.stopScan()
        driver.emit(.availability(.ready))

        await expectEventually("the radio to report itself ready") {
            discovery.availability == .ready
        }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(discovery.state, .idle, "a stopped scan must not claim to be scanning")
        XCTAssertFalse(discovery.isScanning)
    }

    func testAnUnauthorizedRadioIsNotMistakenForAnEmptyRoom() async {
        let driver = FakeBLEDriver()
        driver.reportedAvailability = .unauthorized
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        await expectEventually("the permission refusal") {
            discovery.state == .unavailable(.unauthorized)
        }
        XCTAssertTrue(discovery.keyboards.isEmpty)
        XCTAssertFalse(discovery.canScan)
    }

    func testAKeyboardThatLeavesRangeIsDroppedFromTheList() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        let id = UUID()
        driver.advertise(.studioKeyboard(id: id, name: "RanTemper"))
        await expectEventually("the keyboard to be listed") { discovery.keyboards.count == 1 }

        driver.emit(.disappeared(id))
        await expectEventually("the keyboard to be dropped") { discovery.keyboards.isEmpty }
    }

    func testConnectingStopsTheScanAndHandsBackTheLink() async throws {
        let driver = FakeBLEDriver()
        let pair = InMemoryTransportPair.make()
        driver.connectResult = .success(pair.client)
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        let id = UUID()
        driver.advertise(.studioKeyboard(id: id, name: "RanTemper"))
        await expectEventually("the keyboard to be listed") { discovery.keyboards.count == 1 }
        let keyboard = try XCTUnwrap(discovery.keyboards.first)

        let transport = try await discovery.connect(to: keyboard)

        XCTAssertEqual(driver.connectRequests, [keyboard])
        XCTAssertEqual(driver.scanStopCount, 1, "a scan during a connect is wasted radio")
        XCTAssertEqual(discovery.state, .idle)
        XCTAssertNil(discovery.lastError)

        // The transport is a real one: a write reaches the other end.
        try await transport.write([1, 2, 3])
        var iterator = pair.device.events.makeAsyncIterator()
        var sawBytes = false
        while let event = await iterator.next() {
            if case .bytes(let bytes) = event {
                XCTAssertEqual(bytes, [1, 2, 3])
                sawBytes = true
                break
            }
        }
        XCTAssertTrue(sawBytes, "the link the section handed back must carry bytes")
    }

    func testAConnectRefusalKeepsItsTypedReason() async {
        let driver = FakeBLEDriver()
        driver.connectResult = .failure(.encryptionRequired(name: "RanTemper"))
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()
        driver.advertise(.studioKeyboard(name: "RanTemper"))
        await expectEventually("the keyboard to be listed") { discovery.keyboards.count == 1 }
        let keyboard = BLEKeyboard(id: UUID(), name: "RanTemper", signalStrength: -50)

        do {
            _ = try await discovery.connect(to: keyboard)
            XCTFail("an encrypted link that was refused must not report success")
        } catch {
            XCTAssertEqual(error as? BLELinkError, .encryptionRequired(name: "RanTemper"))
        }
        XCTAssertEqual(discovery.lastError, .encryptionRequired(name: "RanTemper"))
    }

    func testALinkFailureAfterConnectIsRecordedForTheSession() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        driver.emit(.linkFailed(.encryptionRequired(name: "RanTemper")))

        await expectEventually("the link failure to be recorded") {
            discovery.lastError == .encryptionRequired(name: "RanTemper")
        }
    }

    func testConnectingBeforeAnyScanCannotHappenAndSaysWhy() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })

        do {
            _ = try await discovery.connect(
                to: BLEKeyboard(id: UUID(), name: "RanTemper", signalStrength: -50)
            )
            XCTFail("there is no radio to connect with")
        } catch {
            XCTAssertEqual(error as? BLELinkError, .radioUnavailable(.unknown))
        }
        XCTAssertEqual(driver.connectRequests.count, 0)
    }

    // MARK: - The second source: keyboards already connected to this Mac

    /// The failure this source exists for. A keyboard connected to the Mac as a HID
    /// device advertises battery and HID only, so the OS-side service filter drops
    /// it before `BLEScanFilter` runs; `retrieveConnectedPeripherals` is the only
    /// way it becomes a row.
    func testAKeyboardAlreadyConnectedToThisMacIsListedByName() async {
        let driver = FakeBLEDriver()
        let id = UUID()
        driver.retrievedPeripherals = [.alreadyConnected(peripheralID: id, name: "RanTemper")]

        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        await expectEventually("the already-connected keyboard to be listed") {
            discovery.keyboards.count == 1
        }
        XCTAssertEqual(discovery.keyboards.first?.name, "RanTemper")
        XCTAssertEqual(discovery.keyboards.first?.id, id)
        XCTAssertGreaterThan(driver.retrieveCount, 0, "the connected set must have been queried")
        XCTAssertTrue(discovery.isScanning, "the advertising scan keeps running alongside it")
        XCTAssertEqual(driver.scanStartCount, 1)
    }

    func testAKeyboardFoundByBothSourcesIsOneRow() async {
        let driver = FakeBLEDriver()
        let id = UUID()
        driver.retrievedPeripherals = [.alreadyConnected(peripheralID: id, name: nil)]
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        // The same keyboard, now advertising (it disconnected, or the scan caught a
        // packet before the OS's connected set did).
        driver.advertise(.studioKeyboard(id: id, name: "RanTemper"))

        await expectEventually("the row to carry the advertised name") {
            discovery.keyboards.first?.name == "RanTemper"
        }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(discovery.keyboards.count, 1, "one keyboard is one row, whoever saw it")
    }

    func testARetrievedPeripheralWithNoNameUsesTheScanFallback() async {
        let driver = FakeBLEDriver()
        driver.retrievedPeripherals = [.alreadyConnected(peripheralID: UUID(), name: nil)]
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        await expectEventually("the unnamed keyboard to be listed anyway") {
            discovery.keyboards.count == 1
        }
        XCTAssertEqual(discovery.keyboards.first?.name, BLEKeyboard.unnamed)
        XCTAssertEqual(discovery.keyboards.first?.name, "Unnamed Studio keyboard")
    }

    func testTheRetrievedSetIsQueriedWhenAScanStartsAndWhenTheRadioComesBack() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        await expectEventually("the connected set to be queried at the start of a scan") {
            driver.retrieveCount >= 1
        }
        let afterStart = driver.retrieveCount

        // Bluetooth went off and came back: the recoverable moment a keyboard may
        // have appeared in the connected set.
        driver.emit(.availability(.poweredOff))
        await expectEventually("the radio's complaint") {
            discovery.state == .unavailable(.poweredOff)
        }
        driver.emit(.availability(.ready))

        await expectEventually("the connected set to be queried again on recovery") {
            driver.retrieveCount > afterStart
        }
    }

    func testTheRetrievedSetIsRequeriedWhileScanningSoAKeyboardWokenLaterAppears() async {
        // A snapshot query cannot see a keyboard woken after the scan began, so the
        // scan polls it.
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(
            makeDriver: { driver },
            refreshInterval: .milliseconds(10)
        )
        discovery.startScan()
        await expectEventually("the connected set to be queried") { driver.retrieveCount >= 1 }
        XCTAssertTrue(discovery.keyboards.isEmpty, "nothing is connected yet")

        // The owner wakes the keyboard: it is now in the OS's connected set.
        driver.retrievedPeripherals = [.alreadyConnected(peripheralID: UUID(), name: "RanTemper")]

        await expectEventually("the woken keyboard to appear without restarting the scan") {
            discovery.keyboards.first?.name == "RanTemper"
        }
        XCTAssertTrue(discovery.isScanning)
    }

    func testAStoppedScanStopsRequeryingTheRetrievedSet() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(
            makeDriver: { driver },
            refreshInterval: .milliseconds(10)
        )
        discovery.startScan()
        await expectEventually("the polling to start") { driver.retrieveCount >= 2 }

        discovery.stopScan()
        let afterStop = driver.retrieveCount
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(driver.retrieveCount, afterStop, "a stopped scan must not keep polling the radio")
    }

    func testAnAlreadyConnectedPeripheralWithAnotherServiceIsNotListed() async {
        // The retrieve query is service-filtered by the OS; this proves the second
        // source does not bypass the row rule if it ever stops being.
        let driver = FakeBLEDriver()
        driver.retrievedPeripherals = [
            BLEAdvertisement(
                peripheralID: UUID(),
                advertisedName: "Lucky65",
                serviceUUIDs: [BLEUUID("00001812-0000-1000-8000-00805f9b34fb")],
                signalStrength: nil,
                isConnectable: true
            )
        ]
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()

        await expectEventually("the connected set to be queried") { driver.retrieveCount >= 1 }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(discovery.keyboards.isEmpty, "only Studio peripherals become rows, from either source")
    }

    func testAShutDownReleasesTheRadio() async {
        let driver = FakeBLEDriver()
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        discovery.startScan()
        discovery.shutDown()

        XCTAssertTrue(driver.isStopped)
        XCTAssertEqual(discovery.state, .idle)
    }
}
