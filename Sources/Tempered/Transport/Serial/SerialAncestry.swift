import Foundation

/// One registry entry on the way up from a tty to its USB device, as macOS states it.
///
/// This is the "fake IOKit surface" the USB join is tested against, in the house pattern
/// `SerialPortDescription` and `HIDDeviceDescription` established: `IOKitSerialDriver` reads
/// these facts and decides nothing, and which ancestor is the device is answered from them by
/// `SerialAncestry`, so a test can hand the walk a keyboard's ancestry without a cable.
///
/// The three class facts are carried separately because macOS states them in different places,
/// and a node states only some of them:
///
/// - `registryClass` is what the entry **is** (`IOObjectCopyClass`): `IOUSBHostDevice`,
///   `IOUSBHostInterface`, `AppleUSBCDCCompositeDevice`, `IOSerialBSDClient`.
/// - `ioClass` is the `IOClass` **property**. It belongs to a matched driver instance, and a
///   device node and a USB interface node state neither it nor `providerClass` at all.
/// - `providerClass` is the `IOProviderClass` **property**: the class the entry's driver
///   matched its provider against, which is how a composite driver says "I am attached to a
///   USB device".
struct SerialAncestor: Equatable, Sendable {
    /// The class the entry is, read from the registry rather than from a property.
    var registryClass: String? = nil

    /// `IOClass`, when the entry states one — `AppleUSBACMData`, `AppleUSBCDCCompositeDevice`.
    var ioClass: String? = nil

    /// `IOProviderClass`, when the entry states one — `IOUSBHostDevice` for a composite
    /// device's driver, `IOUSBHostInterface` for a CDC-ACM interface's.
    var providerClass: String? = nil

    /// `bInterfaceClass` / `USB Interface Class`, whichever spelling the entry uses.
    var interfaceClasses: [UInt8] = []

    /// `USB Product Name`: what the device calls itself.
    var productName: String? = nil

    /// `locationID`: which USB port the entry is on.
    var locationID: UInt32? = nil

    /// `idVendor`.
    var vendorID: UInt32? = nil

    /// `idProduct`.
    var productID: UInt32? = nil
}

/// What walking up from a tty to its USB device found: the facts the port list and the
/// Keyboard Test's HID join are built from.
///
/// The walk is the one part of a USB connect that cannot run inside a test, so the decision it
/// makes lives here and the IOKit loop only collects `SerialAncestor`s for it. Two of those
/// decisions are the ones this type exists for:
///
/// - **Which ancestor is the USB device.** See `isUSBDevice(_:)`.
/// - **Whose ids the join is made on.** The device's, and no one else's: a CDC-ACM data
///   interface repeats its device's `locationID`, `idVendor` and `idProduct` verbatim, and a
///   hub further up the tree is a USB device with a location id of its own, so neither may be
///   read as "the device this port hangs off".
struct SerialAncestry: Equatable, Sendable {
    /// The nearest `USB Product Name` the walk saw — what the connect screen lists the port by.
    let productName: String?

    /// Every USB interface class between the tty and the device, nearest first, without
    /// repeats. CDC-ACM is class 2 (communications control) and class 10 (data);
    /// `SerialPortFilter` decides what the numbers mean.
    let interfaceClasses: [UInt8]

    /// Every `IOClass` property the walk saw, nearest first — so a CDC-ACM stack names itself.
    let driverClassNames: [String]

    /// The USB device the tty hangs off, or `nil` when the walk found no device or a device
    /// that stated nothing joinable (a built-in port, a device whose ids macOS withheld).
    let usb: USBDeviceIdentity?

    /// Reads a tty's ancestors, nearest first, into the facts the rest of the transport uses.
    ///
    /// The order is macOS's own: from the tty node up through its data driver and its USB
    /// interface to the device. Every ancestor is read, because which one is the device is
    /// `usbDevice(in:)`'s answer about the whole chain — see the rule there.
    static func reading(_ ancestors: [SerialAncestor]) -> SerialAncestry {
        var productName: String?
        var interfaceClasses: [UInt8] = []
        var driverClassNames: [String] = []

        for ancestor in ancestors {
            if let ioClass = ancestor.ioClass {
                driverClassNames.append(ioClass)
            }
            for interfaceClass in ancestor.interfaceClasses
            where !interfaceClasses.contains(interfaceClass) {
                interfaceClasses.append(interfaceClass)
            }
            if productName == nil, let name = ancestor.productName, !name.isEmpty {
                productName = name
            }
        }

        // The USB device's own identity, for the Keyboard Test's HID join (ticket 16): read
        // from the device entry and nothing else.
        let device = usbDevice(in: ancestors)
        let identity = USBDeviceIdentity(
            locationID: device?.locationID,
            vendorID: device?.vendorID,
            productID: device?.productID
        )

        return SerialAncestry(
            productName: productName,
            interfaceClasses: interfaceClasses,
            driverClassNames: driverClassNames,
            usb: identity.isUsable ? identity : nil
        )
    }

    /// The entry the HID join's identity is read from, or `nil` when the chain holds no USB
    /// device at all.
    ///
    /// The rule, in the order the evidence is trusted:
    ///
    /// 1. **What an entry is.** Its registry class is `IOUSBHostDevice` (the current stack) or
    ///    `IOUSBDevice` (the older one), or its `IOClass` property says so on the stack where
    ///    that property was there to be read. This is the only fact a device node always
    ///    states: a `IOUSBHostDevice` node carries no `IOClass` and no `IOProviderClass`
    ///    property at all on the macOS this was diagnosed on, so a walk that reads only those
    ///    properties never recognises a device and the Keyboard Test cannot scope a cable.
    /// 2. **Failing that, what an entry says it hangs off.** A node whose `IOProviderClass` is
    ///    a USB device class is a driver attached to the device — `AppleUSBCDCCompositeDevice`,
    ///    which is what a keyboard that is both a CDC-ACM serial port and a HID device binds,
    ///    and whose node states the device's ids. It is the fallback rather than the first
    ///    rule because it is a driver's node, so what it states can be a subset of the device's
    ///    (a child driver of a USB device states `idVendor` without `idProduct`); a device-class
    ///    entry anywhere in the chain is the device itself and wins over it.
    ///
    /// Never an interface, under either rule: `IOUSBHostInterface`/`IOUSBInterface` states the
    /// device's `locationID`, `idVendor` and `idProduct` all over again, and reading those would
    /// make an interface the join's source, which is the one thing this rule must not allow.
    ///
    /// Deliberately *not* the rule: "the nearest ancestor that states a `locationID`". A USB
    /// interface repeats its device's location id and ids, so that rule reads the interface; and
    /// the hub above the device states a location id of its own, so it would also scope the test
    /// to the hub once a device's ids are missing.
    static func usbDevice(in ancestors: [SerialAncestor]) -> SerialAncestor? {
        if let device = ancestors.first(where: isUSBDevice) { return device }
        return ancestors.first(where: isDriverBoundToUSBDevice)
    }

    /// Whether the entry **is** a USB device: its registry class, or the `IOClass` property on
    /// the stack that stated one, names a device class.
    static func isUSBDevice(_ ancestor: SerialAncestor) -> Bool {
        if let registryClass = ancestor.registryClass, namesUSBDevice(registryClass) { return true }
        if let ioClass = ancestor.ioClass, namesUSBDevice(ioClass) { return true }
        return false
    }

    /// Whether the entry is a **driver attached to** a USB device: not itself a USB interface,
    /// and its `IOProviderClass` names a device class.
    static func isDriverBoundToUSBDevice(_ ancestor: SerialAncestor) -> Bool {
        if let registryClass = ancestor.registryClass, namesUSBInterface(registryClass) { return false }
        if let ioClass = ancestor.ioClass, namesUSBInterface(ioClass) { return false }
        guard let providerClass = ancestor.providerClass else { return false }
        return namesUSBDevice(providerClass)
    }

    /// Whether a class name is a USB **device**: `IOUSBHostDevice` on the current stack,
    /// `IOUSBDevice` on the older one.
    static func namesUSBDevice(_ className: String) -> Bool {
        className == "IOUSBHostDevice" || className == "IOUSBDevice"
    }

    /// Whether a class name is a USB **interface**: `IOUSBHostInterface` on the current stack,
    /// `IOUSBInterface` on the older one.
    static func namesUSBInterface(_ className: String) -> Bool {
        className == "IOUSBHostInterface" || className == "IOUSBInterface"
    }
}
