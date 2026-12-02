import XCTest
@testable import Tempered

/// The scan filter and the keyboard list: only a peripheral advertising the Studio
/// service becomes a row, and it is listed by the name it advertised.
///
/// Acceptance criterion 1 begins here — a keyboard is listed *by name* — and the
/// "filtered on the Studio service" half of the ticket. Both are decisions, so
/// both are proven without a radio.
final class BLEScanFilterTests: XCTestCase {
    // MARK: - The Studio profile's identity

    func testTheStudioServiceAndCharacteristicAreTheFirmwareValues() {
        XCTAssertEqual(StudioBLEService.service.value, "00000000-0196-6107-c967-c5cfb1c2482a")
        XCTAssertEqual(StudioBLEService.characteristic.value, "00000001-0196-6107-c967-c5cfb1c2482a")

        // The characteristic shares the service's base and differs only in the
        // first field, which is how the firmware's table reads.
        XCTAssertEqual(
            StudioBLEService.service.value.dropFirst(8),
            StudioBLEService.characteristic.value.dropFirst(8)
        )
        XCTAssertNotEqual(StudioBLEService.service, StudioBLEService.characteristic)
    }

    func testAUUIDComparesAsAValueNotASpelling() {
        // CoreBluetooth reports UUIDs upper- or lowercased depending on the call.
        XCTAssertEqual(BLEUUID("00000000-0196-6107-C967-C5CFB1C2482A"), StudioBLEService.service)
        XCTAssertTrue(StudioBLEService.isStudioService(BLEUUID("00000000-0196-6107-C967-C5CFB1C2482A")))
        XCTAssertTrue(StudioBLEService.isStudioCharacteristic(BLEUUID("00000001-0196-6107-C967-C5CFB1C2482A")))
        XCTAssertFalse(StudioBLEService.isStudioService(StudioBLEService.characteristic))
    }

    // MARK: - Filtering

    func testAKeyboardAdvertisingTheStudioServiceIsAKeyboard() throws {
        let advertisement = BLEAdvertisement.studioKeyboard(name: "RanTemper")
        XCTAssertTrue(BLEScanFilter.isStudioKeyboard(advertisement))

        let keyboard = try XCTUnwrap(BLEScanFilter.keyboard(from: advertisement))
        XCTAssertEqual(keyboard.name, "RanTemper", "the row is the name the keyboard advertised")
        XCTAssertEqual(keyboard.id, advertisement.peripheralID)
        XCTAssertEqual(keyboard.signalStrength, advertisement.signalStrength)
        XCTAssertTrue(keyboard.hasAdvertisedName)
    }

    func testANonStudioPeripheralIsIgnored() {
        // Headphones, a mouse, the neighbour's TV: none of them advertise the
        // Studio service, so none of them is listed, however close they are.
        let headphones = BLEAdvertisement.otherDevice(name: "AirPods", signalStrength: -20)
        XCTAssertFalse(BLEScanFilter.isStudioKeyboard(headphones))
        XCTAssertNil(BLEScanFilter.keyboard(from: headphones))
    }

    func testAStudioKeyboardThatIsNotConnectableIsIgnored() {
        let asleep = BLEAdvertisement.studioKeyboard(name: "RanTemper", isConnectable: false)
        XCTAssertFalse(
            BLEScanFilter.isStudioKeyboard(asleep),
            "a Connect button that cannot work is worse than no button"
        )
    }

    func testAStudioKeyboardWithNoAdvertisedNameIsListedRatherThanHidden() throws {
        // Hiding it would make a keyboard that speaks Studio unreachable. Saying
        // the name is unknown is the honest row.
        let anonymous = BLEAdvertisement.studioKeyboard(name: nil)
        let keyboard = try XCTUnwrap(BLEScanFilter.keyboard(from: anonymous))
        XCTAssertEqual(keyboard.name, BLEKeyboard.unnamed)
        XCTAssertFalse(keyboard.hasAdvertisedName)

        let blankName = BLEAdvertisement.studioKeyboard(name: "   ")
        XCTAssertEqual(BLEScanFilter.keyboard(from: blankName)?.name, BLEKeyboard.unnamed)
    }

    func testTheStudioServiceAmongSeveralStillCounts() {
        // Real packets carry more than the one service that matters.
        let advertisement = BLEAdvertisement(
            peripheralID: UUID(),
            advertisedName: "RanTemper",
            serviceUUIDs: [BLEUUID("0000180f-0000-1000-8000-00805f9b34fb"), StudioBLEService.service],
            signalStrength: -55,
            isConnectable: true
        )
        XCTAssertNotNil(BLEScanFilter.keyboard(from: advertisement))
    }

    // MARK: - The list

    func testAKeyboardIsListedOnceHoweverOftenItAdvertises() {
        var list = BLEKeyboardList()
        let id = UUID()

        XCTAssertTrue(list.ingest(.studioKeyboard(id: id, name: "RanTemper", signalStrength: -70)))
        XCTAssertEqual(list.keyboards.count, 1)

        // The same keyboard, advertising again with a stronger signal: the row is
        // refreshed, not duplicated.
        XCTAssertTrue(list.ingest(.studioKeyboard(id: id, name: "RanTemper", signalStrength: -40)))
        XCTAssertEqual(list.keyboards.count, 1)
        XCTAssertEqual(list.keyboards[0].signalStrength, -40)
    }

    func testAnIdenticalAdvertisementsThatChangesNothingIsNotAChange() {
        var list = BLEKeyboardList()
        let advertisement = BLEAdvertisement.studioKeyboard(name: "RanTemper")
        XCTAssertTrue(list.ingest(advertisement))
        XCTAssertFalse(list.ingest(advertisement), "the same bytes twice should not force a redraw")
    }

    func testTheListIsOrderedByName() {
        var list = BLEKeyboardList()
        list.ingest(.studioKeyboard(name: "Zeta"))
        list.ingest(.studioKeyboard(name: "alpha"))
        list.ingest(.studioKeyboard(name: "Mu"))

        XCTAssertEqual(list.keyboards.map(\.name), ["alpha", "Mu", "Zeta"])
    }

    func testTwoKeyboardsWithTheSameNameKeepASecondOrder() {
        var list = BLEKeyboardList()
        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        list.ingest(.studioKeyboard(id: second, name: "RanTemper"))
        list.ingest(.studioKeyboard(id: first, name: "RanTemper"))

        // The identifier breaks the tie, so the rows never swap between redraws.
        XCTAssertEqual(list.keyboards.map(\.id), [first, second])
    }

    func testANonStudioAdvertisementDoesNotEnterTheList() {
        var list = BLEKeyboardList()
        XCTAssertFalse(list.ingest(.otherDevice(name: "AirPods")))
        XCTAssertTrue(list.isEmpty)
    }

    func testRemovingAKeyboardDropsItsRow() {
        var list = BLEKeyboardList()
        let keep = UUID()
        let drop = UUID()
        list.ingest(.studioKeyboard(id: keep, name: "Keep"))
        list.ingest(.studioKeyboard(id: drop, name: "Drop"))

        XCTAssertTrue(list.remove(id: drop))
        XCTAssertEqual(list.keyboards.map(\.name), ["Keep"])
        XCTAssertFalse(list.remove(id: drop), "removing what is not there changes nothing")
    }

    func testTheListCanBeReadByIdentifier() {
        var list = BLEKeyboardList()
        let id = UUID()
        list.ingest(.studioKeyboard(id: id, name: "RanTemper"))

        XCTAssertEqual(list.keyboard(id: id)?.name, "RanTemper")
        XCTAssertNil(list.keyboard(id: UUID()))
    }

    // MARK: - The second source: keyboards already connected to this Mac

    func testAKeyboardAlreadyConnectedToThisMacCarriesTheStudioService() throws {
        let id = UUID()
        let candidate = BLEAdvertisement.alreadyConnected(peripheralID: id, name: "RanTemper")

        // Filtered by the OS on the Studio service, so that is the one service it
        // can claim — and no RSSI, because there was no packet to measure.
        XCTAssertEqual(candidate.serviceUUIDs, [StudioBLEService.service])
        XCTAssertNil(candidate.signalStrength)
        XCTAssertTrue(candidate.isConnectable)

        let keyboard = try XCTUnwrap(BLEScanFilter.keyboard(from: candidate))
        XCTAssertEqual(keyboard.id, id)
        XCTAssertEqual(keyboard.name, "RanTemper", "the row uses the peripheral's own name")
        XCTAssertTrue(keyboard.hasAdvertisedName)
    }

    func testAKeyboardSeenByBothSourcesIsStillOneRow() {
        // The real shape of the owner's desk: the keyboard is connected to the Mac
        // (retrieved, no advertisement) and it also advertises while the scan runs.
        let id = UUID()
        var list = BLEKeyboardList()

        XCTAssertTrue(list.ingest(.alreadyConnected(peripheralID: id, name: nil)))
        XCTAssertTrue(list.ingest(.studioKeyboard(id: id, name: "RanTemper", signalStrength: -48)))

        XCTAssertEqual(list.keyboards.count, 1, "one keyboard, one row, however many sources saw it")
        XCTAssertEqual(list.keyboards[0].name, "RanTemper")
        XCTAssertEqual(list.keyboards[0].signalStrength, -48)
    }

    func testAnUnnamedRetrievedSightingDoesNotEraseTheAdvertisedName() {
        let id = UUID()
        var list = BLEKeyboardList()
        list.ingest(.studioKeyboard(id: id, name: "RanTemper", signalStrength: -48))

        XCTAssertFalse(
            list.ingest(.alreadyConnected(peripheralID: id, name: nil)),
            "a sighting that knows less than the row does is not a change"
        )
        XCTAssertEqual(list.keyboards[0].name, "RanTemper", "the advertisement's name survives")
        XCTAssertEqual(list.keyboards[0].signalStrength, -48, "a measured strength is never replaced by none")
    }

    func testAnUnnamedRetrievedSightingOfANewKeyboardUsesTheDocumentedFallback() throws {
        let id = UUID()
        var list = BLEKeyboardList()
        list.ingest(.alreadyConnected(peripheralID: id, name: nil))

        XCTAssertEqual(list.keyboards.count, 1)
        XCTAssertEqual(
            list.keyboards[0].name,
            BLEKeyboard.unnamed,
            "the same fallback the scan path uses — not a second one"
        )
        XCTAssertFalse(list.keyboards[0].hasAdvertisedName)
    }

    func testAnAlreadyConnectedCandidateThatDoesNotExposeTheStudioServiceIsRejected() {
        // The OS filters the retrieve query on the service, so this cannot arrive
        // from `retrieveConnectedPeripherals` — but the row-building rule must not
        // be bypassable by the second source either.
        let wrongService = BLEAdvertisement(
            peripheralID: UUID(),
            advertisedName: "Lucky65",
            serviceUUIDs: [BLEUUID("00001812-0000-1000-8000-00805f9b34fb")],
            signalStrength: nil,
            isConnectable: true
        )
        XCTAssertNil(BLEScanFilter.keyboard(from: wrongService))

        var list = BLEKeyboardList()
        XCTAssertFalse(list.ingest(wrongService))
        XCTAssertTrue(list.isEmpty)
    }

    func testAScanOfManyDevicesListsOnlyTheKeyboards() {
        // The shape of a real desk: one keyboard, and a pile of other Bluetooth.
        var list = BLEKeyboardList()
        for advertisement in [
            BLEAdvertisement.otherDevice(name: "AirPods"),
            BLEAdvertisement.studioKeyboard(name: "RanTemper"),
            BLEAdvertisement.otherDevice(name: "Mouse"),
            BLEAdvertisement.studioKeyboard(name: "Lucky65", isConnectable: false),
            BLEAdvertisement.otherDevice(name: "TV"),
        ] {
            list.ingest(advertisement)
        }

        XCTAssertEqual(list.keyboards.map(\.name), ["RanTemper"])
    }
}
