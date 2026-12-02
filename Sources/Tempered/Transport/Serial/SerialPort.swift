import Foundation

/// The USB device behind one node of the IORegistry, in the three facts a HID join
/// needs.
///
/// A USB device states `locationID` (which port it is on, unique per attachment) and
/// `idVendor`/`idProduct` (what it is). The HID interface of the *same* device states the
/// same three, which is what lets the Keyboard Test say "the keyboard I am editing is the
/// keyboard whose keystrokes macOS reports" without a device-blind capture (ADR 0004).
///
/// Every field is optional because the registry is not obliged to state any of them: a
/// node with no USB ancestry states nothing, and a hub's child may report a location
/// without ids. The join decides what each absence means; this type only carries what the
/// registry said.
struct USBDeviceIdentity: Equatable, Sendable {
    /// `locationID`: the physical port, written as a 32-bit number.
    var locationID: UInt32?

    /// `idVendor`.
    var vendorID: UInt32?

    /// `idProduct`.
    var productID: UInt32?

    /// Whether the registry stated anything at all to join on.
    var isUsable: Bool { locationID != nil || vendorID != nil || productID != nil }

}

/// One serial port the connect screen can offer, by the product name of the
/// device behind it.
///
/// The protocol has no way to recognise a keyboard from a cable — ZMK Studio
/// speaks the same Framed protobuf over any CDC-ACM port — so unlike BLE there is
/// **no discovery filter that could pick "the keyboard"** and no VID/PID list to
/// trust. Port choice is therefore the user's: this type carries what the
/// IORegistry says about one port, and the screen lists them by name.
///
/// The identity is the **callout device path** (`/dev/cu.usbmodem1101`), not a
/// registry id: it is what is opened, what a reconnect addresses, and what stays
/// stable for as long as the device is attached.
struct SerialPort: Identifiable, Equatable, Sendable {
    /// The callout device path, which is also this row's identity.
    let id: String

    /// What the port is called on screen: the USB product name the device
    /// reported, or `fallbackName(forDevicePath:)`'s description of the node.
    let name: String

    /// The path `open(2)` is given. Always `id`, kept as its own member because
    /// the reason it is the callout device (`cu.`, not `tty.`) belongs in a name.
    let devicePath: String

    /// Whether `name` is a name the device actually reported, rather than the
    /// fallback. The row says which, so a person is never told a device called
    /// "Serial port (usbmodem1101)" exists.
    let hasProductName: Bool

    /// The USB device this port hangs off, as the registry states it.
    ///
    /// Carried for one reader: the Keyboard Test (ticket 16) scopes itself by joining
    /// the port's parent USB device to that device's **HID interface**, and the join is
    /// a location id (with vendor/product ids when no location was reported). The
    /// connect screen itself never uses it — the protocol cannot tell one CDC-ACM port
    /// from another, so picking a port stays the person's choice.
    var usb: USBDeviceIdentity? = nil

    /// What to call a port whose device stated no product name.
    ///
    /// The rule: describe the node the kernel created, stripped of the `/dev/cu.`
    /// prefix the user never types — `Serial port (usbmodem1101)`. Not a made-up
    /// vendor ("USB Serial Device"): the row must not claim a name nobody
    /// reported, and the tty node is the one fact that is certainly true and
    /// still distinguishes two unnamed ports from each other.
    static func fallbackName(forDevicePath path: String) -> String {
        let base = (path as NSString).lastPathComponent
        let stem = base.hasPrefix(calloutPrefix) ? String(base.dropFirst(calloutPrefix.count)) : base
        return stem.isEmpty ? "Unnamed serial port" : "Serial port (\(stem))"
    }

    /// The BSD prefix of a callout device: outbound traffic (what Tempered is
    /// doing) belongs on `cu.`, while `tty.` is the dial-in side, which blocks
    /// waiting for DCD. Both nodes exist for one device.
    static let calloutPrefix = "cu."
}

/// What the IORegistry says about one serial node, before any decision is made.
///
/// This is the "fake IOKit surface" the port list is tested against: every
/// interesting question — is this a CDC-ACM port, what is it called, is it one
/// row or two — is answered from these facts by pure functions, so a test can
/// invent a port without a USB device and `IOKitSerialDriver` decides nothing.
///
/// The two device properties and the ancestor facts are exactly what the
/// registry states; nothing is inferred here.
struct SerialPortDescription: Equatable, Sendable {
    /// `IOCalloutDevice`: `/dev/cu.usbmodem1101`. The path a session opens.
    let calloutDevice: String

    /// `IODialinDevice`: `/dev/tty.usbmodem1101`. Recorded because its presence
    /// is evidence of a two-node tty, not because anything opens it.
    let dialinDevice: String?

    /// `IOSerialBSDClientType`. macOS states `IODialinDevice` or
    /// `IOCalloutDevice` for the two nubs of one USB tty, and `IOSerialStream`
    /// for the built-in ports (a Bluetooth modem port, the debug console). It is
    /// carried as the raw string so the rule stays readable, and the filter does
    /// not depend on it: the built-in ports are excluded because they are not
    /// CDC-ACM, not because their type string differs.
    let deviceType: String?

    /// `USB Product Name` from the USB device the tty hangs off — what the
    /// keyboard calls itself. `nil` when the node has no USB parent stating one.
    let productName: String?

    /// `bInterfaceClass` of every USB interface between the tty and its device,
    /// nearest first. CDC-ACM is class 2 (communications control) over class 10
    /// (data); a single device's tree can state either or both.
    let interfaceClasses: [UInt8]

    /// `IOClass` of every entry between the tty and its device, nearest first —
    /// `AppleUSBCDCACMData`, `AppleUSBCDCACMControl`, `IOUSBHostInterface`, …
    let driverClassNames: [String]

    /// The USB device the tty hangs off, as the registry states it: the location id and
    /// the vendor/product ids the Keyboard Test's HID join is made on. `nil` on a node
    /// with no USB ancestry (the built-in ports), which is also the honest answer for a
    /// device that states none of the three.
    var usb: USBDeviceIdentity? = nil
}

/// The rule that decides which serial nodes are offered: CDC-ACM ports, and
/// nothing else.
///
/// CoreBluetooth could filter a scan on the Studio service; there is no
/// equivalent here, so the equivalent question is "did the OS hand this tty to
/// the USB CDC-ACM driver?" — because that is the only class of tty a ZMK
/// keyboard's USB port can be. Three independent facts in the registry answer it,
/// and any one is enough:
///
/// 1. a USB interface in the node's ancestry is class **2** (CDC communications
///    control) or **10** (CDC data) — the interface classes the CDC-ACM spec
///    defines, which is what `AppleUSBCDCACMData` attaches to;
/// 2. a driver class in the ancestry names the CDC-ACM stack (`AppleUSBCDC…`);
/// 3. the callout node is named `cu.usbmodem…`, which is what macOS names a USB
///    CDC-ACM port — the fallback for a future macOS that renames either property.
///
/// What it deliberately excludes is everything macOS creates by itself: the
/// Bluetooth modem port (`cu.Bluetooth-Incoming-Port`), the debug console, the
/// wireless debug port. They are serial ports, they are not keyboards, and a
/// Connect button on one can only fail. What it deliberately does **not**
/// exclude is another USB CDC-ACM device: the protocol cannot tell them apart,
/// which is why the screen says the choice is the user's.
enum SerialPortFilter {
    /// `bInterfaceClass` of a CDC communications-control interface.
    static let communicationsInterfaceClass: UInt8 = 2

    /// `bInterfaceClass` of a CDC data interface — the one the tty hangs off.
    static let dataInterfaceClass: UInt8 = 10

    /// What macOS names a USB CDC-ACM tty: `cu.usbmodem1101`.
    static let usbModemNodePrefix = "usbmodem"

    /// Whether this node is a USB CDC-ACM port Tempered can open.
    static func isCDCACM(_ description: SerialPortDescription) -> Bool {
        let hasCalloutNode = !description.calloutDevice.isEmpty
        guard hasCalloutNode else { return false }

        if description.interfaceClasses.contains(communicationsInterfaceClass)
            || description.interfaceClasses.contains(dataInterfaceClass) {
            return true
        }
        if description.driverClassNames.contains(where: { $0.contains("CDC") }) {
            return true
        }
        return nodeName(of: description.calloutDevice).hasPrefix(usbModemNodePrefix)
    }

    /// The row for this node, or `nil` when it is not a CDC-ACM port.
    static func port(from description: SerialPortDescription) -> SerialPort? {
        guard isCDCACM(description) else { return nil }
        return port(cdcACM: description)
    }

    /// The row for a node already known to be CDC-ACM.
    static func port(cdcACM description: SerialPortDescription) -> SerialPort {
        let reported = description.productName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let productName = (reported?.isEmpty == false ? reported : nil)
        return SerialPort(
            id: description.calloutDevice,
            name: productName ?? SerialPort.fallbackName(forDevicePath: description.calloutDevice),
            devicePath: description.calloutDevice,
            hasProductName: productName != nil,
            usb: description.usb
        )
    }

    /// The node's own name without the `/dev/cu.` prefix: `usbmodem1101`.
    static func nodeName(of devicePath: String) -> String {
        let base = (devicePath as NSString).lastPathComponent
        return base.hasPrefix(SerialPort.calloutPrefix)
            ? String(base.dropFirst(SerialPort.calloutPrefix.count))
            : base
    }
}

/// The ports the OS reports, folded into one row per device, in a stable order.
///
/// A USB CDC-ACM device publishes **two** `IOSerialBSDClient` nubs for one tty —
/// the dial-in node and the callout node — so a naive walk lists every port
/// twice. Folding them is a decision, so it lives here, keyed on the callout
/// path both nubs name, rather than inside a view or an IOKit loop.
///
/// The list is a **snapshot**: the OS's answer for the moment the section last
/// looked. Pulling the cable removes the row on the next look, which is the
/// honest behaviour — unlike BLE, a serial port does not "go out of range", it
/// stops existing.
struct SerialPortList: Equatable, Sendable {
    /// The ports, sorted: by name first (that is what a person picks by), then by
    /// device path so two equally-named ports never swap places between refreshes.
    private(set) var ports: [SerialPort] = []

    init(_ descriptions: [SerialPortDescription] = []) {
        var byPath: [String: SerialPort] = [:]
        for description in descriptions {
            guard let port = SerialPortFilter.port(from: description) else { continue }
            if let existing = byPath[port.id] {
                byPath[port.id] = existing.merged(with: port)
            } else {
                byPath[port.id] = port
            }
        }
        ports = byPath.values.sorted(by: Self.isOrderedBefore)
    }

    /// Whether the OS reported no CDC-ACM port at all.
    var isEmpty: Bool { ports.isEmpty }

    /// The port with this device path, if this look saw it.
    func port(id: String) -> SerialPort? {
        ports.first { $0.id == id }
    }

    private static func isOrderedBefore(_ left: SerialPort, _ right: SerialPort) -> Bool {
        let leftName = left.name.localizedCaseInsensitiveCompare(right.name)
        if leftName != .orderedSame { return leftName == .orderedAscending }
        return left.id < right.id
    }
}

extension SerialPort {
    /// The USB identity two descriptions of one node agree on: the first that states
    /// anything joinable, else whichever exists.
    static func joinedUSB(_ left: USBDeviceIdentity?, _ right: USBDeviceIdentity?) -> USBDeviceIdentity? {
        if left?.isUsable == true { return left }
        if right?.isUsable == true { return right }
        return left ?? right
    }

    /// Folds a second description of the same node into one row.
    ///
    /// The two nubs of one USB tty state the same callout path but can disagree
    /// about the product name — a nub whose walk up the registry stopped early
    /// reports none. A reported name is never replaced by the fallback, so the
    /// row keeps the name the device actually gave.
    func merged(with other: SerialPort) -> SerialPort {
        SerialPort(
            id: id,
            name: other.hasProductName ? other.name : name,
            devicePath: devicePath,
            hasProductName: hasProductName || other.hasProductName,
            // A nub whose registry walk stopped early reports no USB device; the one
            // that walked to the device keeps the join the Keyboard Test needs.
            usb: Self.joinedUSB(usb, other.usb)
        )
    }
}
