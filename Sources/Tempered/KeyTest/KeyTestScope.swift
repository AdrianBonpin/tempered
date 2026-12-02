import Foundation

/// One HID interface macOS publishes, as the registry states it — the facts the
/// Keyboard Test joins to the session's USB device.
///
/// This is the "fake IOKit surface" the scoping rules are tested against, in the house
/// pattern `SerialPortDescription` established: the driver reads these properties and
/// decides nothing, and every interesting question — is this the keyboard being
/// edited? — is answered from them by pure code, so a test can invent a keyboard
/// without a USB device.
///
/// The join is a **location id**, which USB assigns per port and which the HID device
/// and the USB device both state. A serial port's parent USB device and that same
/// device's HID interface carry the same location id, which is what makes "the keyboard
/// I am editing" and "the keyboard whose keystrokes I see" the same keyboard without
/// capturing anything device-blind (ADR 0004: no global capture).
struct HIDDeviceDescription: Equatable, Sendable, Identifiable {
    /// The IORegistry entry id: stable for as long as the device is attached, and the
    /// handle the driver opens. Not shown to anyone.
    let registryID: UInt64

    /// `USB Product Name` / `Product`: what the interface's device calls itself.
    let productName: String?

    /// `idVendor`, for the fallback join when no location id was reported.
    let vendorID: UInt32?

    /// `idProduct`, likewise.
    let productID: UInt32?

    /// `LocationID`: which USB port this device is on. `nil` on a HID device with no
    /// USB parent (a virtual node, a Bluetooth keyboard).
    let locationID: UInt32?

    /// `PrimaryUsagePage` of the interface: `0x01` generic desktop for a keyboard,
    /// `0x0C` consumer for its media keys.
    let primaryUsagePage: UInt32?

    /// `PrimaryUsage` of the interface: `0x06` keyboard, `0x07` keypad.
    let primaryUsage: UInt32?

    var id: UInt64 { registryID }

    init(
        registryID: UInt64,
        productName: String? = nil,
        vendorID: UInt32? = nil,
        productID: UInt32? = nil,
        locationID: UInt32? = nil,
        primaryUsagePage: UInt32? = nil,
        primaryUsage: UInt32? = nil
    ) {
        self.registryID = registryID
        self.productName = productName
        self.vendorID = vendorID
        self.productID = productID
        self.locationID = locationID
        self.primaryUsagePage = primaryUsagePage
        self.primaryUsage = primaryUsage
    }

    /// What a sentence calls it: the device's product name, or its location.
    var displayName: String {
        let trimmed = productName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        guard let locationID else { return "HID interface \(registryID)" }
        return "HID interface at \(String(format: "0x%08X", locationID))"
    }

    /// Whether this interface is the kind that carries keystrokes at all — a keyboard
    /// or keypad on the generic-desktop page, or any consumer-page collection. Used only
    /// to decide *whether to say* what the test found; the join itself is the location
    /// id alone.
    var carriesKeyEvents: Bool {
        guard primaryUsagePage == HIDUsage.genericDesktopPage else {
            return primaryUsagePage == HIDUsage.consumerPage
        }
        return primaryUsage == 0x06 || primaryUsage == 0x07
    }
}

/// Which HID interface belongs to the keyboard being edited — the scoping decision.
///
/// Scoping is the whole honesty of the Keyboard Test: a test that watched every keyboard
/// attached to the Mac would be showing the wrong keyboard's presses, and one that
/// watched a guessed interface would be lying quietly. So the answer is derived from the
/// session's own port (its USB device's location id + vendor/product ids) and from what
/// the registry says, and every one of the four outcomes is a state the surface states:
///
/// | outcome | when |
/// | --- | --- |
/// | `.scoped` | exactly the interfaces on the port's USB device — usually two: the keyboard collection and the consumer collection, which is what makes media keys glow |
/// | `.needsConfirmation` | the port's USB identity has no location id, and its vendor/product ids match several devices — the designed fallback: press a key to confirm which |
/// | `.noInterface` | that device publishes no HID interface at all (a keyboard whose USB configuration has no HID function) |
/// | `.cannotIdentifyPort` | the port reported no usable USB identity, so there is nothing to join on |
enum HIDScoping: Equatable, Sendable {
    /// The interfaces that belong to the session's keyboard. One or more; never empty.
    case scoped([HIDDeviceDescription])

    /// Candidate interfaces, narrowed as far as the registry allows. The person
    /// confirms by pressing a key.
    case needsConfirmation([HIDDeviceDescription])

    /// The device publishes no HID interface.
    case noInterface

    /// The port's USB identity is unknown, so no join is possible.
    case cannotIdentifyPort

    /// Resolves the join.
    ///
    /// A location id is authoritative: it names one physical USB port, so every interface
    /// stating it is the same device. Vendor and product ids are the fallback for a
    /// device that states no location (and are then *not* enough to pick one of several),
    /// which is exactly where the confirm-by-press fallback exists.
    static func resolve(port: USBDeviceIdentity?, interfaces: [HIDDeviceDescription]) -> HIDScoping {
        guard let port else { return .cannotIdentifyPort }

        if let location = port.locationID {
            let joined = interfaces.filter { interface in
                guard interface.locationID == location else { return false }
                // When both sides state vendor/product, they must agree: a location id is
                // unique per port, and a mismatch means the registry is describing
                // something else (a hub, a stale entry).
                if let vendor = port.vendorID, let reportedVendor = interface.vendorID, vendor != reportedVendor {
                    return false
                }
                if let product = port.productID, let reportedProduct = interface.productID, product != reportedProduct {
                    return false
                }
                return true
            }
            return joined.isEmpty ? .noInterface : .scoped(joined)
        }

        guard port.vendorID != nil || port.productID != nil else { return .cannotIdentifyPort }
        let candidates = interfaces.filter { interface in
            if let vendor = port.vendorID, interface.vendorID != vendor { return false }
            if let product = port.productID, interface.productID != product { return false }
            return true
        }
        switch candidates.count {
        case 0: return .noInterface
        case 1: return .scoped(candidates)
        default: return .needsConfirmation(candidates)
        }
    }

    /// The interfaces the driver should open, when the join succeeded.
    var interfaces: [HIDDeviceDescription] {
        switch self {
        case .scoped(let interfaces): interfaces
        case .needsConfirmation, .noInterface, .cannotIdentifyPort: []
        }
    }

    /// Whether the surface can start observing.
    var isScoped: Bool {
        if case .scoped = self { return true }
        return false
    }
}

/// The keyboard a USB-serial session is editing, as the Keyboard Test needs it.
struct USBKeyboardDevice: Equatable, Sendable {
    /// What the port's device calls itself — the name the sidebar and the copy use.
    let name: String

    /// The USB device facts the HID interfaces are joined by. `nil` when the registry walk
    /// found no USB device above the port, which the surface reports rather than guessing.
    let identity: USBDeviceIdentity?
}

/// Whether the Editor section offers **Keyboard Test** in this session.
///
/// Two absences and one offer, and the difference between "absent" and "unavailable"
/// matters: a route the keyboard cannot do is *shown, disabled, with a reason*
/// (`RouteAvailability`), because the person can go and change that. The Keyboard Test is
/// absent where it is meaningless:
///
/// - **Demo Mode**: a Synthetic Device has no HID device, and the banner rule says a
///   synthetic keyboard must never be mistakable for the user's own. There is nothing to
///   test and nothing to explain, so no row is drawn.
/// - **Bluetooth**: this ticket is the USB half. Scoping over BLE needs macOS's virtual
///   HID node for the peripheral, which is ticket 17's work, so a BLE session is offered
///   nothing rather than a test that could watch the wrong keyboard.
/// - **No session**: nothing is connected, so there is no keyboard to test. A fresh
///   `RouteAvailability` is this case, which is what keeps "a new session opens only the
///   Keymap" true without a special case in the availability type.
///
/// A USB-serial session offers it, scoped by construction to the port it connected
/// through.
enum KeyboardTestOffer: Equatable, Sendable {
    /// Offered: a USB keyboard, with the identity its HID interfaces are joined by.
    case offered(USBKeyboardDevice)

    /// Demo Mode: no row at all.
    case absentDemoMode

    /// A Bluetooth session: no row at all — see the type's note.
    case absentOverBluetooth

    /// Nothing is connected: no session, so no keyboard to test.
    case absentNoSession

    /// What a session offers.
    static func of(isDemo: Bool, link: SessionLink?) -> KeyboardTestOffer {
        if isDemo { return .absentDemoMode }
        switch link {
        case .serial(let port):
            return .offered(USBKeyboardDevice(name: port.name, identity: port.usb))
        case .bluetooth:
            return .absentOverBluetooth
        case nil:
            return .absentNoSession
        }
    }

    /// Whether the sidebar draws the row at all.
    var isOffered: Bool {
        if case .offered = self { return true }
        return false
    }

    /// The keyboard being tested, when the surface is offered.
    var device: USBKeyboardDevice? {
        if case .offered(let device) = self { return device }
        return nil
    }
}
