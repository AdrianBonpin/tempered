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

    /// `Transport`: the transport the registry says this interface is on — `USB` for a
    /// cabled keyboard, a Bluetooth spelling (`Bluetooth`, `BluetoothLowEnergy`, or macOS's
    /// `Bluetooth Low Energy`) for the virtual HID node macOS publishes for a Bluetooth
    /// peripheral, `Virtual` for another app's synthetic keyboard.
    ///
    /// Carried as the raw string because that is what the registry states, and because the
    /// spellings macOS uses for a Bluetooth HID device are a decision (`isBluetooth`), not a
    /// fact this type may flatten. `nil` when the node states no transport at all, which is
    /// never read as "Bluetooth".
    let transport: String?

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
        transport: String? = nil,
        primaryUsagePage: UInt32? = nil,
        primaryUsage: UInt32? = nil
    ) {
        self.registryID = registryID
        self.productName = productName
        self.vendorID = vendorID
        self.productID = productID
        self.locationID = locationID
        self.transport = transport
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

    /// Whether this node is the HID interface macOS publishes for a Bluetooth peripheral.
    ///
    /// The registry states `Transport` three ways for a Bluetooth HID device: `Bluetooth` for
    /// a BR/EDR keyboard, `BluetoothLowEnergy` for one speaking HID over GATT, and — what a
    /// real RanTemper over BLE actually reports — `Bluetooth Low Energy`, with spaces. All
    /// three are the Bluetooth half of the Keyboard Test.
    ///
    /// The comparison is the transport's **whole normalised name** (lowercased, with anything
    /// that is not a letter or digit removed) against the two names the registry uses. Not a
    /// substring match: a virtual keyboard that states `Virtual Bluetooth`, or a hypothetical
    /// `Bluetooth Bridge`, merely mentions Bluetooth and must not enter the candidate set. And
    /// a node that states no transport is *not* assumed to be Bluetooth: guessing would put
    /// another app's virtual keyboard into the candidate set, and the honest failure ("this
    /// Mac publishes no Bluetooth HID node for it") is a state the surface has words for.
    var isBluetooth: Bool {
        guard let transport else { return false }
        return Self.bluetoothTransportNames.contains(Self.normalisedTransportName(transport))
    }

    /// The registry's names for a Bluetooth transport, normalised — the only two a node may
    /// state and still be this join's transport.
    private static let bluetoothTransportNames: Set<String> = [
        "bluetooth",
        "bluetoothlowenergy",
    ]

    /// A transport name reduced to case and letters: `Bluetooth Low Energy`, `bluetooth-low-energy`
    /// and `BluetoothLowEnergy` all become `bluetoothlowenergy`.
    private static func normalisedTransportName(_ transport: String) -> String {
        transport.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

/// Which HID interface belongs to the keyboard being edited — the scoping decision.
///
/// Scoping is the whole honesty of the Keyboard Test: a test that watched every keyboard
/// attached to the Mac would be showing the wrong keyboard's presses, and one that
/// watched a guessed interface would be lying quietly. So the answer is derived from the
/// session's own keyboard and from what the registry says, and every outcome is a state the
/// surface states:
///
/// | outcome | when |
/// | --- | --- |
/// | `.scoped` | exactly the interfaces on the USB-serial port's USB device — usually two: the keyboard collection and the consumer collection, which is what makes media keys glow |
/// | `.needsConfirmation` | the join cannot vouch for the match: a USB port that states no location id with several vendor/product matches, or **any** Bluetooth keyboard, whose peripheral-to-node mapping macOS does not expose |
/// | `.noInterface` | that USB device publishes no HID interface at all (a keyboard whose USB configuration has no HID function) |
/// | `.noBluetoothInterface` | no Bluetooth HID keyboard node exists on this Mac: the keyboard is paired elsewhere, or absent |
/// | `.cannotIdentifyPort` | the port reported no usable USB identity, so there is nothing to join on |
enum HIDScoping: Equatable, Sendable {
    /// The interfaces that belong to the session's keyboard. One or more; never empty.
    case scoped([HIDDeviceDescription])

    /// Candidate interfaces, narrowed as far as the registry allows. The person
    /// confirms by pressing a key.
    case needsConfirmation([HIDDeviceDescription])

    /// The device publishes no HID interface.
    case noInterface

    /// macOS publishes no Bluetooth HID keyboard interface at all.
    ///
    /// A keyboard can be reachable through the Studio service while this Mac is not using it
    /// for typing — paired with another Mac, switched to another host, or not paired here at
    /// all. The protocol carries no keystrokes (ADR 0004), so there is nothing to observe and
    /// the surface says which absence this is rather than drawing an empty test.
    case noBluetoothInterface

    /// The port's USB identity is unknown, so no join is possible.
    case cannotIdentifyPort

    /// Resolves the join for the kind of keyboard the session is editing.
    ///
    /// The two transports can vouch for different things. A USB device states a location id
    /// (or, failing that, vendor/product ids) that its HID interfaces repeat, so the join can
    /// be exact. A Bluetooth peripheral's HID node states nothing that names *which*
    /// peripheral it is — the identifier CoreBluetooth gives the session appears nowhere in
    /// the registry — so the Bluetooth join narrows to Bluetooth keyboard interfaces and
    /// lets a press confirm the rest.
    static func resolve(join: HIDJoin?, interfaces: [HIDDeviceDescription]) -> HIDScoping {
        switch join {
        case .usb(let identity): return resolve(port: identity, interfaces: interfaces)
        case .bluetooth: return resolveBluetooth(interfaces: interfaces)
        case nil: return .cannotIdentifyPort
        }
    }

    /// Resolves the USB-serial join.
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
        case .needsConfirmation, .noInterface, .noBluetoothInterface, .cannotIdentifyPort: []
        }
    }

    /// Whether the surface can start observing.
    var isScoped: Bool {
        if case .scoped = self { return true }
        return false
    }

    /// The Bluetooth join: the HID nodes macOS publishes as Bluetooth and that carry
    /// keystrokes.
    ///
    /// There is no key that says which peripheral a node belongs to — the peripheral
    /// identifier CoreBluetooth gives the session appears nowhere in the registry — so the
    /// join cannot vouch for a match, and every candidate waits for a press: that is the
    /// designed fallback ticket 17 ships instead of a claim nobody verified.
    ///
    /// What it *can* do is refuse to look at anything that is not a Bluetooth keyboard: a
    /// keyboard on a cable, a Bluetooth mouse, another app's virtual keyboard. That narrow
    /// set is the difference between the designed fallback and a device-blind capture
    /// (ADR 0004: no global capture).
    ///
    /// It does not even narrow by product name, although both sides state one: two keyboards
    /// of the same model report the same name, so a name match would be a guess wearing a
    /// match's clothes — and the press settles it in a second anyway.
    static func resolveBluetooth(interfaces: [HIDDeviceDescription]) -> HIDScoping {
        let candidates = interfaces.filter { $0.isBluetooth && $0.carriesKeyEvents }
        return candidates.isEmpty ? .noBluetoothInterface : .needsConfirmation(candidates)
    }
}

/// How the Keyboard Test finds the HID interfaces of the keyboard a session is editing.
///
/// The one place the two transports differ, and the difference is what each can vouch for —
/// not a fork of the decisions above them. Everything after the join (the capture, the glow,
/// the inferred layer, the unobservable bindings) is the same code for both.
enum HIDJoin: Equatable, Sendable {
    /// The USB-serial port's parent USB device, with the identity its HID interfaces are
    /// joined by (`HIDScoping.resolve(port:interfaces:)`). `nil` when the registry walk
    /// stated nothing usable, which the surface reports rather than guessing.
    case usb(USBDeviceIdentity?)

    /// Bluetooth: the virtual HID node macOS publishes for the peripheral.
    ///
    /// The registry states nothing that links that node to the peripheral the session is
    /// editing, so this join can only narrow to Bluetooth keyboard interfaces and let a press
    /// confirm which one is this keyboard (`HIDScoping.resolveBluetooth(interfaces:)`).
    case bluetooth
}

/// The keyboard a session is editing, as the Keyboard Test needs it.
struct KeyboardTestDevice: Equatable, Sendable {
    /// What the session calls it — the name the sidebar and the copy use.
    let name: String

    /// How its HID interfaces are found.
    let join: HIDJoin

    /// A USB-serial session's keyboard: found through the port's parent USB device.
    static func usb(name: String, identity: USBDeviceIdentity?) -> KeyboardTestDevice {
        KeyboardTestDevice(name: name, join: .usb(identity))
    }

    /// A Bluetooth session's keyboard: found through the HID node macOS publishes for a
    /// Bluetooth keyboard, and confirmed by a press because nothing identifies which one.
    static func bluetooth(name: String) -> KeyboardTestDevice {
        KeyboardTestDevice(name: name, join: .bluetooth)
    }
}

/// Whether the Editor section offers **Keyboard Test** in this session.
///
/// The difference between "absent" and "unavailable" matters: a route the keyboard cannot do
/// is *shown, disabled, with a reason* (`RouteAvailability`), because the person can go and
/// change that. The Keyboard Test is absent where it is meaningless:
///
/// - **Demo Mode**: a Synthetic Device has no HID device, and the banner rule says a
///   synthetic keyboard must never be mistakable for the user's own. There is nothing to
///   test and nothing to explain, so no row is drawn.
/// - **No session**: nothing is connected, so there is no keyboard to test. A fresh
///   `RouteAvailability` is this case, which is what keeps "a new session opens only the
///   Keymap" true without a special case in the availability type.
///
/// A live session — over a cable or over Bluetooth — offers it, scoped by construction to the
/// keyboard it connected to. What the *scoping* can prove differs by transport, and that
/// difference lives in `HIDJoin`, not here: the row exists in both sessions, and the surface
/// says how sure it can be.
enum KeyboardTestOffer: Equatable, Sendable {
    /// Offered: the keyboard this session is editing, and how its HID node is found.
    case offered(KeyboardTestDevice)

    /// Demo Mode: no row at all.
    case absentDemoMode

    /// Nothing is connected: no session, so no keyboard to test.
    case absentNoSession

    /// What a session offers.
    static func of(isDemo: Bool, link: SessionLink?) -> KeyboardTestOffer {
        if isDemo { return .absentDemoMode }
        switch link {
        case .serial(let port):
            return .offered(.usb(name: port.name, identity: port.usb))
        case .bluetooth(let keyboard):
            return .offered(.bluetooth(name: keyboard.name))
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
    var device: KeyboardTestDevice? {
        if case .offered(let device) = self { return device }
        return nil
    }
}
