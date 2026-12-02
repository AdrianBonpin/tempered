import Foundation
import XCTest
@testable import Tempered

/// A `SerialPortDriving` a test scripts by hand: it reports the registry facts
/// CoreBluetooth's equivalent reports, and hands back whatever link the test built.
///
/// This is how the USB connect flow is proven without a cable. A unit test cannot
/// attach a USB device, so everything above the driver is written against
/// `SerialPortDriving` — which means the port list, the product-name rule, the
/// session's handshake and its unplug handling are all exercised by tests that
/// never open a `/dev` node.
@MainActor
final class FakeSerialDriver: SerialPortDriving {
    nonisolated let events: AsyncStream<SerialDriverEvent>
    private let inbox: AsyncStream<SerialDriverEvent>.Continuation

    /// What the fake IOKit surface reports on each listing. The descriptions are
    /// raw registry facts, so a test states what the OS would have said and the
    /// production filter runs against it.
    var descriptions: [SerialPortDescription] = []

    /// What `listPorts()` does instead of answering, when the registry cannot be
    /// read.
    var enumerationError: SerialLinkError?

    /// What `connect(to:)` does. A test that never connects can leave the default.
    var connectResult: Result<any Transport, SerialLinkError> =
        .failure(.portUnavailable(name: "no link configured"))

    private(set) var listCount = 0
    private(set) var connectRequests: [SerialPort] = []
    private(set) var isStopped = false

    init() {
        (events, inbox) = AsyncStream.makeStream(of: SerialDriverEvent.self)
    }

    func listPorts() {
        listCount += 1
        if let enumerationError {
            inbox.yield(.enumerationFailed(enumerationError))
            return
        }
        inbox.yield(.candidates(descriptions))
    }

    func connect(to port: SerialPort) async throws -> any Transport {
        connectRequests.append(port)
        switch connectResult {
        case .success(let transport): return transport
        case .failure(let error): throw error
        }
    }

    func stop() {
        isStopped = true
    }

    /// Reports a live link's death, exactly as `IOKitSerialDriver` does when a
    /// transport's read side ends.
    func failLink(_ error: SerialLinkError) {
        inbox.yield(.linkFailed(error))
    }
}

// MARK: - Registry fixtures

extension SerialPortDescription {
    /// A USB CDC-ACM port as the registry states it for a ZMK keyboard: a callout
    /// node named after the USB product, the CDC data interface it hangs off, and
    /// the two nubs' worth of driver classes above it.
    static func cdcACMKeyboard(
        node: String = "usbmodem1101",
        productName: String? = "RanTemper",
        interfaceClasses: [UInt8] = [10, 2],
        driverClassNames: [String] = ["AppleUSBCDCACMData", "AppleUSBCDCACMControl"],
        usb: USBDeviceIdentity? = .keyboard()
    ) -> SerialPortDescription {
        SerialPortDescription(
            calloutDevice: "/dev/cu.\(node)",
            dialinDevice: "/dev/tty.\(node)",
            deviceType: "IOCalloutDevice",
            productName: productName,
            interfaceClasses: interfaceClasses,
            driverClassNames: driverClassNames,
            usb: usb
        )
    }

    /// A CDC-ACM port whose device states no product name — a keyboard built
    /// without `CONFIG_USB_DEVICE_PRODUCT`.
    static func cdcACMWithoutProductName(node: String = "usbmodem14101") -> SerialPortDescription {
        cdcACMKeyboard(node: node, productName: nil)
    }

    /// A serial node macOS creates for itself: the Bluetooth modem port, the debug
    /// console, the wireless debug port. Every one of them states
    /// `IOSerialStream` and no USB ancestry at all.
    static func builtIn(node: String = "Bluetooth-Incoming-Port") -> SerialPortDescription {
        SerialPortDescription(
            calloutDevice: "/dev/cu.\(node)",
            dialinDevice: "/dev/tty.\(node)",
            deviceType: "IOSerialStream",
            productName: nil,
            interfaceClasses: [],
            driverClassNames: ["IOSerialBSDClient", "IOSerialStreamSync"]
        )
    }

    /// A USB serial port that is *not* CDC-ACM: an FTDI cable, whose interface is
    /// vendor-specific (class 255) and whose node macOS names `usbserial-…`.
    static func vendorSpecificSerial(node: String = "usbserial-1410") -> SerialPortDescription {
        SerialPortDescription(
            calloutDevice: "/dev/cu.\(node)",
            dialinDevice: "/dev/tty.\(node)",
            deviceType: "IOCalloutDevice",
            productName: "FT232R USB UART",
            interfaceClasses: [255],
            driverClassNames: ["AppleUSBFTDI", "IOUSBHostInterface"]
        )
    }
}

// MARK: - Port fixtures

extension SerialPort {
    /// The port `SerialPortDescription.cdcACMKeyboard` describes.
    ///
    /// `usb` is what the Keyboard Test's HID join is made on, so a fixture that means "a
    /// keyboard on a USB port" states it; a fixture that means "a port whose USB device the
    /// registry never reached" leaves it `nil` and says so.
    static func cdcACMKeyboard(
        node: String = "usbmodem1101",
        name: String = "RanTemper",
        usb: USBDeviceIdentity? = .keyboard()
    ) -> SerialPort {
        SerialPort(
            id: "/dev/cu.\(node)",
            name: name,
            devicePath: "/dev/cu.\(node)",
            hasProductName: true,
            usb: usb
        )
    }
}
