import XCTest
@testable import Tempered

/// The port list, derived from registry facts — the "fake IOKit surface" side of
/// ticket 19's criterion 1.
///
/// Every test here states what macOS would say about a serial node and asserts
/// what the connect screen offers, so the filter and the naming rule are proven
/// without a USB device. Criterion 1's other half — that a listed port actually
/// connects — is `SerialSessionConnectTests`.
final class SerialPortListTests: XCTestCase {
    // MARK: - Criterion 1: ports appear by product name

    func testACDCACMPortIsListedByItsProductName() {
        let list = SerialPortList([.cdcACMKeyboard(productName: "RanTemper")])

        XCTAssertEqual(list.ports.count, 1)
        XCTAssertEqual(list.ports.first?.name, "RanTemper")
        XCTAssertEqual(list.ports.first?.devicePath, "/dev/cu.usbmodem1101")
        XCTAssertEqual(list.ports.first?.hasProductName, true)
    }

    func testThePortsIdentityIsTheCalloutDeviceItOpens() {
        let list = SerialPortList([.cdcACMKeyboard(productName: "RanTemper")])
        let port = try? XCTUnwrap(list.ports.first)

        XCTAssertEqual(port?.id, "/dev/cu.usbmodem1101", "a reconnect must address the same node")
        XCTAssertEqual(list.port(id: "/dev/cu.usbmodem1101"), port)
        XCTAssertNil(list.port(id: "/dev/cu.usbmodem9999"))
    }

    /// One USB tty publishes two `IOSerialBSDClient` nubs — the dial-in node and
    /// the callout node — and both state the same callout path. Listing the device
    /// twice would give the user two rows that open the same port.
    func testTheTwoNubsOfOneUSBPortAreOneRow() {
        var dialin = SerialPortDescription.cdcACMKeyboard(productName: "RanTemper")
        dialin = SerialPortDescription(
            calloutDevice: dialin.calloutDevice,
            dialinDevice: dialin.dialinDevice,
            deviceType: "IODialinDevice",
            productName: dialin.productName,
            interfaceClasses: dialin.interfaceClasses,
            driverClassNames: dialin.driverClassNames
        )
        let callout = SerialPortDescription.cdcACMKeyboard(productName: "RanTemper")

        let list = SerialPortList([dialin, callout])

        XCTAssertEqual(list.ports.count, 1)
        XCTAssertEqual(list.ports.first?.id, "/dev/cu.usbmodem1101")
    }

    /// The two nubs do not always agree: a walk up the registry can stop before
    /// the USB device and report no name at all. The row keeps the name the
    /// device actually gave.
    func testAReportedProductNameBeatsTheFallbackWhenTwoNubsDisagree() {
        let named = SerialPortDescription.cdcACMKeyboard(node: "usbmodem1101", productName: "RanTemper")
        let unnamed = SerialPortDescription.cdcACMWithoutProductName(node: "usbmodem1101")

        let list = SerialPortList([unnamed, named])

        XCTAssertEqual(list.ports.count, 1)
        XCTAssertEqual(list.ports.first?.name, "RanTemper")
        XCTAssertEqual(list.ports.first?.hasProductName, true)
    }

    /// The documented fallback: describe the node the kernel created, and say
    /// plainly that no name was reported. A made-up vendor name would claim
    /// something no device said.
    func testAPortWithNoProductNameFallsBackToItsNodeName() {
        let list = SerialPortList([.cdcACMWithoutProductName(node: "usbmodem14101")])

        XCTAssertEqual(list.ports.count, 1)
        XCTAssertEqual(list.ports.first?.name, "Serial port (usbmodem14101)")
        XCTAssertEqual(list.ports.first?.hasProductName, false)
    }

    // MARK: - What is not a keyboard's USB port

    func testTheSerialPortsMacOSMakesForItselfAreNotListed() {
        let list = SerialPortList([
            .builtIn(node: "Bluetooth-Incoming-Port"),
            .builtIn(node: "debug-console"),
            .builtIn(node: "wlan-debug"),
        ])

        XCTAssertTrue(list.isEmpty, "a Bluetooth modem port is a serial port, not a keyboard")
    }

    func testAVendorSpecificUSBSerialPortIsNotListed() {
        let list = SerialPortList([.vendorSpecificSerial()])

        XCTAssertTrue(list.isEmpty, "an FTDI cable is USB serial but not CDC-ACM")
    }

    func testANodeWithNoCalloutDeviceIsNotListed() {
        let description = SerialPortDescription(
            calloutDevice: "",
            dialinDevice: "/dev/tty.usbmodem1101",
            deviceType: "IODialinDevice",
            productName: "RanTemper",
            interfaceClasses: [10],
            driverClassNames: ["AppleUSBCDCACMData"]
        )

        XCTAssertNil(SerialPortFilter.port(from: description), "there is nothing to open")
    }

    // MARK: - The three pieces of CDC-ACM evidence

    func testACDCInterfaceClassAloneIsEnough() {
        let description = SerialPortDescription(
            calloutDevice: "/dev/cu.some-modem",
            dialinDevice: nil,
            deviceType: "IOCalloutDevice",
            productName: "Some Modem",
            interfaceClasses: [SerialPortFilter.dataInterfaceClass],
            driverClassNames: []
        )

        XCTAssertTrue(SerialPortFilter.isCDCACM(description))
        XCTAssertEqual(SerialPortFilter.port(from: description)?.name, "Some Modem")
    }

    func testACDCCommunicationsInterfaceAloneIsEnough() {
        let description = SerialPortDescription(
            calloutDevice: "/dev/cu.some-modem",
            dialinDevice: nil,
            deviceType: "IOCalloutDevice",
            productName: nil,
            interfaceClasses: [SerialPortFilter.communicationsInterfaceClass],
            driverClassNames: []
        )

        XCTAssertTrue(SerialPortFilter.isCDCACM(description))
    }

    func testACDCACMNamedDriverAloneIsEnough() {
        let description = SerialPortDescription(
            calloutDevice: "/dev/cu.some-modem",
            dialinDevice: nil,
            deviceType: "IOCalloutDevice",
            productName: nil,
            interfaceClasses: [],
            driverClassNames: ["AppleUSBCDCACMData"]
        )

        XCTAssertTrue(SerialPortFilter.isCDCACM(description))
    }

    /// The fallback for a future macOS that renames either property: macOS names a
    /// USB CDC-ACM tty `usbmodem…`.
    func testAUSBModemNodeNameAloneIsEnough() {
        let description = SerialPortDescription(
            calloutDevice: "/dev/cu.usbmodem1101",
            dialinDevice: nil,
            deviceType: "IOCalloutDevice",
            productName: nil,
            interfaceClasses: [],
            driverClassNames: []
        )

        XCTAssertTrue(SerialPortFilter.isCDCACM(description))
    }

    // MARK: - The empty case

    func testAnEmptyRegistryListsNoPorts() {
        let list = SerialPortList([])

        XCTAssertTrue(list.isEmpty)
        XCTAssertNil(list.ports.first)
    }

    // MARK: - Order

    /// Name first, because that is what a person picks by; the device path breaks
    /// the tie so two equally-named ports never swap places between refreshes.
    func testPortsAreOrderedByNameThenDevicePath() {
        let list = SerialPortList([
            .cdcACMKeyboard(node: "usbmodem1201", productName: "Zeta"),
            .cdcACMKeyboard(node: "usbmodem1101", productName: "alpha"),
            .cdcACMKeyboard(node: "usbmodem1301", productName: "alpha"),
        ])

        XCTAssertEqual(
            list.ports.map(\.name),
            ["alpha", "alpha", "Zeta"],
            "one list, ordered the way the section reads it"
        )
        XCTAssertEqual(list.ports[0].devicePath, "/dev/cu.usbmodem1101")
        XCTAssertEqual(list.ports[1].devicePath, "/dev/cu.usbmodem1301")
    }

    // MARK: - The node name the screen identifies a row by

    func testNodeNameStripsTheCalloutPrefix() {
        XCTAssertEqual(SerialPortFilter.nodeName(of: "/dev/cu.usbmodem1101"), "usbmodem1101")
        XCTAssertEqual(SerialPortFilter.nodeName(of: "usbmodem1101"), "usbmodem1101")
        XCTAssertEqual(SerialPortFilter.nodeName(of: "/dev/cu.debug-console"), "debug-console")
    }

    func testTheFallbackNameOfAnOddlyEmptyPathStillSaysSomething() {
        XCTAssertEqual(SerialPort.fallbackName(forDevicePath: "/dev/cu."), "Unnamed serial port")
    }
}
