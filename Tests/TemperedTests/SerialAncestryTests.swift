import XCTest
@testable import Tempered

/// The walk from a tty to its USB device — the one part of a USB connect that cannot run
/// without a cable, so the decision it makes is pinned here against the registry facts a
/// keyboard actually states.
///
/// The chain under test is the owner's Temper on its cable, as `ioreg` reports it: a CDC-ACM
/// tty under a USB interface under a USB device, where the device's node wears its composite
/// driver's class name (`AppleUSBCDCCompositeDevice`) and states `IOProviderClass =
/// IOUSBHostDevice`. The walk used to recognise a device only by the `IOClass` **property**,
/// which a device node does not state at all — so the identity stayed empty and the Keyboard
/// Test refused to start over USB.
final class SerialAncestryTests: XCTestCase {
    // MARK: - The device the port hangs off

    /// The reported case: a composite CDC-ACM keyboard. The device's node is its composite
    /// driver's, and the driver says `IOProviderClass = IOUSBHostDevice`.
    func testACompositeDeviceIsThePortsDevice() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(),
            .compositeDevice(),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard(), "the HID join is made on the device's location and ids")
        XCTAssertEqual(ancestry.productName, "RanTemper")
    }

    /// A driver's node can state fewer facts than the device it is attached to — a child driver
    /// of a USB device states `idVendor` without `idProduct` — so a device-class entry anywhere
    /// in the chain is the device itself and beats it, however far above it sits.
    func testTheDevicesOwnNodeBeatsADriversNodeThatStatesFewerIds() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(),
            SerialAncestor(
                registryClass: "AppleUSBCDCCompositeDevice",
                ioClass: "AppleUSBCDCCompositeDevice",
                providerClass: "IOUSBHostDevice",
                vendorID: 0x1915
            ),
            .usbDevice(),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard(), "the device's location and product id, not the driver's vendor alone")
    }

    /// A plain device node states no `IOClass` and no `IOProviderClass` property at all —
    /// only its registry class says what it is. Recognising it by property alone never
    /// matched, which is the bug this pins.
    func testADeviceNodeWithNoClassPropertiesIsStillTheDevice() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(),
            .usbDevice(),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard())
    }

    /// The interface states its device's `locationID`, `idVendor` and `idProduct` all over
    /// again. Those are not the device's, and reading them would make the interface the
    /// join's source.
    func testAnInterfacesIdentityIsNotMistakenForTheDevices() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(locationID: 0x0111_0000, vendorID: 0x00FF, productID: 0x0001),
            .compositeDevice(),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard())
        XCTAssertNotEqual(ancestry.usb?.locationID, 0x0111_0000, "the interface's location id is not the join")
        XCTAssertNotEqual(ancestry.usb?.vendorID, 0x00FF, "the interface's vendor id is not the join")
    }

    /// An interface whose `IOProviderClass` is `IOUSBHostDevice` — a shape macOS can state —
    /// is still an interface: the provider class names what it hangs off, not what it is.
    func testAnInterfaceThatStatesUSBDeviceAsItsProviderIsStillNotTheDevice() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(locationID: 0x0111_0000, providerClass: "IOUSBHostDevice"),
            .usbDevice(),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard())
    }

    /// A driver bound to an *interface* names the interface as its provider, so it is never
    /// the device, however many ids it echoes.
    func testADriverBoundToAnInterfaceIsNeverTheDevice() {
        let ancestry = SerialAncestry.reading([
            SerialAncestor(
                registryClass: "AppleUSBACMData",
                ioClass: "AppleUSBACMData",
                providerClass: "IOUSBHostInterface",
                locationID: 0x0111_0000,
                vendorID: 0x00FF,
                productID: 0x0001
            ),
            .cdcDataInterface(),
        ])

        XCTAssertNil(ancestry.usb)
    }

    /// The hub the keyboard is plugged into is a USB device too, with a location id of its
    /// own. The device nearest the tty is the one the port hangs off, and the walk stops
    /// taking identity once it has it.
    func testAHubAboveTheDeviceDoesNotBecomeTheJoin() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(),
            .usbDevice(),
            SerialAncestor(
                registryClass: "IOUSBHostDevice",
                productName: "USB2.0 Hub",
                locationID: 0x0114_0000,
                vendorID: 0x05E3,
                productID: 0x0610
            ),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard())
        XCTAssertEqual(ancestry.productName, "RanTemper", "the keyboard's name, not the hub's")
    }

    /// The older USB stack names the same nodes `IOUSBDevice` and `IOUSBInterface`.
    func testTheOlderStacksDeviceClassIsADevice() {
        let ancestry = SerialAncestry.reading([
            SerialAncestor(registryClass: "AppleUSBCDCACMData", ioClass: "AppleUSBCDCACMData"),
            SerialAncestor(registryClass: "IOUSBInterface", interfaceClasses: [10]),
            SerialAncestor(registryClass: "IOUSBDevice", locationID: 0x0110_0000, vendorID: 0x1915, productID: 0x52F0),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity.keyboard())
    }

    // MARK: - A port that says nothing

    /// A built-in serial port has no USB ancestry at all — the Bluetooth modem port, the debug
    /// console — and nothing is invented for it.
    func testABuiltInPortWithNoUSBAncestryHasNoIdentity() {
        for ancestry in [
            SerialAncestry.reading([]),
            SerialAncestry.reading([
                SerialAncestor(registryClass: "IOSerialStreamSync"),
                SerialAncestor(registryClass: "AppleS5L8940X", ioClass: "AppleS5L8940X"),
            ]),
        ] {
            XCTAssertNil(ancestry.usb, "a port with no USB device has nothing to join on")
            XCTAssertNil(ancestry.productName)
            XCTAssertTrue(ancestry.interfaceClasses.isEmpty)
        }
    }

    /// A device that states ids but no location is still the device, and still yields what it
    /// stated: the join falls back to vendor/product, and the surface says how sure it is.
    func testADeviceThatStatesNoLocationStillYieldsWhatItStated() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(locationID: nil),
            .usbDevice(locationID: nil),
        ])

        XCTAssertEqual(ancestry.usb, USBDeviceIdentity(locationID: nil, vendorID: 0x1915, productID: 0x52F0))
    }

    // MARK: - What else the walk collects

    /// The facts the port list needs are read from the same walk: the product name the row is
    /// listed by, both interface classes a CDC-ACM device states, and the driver classes a
    /// CDC-ACM stack names itself by.
    func testTheWalkStillCollectsTheNameAndTheInterfaceAndDriverClasses() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(),
            SerialAncestor(
                registryClass: "IOUSBHostInterface",
                interfaceClasses: [SerialPortFilter.communicationsInterfaceClass],
                productName: "RanTemper"
            ),
            .compositeDevice(),
        ])

        XCTAssertEqual(ancestry.productName, "RanTemper")
        XCTAssertEqual(ancestry.interfaceClasses, [10, 2], "nearest first, one of each")
        XCTAssertEqual(ancestry.driverClassNames, ["AppleUSBACMData", "AppleUSBCDCCompositeDevice"])
    }

    /// The identity reaches the row the Keyboard Test is offered from — the description the
    /// driver builds, through `SerialPortFilter`, into the session's port.
    func testTheIdentityReachesThePortTheKeyboardTestIsOfferedFrom() {
        let ancestry = SerialAncestry.reading([
            .acmDataDriver,
            .cdcDataInterface(),
            .compositeDevice(),
        ])

        let description = SerialPortDescription(
            calloutDevice: "/dev/cu.usbmodem101",
            dialinDevice: "/dev/tty.usbmodem101",
            deviceType: "IOCalloutDevice",
            productName: ancestry.productName,
            interfaceClasses: ancestry.interfaceClasses,
            driverClassNames: ancestry.driverClassNames,
            usb: ancestry.usb
        )

        let port = SerialPortFilter.port(cdcACM: description)

        XCTAssertEqual(port.name, "RanTemper")
        XCTAssertEqual(port.usb, USBDeviceIdentity.keyboard())
        let offer = KeyboardTestOffer.of(isDemo: false, link: .serial(port))
        XCTAssertEqual(offer.device?.join, HIDJoin.usb(USBDeviceIdentity.keyboard()))
    }
}

// MARK: - Registry fixtures

/// The ancestry of the owner's Temper on its USB cable, as the entries state it. Nearest first,
/// which is the order the walk reads them in.
private extension SerialAncestor {
    /// `AppleUSBACMData`: the driver the tty hangs off, which is bound to the USB interface.
    static var acmDataDriver: SerialAncestor {
        SerialAncestor(
            registryClass: "AppleUSBACMData",
            ioClass: "AppleUSBACMData",
            providerClass: "IOUSBHostInterface"
        )
    }

    /// `IOUSBHostInterface`: the CDC data interface, which repeats its device's location id and
    /// ids. `nil` arguments model an interface that states fewer of them.
    static func cdcDataInterface(
        locationID: UInt32? = 0x0110_0000,
        vendorID: UInt32? = 0x1915,
        productID: UInt32? = 0x52F0,
        providerClass: String? = nil
    ) -> SerialAncestor {
        SerialAncestor(
            registryClass: "IOUSBHostInterface",
            providerClass: providerClass,
            interfaceClasses: [SerialPortFilter.dataInterfaceClass],
            productName: "RanTemper",
            locationID: locationID,
            vendorID: vendorID,
            productID: productID
        )
    }

    /// The device node a composite keyboard publishes: what it *is* is its composite driver's
    /// class, and it says `IOUSBHostDevice` as its provider — the shape that was unrecognised.
    static func compositeDevice(
        locationID: UInt32? = 0x0110_0000,
        vendorID: UInt32? = 0x1915,
        productID: UInt32? = 0x52F0
    ) -> SerialAncestor {
        SerialAncestor(
            registryClass: "AppleUSBCDCCompositeDevice",
            ioClass: "AppleUSBCDCCompositeDevice",
            providerClass: "IOUSBHostDevice",
            productName: "RanTemper",
            locationID: locationID,
            vendorID: vendorID,
            productID: productID
        )
    }

    /// A plain device node: its registry class is the only class fact it states.
    static func usbDevice(
        locationID: UInt32? = 0x0110_0000,
        vendorID: UInt32? = 0x1915,
        productID: UInt32? = 0x52F0
    ) -> SerialAncestor {
        SerialAncestor(
            registryClass: "IOUSBHostDevice",
            productName: "RanTemper",
            locationID: locationID,
            vendorID: vendorID,
            productID: productID
        )
    }
}
