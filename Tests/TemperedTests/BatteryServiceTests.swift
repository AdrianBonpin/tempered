import XCTest
@testable import Tempered

/// The Battery Service, as the app decides about it: which GATT values are battery,
/// what a descriptor and a level mean, and — the ticket's second criterion — how
/// many Battery Service instances a link serves and what each one is called.
///
/// No radio appears here, and none can: everything under test is a function of
/// plain values (`BatteryLevelCharacteristic`), which is the same seam `BLEScanFilter`
/// keeps for the scan. `BLETransport+Battery.swift` is the only code that ever sees a
/// `CBPeripheral`, and its job is to hand these values over unaltered.
final class BatteryServiceTests: XCTestCase {
    // MARK: - Which GATT values are battery

    /// CoreBluetooth spells an assigned-number UUID two ways — the 16-bit form the
    /// firmware's table declares (`180F`) and the 128-bit base-UUID form — and the
    /// app must recognise both, because which one arrives is the OS's choice, not
    /// ours.
    func testTheBatteryServiceAndLevelAreRecognisedInBothSpellings() {
        XCTAssertTrue(BatteryService.isBatteryService(BLEUUID("180F")))
        XCTAssertTrue(BatteryService.isBatteryService(BLEUUID("180f")))
        XCTAssertTrue(
            BatteryService.isBatteryService(BLEUUID("0000180f-0000-1000-8000-00805f9b34fb"))
        )
        XCTAssertTrue(BatteryService.isBatteryLevel(BLEUUID("2A19")))
        XCTAssertTrue(
            BatteryService.isBatteryLevel(BLEUUID("00002a19-0000-1000-8000-00805f9b34fb"))
        )
        XCTAssertTrue(BatteryService.isPresentationFormat(BLEUUID("2904")))
    }

    func testABatteryLevelIsNotABatteryServiceAndNeitherIsTheStudioProfile() {
        XCTAssertFalse(BatteryService.isBatteryService(BatteryService.level))
        XCTAssertFalse(BatteryService.isBatteryLevel(BatteryService.service))

        // The invariant the transport relies on: a value read from a Battery Level
        // characteristic can never be mistaken for a Studio indication, because the
        // two characteristics are different UUIDs. This is what makes multiplexing
        // them on one peripheral delegate safe rather than lucky.
        XCTAssertFalse(BatteryService.isBatteryLevel(StudioBLEService.characteristic))
        XCTAssertFalse(BatteryService.isBatteryLevel(StudioBLEService.service))
        XCTAssertFalse(StudioBLEService.isStudioCharacteristic(BatteryService.level))
        XCTAssertFalse(StudioBLEService.isStudioService(BatteryService.service))
    }

    func testAnUnrelatedCharacteristicIsNotBattery() {
        XCTAssertFalse(BatteryService.isBatteryLevel(BLEUUID("2A00")))
        XCTAssertFalse(BatteryService.isBatteryService(BLEUUID("180A")))
        XCTAssertFalse(BatteryService.isPresentationFormat(BLEUUID("2901")))
    }

    // MARK: - The presentation format that names a proxy channel

    /// The bytes are the firmware's own: `central_bas_proxy.c` declares
    /// `.format = 0x04, .exponent = 0x00, .unit = 0x27AD, .name_space = 0x01,
    /// .description = 0x0108` ("auxiliary"), and a Characteristic Presentation
    /// Format descriptor carries them little-endian.
    func testTheProxysPresentationFormatNamesTheAuxiliaryChannel() {
        let bytes: [UInt8] = [0x04, 0x00, 0xAD, 0x27, 0x01, 0x08, 0x01]
        XCTAssertEqual(
            BatteryLevelCharacteristic.presentationDescription(in: bytes),
            0x0108,
            "the description field is the last two bytes, little-endian"
        )
    }

    /// The standard Battery Level characteristic publishes a presentation format
    /// with no description — which is how "the keyboard's own level" reads as
    /// unnamed rather than as a peripheral.
    func testAStandardPresentationFormatHasNoDescription() {
        let bytes: [UInt8] = [0x04, 0x00, 0xAD, 0x27, 0x01, 0x00, 0x00]
        XCTAssertEqual(BatteryLevelCharacteristic.presentationDescription(in: bytes), 0x0000)
    }

    /// A descriptor that is short, or was never read, is not a claim about
    /// anything: it reads as unnamed, which the enumeration then treats as "not
    /// provably a proxy".
    func testAMalformedPresentationFormatReadsAsUnnamed() {
        XCTAssertNil(BatteryLevelCharacteristic.presentationDescription(in: []))
        XCTAssertNil(BatteryLevelCharacteristic.presentationDescription(in: [0x04, 0x00, 0xAD]))
    }

    // MARK: - What a level byte means

    func testALevelIsOneByteFromZeroToAHundred() {
        XCTAssertEqual(BatteryService.percent(in: [0]), 0)
        XCTAssertEqual(BatteryService.percent(in: [87]), 87)
        XCTAssertEqual(BatteryService.percent(in: [100]), 100)
    }

    /// The firmware does not range-check what it serves, so the client does: a
    /// value outside the Battery Service's own range is not a number to print.
    func testALevelOutsideZeroToOneHundredIsNotALevel() {
        XCTAssertNil(BatteryService.percent(in: [101]))
        XCTAssertNil(BatteryService.percent(in: [255]))
        XCTAssertNil(BatteryService.percent(in: []))
    }

    // MARK: - Criterion 2: every instance, each named

    /// The Temper after ticket 05's flip serves two Battery Service instances: its
    /// own level (the standard BAS) and the split proxy's, one characteristic per
    /// peripheral. Both are enumerated, and each is named.
    func testTheKeyboardAndTheProxiedHalfAreSeparateChannels() {
        let channels = BatteryEnumeration.channels(from: [
            BatteryLevelCharacteristic(service: 0, index: 0),
            BatteryLevelCharacteristic(
                service: 1,
                index: 0,
                presentationDescription: BatteryEnumeration.auxiliaryDescription
            ),
        ])

        XCTAssertEqual(channels.count, 2, "two instances are two channels, never one")
        XCTAssertEqual(channels.map(\.role), [.keyboard, .otherHalf])
        XCTAssertEqual(channels.map(\.label), ["This keyboard", "Other half"])
        XCTAssertEqual(Set(channels.map(\.label)).count, 2, "the two rows must be distinguishable")
    }

    /// The failure mode the ticket names: "first characteristic wins". Discovery
    /// reports services in the order the OS writes them, which is not a promise that
    /// the keyboard's own service is first — so the identity of a channel comes from
    /// the presentation format, never from position.
    func testTheProxyIsNotMistakenForTheKeyboardWhateverOrderDiscoveryReports() {
        let channels = BatteryEnumeration.channels(from: [
            // The proxy came first this time.
            BatteryLevelCharacteristic(
                service: 0,
                index: 0,
                presentationDescription: BatteryEnumeration.auxiliaryDescription
            ),
            BatteryLevelCharacteristic(service: 1, index: 0),
        ])

        XCTAssertEqual(channels.map(\.role), [.otherHalf, .keyboard])
        XCTAssertEqual(channels.map(\.label), ["Other half", "This keyboard"])
    }

    /// A second, unnamed instance is still never folded into the first: it is shown
    /// as its own row, under a name that claims nothing more than what it is.
    func testASecondUnnamedInstanceIsItsOwnRow() {
        let channels = BatteryEnumeration.channels(from: [
            BatteryLevelCharacteristic(service: 0, index: 0),
            BatteryLevelCharacteristic(service: 1, index: 0),
            BatteryLevelCharacteristic(service: 2, index: 0),
        ])

        XCTAssertEqual(channels.map(\.role), [.keyboard, .additional, .additional])
        XCTAssertEqual(channels.map(\.label), ["This keyboard", "Battery 2", "Battery 3"])
    }

    /// The proxy publishes one characteristic per connected peripheral, in the
    /// firmware's index order (`LISTIFY(CONFIG_ZMK_SPLIT_BLE_CENTRAL_PERIPHERALS…)`
    /// in `central_bas_proxy.c`), so two halves are two numbered rows.
    func testTwoProxiedHalvesAreTwoNumberedRows() {
        let channels = BatteryEnumeration.channels(from: [
            BatteryLevelCharacteristic(service: 0, index: 0),
            BatteryLevelCharacteristic(
                service: 1,
                index: 0,
                presentationDescription: BatteryEnumeration.auxiliaryDescription
            ),
            BatteryLevelCharacteristic(
                service: 1,
                index: 1,
                presentationDescription: BatteryEnumeration.auxiliaryDescription
            ),
        ])

        XCTAssertEqual(channels.map(\.role), [.keyboard, .otherHalf, .otherHalf])
        XCTAssertEqual(channels.map(\.label), ["This keyboard", "Other half 1", "Other half 2"])
    }

    /// The enumeration is a function of the instances, not of the order they were
    /// handed over in: a dictionary-flavoured discovery callback must not reshuffle
    /// the rows between two reads.
    func testTheEnumerationIsOrderedByInstanceNotByInputOrder() {
        let own = BatteryLevelCharacteristic(service: 0, index: 0)
        let proxy = BatteryLevelCharacteristic(
            service: 1,
            index: 0,
            presentationDescription: BatteryEnumeration.auxiliaryDescription
        )
        let later = BatteryLevelCharacteristic(service: 2, index: 0)

        let forward = BatteryEnumeration.channels(from: [own, proxy, later])
        let shuffled = BatteryEnumeration.channels(from: [later, own, proxy])

        XCTAssertEqual(forward, shuffled)
        XCTAssertEqual(forward.map(\.label), ["This keyboard", "Other half", "Battery 3"])
    }

    /// A link that serves nothing enumerates nothing — the honest-absence verdict is
    /// the report's job (`BatteryReportTests`), and it can only do it if the
    /// enumeration distinguishes "none" from "one unnamed".
    func testALinkWithNoBatteryServiceEnumeratesNothing() {
        XCTAssertTrue(BatteryEnumeration.channels(from: []).isEmpty)
    }
}
