import Darwin
import Foundation
import IOKit

/// The real cable: the IORegistry and the tty, and nothing that decides anything.
///
/// Everything interesting about a USB connect — which nodes are CDC-ACM ports,
/// what a port is called, which `errno` means "the cable came out", what to
/// offer afterwards — lives in the pure types beside this file. What is left here
/// is what the operating system requires: walk the registry for
/// `IOSerialBSDClient` nodes, read the facts each one states, and open the tty in
/// raw mode when a person asks for it.
///
/// Two decisions about this class are deliberate:
///
/// - **The enumeration is a query, not a stream.** IOKit publishes no hot-plug
///   notification for a tty, so `SerialPortDiscovery` asks again on an interval
///   and the cable appearing or going away is noticed by comparing answers.
/// - **The listing is unfiltered.** `listPorts()` reports every serial node the
///   registry holds, including the ones macOS created for itself (the Bluetooth
///   modem port, the debug console). `SerialPortList` decides what is a CDC-ACM
///   port, because that rule is testable without a device and this loop is not.
@MainActor
final class IOKitSerialDriver: SerialPortDriving {
    /// Events for `SerialPortDiscovery`.
    nonisolated let events: AsyncStream<SerialDriverEvent>

    private let inbox: AsyncStream<SerialDriverEvent>.Continuation

    /// Live links, so a port that dies reaches its transport.
    private var links: [String: SerialTransport] = [:]

    init() {
        (events, inbox) = AsyncStream.makeStream(of: SerialDriverEvent.self)
    }

    func listPorts() {
        let descriptions = Self.descriptions()
        inbox.yield(.candidates(descriptions))
    }

    func connect(to port: SerialPort) async throws -> any Transport {
        let descriptor = try Self.open(port)

        if let stale = links.removeValue(forKey: port.id) {
            stale.close()
        }

        let transport = SerialTransport(
            fileDescriptor: descriptor,
            portName: port.name,
            onFailure: { [weak self] failure in
                Task { @MainActor [weak self] in self?.report(failure) }
            }
        )
        links[port.id] = transport
        transport.begin()
        return transport
    }

    func stop() {
        for link in links.values {
            link.close()
        }
        links.removeAll()
    }

    private func report(_ failure: SerialLinkError) {
        inbox.yield(.linkFailed(failure))
    }

    // MARK: - Opening

    /// Opens `port` as a raw 8-bit tty, or throws the typed reason it could not.
    ///
    /// CDC-ACM ignores line coding, so **no baud rate is chosen**: the speed the
    /// port was left at is kept, because choosing one would imply it mattered.
    /// What the termios call is for is the kernel's tty layer — canonical mode,
    /// echo and `\n` translation all eat Framed protobuf (see
    /// `SerialLineDiscipline`), so the port is put in raw mode before a single
    /// Frame is written.
    private static func open(_ port: SerialPort) throws -> Int32 {
        // `O_NONBLOCK` so a port that is up but not yet delivering never blocks
        // the open; `O_NOCTTY` so a tty is never made this process's controlling
        // terminal (which would deliver SIGHUP when the cable is pulled);
        // `O_CLOEXEC` so a child process cannot inherit the link.
        let descriptor = Darwin.open(port.devicePath, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            let code = SerialFailureMapping.code(forErrno: errno)
            throw SerialFailureMapping.openError(name: port.name, code: code)
        }

        var current = termios()
        guard tcgetattr(descriptor, &current) == 0 else {
            let code = SerialFailureMapping.code(forErrno: errno)
            _ = Darwin.close(descriptor)
            throw SerialFailureMapping.openError(name: port.name, code: code)
        }

        var raw = SerialLineDiscipline.raw(current)
        guard tcsetattr(descriptor, TCSANOW, &raw) == 0 else {
            let code = SerialFailureMapping.code(forErrno: errno)
            _ = Darwin.close(descriptor)
            throw SerialFailureMapping.openError(name: port.name, code: code)
        }

        return descriptor
    }

    // MARK: - The registry

    /// Every `IOSerialBSDClient` node in the registry, as the facts it states.
    static func descriptions() -> [SerialPortDescription] {
        guard let matching = IOServiceMatching(Self.serialClientClass) else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var descriptions: [SerialPortDescription] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            if let description = description(of: service) {
                descriptions.append(description)
            }
            IOObjectRelease(service)
        }
        return descriptions
    }

    /// One node's facts, or `nil` when it has no callout device to open.
    ///
    /// The product name and the USB evidence are read from the node's **ancestors**
    /// up to the USB device, because a tty node itself states neither: it knows
    /// its device path and the driver it matched. Reading them is all this does —
    /// which ancestor is the device, and whose ids the join is made on, is
    /// `SerialAncestry`'s decision, so it is exercised by tests that never touch a
    /// cable.
    private static func description(of service: io_registry_entry_t) -> SerialPortDescription? {
        guard let callout = string(of: service, Self.calloutDeviceKey), !callout.isEmpty else {
            return nil
        }

        let ancestry = SerialAncestry.reading(ancestors(of: service))

        return SerialPortDescription(
            calloutDevice: callout,
            dialinDevice: string(of: service, Self.dialinDeviceKey),
            deviceType: string(of: service, Self.deviceTypeKey),
            productName: ancestry.productName,
            interfaceClasses: ancestry.interfaceClasses,
            driverClassNames: ancestry.driverClassNames,
            usb: ancestry.usb
        )
    }

    /// The entries above `service`, nearest first, up to the depth bound.
    ///
    /// The walk stops at the bound rather than as soon as it has enough, because "enough" is a
    /// decision (`SerialAncestry.reading`), and a decision belongs with the tested type. What
    /// is left here is the registry call that follows a parent link.
    private static func ancestors(of service: io_registry_entry_t) -> [SerialAncestor] {
        var ancestors: [SerialAncestor] = []
        var entry = service
        IOObjectRetain(entry)
        defer { IOObjectRelease(entry) }

        for _ in 0 ..< Self.maximumAncestorDepth {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS,
                  parent != 0
            else { break }
            IOObjectRelease(entry)
            entry = parent
            ancestors.append(ancestor(of: entry))
        }
        return ancestors
    }

    /// One ancestor's facts, as the registry states them.
    private static func ancestor(of entry: io_registry_entry_t) -> SerialAncestor {
        var interfaceClasses: [UInt8] = []
        for key in Self.interfaceClassKeys {
            guard let number = number(of: entry, key) else { continue }
            let value = number.intValue
            guard value >= 0, value <= Int(UInt8.max) else { continue }
            let interfaceClass = UInt8(value)
            if !interfaceClasses.contains(interfaceClass) {
                interfaceClasses.append(interfaceClass)
            }
        }

        return SerialAncestor(
            registryClass: className(of: entry),
            ioClass: string(of: entry, Self.driverClassKey),
            providerClass: string(of: entry, Self.providerClassKey),
            interfaceClasses: interfaceClasses,
            productName: string(of: entry, Self.productNameKey),
            locationID: uint32(of: entry, Self.locationIDKey),
            vendorID: uint32(of: entry, Self.vendorIDKey),
            productID: uint32(of: entry, Self.productIDKey)
        )
    }

    /// What the entry is, which is the fact a USB device node always states: a
    /// `IOUSBHostDevice` carries no `IOClass` and no `IOProviderClass` property.
    private static func className(of entry: io_registry_entry_t) -> String? {
        guard let name = IOObjectCopyClass(entry) else { return nil }
        return name.takeRetainedValue() as String
    }

    private static func string(of entry: io_registry_entry_t, _ key: String) -> String? {
        property(of: entry, key) as? String
    }

    private static func number(of entry: io_registry_entry_t, _ key: String) -> NSNumber? {
        property(of: entry, key) as? NSNumber
    }

    private static func uint32(of entry: io_registry_entry_t, _ key: String) -> UInt32? {
        guard let number = number(of: entry, key) else { return nil }
        return UInt32(truncatingIfNeeded: number.uint64Value)
    }

    private static func property(of entry: io_registry_entry_t, _ key: String) -> Any? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        ) else { return nil }
        return value.takeRetainedValue()
    }

    /// The class a tty node is published as. Every serial node on macOS — USB
    /// CDC-ACM, the built-in debug console, the Bluetooth modem port — is one of
    /// these, which is why this loop finds all of them and `SerialPortList` is
    /// what narrows the list.
    private static let serialClientClass = "IOSerialBSDClient"

    /// `IOCalloutDevice`: the outbound node, `/dev/cu.…`.
    private static let calloutDeviceKey = "IOCalloutDevice"

    /// `IODialinDevice`: the dial-in node, `/dev/tty.…`. Recorded, never opened.
    private static let dialinDeviceKey = "IODialinDevice"

    /// `IOSerialBSDClientType`: `IOCalloutDevice`, `IODialinDevice` or
    /// `IOSerialStream`.
    private static let deviceTypeKey = "IOSerialBSDClientType"

    /// `kUSBProductString`: the name the USB device reports, which is what the
    /// connect screen lists.
    private static let productNameKey = "USB Product Name"

    /// `locationID`: which USB port the device is on. Carried for the Keyboard
    /// Test's HID join and for nothing else.
    private static let locationIDKey = "locationID"

    /// `idVendor` — the vendored ids the HID join falls back on when no location was
    /// reported.
    private static let vendorIDKey = "idVendor"

    /// `idProduct`, likewise.
    private static let productIDKey = "idProduct"

    /// The USB interface class, as two separate macOS vintages spell it. Either
    /// spelling is evidence; `SerialPortFilter` decides what the numbers mean.
    private static let interfaceClassKeys = ["bInterfaceClass", "USB Interface Class"]

    /// `IOClass` of each ancestor driver, so a CDC-ACM stack names itself.
    private static let driverClassKey = "IOClass"

    /// `IOProviderClass`: the class a matched driver attached to. A composite device's node —
    /// a keyboard whose USB configuration is CDC-ACM plus HID — wears its driver's class name
    /// and says `IOUSBHostDevice` here, which is how it is recognised as the device.
    private static let providerClassKey = "IOProviderClass"

    /// How far up the registry to look for the USB device above a tty node. A tty
    /// sits under four or five entries (driver, interface, device, hub, root hub);
    /// the bound is only there so the walk cannot loop.
    private static let maximumAncestorDepth = 12
}
