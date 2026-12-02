import Foundation

/// The Bluetooth SIG **Battery Service**, in the app's own terms.
///
/// Battery is the one device surface Tempered reads outside the Studio protocol
/// ([ADR 0004](../../../../docs/adr/0004-non-rpc-device-surfaces.md)): the firmware
/// has no battery RPC, and the platform already exposes the level as the standard
/// Battery Service. This type is the vocabulary for that — which GATT values are
/// battery, what a presentation format and a level byte mean — as plain values, so
/// every decision above it is testable with no radio in sight. `BLEUUID` is shared
/// with the Studio profile for exactly the same reason.
///
/// ## Why there can be more than one instance
///
/// On a split keyboard the half the Mac is connected to serves **two** Battery
/// Service instances after the firmware flip in ticket 05:
///
/// - the standard BAS (`CONFIG_BT_BAS=y`), carrying this half's own level;
/// - the split proxy (`central_bas_proxy.c`, enabled by
///   `CONFIG_ZMK_SPLIT_BLE_CENTRAL_BATTERY_LEVEL_PROXY=y`), a second service of the
///   same UUID holding **one Battery Level characteristic per connected
///   peripheral**.
///
/// Two of them, and nothing in the UUID says which is which: the proxy's
/// characteristic is distinguishable only by its **Characteristic Presentation
/// Format**, whose description field the firmware sets to `0x0108` ("auxiliary").
/// That is why the app reads that descriptor and why the enumeration below never
/// decides by position — "first characteristic wins" is the bug the ticket names.
enum BatteryService {
    /// The Battery Service (assigned number `0x180F`), in its 128-bit base-UUID
    /// spelling. CoreBluetooth reports an assigned-number UUID either way, so
    /// `isBatteryService` accepts both.
    static let service = BLEUUID("0000180f-0000-1000-8000-00805f9b34fb")

    /// The Battery Level characteristic (`0x2A19`): one byte, 0–100, percentages.
    static let level = BLEUUID("00002a19-0000-1000-8000-00805f9b34fb")

    /// The Characteristic Presentation Format descriptor (`0x2904`) — the one that
    /// tells a proxy channel from this half's own level.
    static let presentationFormat = BLEUUID("00002904-0000-1000-8000-00805f9b34fb")

    /// Whether a discovered service is a Battery Service **instance**. Spelled
    /// "instance" in the app because a firmware may serve several: each is its own
    /// service, and each is enumerated.
    static func isBatteryService(_ uuid: BLEUUID) -> Bool {
        matches(uuid, assignedNumber: "180f")
    }

    /// Whether a discovered characteristic is a Battery Level.
    static func isBatteryLevel(_ uuid: BLEUUID) -> Bool {
        matches(uuid, assignedNumber: "2a19")
    }

    /// Whether a discovered descriptor is a Characteristic Presentation Format.
    static func isPresentationFormat(_ uuid: BLEUUID) -> Bool {
        matches(uuid, assignedNumber: "2904")
    }

    /// The level a Battery Level value carries, or `nil` when it does not carry one.
    ///
    /// The service defines exactly one byte in 0–100, and the firmware does not
    /// range-check what it serves (the same reason the client validates everything it
    /// writes). A value outside that range is not a number to print: it reads as "not
    /// read", which is honest, instead of as a percentage nobody reported.
    static func percent(in bytes: [UInt8]) -> Int? {
        guard let first = bytes.first, first <= 100 else { return nil }
        return Int(first)
    }

    /// Accepts either spelling of an assigned-number UUID: the short form
    /// CoreBluetooth reports (`180F`) and the 128-bit base-UUID form the Bluetooth
    /// SIG defines for it.
    private static func matches(_ uuid: BLEUUID, assignedNumber: String) -> Bool {
        let base = "0000\(assignedNumber)-0000-1000-8000-00805f9b34fb"
        return uuid.value == assignedNumber || uuid.value == base
    }
}

/// One Battery Level characteristic, as discovery found it: where it lives on the
/// peripheral, and what its presentation format calls it.
///
/// A plain value rather than a `CBCharacteristic` for the reason the scan filter is
/// plain: a unit test cannot fabricate a `CBCharacteristic`, and every decision
/// about *which* channel this is (proxy or own, named or unnamed) is a decision a
/// test must be able to make. `BLETransport+Battery.swift` builds these from
/// CoreBluetooth objects and hands them over unaltered.
struct BatteryLevelCharacteristic: Hashable, Sendable {
    /// Which Battery Service instance it lives in, in discovery order. Together with
    /// `index` this is the channel's identity: two instances of the same UUID and
    /// the same characteristic are still two channels.
    let service: Int

    /// Its position inside that service, in discovery order — which is the
    /// firmware's own index order for the proxy's per-peripheral characteristics
    /// (`LISTIFY(CONFIG_ZMK_SPLIT_BLE_CENTRAL_PERIPHERALS …)` in
    /// `central_bas_proxy.c`), so the ordinals line up with the halves.
    let index: Int

    /// The Characteristic Presentation Format's `description` field, when the
    /// firmware published one and the read landed. `0x0108` is the split proxy's
    /// "auxiliary" (see `BatteryEnumeration.auxiliaryDescription`).
    let presentationDescription: UInt16?

    init(service: Int, index: Int, presentationDescription: UInt16? = nil) {
        self.service = service
        self.index = index
        self.presentationDescription = presentationDescription
    }

    /// The description field of a Characteristic Presentation Format descriptor's
    /// value, or `nil` when the bytes are not a presentation format.
    ///
    /// The seven bytes are, in order: format, exponent, unit (2, little-endian),
    /// namespace, description (2, little-endian). Nothing else is parsed — the app
    /// needs the one field that names the channel, and inventing a struct for the
    /// rest would be a schema with no reader.
    static func presentationDescription(in bytes: [UInt8]) -> UInt16? {
        guard bytes.count >= 7 else { return nil }
        return UInt16(bytes[5]) | (UInt16(bytes[6]) << 8)
    }

    /// The Characteristic Presentation Format as the radio reads it: the descriptor
    /// value's bytes.
    static func presentationDescription(in data: Data) -> UInt16? {
        presentationDescription(in: [UInt8](data))
    }
}

/// What one enumerated channel is, on a keyboard that may have two halves.
enum BatteryChannelRole: Equatable, Sendable {
    /// The half this Bluetooth link is to: the keyboard's own Battery Service.
    case keyboard

    /// A half published by the split proxy — a battery level the central half
    /// fetched from its other half, not its own.
    case otherHalf

    /// A Battery Service instance the firmware named with nothing at all.
    ///
    /// Never folded into another channel and never called the keyboard's own: with
    /// no presentation format and no position to trust, the app knows only that this
    /// instance exists, and says exactly that.
    case additional
}

/// One Battery Service instance, as a row the Session section renders.
struct BatteryChannel: Hashable, Identifiable, Sendable {
    /// Where on the peripheral this channel lives — its identity.
    let characteristic: BatteryLevelCharacteristic

    /// What it is on this keyboard: the own half, a proxied half, or an unnamed extra.
    let role: BatteryChannelRole

    /// What the row is called. Always distinct within one enumeration, which is the
    /// ticket's second criterion: every instance is rendered distinctly.
    let label: String

    var id: BatteryLevelCharacteristic { characteristic }
}

extension BatteryChannel {
    /// Whether this channel is a half other than the one the link is to.
    ///
    /// Used for the 0% ambiguity's wording: a proxy reporting 0 is the case ZMK
    /// documents, because the central reports 0 for a peripheral it has not heard
    /// from.
    var isProxiedHalf: Bool { role == .otherHalf }
}

/// The rule that turns discovered characteristics into distinct, named channels.
///
/// A separate type from the radio (the `BLEScanFilter` pattern) because this is the
/// decision the ticket is about: *every* instance is enumerated, each is named, and
/// none is chosen by position. The inputs are plain values, so the rule is proven
/// without a keyboard.
enum BatteryEnumeration {
    /// The presentation-format description the split proxy publishes for its
    /// per-peripheral characteristics: `0x0108`, "auxiliary" — read out of
    /// `central_bas_proxy.c`'s `aux_level_cpf`, not guessed. This one field is what
    /// distinguishes a proxied half from the half the link is to, since both are
    /// `0x2A19` inside an `0x180F`.
    static let auxiliaryDescription: UInt16 = 0x0108

    /// Every instance as a channel, ordered by its place on the peripheral so two
    /// reads of the same link agree.
    ///
    /// Roles, in one pass over the sorted instances:
    ///
    /// - a presentation format of `0x0108` (see `isProxy`) is a **proxied half**;
    /// - the first instance that is not a proxy is **this keyboard's own** level,
    ///   because every ZMK build this app targets serves its own BAS and only *adds*
    ///   the proxy;
    /// - any further non-proxy instance is an **additional** channel, never the own
    ///   one: a firmware that serves two unnamed instances has told us nothing about
    ///   which is which, and the app will not guess.
    static func channels(from characteristics: [BatteryLevelCharacteristic]) -> [BatteryChannel] {
        let ordered = characteristics.sorted { left, right in
            left.service == right.service ? left.index < right.index : left.service < right.service
        }
        guard !ordered.isEmpty else { return [] }

        var roles: [BatteryChannelRole] = ordered.map { isProxy($0) ? .otherHalf : .additional }
        if let own = ordered.firstIndex(where: { !isProxy($0) }) {
            roles[own] = .keyboard
        }

        let otherHalfCount = roles.filter { $0 == .otherHalf }.count
        var otherHalfOrdinal = 0

        return ordered.indices.map { position in
            let role = roles[position]
            let label: String
            switch role {
            case .keyboard:
                label = "This keyboard"
            case .otherHalf:
                otherHalfOrdinal += 1
                label = otherHalfCount == 1
                    ? "Other half"
                    : "Other half \(otherHalfOrdinal)"
            case .additional:
                // Numbered by the instance's place among all channels, so the
                // keyboard's own level is 1 and this is 2: "Battery 2" says where it
                // sits without claiming what it is.
                label = "Battery \(position + 1)"
            }
            return BatteryChannel(characteristic: ordered[position], role: role, label: label)
        }
    }

    /// Whether an instance is one the split proxy published.
    private static func isProxy(_ characteristic: BatteryLevelCharacteristic) -> Bool {
        characteristic.presentationDescription == auxiliaryDescription
    }
}
